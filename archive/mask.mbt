// NoData mask coding. SPDX-License-Identifier: BSD-3-Clause

///|
fn push_run(out : Array[Byte], length : Int32) -> Unit {
  let mut rest = length
  while rest >= 128 {
    out.push(((rest & 127) | 128).to_byte())
    rest = rest >> 7
  }
  out.push(rest.to_byte())
}

///|
/// Kinds 0 and 3 omit uniform masks. Mixed masks choose the smaller of packed
/// LSB-first bits and alternating runs; a tie uses the packed representation.
pub fn encode_mask(valid : Array[Bool]) -> (Int32, Bytes) raise ArchiveError {
  guard !valid.is_empty() else { raise Invalid("empty tile validity mask") }
  let size = 1 + (valid.length() - 1) / 8
  let packed = Array::make(size, b'\x00')
  let mut any_valid = false
  let mut any_missing = false
  for i in 0..<valid.length() {
    if valid[i] {
      any_valid = true
      packed[i / 8] = (packed[i / 8].to_int() | (1 << (i % 8))).to_byte()
    } else {
      any_missing = true
    }
  }
  if !any_missing {
    return (0, b"")
  }
  if !any_valid {
    return (3, b"")
  }
  let runs : Array[Byte] = [(if valid[0] { 1 } else { 0 }).to_byte()]
  let mut state = valid[0]
  let mut length = 1
  for i in 1..<valid.length() {
    if valid[i] == state {
      length += 1
    } else {
      push_run(runs, length)
      // Further runs only increase size. Stop without allocating a needlessly
      // large run stream when packed bits are already at least as economical.
      if runs.length() >= packed.length() {
        return (1, Bytes::from_array(packed[:]))
      }
      state = valid[i]
      length = 1
    }
  }
  push_run(runs, length)
  if runs.length() < packed.length() {
    (2, Bytes::from_array(runs[:]))
  } else {
    (1, Bytes::from_array(packed[:]))
  }
}

///|
fn read_run(data : Bytes, start : Int32) -> (Int32, Int32) raise ArchiveError {
  let mut value = 0U
  let mut at = start
  for i in 0..<5 {
    guard at < data.length() else { raise Truncated("mask run integer") }
    let byte = data[at].to_int()
    at += 1
    guard i != 4 || byte <= 7 else {
      raise Invalid("mask run integer overflow")
    }
    value = value | ((byte & 127).reinterpret_as_uint() << (i * 7))
    if byte < 128 {
      guard value > 0U && (i == 0 || byte != 0) else {
        raise Invalid("zero or noncanonical mask run")
      }
      return (value.reinterpret_as_int(), at)
    }
  }
  raise Invalid("unterminated mask run integer")
}

///|
pub fn decode_mask(
  kind : Int32,
  payload : Bytes,
  pixels : Int32,
  limits : Limits,
) -> Array[Bool] raise ArchiveError {
  limits.validate()
  guard pixels > 0 &&
    pixels <= limits.max_tile_samples &&
    payload.length() <= limits.max_tile_bytes else {
    raise Limit("mask allocation or encoded bytes exceed tile budget")
  }
  if kind == 0 || kind == 3 {
    guard payload.is_empty() else { raise Invalid("uniform mask has payload") }
    return Array::make(pixels, kind == 0)
  }
  if kind == 1 {
    guard payload.length() == 1 + (pixels - 1) / 8 else {
      raise Invalid("packed mask length differs from pixel count")
    }
    let remaining = pixels % 8
    guard remaining == 0 ||
      payload[payload.length() - 1].to_int() >> remaining == 0 else {
      raise Invalid("nonzero unused mask bits")
    }
    return Array::makei(pixels, i => {
      (payload[i / 8].to_int() & (1 << (i % 8))) != 0
    })
  }
  guard kind == 2 else { raise Invalid("unknown mask kind") }
  guard !payload.is_empty() else { raise Truncated("mask initial state") }
  guard payload[0] == b'\x00' || payload[0] == b'\x01' else {
    raise Invalid("invalid mask initial state")
  }
  let values = Array::make(pixels, false)
  let mut state = payload[0] == b'\x01'
  let mut at = 1
  let mut position = 0
  while position < pixels {
    let (length, next) = read_run(payload, at)
    guard length <= pixels - position else {
      raise Invalid("mask runs exceed tile pixel count")
    }
    for i in position..<(position + length) {
      values[i] = state
    }
    position += length
    state = !state
    at = next
  }
  guard at == payload.length() else { raise Invalid("extra mask run bytes") }
  values
}
