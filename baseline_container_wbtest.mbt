// SPDX-License-Identifier: BSD-3-Clause

///|
fn container_test_image(
  bits : Int32,
  components : Int32,
  width : Int32,
  height : Int32,
) -> BaselineImage {
  let frame : BaselineFrame = {
    width,
    height,
    bits_per_sample: bits,
    components: Array::makei(components, i => {
      id: i + 1,
      horizontal_sampling: 1,
      vertical_sampling: 1,
    }),
  }
  {
    frame,
    planes: Array::makei(components, c => {
      width,
      height,
      samples: Array::makei(width * height, i => (i * 17 + c * 29) % (1 << bits)),
    }),
  }
}

///|
fn container_test_palette(id : Int32, reversed : Bool) -> MappingTable {
  {
    id,
    entry_width: 3,
    data: if reversed {
      b"\x00\x00\xff\x00\xff\x00\xff\x00\x00\xff\xff\xff"
    } else {
      b"\xff\xff\xff\xff\x00\x00\x00\xff\x00\x00\x00\xff"
    },
  }
}

///|
fn container_test_splice(
  data : Bytes,
  start : Int32,
  end : Int32,
  replacement : Bytes,
) -> Bytes {
  let out = @buffer.Buffer::Buffer()
  out.write_bytesview(data[:start])
  out.write_bytesview(replacement[:])
  out.write_bytesview(data[end:])
  out.to_bytes()
}

///|
fn container_test_same_image(
  actual : BaselineDecoded,
  expected : BaselineImage,
) -> Unit raise {
  assert_eq(actual.coded_image.frame, expected.frame)
  for c in 0..<expected.planes.length() {
    match actual.planes[c] {
      Samples(plane) => assert_eq(plane, expected.planes[c])
      Mapped(_) => fail("expected integer sample output")
    }
  }
}

///|
test "baseline container decodes the independent T87 H12 palette codestream" {
  // T.87 H.4.5/H.12: this complete codestream is independent of our encoder.
  let wire = hex_decode(
    "ffd8fff7000b020004000301011100fff80011020503ffffffff000000ff000000ffffda0008010105000000db95f0ffd9",
  )
  assert_eq(wire.length(), 49)
  let decoded = decode_baseline(wire[:])
  assert_eq(decoded.coded_image.planes[0].samples, [
    0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3, 3,
  ])
  let expected = container_test_palette(5, false).map_samples([
    0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3, 3,
  ])
  match decoded.planes[0] {
    Mapped(plane) => {
      assert_eq((plane.width, plane.height, plane.entry_width), (3, 4, 3))
      assert_eq(plane.data, expected)
    }
    Samples(_) => fail("palette was silently returned as indices")
  }
}

///|
test "baseline table-only installation and abbreviated images are transactional" {
  let image = container_test_image(2, 1, 11, 5)
  let old = container_test_palette(5, false)
  let changed = container_test_palette(5, true)
  let options : BaselineEncodeOptions = {
    ..BaselineEncodeOptions::default(),
    abbreviated: true,
    tables: [old],
    scans: [BaselineScanOptions::new([0], mapping_selectors=[5])],
  }
  let abbreviated = encode_baseline(image, options~)
  let install = encode_mapping_tables([old])
  assert_eq(inspect_baseline(install[:]).frame, None)
  expect_jls_error(() => ignore(decode_baseline(abbreviated[:])))
  expect_jls_error(() => ignore(decode_baseline(install[:])))
  let decoder = BaselineDecoder::new()
  decoder.install(install[:])
  let expected = decoder.decode(abbreviated[:])
  // Inspecting another table definition is read-only.
  let replacement = encode_mapping_tables([changed])
  ignore(decoder.inspect(replacement[:]))
  assert_eq(decoder.decode(abbreviated[:]).planes, expected.planes)
  let bad_install = container_test_splice(
    replacement,
    replacement.length() - 2,
    replacement.length(),
    b"",
  )
  expect_jls_error(() => decoder.install(bad_install[:]))
  assert_eq(decoder.decode(abbreviated[:]).planes, expected.planes)
  // A syntactically complete replacement image with insufficient entropy must
  // also leave the installed environment unchanged.
  let replacement_image = encode_baseline(image, options={
    ..options,
    abbreviated: false,
    tables: [changed],
  })
  let info = inspect_baseline(replacement_image[:])
  let broken = container_test_splice(
    replacement_image,
    info.scans[0].entropy_offset,
    info.scans[0].entropy_end,
    b"\x00",
  )
  ignore(inspect_baseline(broken[:]))
  expect_jls_error(() => ignore(decoder.decode(broken[:])))
  assert_eq(decoder.decode(abbreviated[:]).planes, expected.planes)
  expect_jls_error(() => decoder.install(replacement_image[:]))
  expect_jls_error(() => {
    ignore(
      encode_baseline(image, options={
        ..options,
        scans: [
          BaselineScanOptions::new([0], mapping_selectors=[5], tables=[changed]),
        ],
      }),
    )
  })
}

///|
test "baseline SOS snapshots survive later mapping table redefinitions" {
  let image = container_test_image(2, 2, 7, 3)
  let first = container_test_palette(5, false)
  let second = container_test_palette(5, true)
  let wire = encode_baseline(image, options={
    ..BaselineEncodeOptions::default(),
    tables: [first],
    scans: [
      BaselineScanOptions::new([0], mapping_selectors=[5]),
      BaselineScanOptions::new([1], mapping_selectors=[5], tables=[second]),
    ],
  })
  let decoded = decode_baseline(wire[:])
  for (c, table) in [(0, first), (1, second)] {
    match decoded.planes[c] {
      Mapped(plane) =>
        assert_eq(plane.data, table.map_samples(image.planes[c].samples))
      Samples(_) => fail("mapping output is missing")
    }
  }
  assert_eq(decoded.info.scans[0].mapping_tables[0], Some(first))
  assert_eq(decoded.info.scans[1].mapping_tables[0], Some(second))
}

///|
test "baseline shared metadata budget includes tables APP COM and old snapshots" {
  let image = container_test_image(2, 1, 5, 3)
  let palette = container_test_palette(5, false)
  let wire = encode_baseline(image, options={
    ..BaselineEncodeOptions::default(),
    tables: [palette],
  })
  let annotated = container_test_splice(wire, 2, 2, b"\xff\xfe\x00\x07hello")
  ignore(
    decode_baseline(annotated[:], limits={
      ..Limits::default(),
      metadata_bytes: 17,
    }),
  )
  expect_jls_error(() => {
    ignore(
      decode_baseline(annotated[:], limits={
        ..Limits::default(),
        metadata_bytes: 16,
      }),
    )
  })
  let two = container_test_image(2, 2, 5, 3)
  let options : BaselineEncodeOptions = {
    ..BaselineEncodeOptions::default(),
    tables: [palette],
    scans: [
      BaselineScanOptions::new([0], mapping_selectors=[5]),
      BaselineScanOptions::new([1], mapping_selectors=[5], tables=[
        container_test_palette(5, true),
      ]),
    ],
  }
  let replaced = encode_baseline(two, options~)
  ignore(
    decode_baseline(replaced[:], limits={
      ..Limits::default(),
      metadata_bytes: 24,
    }),
  )
  expect_jls_error(() => {
    ignore(
      decode_baseline(replaced[:], limits={
        ..Limits::default(),
        metadata_bytes: 23,
      }),
    )
  })
}

///|
test "baseline point transform retains default MAXVAL and separates output domain" {
  let image = container_test_image(16, 1, 9, 3)
  for pt in 0..<16 {
    let wire = encode_baseline(image, options={
      ..BaselineEncodeOptions::default(),
      scans: [BaselineScanOptions::new([0], point_transform=pt)],
    })
    let decoded = decode_baseline(wire[:])
    assert_eq(decoded.info.scans[0].preset.maximum, 65535)
    match decoded.planes[0] {
      Samples(plane) =>
        for i in 0..<plane.samples.length() {
          assert_eq(plane.samples[i], image.planes[0].samples[i] >> pt << pt)
        }
      Mapped(_) => fail("point transform must not select mapping")
    }
  }
  // An inverse transform does not clip a legal coded value back to P bits.
  let coded = container_test_image(2, 1, 1, 1)
  let coded : BaselineImage = {
    ..coded,
    planes: [{ width: 1, height: 1, samples: [3], }],
  }
  let wire = encode_baseline(coded)
  let info = inspect_baseline(wire[:])
  let transformed = container_test_splice(
    wire,
    info.scans[0].entropy_offset - 1,
    info.scans[0].entropy_offset,
    b"\x0f",
  )
  match decode_baseline(transformed[:]).planes[0] {
    Samples(plane) => assert_eq(plane.samples, [98304])
    Mapped(_) => fail("point transform output mismatch")
  }
}

///|
test "baseline extended dimensions DNL and unsigned restart fields roundtrip" {
  let image = container_test_image(8, 1, 9, 7)
  for bytes in [2, 3, 4] {
    for before in [false, true] {
      for deferred in [false, true] {
        let wire = encode_baseline(image, options={
          ..BaselineEncodeOptions::default(),
          dimension_bytes: bytes,
          dimensions_before_frame: before,
          deferred_height: deferred,
          dnl_bytes: bytes,
          restart_bytes: bytes,
          scans: [BaselineScanOptions::new([0], restart_interval=2UL)],
        })
        container_test_same_image(decode_baseline(wire[:]), image)
      }
    }
    let interval = if bytes == 2 {
      65535UL
    } else if bytes == 3 {
      16777215UL
    } else {
      4294967295UL
    }
    let wire = encode_baseline(image, options={
      ..BaselineEncodeOptions::default(),
      restart_bytes: bytes,
      scans: [BaselineScanOptions::new([0], restart_interval=interval)],
    })
    assert_eq(inspect_baseline(wire[:]).scans[0].restart_interval, interval)
    container_test_same_image(decode_baseline(wire[:]), image)
  }
  for width in [-1, 1, 5] {
    expect_jls_error(() => {
      ignore(
        encode_baseline(image, options={
          ..BaselineEncodeOptions::default(),
          restart_bytes: width,
        }),
      )
    })
  }
}

///|
test "baseline marker order rejects late height missing components and duplicate scans" {
  let image = container_test_image(8, 1, 5, 3)
  let wire = encode_baseline(image, options={
    ..BaselineEncodeOptions::default(),
    deferred_height: true,
  })
  let info = inspect_baseline(wire[:])
  let end = info.scans[0].entropy_end
  let late = container_test_splice(wire, end, end, b"\xff\xfe\x00\x03x")
  expect_jls_error(() => ignore(inspect_baseline(late[:])))
  let no_height = container_test_splice(wire, end, wire.length() - 2, b"")
  expect_jls_error(() => ignore(inspect_baseline(no_height[:])))
  let dnl = wire[end:wire.length() - 2].to_owned()
  let duplicate_dnl = container_test_splice(
    wire,
    wire.length() - 2,
    wire.length() - 2,
    dnl,
  )
  expect_jls_error(() => ignore(inspect_baseline(duplicate_dnl[:])))
  let plain = encode_baseline(image)
  let plain_info = inspect_baseline(plain[:])
  let misplaced = container_test_splice(
    plain,
    plain.length() - 2,
    plain.length() - 2,
    b"\xff\xfe\x00\x03x\xff\xdc\x00\x04\x00\x03",
  )
  expect_jls_error(() => ignore(inspect_baseline(misplaced[:])))
  let duplicate_scan = container_test_splice(
    plain,
    plain.length() - 2,
    plain.length() - 2,
    plain[plain_info.scans[0].entropy_offset - 10:plain.length() - 2].to_owned(),
  )
  expect_jls_error(() => ignore(inspect_baseline(duplicate_scan[:])))
  let two = encode_baseline(container_test_image(8, 2, 5, 3))
  let two_info = inspect_baseline(two[:])
  let missing = container_test_splice(
    two,
    two_info.scans[1].entropy_offset - 10,
    two.length() - 2,
    b"",
  )
  expect_jls_error(() => ignore(inspect_baseline(missing[:])))
  expect_jls_error(() => {
    ignore(
      decode_baseline(
        container_test_splice(plain, plain.length(), plain.length(), b"\x00")[:],
      ),
    )
  })
}

///|
test "baseline parameter changes and mixed scan groups remain independent" {
  let image = container_test_image(8, 5, 13, 5)
  let options : BaselineEncodeOptions = {
    ..BaselineEncodeOptions::default(),
    scans: [
      BaselineScanOptions::new([0, 1], interleave=Line, restart_interval=2UL),
      BaselineScanOptions::new([2], near=3, preset={
        ..Preset::automatic(),
        threshold1: 9,
        threshold2: 9,
        threshold3: 9,
        reset: 31,
      }),
      BaselineScanOptions::new([3, 4], interleave=Sample, restart_interval=1UL),
    ],
  }
  let wire = encode_baseline(image, options~)
  let decoded = decode_baseline(wire[:])
  assert_eq(decoded.info.scans[1].preset.reset, 31)
  assert_eq(decoded.info.scans[2].preset.reset, 64)
  for c in 0..<image.planes.length() {
    match decoded.planes[c] {
      Samples(plane) => {
        let near = if c == 2 { 3 } else { 0 }
        for i in 0..<plane.samples.length() {
          assert_true(
            (plane.samples[i] - image.planes[c].samples[i]).abs() <= near,
          )
        }
      }
      Mapped(_) => fail("unexpected palette")
    }
  }
}

///|
test "baseline extension metadata validates SPIFF and reconstructs HP colors" {
  let frame : Frame = {
    width: 7,
    height: 3,
    bits_per_sample: 8,
    components: 3,
  }
  let image : Image = { frame, samples: Array::makei(63, i => i * 31 % 256), }
  for transform in [Hp1, Hp2, Hp3] {
    let wire = encode_transformed(image, transform)
    let spiff = with_spiff(wire[:], SpiffHeader::default(frame))
    let decoded = decode_baseline(spiff[:])
    for c in 0..<3 {
      match decoded.planes[c] {
        Samples(plane) =>
          assert_eq(
            plane.samples,
            Array::makei(21, i => image.samples[i * 3 + c]),
          )
        Mapped(_) => fail("HP colors became palette bytes")
      }
    }
  }
  let wire = encode_transformed(image, Hp1)
  let malformed = container_test_splice(wire, 10, 11, b"\x04")
  expect_jls_error(() => ignore(decode_baseline(malformed[:])))
}
