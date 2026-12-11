// SPDX-License-Identifier: BSD-3-Clause

///|
test "summaries agree with every valid pixel in every two-frame test rectangle" {
  let reader = Reader::from_bytes(reader_test_bytes())
  let codec = reader_test_codec([0])
  for frame in 0..<2 {
    for y in 0..<3 {
      for x in 0..<5 {
        for h in 1..<=(3 - y) {
          for w in 1..<=(5 - x) {
            let area : Region = { x, y, width: w, height: h, }
            let block = reader.read_region(frame, area, codec)
            let result = reader.summarize_region(frame, area, codec)
            assert_eq(
              result.stats.compressed_bytes,
              block.stats.compressed_bytes,
            )
            assert_eq(result.stats.tiles_decoded, block.stats.tiles_decoded)
            assert_eq(result.bands.length(), 2)
            for c, band in result.bands {
              let samples = []
              let mut sum = 0UL
              for p, present in block.valid {
                if present {
                  let value = block.values[p * 2 + c]
                  samples.push(value)
                  sum += value.to_uint64()
                }
              }
              samples.sort()
              let n = samples.length()
              assert_eq(result.valid_pixels, n.to_uint64())
              assert_eq(result.missing_pixels, (w * h - n).to_uint64())
              assert_eq(band.count, result.valid_pixels)
              assert_eq(band.sum, sum)
              assert_eq(band.frequency(-1), 0UL)
              assert_eq(band.frequency(65535), 0UL)
              for p in [0, 1, 25, 50, 95, 99, 100] {
                let expected = if n == 0 {
                  None
                } else {
                  Some(samples[((n * p + 99) / 100 - 1).max(0)])
                }
                assert_eq(band.percentile(p), expected)
              }
            }
          }
        }
      }
    }
  }
}

///|
test "exact frequencies include valid NoData-valued samples and ignore missing ones" {
  let codec = reader_test_codec([0])
  let spec = {
    ..reader_test_spec(),
    width: 6,
    height: 1,
    channels: 1,
    bits: 16,
    maximum: 65535,
    frames: 1,
    tile_width: 2,
    nodata: 65535,
  }
  let data = pack(spec, codec, info => {
    match info.x {
      0 => ([65535, 65535], [true, false])
      2 => ([65535, 0], [true, true])
      _ => ([1, 2], [false, false])
    }
  })
  let reader = Reader::from_bytes(data, limits={
    ..Limits::default(),
    max_output_samples: 2,
  })
  let area : Region = { x: 0, y: 0, width: 6, height: 1, }
  expect_archive_limit(() => ignore(reader.read_region(0, area, codec)))
  let result = reader.summarize_region(0, area, codec)
  assert_eq(result.valid_pixels, 3UL)
  assert_eq(result.missing_pixels, 3UL)
  assert_eq(result.stats.tiles_decoded, 2)
  let band = result.bands[0]
  assert_eq(band.sum, 131070UL)
  assert_eq(band.minimum, Some(0))
  assert_eq(band.maximum, Some(65535))
  assert_eq(band.frequency(65535), 2UL)
  assert_eq(band.frequency(0), 1UL)
  assert_eq(band.frequency(65536), 0UL)
  assert_eq(band.percentile(50), Some(65535))
  reader_test_error(() => ignore(band.percentile(-1)))
  reader_test_error(() => ignore(band.percentile(101)))
  let blank = reader.summarize_region(0, { ..area, x: 4, width: 2, }, codec)
  assert_eq(blank.bands[0].minimum, None)
  assert_eq(blank.bands[0].maximum, None)
  assert_eq(blank.bands[0].percentile(0), None)
  assert_eq(blank.bands[0].sum, 0UL)
  assert_eq(blank.stats.range_reads, 0)
}

///|
test "percentile rank arithmetic works beyond the exact integer range of doubles" {
  let band : BandSummary = {
    bins: [4503599627370496UL, 4503599627370497UL],
    count: 9007199254740993UL,
    sum: 4503599627370497UL,
    minimum: Some(0),
    maximum: Some(1),
  }
  assert_eq(band.percentile(50), Some(1))
  assert_eq(band.percentile(49), Some(0))
}
