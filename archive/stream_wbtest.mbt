// SPDX-License-Identifier: BSD-3-Clause

///|
test "stream covers every rectangle exactly once with absolute positions and independent blocks" {
  let bytes = reader_test_bytes()
  let reader = Reader::from_bytes(bytes, limits={
    ..Limits::default(),
    max_output_samples: 12,
  })
  let reference = Reader::from_bytes(bytes)
  let codec = reader_test_codec([0])
  let spec = reader.spec()
  for frame in 0..<spec.frames {
    for x in 0..<spec.width {
      for y in 0..<spec.height {
        for width in 1..<=(spec.width - x) {
          for height in 1..<=(spec.height - y) {
            let area : Region = { x, y, width, height, }
            let expected = reference.read_region(frame, area, codec)
            let pieces : Array[(Region, Block)] = []
            let result = reader.stream_region(frame, area, codec, (
              position,
              block,
            ) => {
              pieces.push((position, block))
              true
            })
            assert_true(result.completed)
            assert_eq(
              result.output_samples,
              expected.values.length().to_uint64(),
            )
            assert_eq(
              result.stats.tiles_selected,
              expected.stats.tiles_selected,
            )
            assert_eq(result.stats.tiles_decoded, expected.stats.tiles_decoded)
            assert_eq(
              result.stats.compressed_bytes,
              expected.stats.compressed_bytes,
            )
            assert_eq(
              result.stats.decoded_samples,
              expected.stats.decoded_samples,
            )
            assert_eq(result.stats.range_reads, expected.stats.range_reads)
            assert_eq(pieces.length(), expected.stats.tiles_selected)
            let hits = Array::make(width * height, 0)
            let mut previous = -1
            for (part, block) in pieces {
              assert_eq(block.width, part.width)
              assert_eq(block.height, part.height)
              assert_eq(block.channels, spec.channels)
              assert_eq(
                block.values.length(),
                part.width * part.height * spec.channels,
              )
              assert_eq(block.valid.length(), part.width * part.height)
              assert_eq(block.stats.tiles_selected, 1)
              assert_true(part.x >= x && part.y >= y)
              assert_true(part.x + part.width <= x + width)
              assert_true(part.y + part.height <= y + height)
              let ordinal = part.y * spec.width + part.x
              assert_true(ordinal > previous)
              previous = ordinal
              for p in 0..<block.valid.length() {
                let dest = (part.y - y + p / part.width) * width +
                  part.x -
                  x +
                  p % part.width
                hits[dest] += 1
                assert_eq(block.valid[p], expected.valid[dest])
                for c in 0..<spec.channels {
                  assert_eq(
                    block.values[p * spec.channels + c],
                    expected.values[dest * spec.channels + c],
                  )
                }
              }
            }
            assert_true(hits.all(n => n == 1))
          }
        }
      }
    }
  }
}

///|
test "stream preflights even late oversized intersections and aggregate work before reads or callbacks" {
  // First intersection has two samples, the next four. Both require decoding
  // their complete underlying tiles (12 and 8 samples, respectively).
  let bytes = reader_test_bytes()
  let area : Region = { x: 2, y: 1, width: 3, height: 1, }
  let exact = {
    ..Limits::default(),
    max_output_samples: 4,
    max_query_tiles: 2,
    max_query_work_samples: 20UL,
  }
  let calls = [0]
  let codec = reader_test_codec(calls)
  let mut visits = 0
  let stop : (Region, Block) -> Bool raise ArchiveError = (_, _) => {
    visits += 1
    false
  }
  for
    limits in [
      { ..exact, max_output_samples: 3, },
      { ..exact, max_query_tiles: 1, },
      { ..exact, max_query_work_samples: 19UL, },
    ] {
    let reads = []
    let reader = Reader::open(reader_test_source(bytes, reads), limits~)
    let before = reads.length()
    expect_archive_limit(() => {
      ignore(reader.stream_region(0, area, codec, stop))
    })
    for frame in [-1, 2] {
      reader_test_error(() => {
        ignore(reader.stream_region(frame, area, codec, stop))
      })
    }
    for invalid in [{ ..area, x: 2147483647, }, { ..area, width: 0, }] {
      reader_test_error(() => {
        ignore(reader.stream_region(0, invalid, codec, stop))
      })
    }
    assert_eq(reads.length(), before)
    assert_eq(calls[0], 0)
    assert_eq(visits, 0)
  }
  let bounded = Reader::from_bytes(bytes, limits=exact)
  expect_archive_limit(() => ignore(bounded.read_region(0, area, codec)))
  let done = bounded.stream_region(0, area, codec, (_, _) => true)
  assert_true(done.completed)
  assert_eq(done.output_samples, 6UL)
  assert_eq(done.stats.decoded_samples, 20UL)
  assert_eq(calls[0], 2)
}

///|
test "stream early stop leaves the rest unread and reports the delivered prefix including missing tiles" {
  let area : Region = { x: 0, y: 0, width: 5, height: 3, }
  let calls = [0]
  let codec = reader_test_codec(calls)
  let reads = []
  let reader = Reader::open(reader_test_source(reader_test_bytes(), reads))
  let before = reads.length()
  let pieces = []
  let partial = reader.stream_region(0, area, codec, (p, b) => {
    pieces.push((p, b))
    p.y < 2
  })
  assert_false(partial.completed)
  assert_eq(partial.output_samples, 26UL)
  assert_eq(partial.stats.tiles_selected, 3)
  assert_eq(partial.stats.tiles_decoded, 2)
  assert_eq(partial.stats.range_reads, 3)
  assert_eq(partial.stats.decoded_samples, 20UL)
  assert_eq(partial.stats.compressed_bytes, 41UL)
  assert_eq(calls[0], 2)
  assert_eq(reads.length(), before + 3)
  let (missing, blank) = pieces[2]
  assert_eq((missing.x, missing.y), (0, 2))
  assert_eq(blank.stats.range_reads, 0)
  assert_eq(blank.values, Array::make(6, 65535))
  assert_eq(blank.valid, Array::make(3, false))
  let result = reader.stream_region(0, area, codec, (p, _) => {
    p.x != 3 || p.y != 2
  })
  assert_true(result.completed)
  assert_eq(result.output_samples, 30UL)
  assert_eq(result.stats.tiles_selected, 4)
  assert_eq(result.stats.tiles_decoded, 3)
}

///|
test "stream propagates visitor and later CRC errors without losing earlier output or reading ahead" {
  let bytes = reader_test_bytes()
  let second = Reader::from_bytes(bytes).entries()[1]
  let reads = []
  let reader = Reader::open(
    reader_test_source(
      reader_test_changed(bytes, second.offset.to_int()),
      reads,
    ),
  )
  let before = reads.length()
  let calls = [0]
  let codec = reader_test_codec(calls)
  let area : Region = { x: 0, y: 0, width: 5, height: 3, }
  let failed = try {
    ignore(
      reader.stream_region(0, area, codec, (_, _) => {
        raise Invalid("sink closed")
      }),
    )
    false
  } catch {
    Invalid(message) => message == "sink closed"
    other => raise other
  }
  assert_true(failed)
  assert_eq(reads.length(), before + 2)
  assert_eq(calls[0], 1)
  let delivered = []
  let damaged = try {
    ignore(
      reader.stream_region(0, area, codec, (_, block) => {
        delivered.push(block)
        true
      }),
    )
    false
  } catch {
    Integrity(_) => true
    other => raise other
  }
  assert_true(damaged)
  assert_eq(calls[0], 2)
  assert_eq(reads.length(), before + 5)
  assert_eq(delivered.length(), 1)
  let first = delivered[0]
  assert_eq(first.values[0], 0)
  assert_eq(first.values[2], 65535)
  first.values[0] = -1
  let recovered = reader.stream_region(0, area, codec, (_, block) => {
    guard block.values[0] == 0 else { raise Invalid("aliased output") }
    false
  })
  assert_false(recovered.completed)
  assert_eq(recovered.stats.tiles_selected, 1)
  assert_eq(reads.length(), before + 7)
  assert_eq(calls[0], 3)
}

///|
test "stream starts a region larger than UInt32 without allocating it or counting absent payloads as work" {
  // Construct only an index. Populating this sparse frame through the normal
  // writer would require visiting over four billion input pixels.
  let spec = {
    ..reader_test_spec(),
    width: 69632,
    height: 69632,
    tile_width: 2048,
    tile_height: 2048,
    frames: 1,
    channels: 1,
    metadata: b"",
  }
  let data = write_header(spec).to_array()
  push_u32(data, crc32(spec.metadata))
  let count = spec.tile_count()
  for i in 0..<count {
    let info = spec.tile_info(i)
    let entry : Entry = {
      offset: 68UL,
      jls_length: 0,
      mask_length: 0,
      sample_count: info.sample_count(),
      width: info.width,
      height: info.height,
      frame: info.frame,
      x: info.x,
      y: info.y,
      mask_kind: 3,
      jls_crc: 0U,
      mask_crc: 0U,
    }
    for b in write_entry(entry) {
      data.push(b)
    }
  }
  let index = Bytes::from_array(data[68:])
  for b in write_footer(68UL, count, crc32(index)) {
    data.push(b)
  }
  let reader = Reader::from_bytes(Bytes::from_array(data), limits={
    ..Limits::default(),
    max_query_work_samples: 1UL,
    max_output_samples: 4194304,
  })
  let area : Region = {
    x: 2047,
    y: 2047,
    width: spec.width - 2047,
    height: spec.height - 2047,
  }
  assert_true(area.width.to_uint64() * area.height.to_uint64() > 4294967295UL)
  let codec = reader_test_codec([0])
  expect_archive_limit(() => ignore(reader.read_region(0, area, codec)))
  let summary = reader.summarize_region(0, area, codec)
  assert_eq(summary.valid_pixels, 0UL)
  assert_eq(
    summary.missing_pixels,
    area.width.to_uint64() * area.height.to_uint64(),
  )
  assert_eq(summary.stats.tiles_selected, count)
  assert_eq(summary.stats.range_reads, 0)
  assert_eq(summary.bands[0].frequency(0), 0UL)
  let parts = []
  let result = reader.stream_region(0, area, codec, (part, block) => {
    parts.push((part, block))
    false
  })
  assert_false(result.completed)
  assert_eq(result.output_samples, 1UL)
  assert_eq(result.stats.tiles_selected, 1)
  assert_eq(result.stats.decoded_samples, 0UL)
  assert_eq(result.stats.range_reads, 0)
  assert_eq(parts.length(), 1)
  let (p, b) = parts[0]
  assert_eq((p.x, p.y, p.width, p.height), (2047, 2047, 1, 1))
  assert_eq(b.valid, [false])
  assert_eq(b.values, [65535])
}
