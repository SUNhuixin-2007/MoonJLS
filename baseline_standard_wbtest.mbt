// Normative format regressions. SPDX-License-Identifier: BSD-3-Clause.

///|
fn standard_insert(wire : Bytes, position : Int32, extra : Bytes) -> Bytes {
  let out = @buffer.Buffer::Buffer()
  out.write_bytesview(wire[:position])
  out.write_bytesview(extra[:])
  out.write_bytesview(wire[position:])
  out.to_bytes()
}

///|
// T.81 B.2.5 expressly permits DNL to define or redefine Y at the end of the
// first scan. T.87 C.2.2 prohibits a nonzero Y changing through LSE, not DNL.
test "DNL may redefine nonzero SOF height at the end of the first scan" {
  let image : Image = {
    frame: { width: 1, height: 3, bits_per_sample: 8, components: 1, },
    samples: [2, 7, 9],
  }
  let planar = image.to_baseline()
  let wire = encode_baseline(planar)
  let end = inspect_baseline(wire[:]).scans[0].entropy_end
  for stated_height in [2, 5] {
    let changed = wire.to_array()
    changed[7] = b'\x00'
    changed[8] = stated_height.to_byte()
    let changed = Bytes::from_array(changed)
    for
      definition in [
        b"\xff\xdc\x00\x04\x00\x03", b"\xff\xdc\x00\x05\x00\x00\x03", b"\xff\xdc\x00\x06\x00\x00\x00\x03",
      ] {
      let redefined = standard_insert(changed, end, definition)
      let result = decode_baseline(redefined[:])
      assert_eq(result.coded_image.frame.height, 3)
      assert_eq(result.to_image(), image)
      let bounded = decode_baseline(redefined[:], limits={
        ..Limits::default(),
        pixels: 3,
        samples: 3,
      })
      assert_eq(bounded.to_image(), image)
      expect_jls_error(() => {
        ignore(
          decode_baseline(redefined[:], limits={
            ..Limits::default(),
            pixels: 2,
            samples: 2,
          }),
        )
      })
    }
  }
  let mismatched = standard_insert(wire, end, b"\xff\xdc\x00\x04\x00\x04")
  expect_jls_error(() => ignore(decode_baseline(mismatched[:])))
}

///|
// T.81 B.1.1.2 and T.87 D.2 permit arbitrary X'FF' fill before markers,
// including SOI and restart markers. A stuffed zero in entropy is not fill.
test "baseline marker fill includes SOI scan boundaries and restart markers" {
  let image : Image = {
    frame: { width: 1, height: 5, bits_per_sample: 8, components: 1, },
    samples: [3, 7, 11, 19, 23],
  }
  let wire = encode_baseline(image.to_baseline(), options={
    ..BaselineEncodeOptions::default(),
    scans: [BaselineScanOptions::new([0], restart_interval=1UL)],
  })
  for amount in [1, 3, 9] {
    let out = @buffer.Buffer::Buffer()
    for i in 0..<wire.length() {
      if wire[i] == b'\xff' &&
        i + 1 < wire.length() &&
        wire[i + 1].to_int() >= 128 {
        for _ in 0..<amount {
          out.write_byte(b'\xff')
        }
      }
      out.write_byte(wire[i])
    }
    let filled = out.to_bytes()
    let info = inspect_baseline(filled[:])
    assert_eq(info.consumed, filled.length())
    assert_eq(decode_baseline(filled[:]).to_image(), image)
  }
  for prefix in [b"\x00", b"\xff\x00", b"\xff\x7f"] {
    let invalid = standard_insert(wire, 0, prefix)
    expect_jls_error(() => ignore(decode_baseline(invalid[:])))
  }
  for short in [b"\xff", b"\xff\xff", b"\xff\xff\xff"] {
    expect_jls_error(() => ignore(inspect_baseline(short[:])))
  }
}

///|
// T.81 B.2.3 (inherited by T.87 C.2.3) orders selectors by their frame
// positions, not their numeric IDs. Separate scans may appear in any order.
test "scan component order follows frame positions rather than numeric identifiers" {
  let frame : BaselineFrame = {
    width: 2,
    height: 1,
    bits_per_sample: 8,
    components: [
      { id: 250, horizontal_sampling: 1, vertical_sampling: 1, },
      { id: 3, horizontal_sampling: 1, vertical_sampling: 1, },
    ],
  }
  let image : BaselineImage = {
    frame,
    planes: [
      { width: 2, height: 1, samples: [1, 5], },
      { width: 2, height: 1, samples: [2, 9], },
    ],
  }
  let ordered = encode_baseline(image, options={
    ..BaselineEncodeOptions::default(),
    scans: [BaselineScanOptions::new([0, 1], interleave=Line)],
  })
  assert_eq(decode_baseline(ordered[:]).coded_image, image)
  expect_jls_error(() => {
    ignore(
      encode_baseline(image, options={
        ..BaselineEncodeOptions::default(),
        scans: [BaselineScanOptions::new([1, 0], interleave=Line)],
      }),
    )
  })
  let values = ordered.to_array()
  let entropy = inspect_baseline(ordered[:]).scans[0].entropy_offset
  // Two-component SOS is 12 bytes; Csj starts five bytes after its marker.
  let first_selector = entropy - 7
  let second_selector = entropy - 5
  values[first_selector] = b'\x03'
  values[second_selector] = b'\xfa'
  let invalid = Bytes::from_array(values)
  expect_jls_error(() => ignore(inspect_baseline(invalid[:])))
  let separate = encode_baseline(image, options={
    ..BaselineEncodeOptions::default(),
    scans: [BaselineScanOptions::new([1]), BaselineScanOptions::new([0])],
  })
  assert_eq(decode_baseline(separate[:]).coded_image, image)
}
