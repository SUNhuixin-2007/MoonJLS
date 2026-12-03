// Framing goldens were independently assembled using big-endian struct packing
// and IEEE zlib.crc32. SPDX-License-Identifier: BSD-3-Clause.

///|
fn format_spec() -> Spec {
  {
    width: 17,
    height: 9,
    frames: 3,
    channels: 2,
    bits: 12,
    maximum: 1000,
    tile_width: 8,
    tile_height: 4,
    near: 3,
    nodata: 65535,
    metadata: b"{\"a\":1}",
  }
}

///|
fn format_hex(text : String) -> Bytes {
  let out : Array[Byte] = []
  let mut high = -1
  for ch in text {
    let value = if ch >= '0' && ch <= '9' {
      ch.to_int() - 48
    } else {
      ch.to_int() - 97 + 10
    }
    if high < 0 {
      high = value
    } else {
      out.push((high * 16 + value).to_byte())
      high = -1
    }
  }
  Bytes::from_array(out[:])
}

///|
fn format_expect_error(action : () -> Unit raise ArchiveError) -> Unit raise {
  let rejected = try {
    action()
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
test "archive framing matches independent header footer and UInt64 index goldens" {
  assert_eq(crc32(b"123456789"), 0xCBF43926U)
  assert_eq(crc32(b""), 0U)
  let header = format_hex(
    "4d4a4c534152303100010000000000400000001100000009000000030002000c000003e80000000800000004000300000000ffff0000000100000007e31e7cb0",
  )
  assert_eq(write_header(format_spec()), header)
  let (spec, length) = read_header(header, Limits::default())
  assert_eq(spec.width, 17)
  assert_eq(spec.frames, 3)
  assert_eq(spec.nodata, 65535)
  assert_eq(spec.maximum, 1000)
  assert_eq(spec.metadata, b"")
  assert_eq(length, 7)
  let footer = format_hex(
    "4d4a4c53454e44310000000100000030000000030000003800000000000000a8123456786b93d55e",
  )
  assert_eq(write_footer(4294967344UL, 3, 0x12345678U), footer)
  assert_eq(read_footer(footer), (4294967344UL, 3, 168UL, 0x12345678U))
  let encoded = format_hex(
    "000000010000001000000007000000000000000600000003000000020000000100000008000000040000000089abcdef0000000000000000",
  )
  let entry = read_entry(encoded)
  assert_eq(entry.offset, 4294967312UL)
  assert_eq(entry.width, 3)
  assert_eq(entry.frame, 1)
  assert_eq(entry.jls_crc, 0x89ABCDEFU)
  assert_eq(write_entry(entry), encoded)
}

///|
test "archive geometry is bounded by tiles and ROI capacity rather than full image arrays" {
  let spec = format_spec()
  spec.validate()
  assert_eq(spec.tile_columns(), 3)
  assert_eq(spec.tile_rows(), 3)
  assert_eq(spec.tile_count(), 27)
  let edge = spec.tile_info(26)
  assert_eq((edge.index, edge.frame, edge.x, edge.y), (26, 2, 16, 8))
  assert_eq((edge.width, edge.height, edge.sample_count()), (1, 1, 2))
  format_expect_error(() => ignore(spec.tile_info(27)))
  format_expect_error(() => ignore(spec.tile_info(-1)))
  spec.validate(limits={ ..Limits::default(), max_output_samples: 1, })
  format_expect_error(() => {
    spec.validate(limits={ ..Limits::default(), max_tiles: 26, })
  })
  format_expect_error(() => {
    spec.validate(limits={ ..Limits::default(), max_index_bytes: 1511, })
  })
  format_expect_error(() => {
    spec.validate(limits={ ..Limits::default(), max_tile_samples: 63, })
  })
  format_expect_error(() => {
    spec.validate(limits={ ..Limits::default(), max_metadata_bytes: 6, })
  })
  let huge : Spec = {
    ..spec,
    width: 2147483647,
    height: 2147483647,
    frames: 2147483647,
    tile_width: 1,
    tile_height: 1,
  }
  format_expect_error(() => ignore(huge.tile_count()))
  for
    bad in [
      { ..spec, maximum: 4096, },
      { ..spec, channels: 5, },
      { ..spec, near: 256, },
      { ..spec, near: -1, },
      { ..spec, tile_width: 65536, },
      { ..spec, nodata: 65536, },
    ] {
    format_expect_error(() => bad.validate())
  }
}

///|
test "archive fixed record lengths truncation and header checksum fail closed" {
  let header = write_header(format_spec())
  let footer = write_footer(500UL, 1, 0U)
  let entry = format_hex(
    "000000010000001000000007000000000000000600000003000000020000000100000008000000040000000089abcdef0000000000000000",
  )
  for end in 0..<header.length() {
    format_expect_error(() => {
      ignore(read_header(header[:end].to_owned(), Limits::default()))
    })
  }
  for end in 0..<footer.length() {
    format_expect_error(() => ignore(read_footer(footer[:end].to_owned())))
  }
  for end in 0..<entry.length() {
    format_expect_error(() => ignore(read_entry(entry[:end].to_owned())))
  }
  for i in 0..<header.length() {
    let corrupt = header.to_array()
    corrupt[i] = (corrupt[i].to_int() ^ 1).to_byte()
    format_expect_error(() => {
      ignore(read_header(Bytes::from_array(corrupt[:]), Limits::default()))
    })
  }
  let bad = entry.to_array()
  bad[55] = b'\x01'
  format_expect_error(() => ignore(read_entry(Bytes::from_array(bad[:]))))
  format_expect_error(() => ignore(decode_u32(b"\x00\x00\x00")))
  assert_eq(decode_u32(encode_u32(0xFFFFFFFFU)), 0xFFFFFFFFU)
}

///|
test "mask selection and exact NoData bits handle uniform sparse and alternating input" {
  for value in [true, false] {
    let values = Array::make(71, value)
    let (kind, bytes) = encode_mask(values)
    assert_eq(kind, if value { 0 } else { 3 })
    assert_true(bytes.is_empty())
    assert_eq(decode_mask(kind, bytes, 71, Limits::default()), values)
  }
  let sparse = Array::makei(4096, i => i < 2048)
  let (kind, bytes) = encode_mask(sparse)
  assert_eq(kind, 2)
  assert_eq(bytes, b"\x01\x80\x10\x80\x10")
  assert_eq(decode_mask(kind, bytes, 4096, Limits::default()), sparse)
  let alternating = Array::makei(65, i => i % 2 == 0)
  let (kind, bytes) = encode_mask(alternating)
  assert_eq(kind, 1)
  assert_eq(bytes, b"\x55\x55\x55\x55\x55\x55\x55\x55\x01")
  assert_eq(decode_mask(kind, bytes, 65, Limits::default()), alternating)
  for size in [1, 2, 7, 8, 9, 127, 128, 129, 255, 256, 4097] {
    for pattern in [0, 1, 2] {
      let values = Array::makei(size, i => {
        if pattern == 0 {
          i % 11 > 3
        } else if pattern == 1 {
          i < size / 3
        } else {
          i % 257 < 252
        }
      })
      let (kind, bytes) = encode_mask(values)
      assert_eq(decode_mask(kind, bytes, size, Limits::default()), values)
    }
  }
}

///|
test "mask parser rejects noncanonical runs overflow padding and incorrect lengths" {
  format_expect_error(() => ignore(encode_mask([])))
  for
    bytes in [
      b"", b"\x02\x01", b"\x01", b"\x01\x00", b"\x01\x80", b"\x01\x80\x00", b"\x01\xff\xff\xff\xff\x08",
      b"\x01\x7f", b"\x01\x01\x01",
    ] {
    format_expect_error(() => {
      ignore(decode_mask(2, bytes, 1, Limits::default()))
    })
  }
  format_expect_error(() => {
    ignore(decode_mask(1, b"\x01\x80", 9, Limits::default()))
  })
  format_expect_error(() => {
    ignore(decode_mask(1, b"\x01", 9, Limits::default()))
  })
  format_expect_error(() => {
    ignore(decode_mask(0, b"\x00", 1, Limits::default()))
  })
  format_expect_error(() => ignore(decode_mask(9, b"", 1, Limits::default())))
  format_expect_error(() => {
    ignore(
      decode_mask(0, b"", 2, { ..Limits::default(), max_tile_samples: 1, }),
    )
  })
  format_expect_error(() => {
    ignore(
      decode_mask(2, b"\x01\x02", 2, { ..Limits::default(), max_tile_bytes: 1, }),
    )
  })
}
