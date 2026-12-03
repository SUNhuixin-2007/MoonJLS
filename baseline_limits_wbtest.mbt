///|
test "baseline supports all 255 frame components across maximum-size scan groups" {
  let frame : BaselineFrame = {
    width: 3,
    height: 2,
    bits_per_sample: 8,
    components: Array::makei(255, c => {
      id: c,
      horizontal_sampling: 1,
      vertical_sampling: 1,
    }),
  }
  let image : BaselineImage = {
    frame,
    planes: Array::makei(255, c => {
      width: 3,
      height: 2,
      samples: Array::makei(6, p => (c * 17 + p * 37) % 256),
    }),
  }
  let scans : Array[BaselineScanOptions] = []
  let mut start = 0
  while start < 255 {
    let count = (255 - start).min(4)
    scans.push(
      BaselineScanOptions::new(
        Array::makei(count, i => start + i),
        interleave=if start % 8 == 0 { Line } else { Sample },
        restart_interval=1UL,
      ),
    )
    start += count
  }
  let wire = encode_baseline(image, options={
    ..BaselineEncodeOptions::default(),
    scans,
  })
  let decoded = decode_baseline(wire[:])
  assert_eq(decoded.coded_image, image)
  assert_eq(decoded.info.scans.length(), 64)
  expect_jls_error(() => ignore(decoded.to_image()))
  expect_jls_error(() => {
    ignore(
      decode_baseline(wire[:], limits={ ..Limits::default(), samples: 1529, }),
    )
  })
}

///|
test "baseline rejects every truncated prefix of independent and restarted streams" {
  let palette = hex_decode(
    "ffd8fff7000b020004000301011100fff80011020503ffffffff000000ff000000ffffda0008010105000000db95f0ffd9",
  )
  let image : Image = {
    frame: { width: 5, height: 7, bits_per_sample: 12, components: 1, },
    samples: Array::makei(35, i => i * 97 % 4096),
  }
  let restarted = encode_baseline(image.to_baseline(), options={
    ..BaselineEncodeOptions::default(),
    deferred_height: true,
    dimension_bytes: 4,
    dnl_bytes: 4,
    restart_bytes: 4,
    scans: [BaselineScanOptions::new([0], restart_interval=1UL)],
  })
  for wire in [palette, restarted] {
    ignore(decode_baseline(wire[:]))
    for end in 0..<wire.length() {
      expect_jls_error(() => ignore(decode_baseline(wire[:end])))
    }
  }
}
