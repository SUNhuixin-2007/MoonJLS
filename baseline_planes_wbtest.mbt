///|
fn plane_test_image(frame : BaselineFrame) -> BaselineImage raise JlsError {
  let planes : Array[Plane] = []
  for i in 0..<frame.components.length() {
    let (width, height) = frame.plane_dimensions(i)
    planes.push({
      width,
      height,
      samples: Array::makei(width * height, n => {
        if n % 11 < 5 {
          31 * i
        } else {
          (n * 29 + i * 61) % 256
        }
      }),
    })
  }
  { frame, planes, }
}

///|
fn plane_test_empty(image : BaselineImage) -> Array[Plane] {
  image.planes.map(plane => {
    ..plane,
    samples: Array::make(plane.samples.length(), 0),
  })
}

///|
test "baseline component grids round up independently and honor total sample budget" {
  let frame : BaselineFrame = {
    width: 17,
    height: 13,
    bits_per_sample: 8,
    components: [
      { id: 17, horizontal_sampling: 2, vertical_sampling: 4, },
      { id: 48, horizontal_sampling: 2, vertical_sampling: 1, },
      { id: 255, horizontal_sampling: 1, vertical_sampling: 2, },
    ],
  }
  frame.validate()
  assert_eq(frame.plane_dimensions(0), (17, 13))
  assert_eq(frame.plane_dimensions(1), (17, 4))
  assert_eq(frame.plane_dimensions(2), (9, 7))
  let image = plane_test_image(frame)
  image.validate()
  let samples = 17 * 13 + 17 * 4 + 9 * 7
  frame.validate(limits={ ..Limits::default(), samples, })
  expect_jls_error(() => {
    frame.validate(limits={ ..Limits::default(), samples: samples - 1, })
  })
  expect_jls_error(() => {
    ignore(({ ..frame, width: 0, } : BaselineFrame).plane_dimensions(0))
  })
}

///|
test "subsampled line scans preserve padding, shared contexts and MCU restarts" {
  let frame : BaselineFrame = {
    width: 17,
    height: 13,
    bits_per_sample: 8,
    components: [
      { id: 1, horizontal_sampling: 2, vertical_sampling: 4, },
      { id: 2, horizontal_sampling: 2, vertical_sampling: 1, },
      { id: 3, horizontal_sampling: 1, vertical_sampling: 2, },
    ],
  }
  let image = plane_test_image(frame)
  for mode in [Line, None] {
    let scans = if mode == None { [[0], [1], [2]] } else { [[0, 1, 2]] }
    for near in [0, 3] {
      let preset = Preset::defaults(255, near)
      for interval in [0, 1, 2, 4, 10] {
        let planes = plane_test_empty(image)
        for components in scans {
          let packed = encode_plane_scan(
            image,
            components,
            preset,
            near,
            mode,
            interval,
            Limits::default(),
          )
          decode_plane_scan(
            packed[:],
            0,
            packed.length(),
            frame,
            planes,
            components,
            preset,
            near,
            mode,
            interval,
            Limits::default(),
          )
        }
        for c in 0..<planes.length() {
          for i in 0..<planes[c].samples.length() {
            assert_true(
              (image.planes[c].samples[i] - planes[c].samples[i]).abs() <= near,
            )
          }
        }
      }
    }
  }
  expect_jls_error(() => {
    ignore(
      encode_plane_scan(
        image,
        [0, 1, 2],
        Preset::defaults(255, 0),
        0,
        Sample,
        0,
        Limits::default(),
      ),
    )
  })
}

///|
test "baseline frames permit more than four components across scan groups" {
  let frame : BaselineFrame = {
    width: 7,
    height: 3,
    bits_per_sample: 8,
    components: Array::makei(5, i => {
      id: i + 17,
      horizontal_sampling: 1,
      vertical_sampling: 1,
    }),
  }
  let image = plane_test_image(frame)
  let planes = plane_test_empty(image)
  let preset = Preset::defaults(255, 0)
  for (components, mode) in [([0, 1, 2], Line), ([3, 4], Sample)] {
    let packed = encode_plane_scan(
      image,
      components,
      preset,
      0,
      mode,
      2,
      Limits::default(),
    )
    decode_plane_scan(
      packed[:],
      0,
      packed.length(),
      frame,
      planes,
      components,
      preset,
      0,
      mode,
      2,
      Limits::default(),
    )
  }
  assert_eq(planes, image.planes)
}

///|
test "baseline scan rejects invalid grids, selections and restart sequences" {
  let frame : BaselineFrame = {
    width: 4,
    height: 3,
    bits_per_sample: 8,
    components: [
      { id: 0, horizontal_sampling: 1, vertical_sampling: 1, },
      { id: 1, horizontal_sampling: 1, vertical_sampling: 1, },
    ],
  }
  let image = plane_test_image(frame)
  let preset = Preset::defaults(255, 0)
  for components in [[0, 0], [2], []] {
    expect_jls_error(() => {
      ignore(
        encode_plane_scan(
          image,
          components,
          preset,
          0,
          Line,
          0,
          Limits::default(),
        ),
      )
    })
  }
  let broken : BaselineFrame = {
    ..frame,
    components: [{ id: 0, horizontal_sampling: 0, vertical_sampling: 1, }],
  }
  expect_jls_error(() => broken.validate())
  let duplicate : BaselineFrame = {
    ..frame,
    components: [frame.components[0], frame.components[0]],
  }
  expect_jls_error(() => duplicate.validate())
  let packed = encode_plane_scan(
    image,
    [0, 1],
    preset,
    0,
    Line,
    1,
    Limits::default(),
  )
  let changed = packed.to_array()
  for i in 0..<(changed.length() - 1) {
    if changed[i] == b'\xff' && changed[i + 1] == b'\xd0' {
      changed[i + 1] = b'\xd1'
      break
    }
  }
  let bad = Bytes::from_array(changed)
  expect_jls_error(() => {
    decode_plane_scan(
      bad[:],
      0,
      bad.length(),
      frame,
      plane_test_empty(image),
      [0, 1],
      preset,
      0,
      Line,
      1,
      Limits::default(),
    )
  })
}
