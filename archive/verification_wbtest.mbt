// SPDX-License-Identifier: BSD-3-Clause

///|
fn verification_assert_stats(a : ReadStats, b : ReadStats) -> Unit raise {
  assert_eq(a.range_reads, b.range_reads)
  assert_eq(a.tiles_selected, b.tiles_selected)
  assert_eq(a.tiles_decoded, b.tiles_decoded)
  assert_eq(a.decoded_samples, b.decoded_samples)
  assert_eq(a.compressed_bytes, b.compressed_bytes)
}

///|
test "verify_tiles checks each exact interval without reading either neighbor" {
  let bytes = reader_test_bytes()
  let requests = []
  let calls = [0]
  let reader = Reader::open(reader_test_source(bytes, requests))
  let entries = reader.entries()
  let codec = reader_test_codec(calls)
  for first in 0..<entries.length() {
    for end in (first + 1)..<=entries.length() {
      let mut reads = 0
      let mut selected = 0
      let mut samples = 0UL
      let mut transferred = 0UL
      requests.clear()
      calls[0] = 0
      let stats = reader.verify_tiles(first, end - first, codec)
      for i in first..<end {
        let e = entries[i]
        if e.mask_kind == 3 {
          continue
        }
        assert_eq(requests[reads], (e.offset, e.jls_length))
        reads += 1
        if e.mask_length > 0 {
          assert_eq(
            requests[reads],
            (e.offset + e.jls_length.to_uint64(), e.mask_length),
          )
          reads += 1
        }
        selected += 1
        samples += e.sample_count.to_uint64()
        transferred += (e.jls_length + e.mask_length).to_uint64()
      }
      assert_eq(requests.length(), reads)
      assert_eq(calls[0], selected)
      assert_eq(stats.range_reads, reads)
      assert_eq(stats.tiles_decoded, selected)
      assert_eq(stats.tiles_selected, end - first)
      assert_eq(stats.decoded_samples, samples)
      assert_eq(stats.compressed_bytes, transferred)
    }
  }
}

///|
test "verification rejects empty overflowing or over-budget intervals before any payload" {
  let requests = []
  let calls = [0]
  let codec = reader_test_codec(calls)
  let limits = {
    ..Limits::default(),
    max_query_tiles: 3,
    max_query_work_samples: 12UL,
  }
  let reader = Reader::open(
    reader_test_source(reader_test_bytes(), requests),
    limits~,
  )
  requests.clear()
  for
    (first, count) in [
      (-1, 2),
      (0, 0),
      (2, -1),
      (7, 2),
      (8, 1),
      (1, 2147483647),
      (2147483647, 1),
    ] {
    let rejected = try {
      ignore(reader.verify_tiles(first, count, codec))
      false
    } catch {
      Invalid(_) => true
      other => raise other
    }
    assert_true(rejected)
  }
  for first in [-1, 8, 2147483647] {
    reader_test_error(() => ignore(reader.verify_next(first, codec)))
  }
  expect_archive_limit(() => ignore(reader.verify(codec)))
  expect_archive_limit(() => ignore(reader.verify_tiles(1, 4, codec)))
  // Both tiles fit individually, but not together.
  expect_archive_limit(() => ignore(reader.verify_tiles(0, 2, codec)))
  assert_eq(requests.length(), 0)
  assert_eq(calls[0], 0)
  // An all-missing tile in the middle counts once, consuming no sample work.
  let allowed = reader.verify_tiles(1, 3, codec)
  assert_eq(allowed.tiles_selected, 3)
  assert_eq(allowed.tiles_decoded, 2)
  assert_eq(allowed.decoded_samples, 12UL)
}

///|
test "verify_next advances to the longest contiguous prefix and reports per-batch costs" {
  let bytes = reader_test_bytes()
  let codec = reader_test_codec([0])
  let baseline = Reader::from_bytes(bytes)
  let complete = baseline.verify(codec)
  // Independent known sample counts; tile 2 has no payload.
  let work = [12, 8, 0, 4, 12, 8, 6, 4]
  for cap in [1, 2, 3, 8, 2147483647] {
    for budget in [12, 13, 16, 20, 21, 24, 32, 53, 54, 55] {
      let limits = {
        ..Limits::default(),
        max_query_tiles: cap,
        max_query_work_samples: budget.to_uint64(),
        max_output_samples: 1,
      }
      let reader = Reader::from_bytes(bytes, limits~)
      let mut first = 0
      let mut total = archive_empty_stats()
      while first < 8 {
        let batch = reader.verify_next(first, codec)
        assert_eq(batch.first, first)
        assert_eq(batch.total, 8)
        assert_true(batch.next > first && batch.next <= 8)
        assert_eq(batch.completed, batch.next == 8)
        let length = batch.next - first
        let cost = batch.stats.decoded_samples.to_int()
        assert_true(length <= cap && cost <= budget)
        if batch.next < 8 && length < cap {
          assert_true(cost + work[batch.next] > budget)
        }
        verification_assert_stats(
          batch.stats,
          baseline.verify_tiles(first, length, codec),
        )
        total = archive_add_stats(total, batch.stats)
        first = batch.next
      }
      verification_assert_stats(total, complete)
    }
  }
}

///|
test "verify_next refuses an oversized first tile but allows an all-missing prefix" {
  let requests = []
  let calls = [0]
  let codec = reader_test_codec(calls)
  let limits = { ..Limits::default(), max_query_work_samples: 1UL, }
  let reader = Reader::open(
    reader_test_source(reader_test_bytes(), requests),
    limits~,
  )
  requests.clear()
  let batch = reader.verify_next(2, codec)
  assert_eq(batch.next, 3)
  assert_false(batch.completed)
  assert_eq(batch.stats.tiles_selected, 1)
  assert_eq(batch.stats.tiles_decoded, 0)
  assert_eq(batch.stats.decoded_samples, 0UL)
  let message = try {
    ignore(reader.verify_next(batch.next, codec))
    ""
  } catch {
    Limit(s) => s
    other => raise other
  }
  assert_eq(
    message, "tile 3 (frame=0, x=3, y=2): verification exceeds decoded sample-work budget",
  )
  assert_eq(calls[0], 0)
  assert_eq(requests.length(), 0)
}

///|
test "verification localizes a corrupt tile to its absolute frame and surviving bytes" {
  let bytes = reader_test_bytes()
  let entry = Reader::from_bytes(bytes).entries()[6]
  let damaged = reader_test_changed(bytes, entry.offset.to_int())
  let reader = Reader::from_bytes(damaged)
  let calls = [0]
  let codec = reader_test_codec(calls)
  assert_eq(reader.verify_tiles(4, 2, codec).tiles_decoded, 2)
  let message = try {
    ignore(reader.verify_next(5, codec))
    ""
  } catch {
    Integrity(s) => s
    other => raise other
  }
  assert_eq(message, "tile 6 (frame=1, x=0, y=2): JPEG-LS tile CRC32 differs")
  // Only tile 5 was decoded in the failed batch; tile 7 remains readable.
  assert_eq(calls[0], 3)
  assert_eq(reader.verify_tiles(7, 1, codec).tiles_decoded, 1)
  let full_error = try {
    ignore(reader.verify(codec))
    ""
  } catch {
    Integrity(s) => s
    other => raise other
  }
  assert_eq(full_error, message)
}

///|
test "verification preserves source and codec error classes and permits same-range retry" {
  let requests = []
  let bytes = reader_test_bytes()
  let source = reader_test_source(bytes, requests)
  let codec = reader_test_codec([0])
  let mut fail = true
  let target = Reader::from_bytes(bytes).entries()[4].offset
  let flaky : Source = {
    ..source,
    read: (offset, length) => {
      if fail && offset == target {
        fail = false
        return b""
      }
      (source.read)(offset, length)
    },
  }
  let reader = Reader::open(flaky)
  let truncated = try {
    ignore(reader.verify_tiles(3, 2, codec))
    ""
  } catch {
    Truncated(s) => s
    other => raise other
  }
  assert_eq(
    truncated, "tile 4 (frame=1, x=0, y=0): source returned a short range",
  )
  assert_eq(reader.verify_tiles(3, 2, codec).tiles_decoded, 2)
  let broken = { ..codec, decode: (_, _) => raise Codec("test failure"), }
  let codec_error = try {
    ignore(reader.verify_next(2, broken))
    ""
  } catch {
    Codec(s) => s
    other => raise other
  }
  assert_eq(codec_error, "tile 3 (frame=0, x=3, y=2): test failure")
  assert_eq(reader.verify_next(2, codec).next, 8)
}

///|
test "more than 8192 tiles remain verifiable without raising the reader limits" {
  // Simulate many small acquisitions with no data to avoid a large fixture.
  let spec = {
    ..reader_test_spec(),
    width: 1,
    height: 1,
    frames: 8193,
    channels: 1,
  }
  let calls = [0]
  let codec = reader_test_codec(calls)
  let bytes = pack(spec, codec, _ => ([0], [false]))
  let requests = []
  let reader = Reader::open(reader_test_source(bytes, requests))
  requests.clear()
  expect_archive_limit(() => ignore(reader.verify(codec)))
  let a = reader.verify_next(0, codec)
  assert_false(a.completed)
  assert_eq(a.total, 8193)
  assert_eq(a.next, 8192)
  assert_eq(a.stats.tiles_selected, 8192)
  let b = reader.verify_next(a.next, codec)
  assert_true(b.completed)
  assert_eq(b.next, 8193)
  assert_eq(b.stats.tiles_selected, 1)
  let (stats, batches) = reader.verify_batched(codec, max_total_samples=0UL)
  assert_eq(batches, 2)
  assert_eq(stats.tiles_selected, 8193)
  assert_eq(stats.tiles_decoded, 0)
  assert_eq(stats.decoded_samples, 0UL)
  assert_eq(calls[0], 0)
  assert_eq(requests.length(), 0)
}

///|
test "verify_batched checks a cumulative cap before reading and decodes each selected tile once" {
  let bytes = reader_test_bytes()
  let requests = []
  let limits = {
    ..Limits::default(),
    max_query_tiles: 3,
    max_query_work_samples: 12UL,
  }
  let reader = Reader::open(reader_test_source(bytes, requests), limits~)
  let calls = [0]
  let codec = reader_test_codec(calls)
  requests.clear()
  let message = try {
    ignore(reader.verify_batched(codec, max_total_samples=53UL))
    ""
  } catch {
    Limit(s) => s
    other => raise other
  }
  assert_eq(
    message, "tile 7 (frame=1, x=3, y=2): verification exceeds total decoded sample budget",
  )
  expect_archive_limit(() => {
    ignore(reader.verify_batched(codec, max_total_samples=0UL))
  })
  assert_eq(requests.length(), 0)
  assert_eq(calls[0], 0)
  let baseline = Reader::from_bytes(bytes).verify(reader_test_codec([0]))
  for max_total_samples in [54UL, 4294967296UL, 18446744073709551615UL] {
    calls[0] = 0
    requests.clear()
    let (stats, count) = reader.verify_batched(codec, max_total_samples~)
    // Costs: [12], [8,0,4], [12], [8], [6,4].
    assert_eq(count, 5)
    verification_assert_stats(stats, baseline)
    assert_eq(calls[0], baseline.tiles_decoded)
    assert_eq(requests.length(), baseline.range_reads)
  }
}

///|
test "verify_batched catches a late single tile over the per-batch budget before the first read" {
  let spec = reader_test_spec()
  let calls = [0]
  let codec = reader_test_codec(calls)
  let bytes = pack(spec, codec, info => {
    let (samples, valid) = reader_test_tile(info)
    // The first frame now fits a work limit of 8 for each individual tile.
    (
      samples,
      if info.index == 0 {
        Array::make(valid.length(), false)
      } else {
        valid
      },
    )
  })
  calls[0] = 0
  let requests = []
  let reader = Reader::open(reader_test_source(bytes, requests), limits={
    ..Limits::default(),
    max_query_tiles: 1,
    max_query_work_samples: 8UL,
  })
  requests.clear()
  let error = try {
    ignore(reader.verify_batched(codec, max_total_samples=1000UL))
    ""
  } catch {
    Limit(s) => s
    other => raise other
  }
  assert_eq(
    error, "tile 4 (frame=1, x=0, y=0): tile exceeds a single batch's decoded sample-work budget",
  )
  assert_eq(requests.length(), 0)
  assert_eq(calls[0], 0)
  assert_eq(reader.verify_tiles(1, 1, codec).decoded_samples, 8UL)
}

///|
test "verify_batched aborts at an invalid mask after a successful batch and never reports a partial success" {
  let spec = reader_test_spec()
  let bytes = pack(spec, reader_test_codec([0]), info => {
    let (samples, valid) = reader_test_tile(info)
    if info.index == 4 {
      valid[0] = false
    }
    (samples, valid)
  })
  let entries = Reader::from_bytes(bytes).entries()
  let e = entries[4]
  let at = (e.offset + e.jls_length.to_uint64()).to_int()
  let bad = bytes.to_array()
  // Six pixels. Corrupt an unused bit and refresh both CRCs.
  bad[at] = (bad[at].to_int() | 128).to_byte()
  entries[4] = { ..e, mask_crc: crc32(Bytes::from_array([bad[at]])), }
  let updated = reader_test_reindex(Bytes::from_array(bad), entries)
  let calls = [0]
  let codec = reader_test_codec(calls)
  let reader = Reader::from_bytes(updated, limits={
    ..Limits::default(),
    max_query_tiles: 4,
  })
  let error = try {
    ignore(reader.verify_batched(codec, max_total_samples=54UL))
    ""
  } catch {
    Invalid(s) => s
    other => raise other
  }
  assert_eq(error, "tile 4 (frame=1, x=0, y=0): nonzero unused mask bits")
  assert_eq(calls[0], 3)
  assert_eq(reader.verify_tiles(5, 3, codec).tiles_decoded, 3)
}
