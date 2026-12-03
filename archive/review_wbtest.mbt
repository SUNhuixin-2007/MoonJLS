// Independent boundary checks for the archive layer. JPEG-LS interoperability
// uses the real dependency in scripts/test_archive_upstream.py, not this codec.
// SPDX-License-Identifier: BSD-3-Clause

///|
test "review explicit validity distinguishes a legal sample equal to NoData" {
  let spec : Spec = {
    width: 3,
    height: 1,
    frames: 1,
    channels: 2,
    bits: 10,
    maximum: 1000,
    tile_width: 3,
    tile_height: 1,
    near: 0,
    nodata: 1000,
    metadata: b"",
  }
  let codec = reader_test_codec([0])
  let bytes = pack(spec, codec, _ => {
    ([1000, 1000, -999, -999, 77, 1000], [true, false, true])
  })
  let block = Reader::from_bytes(bytes).read_region(
    0,
    { x: 0, y: 0, width: 3, height: 1, },
    codec,
  )
  assert_eq(block.values, [1000, 1000, 1000, 1000, 77, 1000])
  assert_eq(block.valid, [true, false, true])
}

///|
test "review every proper archive prefix is rejected as an incomplete archive" {
  let bytes = reader_test_bytes()
  for length in 0..<bytes.length() {
    reader_test_error(() => {
      ignore(Reader::from_bytes(bytes[:length].to_owned()))
    })
  }
  // Exercise the complete bytes as a control, including complete payload decode.
  assert_eq(
    Reader::from_bytes(bytes).verify(reader_test_codec([0])).tiles_decoded,
    7,
  )
}

///|
test "review CRC valid malformed masks are rejected before a codec call" {
  let bytes = reader_test_bytes()
  let entries = Reader::from_bytes(bytes).entries()
  assert_eq(entries[0].mask_kind, 1)
  assert_eq(entries[0].mask_length, 1)
  // Six pixels leave two unused high bits. Recompute both mask and index CRCs
  // to ensure semantic validation, rather than an earlier checksum, rejects it.
  let mask_at = (entries[0].offset + entries[0].jls_length.to_uint64()).to_int()
  let changed = bytes.to_array()
  changed[mask_at] = (changed[mask_at].to_int() | 128).to_byte()
  let mask_bytes = Bytes::from_array([changed[mask_at]])
  entries[0] = { ..entries[0], mask_crc: crc32(mask_bytes), }
  let malformed = reader_test_reindex(Bytes::from_array(changed), entries)
  let reader = Reader::from_bytes(malformed)
  let calls = [0]
  reader_test_error(() => {
    ignore(
      reader.read_region(
        0,
        { x: 0, y: 0, width: 1, height: 1, },
        reader_test_codec(calls),
      ),
    )
  })
  assert_eq(calls[0], 0)
}

///|
test "review writer snapshots validity and samples before codec callbacks" {
  let spec : Spec = {
    width: 2,
    height: 1,
    frames: 1,
    channels: 1,
    bits: 8,
    maximum: 255,
    tile_width: 2,
    tile_height: 1,
    near: 0,
    nodata: 255,
    metadata: b"",
  }
  let values = [31, 44]
  let valid = [true, false]
  let basic = reader_test_codec([0])
  let codec : Codec = {
    ..basic,
    encode: (info, clean) => {
      values[0] = 200
      valid[0] = false
      valid[1] = true
      (basic.encode)(info, clean)
    },
  }
  let bytes = pack(spec, codec, _ => (values, valid))
  let block = Reader::from_bytes(bytes).read_region(
    0,
    { x: 0, y: 0, width: 2, height: 1, },
    basic,
  )
  assert_eq(values, [200, 44])
  assert_eq(valid, [false, true])
  assert_eq(block.values, [31, 255])
  assert_eq(block.valid, [true, false])
  // A callback changing the codec-domain copy cannot change the original value
  // against which the default verify-on-write check enforces the error bound.
  let wrong : Codec = {
    ..basic,
    encode: (info, clean) => {
      clean[0] = 200
      (basic.encode)(info, clean)
    },
  }
  reader_test_error(() => {
    ignore(pack(spec, wrong, _ => ([31, 44], [true, true])))
  })
}
