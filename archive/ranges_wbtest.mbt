// SPDX-License-Identifier: BSD-3-Clause

///|
fn ranges_check_stats(actual : ReadStats, expected : ReadStats) -> Unit raise {
  assert_eq(actual.tiles_selected, expected.tiles_selected)
  assert_eq(actual.tiles_decoded, expected.tiles_decoded)
  assert_eq(actual.range_reads, expected.range_reads)
  assert_eq(actual.decoded_samples, expected.decoded_samples)
  assert_eq(actual.compressed_bytes, expected.compressed_bytes)
}

///|
fn ranges_check_batch(
  actual : RangeBatch,
  expected : RegionBatch,
) -> Unit raise {
  ranges_check_stats(actual.stats, expected.stats)
  assert_eq(actual.plan.payload_bytes, expected.stats.compressed_bytes)
  assert_eq(actual.blocks.length(), expected.blocks.length())
  for i, block in actual.blocks {
    let other = expected.blocks[i]
    assert_eq(block.width, other.width)
    assert_eq(block.height, other.height)
    assert_eq(block.channels, other.channels)
    assert_eq(block.values, other.values)
    assert_eq(block.valid, other.valid)
    ranges_check_stats(block.stats, other.stats)
  }
}

///|
test "one physical read spans frames, masks and missing tiles with no duplicate work" {
  let reads = []
  let reader = Reader::open(reader_test_source(reader_test_bytes(), reads))
  reads.clear()
  let frame = batch_case(0, 0, 0, 5, 3)
  let requests = [
    batch_case(1, 0, 0, 5, 3),
    frame,
    batch_case(0, 2, 1, 3, 2),
    frame,
  ]
  let plan = reader.plan_ranges(requests)
  assert_eq(plan.ranges.length(), 1)
  assert_eq(plan.fetched_bytes, 109UL)
  assert_eq(plan.overread_bytes, 0UL)
  assert_eq(reads.length(), 0)
  // A host can edit or discard a prefetch plan without mutating Reader.
  plan.ranges.clear()
  let calls = [0]
  let result = reader.read_regions_coalesced(requests, reader_test_codec(calls))
  assert_eq(reads, [(76UL, 109)])
  assert_eq(result.stats.range_reads, 8)
  assert_eq(result.stats.tiles_selected, 8)
  assert_eq(result.stats.tiles_decoded, 7)
  assert_eq(result.stats.decoded_samples, 54UL)
  assert_eq(calls[0], 7)
  ranges_check_batch(
    result,
    reader.read_regions(requests, reader_test_codec([0])),
  )
  result.blocks[1].values[0] = -1
  assert_eq(result.blocks[3].values[0], 0)
  reads.clear()
  let missing = batch_case(0, 0, 2, 3, 1)
  let blanks = reader.read_regions_coalesced(
    [missing, missing],
    reader_test_codec(calls),
  )
  assert_eq(blanks.blocks[0].values, Array::make(6, 65535))
  assert_eq(blanks.blocks[1].valid, Array::make(3, false))
  assert_eq(blanks.stats.tiles_selected, 1)
  assert_eq(blanks.plan.ranges.length(), 0)
  assert_eq(blanks.plan.fetched_bytes, 0UL)
  assert_eq(calls[0], 7)
  assert_eq(reads.length(), 0)
}

///|
test "all 255 nonempty tile subsets preserve ROI results and actual source accounting" {
  let reads = []
  let reader = Reader::open(reader_test_source(reader_test_bytes(), reads))
  let entries = reader.entries()
  let codec = reader_test_codec([0])
  for bits in 1..<256 {
    let requests : Array[RegionRequest] = []
    for i, e in entries {
      if (bits & (1 << i)) != 0 {
        requests.push(batch_case(e.frame, e.x, e.y, e.width, e.height))
      }
    }
    let expected = reader.read_regions(requests, codec)
    for cap in [1, 7, 25, 35, 80, 109] {
      let policy = {
        ..RangePolicy::default(),
        max_range_bytes: cap,
        max_gap_bytes: 24,
        max_overread_bytes: 32UL,
      }
      reads.clear()
      let planned = reader.plan_ranges(requests, policy~)
      assert_eq(reads.length(), 0)
      let got = reader.read_regions_coalesced(requests, codec, policy~)
      ranges_check_batch(got, expected)
      assert_eq(reads.length(), planned.ranges.length())
      assert_eq(reads.length(), got.plan.ranges.length())
      let mut end = 76UL
      let mut total = 0UL
      for i, (offset, length) in reads {
        assert_eq(offset, planned.ranges[i].offset)
        assert_eq(length, planned.ranges[i].length)
        assert_eq(offset, got.plan.ranges[i].offset)
        assert_eq(length, got.plan.ranges[i].length)
        assert_true(offset >= end && length > 0 && length <= cap)
        total += length.to_uint64()
        end = offset + length.to_uint64()
      }
      assert_true(end <= 185UL)
      assert_eq(got.plan.fetched_bytes, total)
      assert_eq(
        got.plan.overread_bytes,
        total - expected.stats.compressed_bytes,
      )
      assert_true(got.plan.overread_bytes <= 32UL)
    }
  }
}

///|
test "per-gap and aggregate overread are inclusive and never spent without a saved call" {
  let reader = Reader::from_bytes(reader_test_bytes())
  // The selected 25, 8 and 16 byte tiles have gaps of 16 and 24 bytes.
  let first = batch_case(0, 0, 0, 1, 1)
  let middle = batch_case(0, 3, 2, 1, 1)
  let last = batch_case(1, 3, 0, 1, 1)
  let requests = [last, first, middle]
  for
    (gap, budget, count, extra) in [
      (0, 40UL, 3, 0UL),
      (24, 0UL, 3, 0UL),
      (15, 40UL, 3, 0UL),
      (16, 40UL, 2, 16UL),
      (24, 39UL, 2, 16UL),
      (24, 40UL, 1, 40UL),
    ] {
    let plan = reader.plan_ranges(requests, policy={
      ..RangePolicy::default(),
      max_gap_bytes: gap,
      max_overread_bytes: budget,
    })
    assert_eq(plan.ranges.length(), count)
    assert_eq(plan.overread_bytes, extra)
    assert_eq(plan.fetched_bytes, 49UL + extra)
  }
  let policy = {
    ..RangePolicy::default(),
    max_gap_bytes: 24,
    max_overread_bytes: 40UL,
    max_range_bytes: 48,
  }
  let no_saving = reader.plan_ranges([first, middle], policy~)
  assert_eq(no_saving.ranges.length(), 2)
  assert_eq(no_saving.overread_bytes, 0UL)
  // The next contiguous run is 36 bytes. Bridging a 24-byte gap can fit
  // three of those bytes in the first request, saving one full round trip.
  let split = reader.read_regions_coalesced(
    [middle, last, batch_case(1, 0, 2, 5, 1)],
    reader_test_codec([0]),
    policy={ ..policy, max_range_bytes: 35, },
  )
  assert_eq(split.plan.ranges.map(r => r.length), [35, 33])
  assert_eq(split.plan.overread_bytes, 24UL)
}

///|
test "invalid policies, aggregate limits and oversized plans fail before any payload I/O" {
  let reads = []
  let bytes = reader_test_bytes()
  let source = reader_test_source(bytes, reads)
  let reader = Reader::open(source)
  let calls = [0]
  let codec = reader_test_codec(calls)
  let point = batch_case(0, 0, 0, 1, 1)
  let requests = [point, batch_case(1, 0, 0, 1, 1)]
  let base = RangePolicy::default()
  reads.clear()
  for
    policy in [
      { ..base, max_range_bytes: 0, },
      { ..base, max_range_bytes: -1, },
      { ..base, max_ranges: 0, },
      { ..base, max_gap_bytes: -1, },
    ] {
    let invalid = try {
      ignore(reader.read_regions_coalesced(requests, codec, policy~))
      false
    } catch {
      Invalid(_) => true
      other => raise other
    }
    assert_true(invalid)
  }
  let policy = { ..base, max_range_bytes: 1, max_ranges: 24, }
  expect_archive_limit(() => ignore(reader.plan_ranges([point], policy~)))
  expect_archive_limit(() => {
    ignore(reader.read_regions_coalesced([point], codec, policy~))
  })
  assert_eq(
    reader.plan_ranges([point], policy={ ..policy, max_ranges: 25, }).ranges.length(),
    25,
  )
  for bad in [[], [point, batch_case(2, 0, 0, 1, 1)]] {
    reader_test_error(() => ignore(reader.read_regions_coalesced(bad, codec)))
  }
  assert_eq(reads.length(), 0)
  for
    limits in [
      { ..Limits::default(), max_query_tiles: 1, },
      { ..Limits::default(), max_output_samples: 3, },
      { ..Limits::default(), max_query_work_samples: 23UL, },
    ] {
    let bounded = Reader::open(source, limits~)
    reads.clear()
    expect_archive_limit(() => {
      ignore(bounded.read_regions_coalesced(requests, codec))
    })
    assert_eq(reads.length(), 0)
  }
  assert_eq(calls[0], 0)
}

///|
test "selected JLS and mask CRCs remain mandatory while corrupted overread stays isolated" {
  let bytes = reader_test_bytes()
  let entries = Reader::from_bytes(bytes).entries()
  let requests = [batch_case(0, 0, 0, 3, 2), batch_case(0, 4, 2, 1, 1)]
  let policy = {
    ..RangePolicy::default(),
    max_gap_bytes: 16,
    max_overread_bytes: 16UL,
  }
  let calls = [0]
  let codec = reader_test_codec(calls)
  let first = entries[0].offset.to_int()
  for at in [first, first + entries[0].jls_length] {
    let reader = Reader::from_bytes(reader_test_changed(bytes, at))
    let failed = try {
      ignore(reader.read_regions_coalesced(requests, codec, policy~))
      false
    } catch {
      Integrity(_) => true
      other => raise other
    }
    assert_true(failed)
    assert_eq(calls[0], 0)
  }
  let gap = Reader::from_bytes(
    reader_test_changed(bytes, entries[1].offset.to_int()),
  )
  let result = gap.read_regions_coalesced(requests, codec, policy~)
  assert_eq(calls[0], 2)
  assert_eq(result.plan.overread_bytes, 16UL)
  assert_eq(result.plan.ranges.length(), 1)
  reader_test_error(() => ignore(gap.verify(codec)))
}

///|
test "a short second chunk aborts early and a fresh cursor retries from the beginning" {
  let reads = []
  let base = reader_test_source(reader_test_bytes(), reads)
  let requests = [batch_case(0, 0, 0, 5, 3)]
  let mut fail_once = true
  let source : Source = {
    ..base,
    read: (offset, length) => {
      let data = (base.read)(offset, length)
      if offset == 83UL && fail_once {
        fail_once = false
        return data[:length - 1].to_owned()
      }
      if offset == 76UL && !fail_once {
        requests.clear()
      }
      data
    },
  }
  let reader = Reader::open(source)
  reads.clear()
  let calls = [0]
  let codec = reader_test_codec(calls)
  let policy = { ..RangePolicy::default(), max_range_bytes: 7, }
  let failed = try {
    ignore(reader.read_regions_coalesced(requests, codec, policy~))
    false
  } catch {
    Truncated(_) => true
    other => raise other
  }
  assert_true(failed)
  assert_eq(calls[0], 0)
  assert_eq(reads, [(76UL, 7), (83UL, 7)])
  reads.clear()
  let result = reader.read_regions_coalesced(requests, codec, policy~)
  assert_true(requests.is_empty())
  assert_eq(result.blocks.length(), 1)
  assert_eq(result.blocks[0].values.length(), 30)
  assert_eq(result.plan.ranges.length(), 7)
  assert_eq(reads.length(), 7)
  assert_eq(reads[0], (76UL, 7))
  assert_eq(calls[0], 3)
}

///|
test "codec failure stops before the next physical request and propagates unchanged" {
  let reads = []
  let reader = Reader::open(reader_test_source(reader_test_bytes(), reads))
  let policy = { ..RangePolicy::default(), max_range_bytes: 25, }
  let codec : Codec = {
    ..reader_test_codec([0]),
    decode: (_info, _bytes) => raise Codec("stop here"),
  }
  reads.clear()
  let failed = try {
    ignore(
      reader.read_regions_coalesced([batch_case(0, 0, 0, 5, 3)], codec, policy~),
    )
    false
  } catch {
    Codec(message) => message == "stop here"
    other => raise other
  }
  assert_true(failed)
  assert_eq(reads, [(76UL, 25)])
}

///|
test "bitsets and multibyte RLE runs survive splits inside masks and coded data" {
  let spec = {
    ..reader_test_spec(),
    width: 512,
    height: 1,
    tile_width: 256,
    frames: 1,
    nodata: 1000,
  }
  let codec = reader_test_codec([0])
  let bytes = pack(spec, codec, info => {
    let valid = Array::makei(256, i => {
      if info.index == 0 {
        i < 128
      } else {
        i % 2 == 0
      }
    })
    (Array::make(512, 1000), valid)
  })
  let reader = Reader::from_bytes(bytes)
  assert_eq(reader.entries().map(e => e.mask_kind), [2, 1])
  let requests = [batch_case(0, 0, 0, 512, 1)]
  let result = reader.read_regions_coalesced(requests, codec, policy={
    ..RangePolicy::default(),
    max_range_bytes: 2,
  })
  ranges_check_batch(result, reader.read_regions(requests, codec))
  assert_true(result.blocks[0].valid[127])
  assert_false(result.blocks[0].valid[128])
  assert_true(result.blocks[0].valid[256])
  assert_false(result.blocks[0].valid[257])
}

///|
test "a sparse source keeps offsets, multi-gigabyte runs and planning arithmetic in UInt64" {
  // Two unselected synthetic payloads move the second frame past 4 GiB.
  // Reader::open still consumes a real header, index, CRCs and footer. The
  // sparse source never allocates or provides the large skipped fields.
  let bytes = reader_test_bytes()
  let original = Reader::from_bytes(bytes)
  let entries = original.entries()
  let old_frame = entries[4].offset
  let mut end = entries[0].offset
  let table : Array[Byte] = []
  for i, entry in entries {
    let jls_length = if i == 1 || i == 3 {
      2147483647
    } else {
      entry.jls_length
    }
    let changed = { ..entry, offset: end, jls_length, }
    entries[i] = changed
    end += jls_length.to_uint64() + entry.mask_length.to_uint64()
    for b in write_entry(changed) {
      table.push(b)
    }
  }
  let index = Bytes::from_array(table)
  let footer = write_footer(end, entries.length(), crc32(index))
  let frame = entries[4].offset
  assert_true(frame > 4294967296UL)
  let reads : Array[(UInt64, Int32)] = []
  let source : Source = {
    size: end + index.length().to_uint64() + footer.length().to_uint64(),
    read: (offset, length) => {
      reads.push((offset, length))
      if offset == end {
        return index
      }
      if offset == end + index.length().to_uint64() {
        return footer
      }
      if offset < entries[0].offset {
        return bytes[offset.to_int():offset.to_int() + length].to_owned()
      }
      guard offset >= frame && offset + length.to_uint64() <= end else {
        raise Invalid("unexpected sparse source read")
      }
      let at = (offset - frame + old_frame).to_int()
      bytes[at:at + length].to_owned()
    },
  }
  let reader = Reader::open(source, limits={
    ..Limits::default(),
    max_tile_bytes: 2147483647,
  })
  reads.clear()
  let all = [batch_case(0, 0, 0, 5, 3), batch_case(1, 0, 0, 5, 3)]
  let policy : RangePolicy = {
    max_range_bytes: 2147483647,
    max_ranges: 3,
    max_gap_bytes: 2147483647,
    max_overread_bytes: 18446744073709551615UL,
  }
  let whole = reader.plan_ranges(all, policy~)
  assert_eq(whole.ranges.map(r => r.length), [2147483647, 2147483647, 85])
  assert_eq(whole.fetched_bytes, 4294967379UL)
  let disjoint = reader.plan_ranges(
    [batch_case(0, 0, 0, 1, 1), all[1]],
    policy~,
  )
  assert_eq(disjoint.ranges.map(r => r.offset), [entries[0].offset, frame])
  assert_eq(disjoint.overread_bytes, 0UL)
  expect_archive_limit(() => {
    ignore(reader.plan_ranges(all, policy={ ..policy, max_range_bytes: 1, }))
  })
  assert_true(reads.is_empty())
  let codec = reader_test_codec([0])
  let got = reader.read_regions_coalesced([all[1]], codec, policy={
    ..RangePolicy::default(),
    max_range_bytes: 7,
  })
  ranges_check_batch(got, original.read_regions([all[1]], codec))
  assert_eq(reads.length(), 9)
  assert_eq(reads[0], (frame, 7))
  assert_eq(reads[8], (frame + 56UL, 4))
}
