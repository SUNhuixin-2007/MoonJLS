///|
test "baseline conversion preserves full-precision channel order and ownership" {
  let image : Image = {
    frame: { width: 2, height: 1, bits_per_sample: 16, components: 3, },
    samples: [65535, 0, 32768, 1, 2, 3],
  }
  let planar = image.to_baseline()
  assert_eq(planar.planes[0].samples, [65535, 1])
  assert_eq(planar.planes[1].samples, [0, 2])
  let bytes = encode_baseline(planar)
  let decoded = decode_baseline(bytes[:])
  assert_eq(decoded.to_image(), image)
  planar.planes[0].samples[0] = 42
  assert_eq(image.samples[0], 65535)
  expect_jls_error(() => {
    ignore(image.to_baseline(limits={ ..Limits::default(), samples: 5, }))
  })
}

///|
test "conventional Image conversion never truncates wide inverse point values" {
  let image : Image = {
    frame: { width: 1, height: 1, bits_per_sample: 8, components: 1, },
    samples: [255],
  }
  let bytes = encode_baseline(image.to_baseline())
  let decoded = decode_baseline(bytes[:])
  let wide : BaselineDecoded = {
    ..decoded,
    planes: [Samples({ width: 1, height: 1, samples: [256], })],
  }
  expect_jls_error(() => ignore(wide.to_image()))
  let mapped : BaselineDecoded = {
    ..decoded,
    planes: [Mapped({ width: 1, height: 1, entry_width: 1, data: b"\xff", })],
  }
  expect_jls_error(() => ignore(mapped.to_image()))
}
