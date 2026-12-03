// SPDX-License-Identifier: BSD-3-Clause

///|
enum WriterState {
  Active
  Busy
  Failed
  Finished
}

///|
/// A sequential producer with a bounded in-memory index. The sink owns file or
/// network transactions; discard partial output if any operation raises.
pub struct Writer {
  spec : Spec
  codec : Codec
  sink : (Bytes) -> Unit raise ArchiveError
  limits : Limits
  verify_on_write : Bool
  entries : Array[Entry]
  mut written : UInt64
  mut state : WriterState
}

///|
fn writer_crc_bytes(value : UInt32) -> Bytes {
  Bytes::from_array([
    (value >> 24).to_byte(),
    (value >> 16).to_byte(),
    (value >> 8).to_byte(),
    value.to_byte(),
  ])
}

///|
fn Writer::emit(self : Writer, bytes : Bytes) -> Unit raise ArchiveError {
  guard self.written <= self.limits.max_archive_bytes &&
    bytes.length().to_uint64() <= self.limits.max_archive_bytes - self.written else {
    raise Limit("archive output exceeds byte budget")
  }
  (self.sink)(bytes)
  self.written += bytes.length().to_uint64()
}

///|
pub fn Writer::new(
  spec : Spec,
  codec : Codec,
  sink : (Bytes) -> Unit raise ArchiveError,
  limits~ : Limits = Limits::default(),
  verify_on_write~ : Bool = true,
) -> Writer raise ArchiveError {
  spec.validate(limits~)
  let count = spec.tile_count()
  let minimum = 108UL +
    spec.metadata.length().to_uint64() +
    count.to_uint64() * 56UL
  guard minimum <= limits.max_archive_bytes else {
    raise Limit("archive framing and index exceed output budget")
  }
  guard !codec.name.is_empty() else {
    raise Invalid("codec name must not be empty")
  }
  let writer : Writer = {
    spec,
    codec,
    sink,
    limits,
    verify_on_write,
    entries: [],
    written: 0UL,
    state: Busy,
  }
  writer.emit(write_header(spec))
  writer.emit(writer_crc_bytes(crc32(spec.metadata)))
  writer.emit(spec.metadata)
  writer.state = Active
  writer
}

///|
pub fn Writer::bytes_written(self : Writer) -> UInt64 {
  self.written
}

///|
pub fn Writer::tiles_written(self : Writer) -> Int32 {
  self.entries.length()
}

///|
fn Writer::require_active(self : Writer) -> Unit raise ArchiveError {
  match self.state {
    Active => ()
    Busy => raise Invalid("writer callbacks cannot reenter the same writer")
    Failed => raise Invalid("writer cannot continue after failure")
    Finished => raise Invalid("writer is already finished")
  }
}

///|
fn Writer::push_inner(
  self : Writer,
  values : Array[Int32],
  valid : Array[Bool],
) -> Unit raise ArchiveError {
  let info = self.spec.tile_info(self.entries.length())
  let samples = info.sample_count()
  let pixels = info.pixel_count()
  guard values.length() == samples && valid.length() == pixels else {
    raise Invalid(
      "tile sample or validity count disagrees with canonical geometry",
    )
  }
  // Keep caller-owned arrays separate from codec callbacks and output hooks.
  let mask = valid.copy()
  let original = values.copy()
  let clean = Array::make(samples, 0)
  for p in 0..<pixels {
    if mask[p] {
      for c in 0..<info.channels {
        let value = original[p * info.channels + c]
        guard value >= 0 && value <= info.maximum else {
          raise Invalid("valid source sample exceeds the declared MAXVAL")
        }
        clean[p * info.channels + c] = value
      }
    }
  }
  let (mask_kind, encoded_mask) = encode_mask(mask)
  let coded = if mask_kind == 3 {
    b""
  } else {
    (self.codec.encode)(info, clean)
  }
  guard mask_kind == 3 || coded.length() > 0 else {
    raise Codec("encoder returned an empty JPEG-LS tile")
  }
  let payload_bytes = coded.length().to_uint64() +
    encoded_mask.length().to_uint64()
  guard payload_bytes <= self.limits.max_tile_bytes.to_uint64() else {
    raise Limit("encoded tile and validity mask exceed tile byte budget")
  }
  let remaining_index = self.spec.tile_count().to_uint64() * 56UL + 40UL
  guard remaining_index <= self.limits.max_archive_bytes - self.written &&
    payload_bytes <=
    self.limits.max_archive_bytes - self.written - remaining_index else {
    raise Limit("tile would leave insufficient space for the final index")
  }
  if mask_kind != 3 && self.verify_on_write {
    let reconstructed = (self.codec.decode)(info, coded)
    guard reconstructed.length() == samples else {
      raise Codec("decoder returned the wrong tile sample count")
    }
    for p in 0..<pixels {
      for c in 0..<info.channels {
        let at = p * info.channels + c
        let value = reconstructed[at]
        guard value >= 0 && value <= info.maximum else {
          raise Codec("decoded tile sample exceeds MAXVAL")
        }
        if mask[p] && (value - original[at]).abs() > info.near {
          raise Codec("encoded tile violates the declared NEAR bound")
        }
      }
    }
  }
  let entry : Entry = {
    offset: self.written,
    jls_length: coded.length(),
    mask_length: encoded_mask.length(),
    sample_count: samples,
    width: info.width,
    height: info.height,
    frame: info.frame,
    x: info.x,
    y: info.y,
    mask_kind,
    jls_crc: crc32(coded),
    mask_crc: crc32(encoded_mask),
  }
  self.emit(coded)
  self.emit(encoded_mask)
  self.entries.push(entry)
}

///|
/// Pushes exactly the next frame/row/column tile. Invalid pixels are excluded
/// from the codec domain and are restored from an explicit validity mask.
pub fn Writer::push(
  self : Writer,
  values : Array[Int32],
  valid : Array[Bool],
) -> Unit raise ArchiveError {
  self.require_active()
  self.state = Busy
  errdefer {
    self.state = Failed
  }
  self.push_inner(values, valid)
  self.state = Active
}

///|
fn Writer::finish_inner(self : Writer) -> Unit raise ArchiveError {
  guard self.entries.length() == self.spec.tile_count() else {
    raise Invalid("archive is missing one or more canonical tiles")
  }
  let index : Array[Byte] = []
  for entry in self.entries {
    for byte in write_entry(entry) {
      index.push(byte)
    }
  }
  let bytes = Bytes::from_array(index)
  let offset = self.written
  let footer = write_footer(offset, self.entries.length(), crc32(bytes))
  self.emit(bytes)
  self.emit(footer)
}

///|
/// Publishes the final index and footer only after every tile was accepted.
pub fn Writer::finish(self : Writer) -> Unit raise ArchiveError {
  self.require_active()
  self.state = Busy
  errdefer {
    self.state = Failed
  }
  self.finish_inner()
  self.state = Finished
}

///|
/// In-memory convenience. Use Writer directly for range-friendly large files;
/// this function intentionally materializes the complete archive byte string.
pub fn pack(
  spec : Spec,
  codec : Codec,
  tile_at : (TileInfo) -> (Array[Int32], Array[Bool]) raise ArchiveError,
  limits~ : Limits = Limits::default(),
  verify_on_write~ : Bool = true,
) -> Bytes raise ArchiveError {
  let output : Array[Byte] = []
  let writer = Writer::new(
    spec,
    codec,
    bytes => {
      guard bytes.length() <= 2147483647 - output.length() else {
        raise Limit("materialized archive exceeds addressable byte array")
      }
      for byte in bytes {
        output.push(byte)
      }
    },
    limits~,
    verify_on_write~,
  )
  for index in 0..<spec.tile_count() {
    let (values, valid) = tile_at(spec.tile_info(index))
    writer.push(values, valid)
  }
  writer.finish()
  Bytes::from_array(output)
}
