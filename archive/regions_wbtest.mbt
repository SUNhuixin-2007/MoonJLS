// SPDX-License-Identifier: BSD-3-Clause

///|
fn batch_case(
  frame : Int32,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
) -> RegionRequest {
  { frame, region: { x, y, width, height, }, }
}

///|
test "overlapping regions share decodes and preserve caller order across frames" {
  let reads = []
  let reader = Reader::open(reader_test_source(reader_test_bytes(), reads))
  let start = reads.length()
  let calls = [0]
  let requests = [
    batch_case(1, 2, 1, 3, 2),
    batch_case(0, 0, 0, 2, 3),
    batch_case(1, 3, 1, 2, 2),
    batch_case(0, 0, 0, 2, 3),
  ]
  let plan = reader.plan_regions(requests)
  assert_eq(plan.length(), 6)
  assert_eq(plan.map(e => e.frame), [0, 0, 1, 1, 1, 1])
  assert_eq(reads.length(), start)
  let result = reader.read_regions(requests, reader_test_codec(calls))
  assert_eq(result.blocks.length(), requests.length())
  assert_eq(result.stats.tiles_selected, 6)
  assert_eq(result.stats.tiles_decoded, 5)
  assert_eq(calls[0], 5)
  assert_eq(result.stats.decoded_samples, 42UL)
  assert_eq(result.stats.range_reads, 6)
  assert_eq(reads.length(), start + 6)
  let mut cursor = start
  let mut total = 0UL
  for entry in plan {
    if entry.mask_kind != 3 {
      assert_eq(reads[cursor], (entry.offset, entry.jls_length))
      cursor += 1
      total += entry.jls_length.to_uint64()
      if entry.mask_length > 0 {
        assert_eq(
          reads[cursor],
          (entry.offset + entry.jls_length.to_uint64(), entry.mask_length),
        )
        total += entry.mask_length.to_uint64()
        cursor += 1
      }
    }
  }
  assert_eq(result.stats.compressed_bytes, total)
  for i, request in requests {
    let alone = reader.read_region(
      request.frame,
      request.region,
      reader_test_codec([0]),
    )
    let block = result.blocks[i]
    assert_eq(block.values, alone.values)
    assert_eq(block.valid, alone.valid)
    assert_eq(block.stats.tiles_selected, alone.stats.tiles_selected)
    assert_eq(block.stats.range_reads, alone.stats.range_reads)
    assert_eq(block.stats.compressed_bytes, alone.stats.compressed_bytes)
    assert_eq(block.stats.decoded_samples, alone.stats.decoded_samples)
  }
  result.blocks[1].values[0] = -1
  result.blocks[1].valid[0] = false
  assert_eq(result.blocks[3].values[0], 0)
  assert_true(result.blocks[3].valid[0])
}

///|
test "a batch rejects the last invalid request and combined budget overruns before any payload read" {
  let bytes = reader_test_bytes()
  let first = batch_case(0, 0, 0, 1, 1)
  let second = batch_case(1, 0, 0, 1, 1)
  for
    limits in [
      { ..Limits::default(), max_output_samples: 3, },
      { ..Limits::default(), max_query_tiles: 1, },
      { ..Limits::default(), max_query_work_samples: 23UL, },
    ] {
    let reads = []
    let reader = Reader::open(reader_test_source(bytes, reads), limits~)
    let calls = [0]
    let before = reads.length()
    for request in [first, second] {
      assert_eq(reader.plan_region(request.frame, request.region).length(), 1)
    }
    reader_test_error(() => ignore(reader.plan_regions([first, second])))
    reader_test_error(() => {
      ignore(reader.read_regions([first, second], reader_test_codec(calls)))
    })
    assert_eq(calls[0], 0)
    assert_eq(reads.length(), before)
  }
  let reads = []
  let reader = Reader::open(reader_test_source(bytes, reads))
  let before = reads.length()
  for
    invalid in [
      [],
      [first, batch_case(2, 1, 1, 1, 1)],
      [first, batch_case(1, 4, 2, 2, 1)],
    ] {
    reader_test_error(() => {
      ignore(reader.read_regions(invalid, reader_test_codec([0])))
    })
  }
  assert_eq(reads.length(), before)
}

///|
test "a shared tile consumes decode work once but consumes every output and intersection" {
  let p = batch_case(0, 0, 0, 1, 1)
  let edge = batch_case(0, 2, 0, 2, 1)
  let bytes = reader_test_bytes()
  let reader = Reader::from_bytes(bytes, limits={
    ..Limits::default(),
    max_output_samples: 4,
    max_query_tiles: 2,
    max_query_work_samples: 12UL,
  })
  let result = reader.read_regions([p, p], reader_test_codec([0]))
  assert_eq(result.stats.decoded_samples, 12UL)
  assert_eq(result.blocks.length(), 2)
  for
    limits in [
      { ..Limits::default(), max_query_tiles: 2, },
      { ..Limits::default(), max_output_samples: 5, },
    ] {
    let bounded = Reader::from_bytes(bytes, limits~)
    reader_test_error(() => ignore(bounded.plan_regions([p, edge])))
  }
  let missing = batch_case(0, 1, 2, 1, 1)
  let blank = reader.read_regions([missing, missing], reader_test_codec([0]))
  assert_eq(blank.blocks[0].values, [65535, 65535])
  assert_eq(blank.blocks[1].valid, [false])
  assert_eq(blank.stats.tiles_selected, 1)
  assert_eq(blank.stats.range_reads, 0)
  assert_eq(blank.stats.tiles_decoded, 0)
}

///|
test "batch callbacks cannot reorder outputs or invalidate the prechecked request array" {
  let bytes = reader_test_bytes()
  let requests = [batch_case(1, 4, 2, 1, 1), batch_case(0, 0, 0, 1, 1)]
  let base = reader_test_codec([0])
  let codec : Codec = {
    ..base,
    decode: (info, data) => {
      requests.clear()
      (base.decode)(info, data)
    },
  }
  let result = Reader::from_bytes(bytes).read_regions(requests, codec)
  assert_eq(requests.length(), 0)
  assert_eq(result.blocks.length(), 2)
  assert_eq(result.blocks[0].values[0], reader_test_value(1, 4, 2, 0))
  assert_eq(result.blocks[1].values[0], 0)
}

///|
test "overlapping reads isolate unselected damage and do not cache a failed decode" {
  let bytes = reader_test_bytes()
  let bad = Reader::from_bytes(bytes).entries()[0].offset
  let reader = Reader::from_bytes(reader_test_changed(bytes, bad.to_int()))
  let calls = [0]
  let safe = batch_case(1, 0, 0, 1, 1)
  let broken = batch_case(0, 1, 0, 1, 1)
  let codec = reader_test_codec(calls)
  let first = reader.read_regions([safe, safe], codec)
  assert_eq(calls[0], 1)
  reader_test_error(() => ignore(reader.read_regions([safe, broken], codec)))
  assert_eq(calls[0], 1)
  assert_eq(
    reader.read_regions([safe], codec).blocks[0].values,
    first.blocks[0].values,
  )
  assert_eq(calls[0], 2)
}
