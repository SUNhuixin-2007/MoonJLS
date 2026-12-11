// SPDX-License-Identifier: BSD-3-Clause

///|
/// Non-monotone values make the extrema differ from the endpoints. Frame 4
/// is entirely missing. Pixel (0,0) is never valid and (1,0) is valid once.
fn temporal_test_tile(
  t : TileInfo,
) -> (Array[Int32], Array[Bool]) raise ArchiveError {
  let values = Array::makei(t.sample_count(), i => {
    let p = i / t.channels
    let x = t.x + p % t.width
    let y = t.y + p / t.width
    (t.frame * 673 + x * 3 + y * 51 + i % t.channels * 217) % 1001
  })
  let valid = Array::makei(t.pixel_count(), p => {
    let x = t.x + p % t.width
    let y = t.y + p / t.width
    if y == 0 && x < 2 {
      x == 1 && t.frame == 2
    } else {
      t.frame != 4 && (x + y + t.frame) % 4 != 0
    }
  })
  (values, valid)
}

///|
/// Check against separate ordinary reads. In particular, do not use the
/// temporal code's tile traversal, mask handling or destination offsets.
fn check_temporal_reference(
  block : TemporalBlock,
  frames : Array[Int32],
  ordinary : Array[Block],
  nodata : Int32,
) -> Unit raise {
  let mut stats = archive_empty_stats()
  for b in ordinary {
    stats = archive_add_stats(stats, b.stats)
  }
  assert_eq(block.stats.tiles_selected, stats.tiles_selected)
  assert_eq(block.stats.tiles_decoded, stats.tiles_decoded)
  assert_eq(block.stats.range_reads, stats.range_reads)
  assert_eq(block.stats.compressed_bytes, stats.compressed_bytes)
  assert_eq(block.stats.decoded_samples, stats.decoded_samples)
  for p in 0..<(block.width * block.height) {
    let present : Array[Int32] = []
    for i, b in ordinary {
      if b.valid[p] {
        present.push(i)
      }
    }
    assert_eq(block.counts[p], present.length())
    let first = if present.is_empty() { -1 } else { frames[present[0]] }
    let last = if present.is_empty() {
      -1
    } else {
      frames[present[present.length() - 1]]
    }
    assert_eq(block.first_frames[p], first)
    assert_eq(block.last_frames[p], last)
    for c in 0..<block.channels {
      let k = p * block.channels + c
      let values = present.map(i => ordinary[i].values[k])
      let mut sum = 0UL
      for v in values {
        sum += v.to_uint64()
      }
      assert_eq(block.sums[k], sum)
      if values.is_empty() {
        assert_eq(block.first_values[k], nodata)
        assert_eq(block.last_values[k], nodata)
        assert_eq(block.minimum[k], nodata)
        assert_eq(block.maximum[k], nodata)
      } else {
        assert_eq(block.first_values[k], values[0])
        assert_eq(block.last_values[k], values[values.length() - 1])
        values.sort()
        assert_eq(block.minimum[k], values[0])
        assert_eq(block.maximum[k], values[values.length() - 1])
      }
      match block.change(p, c) {
        None => assert_true(present.length() < 2)
        Some(d) => {
          assert_true(present.length() >= 2)
          let delta = block.last_values[k] - block.first_values[k]
          assert_eq((d.delta, d.lower, d.upper), (delta, delta, delta))
        }
      }
    }
  }
}

///|
test "temporal reduction matches ordinary reads for all rectangles and gapped frame sets" {
  let codec = reader_test_codec([0])
  let spec = { ..reader_test_spec(), frames: 6, channels: 3, }
  let reader = Reader::from_bytes(pack(spec, codec, temporal_test_tile))
  for frames in [[4], [0, 2, 3, 4, 5], [1, 2, 5]] {
    for x in 0..<spec.width {
      for y in 0..<spec.height {
        for width in 1..<=(spec.width - x) {
          for height in 1..<=(spec.height - y) {
            let r : Region = { x, y, width, height, }
            let ordinary = []
            for f in frames {
              ordinary.push(reader.read_region(f, r, codec))
            }
            let b = reader.temporal_region(frames, r, codec)
            assert_eq((b.width, b.height, b.channels), (width, height, 3))
            check_temporal_reference(b, frames, ordinary, spec.nodata)
          }
        }
      }
    }
  }
}

///|
test "temporal NEAR intervals are tight even when zero is valid NoData or either endpoint is clipped" {
  let codec = reader_test_codec([0])
  let spec = {
    ..reader_test_spec(),
    width: 4,
    height: 1,
    frames: 5,
    channels: 1,
    near: 3,
    nodata: 0,
  }
  let reader = Reader::from_bytes(
    pack(spec, codec, t => {
      let values = Array::makei(t.pixel_count(), i => {
        let a = [0, 1000, 10, 0]
        let b = [1000, 0, 15, 0]
        if t.frame == 1 {
          a[t.x + i]
        } else {
          b[t.x + i]
        }
      })
      (values, Array::make(t.pixel_count(), t.frame == 1 || t.frame == 3))
    }),
  )
  let area : Region = { x: 0, y: 0, width: 4, height: 1, }
  let result = reader.temporal_region([0, 1, 2, 3, 4], area, codec)
  assert_eq(result.near, 3)
  assert_eq(result.maximum_value, 1000)
  assert_eq(result.counts, [2, 2, 2, 2])
  assert_eq(result.first_frames, [1, 1, 1, 1])
  assert_eq(result.last_frames, [3, 3, 3, 3])
  assert_eq(result.stats.tiles_selected, 10)
  assert_eq(result.stats.tiles_decoded, 4)
  assert_eq(result.stats.decoded_samples, 8UL)
  for
    p, expected in [
      (1000, 994, 1000),
      (-1000, -1000, -994),
      (5, -1, 11),
      (0, -3, 3),
    ] {
    let d = result.change(p, 0).unwrap()
    assert_eq((d.delta, d.lower, d.upper), expected)
  }
  for (p, c) in [(-1, 0), (4, 0), (0, -1), (0, 1), (2147483647, 0)] {
    reader_test_error(() => ignore(result.change(p, c)))
  }
  result.first_values[0] = 1001
  reader_test_error(() => ignore(result.change(0, 0)))
  result.last_values.clear()
  reader_test_error(() => ignore(result.change(1, 0)))
}

///|
test "temporal stream preflights the last frame, largest clip and aggregate work before any payload" {
  let bytes = reader_test_bytes()
  let calls = [0]
  let codec = reader_test_codec(calls)
  let frames = [0, 1]
  let r : Region = { x: 2, y: 1, width: 3, height: 1, }
  // Two intersections per frame, 12 + 8 full-tile samples per frame.
  // The clips occupy 15 and 30 output slots respectively.
  let exact = {
    ..Limits::default(),
    max_output_samples: 30,
    max_query_tiles: 4,
    max_query_work_samples: 40UL,
  }
  let mut visits = 0
  let stop : (Region, TemporalBlock) -> Bool raise ArchiveError = (_, _) => {
    visits += 1
    false
  }
  for
    limits in [
      { ..exact, max_query_work_samples: 39UL, },
      { ..exact, max_query_tiles: 3, },
      { ..exact, max_output_samples: 29, },
    ] {
    let reads = []
    let reader = Reader::open(reader_test_source(bytes, reads), limits~)
    let before = reads.length()
    expect_archive_limit(() => {
      ignore(reader.stream_temporal_region(frames, r, codec, stop))
    })
    expect_archive_limit(() => ignore(reader.temporal_region(frames, r, codec)))
    assert_eq(reads.length(), before)
  }
  let reads = []
  let reader = Reader::open(reader_test_source(bytes, reads), limits=exact)
  let before = reads.length()
  for bad in [[], [-1], [0, -1], [0, 0], [1, 0], [0, 2], [0, 2147483647]] {
    reader_test_error(() => {
      ignore(reader.stream_temporal_region(bad, r, codec, stop))
    })
    reader_test_error(() => ignore(reader.temporal_region(bad, r, codec)))
  }
  for
    bad in [
      { ..r, width: 0, },
      { ..r, x: 2147483647, },
      { ..r, height: 2147483647, },
    ] {
    reader_test_error(() => {
      ignore(reader.stream_temporal_region(frames, bad, codec, stop))
    })
    reader_test_error(() => ignore(reader.temporal_region(frames, bad, codec)))
  }
  expect_archive_limit(() => ignore(reader.temporal_region(frames, r, codec)))
  assert_eq(reads.length(), before)
  assert_eq(calls[0], 0)
  assert_eq(visits, 0)
  let done = reader.stream_temporal_region(frames, r, codec, (_, _) => true)
  assert_true(done.completed)
  assert_eq(done.output_samples, 6UL)
  assert_eq(done.stats.tiles_selected, 4)
  assert_eq(done.stats.decoded_samples, 40UL)
  let exact_full = Reader::from_bytes(bytes, limits={
    ..exact,
    max_output_samples: 45,
  })
  assert_eq(exact_full.temporal_region(frames, r, codec).counts, [2, 2, 2])
}

///|
test "temporal input is snapshotted and independently retained streams cover the cropped ROI once" {
  let bytes = reader_test_bytes()
  let reader = Reader::from_bytes(bytes)
  let area : Region = { x: 1, y: 1, width: 4, height: 2, }
  let frames = [0, 1]
  let raw = reader_test_codec([0])
  let mutate : Codec = {
    ..raw,
    decode: (t, data) => {
      frames.clear()
      (raw.decode)(t, data)
    },
  }
  let expected = reader.temporal_region(frames, area, mutate)
  assert_true(frames.is_empty())
  assert_eq(expected.stats.tiles_selected, 8)
  assert_eq(expected.stats.tiles_decoded, 7)
  let list = [0, 1]
  let parts = []
  let result = reader.stream_temporal_region(list, area, raw, (part, b) => {
    list.clear()
    parts.push((part, b))
    parts.length() < 4
  })
  assert_true(result.completed)
  assert_eq(result.output_samples, 16UL)
  assert_eq(result.stats.decoded_samples, expected.stats.decoded_samples)
  assert_eq(result.stats.compressed_bytes, expected.stats.compressed_bytes)
  let visits = Array::make(8, 0)
  let mut previous = -1
  for (part, b) in parts {
    let order = part.y * reader.spec.width + part.x
    assert_true(order > previous)
    previous = order
    assert_eq(b.stats.tiles_selected, 2)
    for p in 0..<(part.width * part.height) {
      let target = (part.y - area.y + p / part.width) * area.width +
        (part.x - area.x + p % part.width)
      visits[target] += 1
      assert_eq(b.counts[p], expected.counts[target])
      assert_eq(b.first_frames[p], expected.first_frames[target])
      assert_eq(b.last_frames[p], expected.last_frames[target])
      for c in 0..<b.channels {
        let i = p * b.channels + c
        let j = target * b.channels + c
        assert_eq(b.first_values[i], expected.first_values[j])
        assert_eq(b.last_values[i], expected.last_values[j])
        assert_eq(b.sums[i], expected.sums[j])
        assert_eq(b.minimum[i], expected.minimum[j])
        assert_eq(b.maximum[i], expected.maximum[j])
      }
    }
  }
  assert_eq(visits, Array::make(8, 1))
}

///|
test "temporal early stop and visitor failure do not read later damage, incomplete intersections never escape" {
  let bytes = reader_test_bytes()
  let late = Reader::from_bytes(bytes).entries()[5]
  let damaged = reader_test_changed(bytes, late.offset.to_int())
  let reader = Reader::from_bytes(damaged)
  let area : Region = { x: 0, y: 0, width: 5, height: 3, }
  let frames = [0, 1]
  let calls = [0]
  let codec = reader_test_codec(calls)
  let stop = reader.stream_temporal_region(frames, area, codec, (_, _) => false)
  assert_false(stop.completed)
  assert_eq(stop.stats.tiles_selected, 2)
  assert_eq(stop.output_samples, 12UL)
  assert_eq(calls[0], 2)
  let failed = try {
    ignore(
      reader.stream_temporal_region(frames, area, codec, (_, _) => {
        raise Invalid("stop visit")
      }),
    )
    false
  } catch {
    Invalid(s) => s == "stop visit"
    other => raise other
  }
  assert_true(failed)
  assert_eq(calls[0], 4)
  let parts = []
  let corrupt = try {
    ignore(
      reader.stream_temporal_region(frames, area, codec, (r, b) => {
        parts.push((r, b))
        true
      }),
    )
    false
  } catch {
    Integrity(_) => true
    other => raise other
  }
  assert_true(corrupt)
  assert_eq(parts.length(), 1)
  assert_eq(calls[0], 7)
  reader_test_error(() => ignore(reader.temporal_region(frames, area, codec)))
  let safe = reader.temporal_region([0], area, codec)
  assert_eq(safe.stats.tiles_selected, 4)
  assert_eq(safe.stats.tiles_decoded, 3)
}
