// MJLSAR01 framing. SPDX-License-Identifier: BSD-3-Clause

///|
let crc_table : Array[UInt32] = Array::makei(256, i => {
  let mut value = i.reinterpret_as_uint()
  for _ in 0..<8 {
    value = if (value & 1U) != 0U {
      (value >> 1) ^ 0xEDB88320U
    } else {
      value >> 1
    }
  }
  value
})

///|
/// IEEE CRC-32 detects accidental corruption; it is not authentication.
pub fn crc32(data : Bytes) -> UInt32 {
  let mut value = 0xFFFFFFFFU
  for byte in data {
    let index = ((value ^ byte.to_uint()) & 255U).reinterpret_as_int()
    value = (value >> 8) ^ crc_table[index]
  }
  value ^ 0xFFFFFFFFU
}

///|
fn exact_size(
  data : Bytes,
  expected : Int32,
  field : String,
) -> Unit raise ArchiveError {
  guard data.length() >= expected else { raise Truncated(field) }
  guard data.length() == expected else {
    raise Invalid(field + " has trailing bytes")
  }
}

///|
fn push_u16(out : Array[Byte], value : Int32) -> Unit {
  out.push((value >> 8).to_byte())
  out.push(value.to_byte())
}

///|
fn push_u32(out : Array[Byte], value : UInt32) -> Unit {
  for i in 0..<4 {
    out.push((value >> ((3 - i) * 8)).to_byte())
  }
}

///|
fn push_u64(out : Array[Byte], value : UInt64) -> Unit {
  for i in 0..<8 {
    out.push((value >> ((7 - i) * 8)).to_byte())
  }
}

///|
fn get_u16(data : Bytes, offset : Int32) -> Int32 {
  (data[offset].to_int() << 8) | data[offset + 1].to_int()
}

///|
fn get_u32(data : Bytes, offset : Int32) -> UInt32 {
  let mut result = 0U
  for i in 0..<4 {
    result = (result << 8) | data[offset + i].to_uint()
  }
  result
}

///|
fn get_u64(data : Bytes, offset : Int32) -> UInt64 {
  let mut result = 0UL
  for i in 0..<8 {
    result = (result << 8) | data[offset + i].to_uint64()
  }
  result
}

///|
fn bounded_u32(
  data : Bytes,
  offset : Int32,
  field : String,
) -> Int32 raise ArchiveError {
  let value = get_u32(data, offset)
  guard value <= 2147483647U else {
    raise Limit(field + " exceeds addressable index")
  }
  value.reinterpret_as_int()
}

///|
pub fn encode_u32(value : UInt32) -> Bytes {
  let out : Array[Byte] = []
  push_u32(out, value)
  Bytes::from_array(out[:])
}

///|
pub fn decode_u32(data : Bytes) -> UInt32 raise ArchiveError {
  exact_size(data, 4, "unsigned field")
  get_u32(data, 0)
}

///|
pub fn write_header(spec : Spec) -> Bytes raise ArchiveError {
  spec.validate_fields()
  ignore(spec.tile_count())
  let out : Array[Byte] = b"MJLSAR01".to_array()
  push_u16(out, 1)
  push_u16(out, 0)
  push_u32(out, 64U)
  for value in [spec.width, spec.height, spec.frames] {
    push_u32(out, value.reinterpret_as_uint())
  }
  push_u16(out, spec.channels)
  push_u16(out, spec.bits)
  for value in [spec.maximum, spec.tile_width, spec.tile_height] {
    push_u32(out, value.reinterpret_as_uint())
  }
  push_u16(out, spec.near)
  push_u16(out, 0)
  push_u32(out, spec.nodata.reinterpret_as_uint())
  push_u32(out, 1U)
  push_u32(out, spec.metadata.length().reinterpret_as_uint())
  push_u32(out, crc32(Bytes::from_array(out[:])))
  Bytes::from_array(out[:])
}

///|
/// Returns the declared metadata length separately. Its bytes and checksum are
/// read by the caller; returned spec.metadata is deliberately empty until then.
pub fn read_header(
  data : Bytes,
  limits : Limits,
) -> (Spec, Int32) raise ArchiveError {
  limits.validate()
  exact_size(data, 64, "header")
  guard data[:8] == b"MJLSAR01"[:] else { raise Invalid("header magic") }
  guard crc32(data[:60].to_owned()) == get_u32(data, 60) else {
    raise Integrity("header checksum")
  }
  guard get_u16(data, 8) == 1 &&
    get_u16(data, 10) == 0 &&
    get_u32(data, 12) == 64U &&
    get_u16(data, 46) == 0 &&
    get_u32(data, 52) == 1U else {
    raise Invalid("unsupported header version, flags or codec")
  }
  let metadata_length = bounded_u32(data, 56, "metadata length")
  guard metadata_length <= limits.max_metadata_bytes else {
    raise Limit("metadata exceeds budget")
  }
  let spec : Spec = {
    width: bounded_u32(data, 16, "image width"),
    height: bounded_u32(data, 20, "image height"),
    frames: bounded_u32(data, 24, "frame count"),
    channels: get_u16(data, 28),
    bits: get_u16(data, 30),
    maximum: bounded_u32(data, 32, "sample maximum"),
    tile_width: bounded_u32(data, 36, "tile width"),
    tile_height: bounded_u32(data, 40, "tile height"),
    near: get_u16(data, 44),
    nodata: bounded_u32(data, 48, "NoData value"),
    metadata: b"",
  }
  spec.validate(limits~)
  (spec, metadata_length)
}

///|
fn Entry::validate_fields(self : Entry) -> Unit raise ArchiveError {
  guard self.jls_length >= 0 &&
    self.mask_length >= 0 &&
    self.sample_count > 0 &&
    self.width > 0 &&
    self.height > 0 &&
    self.frame >= 0 &&
    self.x >= 0 &&
    self.y >= 0 &&
    self.mask_kind >= 0 &&
    self.mask_kind <= 3 else {
    raise Invalid("invalid tile index fields")
  }
  match self.mask_kind {
    0 => {
      guard self.jls_length > 0 && self.mask_length == 0 && self.mask_crc == 0U else {
        raise Invalid("all-valid tile has invalid payload fields")
      }
    }
    3 => {
      guard self.jls_length == 0 &&
        self.mask_length == 0 &&
        self.jls_crc == 0U &&
        self.mask_crc == 0U else {
        raise Invalid("all-missing tile must not store payloads")
      }
    }
    _ => {
      guard self.jls_length > 0 && self.mask_length > 0 else {
        raise Invalid("mixed-validity tile requires codec and mask payloads")
      }
    }
  }
}

///|
pub fn write_entry(entry : Entry) -> Bytes raise ArchiveError {
  entry.validate_fields()
  let out : Array[Byte] = []
  push_u64(out, entry.offset)
  for
    value in [
      entry.jls_length,
      entry.mask_length,
      entry.sample_count,
      entry.width,
      entry.height,
      entry.frame,
      entry.x,
      entry.y,
      entry.mask_kind,
    ] {
    push_u32(out, value.reinterpret_as_uint())
  }
  push_u32(out, entry.jls_crc)
  push_u32(out, entry.mask_crc)
  push_u32(out, 0U)
  Bytes::from_array(out[:])
}

///|
pub fn read_entry(data : Bytes) -> Entry raise ArchiveError {
  exact_size(data, 56, "tile entry")
  guard get_u32(data, 52) == 0U else {
    raise Invalid("tile entry reserved flags")
  }
  let entry : Entry = {
    offset: get_u64(data, 0),
    jls_length: bounded_u32(data, 8, "compressed tile length"),
    mask_length: bounded_u32(data, 12, "mask length"),
    sample_count: bounded_u32(data, 16, "tile sample count"),
    width: bounded_u32(data, 20, "tile width"),
    height: bounded_u32(data, 24, "tile height"),
    frame: bounded_u32(data, 28, "frame number"),
    x: bounded_u32(data, 32, "tile x"),
    y: bounded_u32(data, 36, "tile y"),
    mask_kind: bounded_u32(data, 40, "mask kind"),
    jls_crc: get_u32(data, 44),
    mask_crc: get_u32(data, 48),
  }
  entry.validate_fields()
  entry
}

///|
pub fn write_footer(
  index_offset : UInt64,
  count : Int32,
  index_crc : UInt32,
) -> Bytes raise ArchiveError {
  guard count > 0 else { raise Invalid("empty tile index") }
  let out = b"MJLSEND1".to_array()
  push_u64(out, index_offset)
  push_u32(out, count.reinterpret_as_uint())
  push_u32(out, 56U)
  push_u64(out, count.to_uint64() * 56UL)
  push_u32(out, index_crc)
  push_u32(out, crc32(Bytes::from_array(out[:])))
  Bytes::from_array(out[:])
}

///|
pub fn read_footer(
  data : Bytes,
) -> (UInt64, Int32, UInt64, UInt32) raise ArchiveError {
  exact_size(data, 40, "footer")
  guard data[:8] == b"MJLSEND1"[:] else { raise Invalid("footer magic") }
  guard crc32(data[:36].to_owned()) == get_u32(data, 36) else {
    raise Integrity("footer checksum")
  }
  let count = bounded_u32(data, 16, "tile count")
  let length = get_u64(data, 24)
  guard count > 0 &&
    get_u32(data, 20) == 56U &&
    length == count.to_uint64() * 56UL else {
    raise Invalid("footer index count or length mismatch")
  }
  (get_u64(data, 8), count, length, get_u32(data, 32))
}
