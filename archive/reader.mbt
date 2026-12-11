// Indexed range reads and bounded tile reconstruction.
// SPDX-License-Identifier: BSD-3-Clause

///|
pub struct Reader {
  source : Source
  spec : Spec
  // A read-only field would still expose a mutable array to other packages.
  priv entries : Array[Entry]
  limits : Limits
  opened : ReadStats
}

///|
fn archive_read_exact(
  source : Source,
  offset : UInt64,
  length : Int32,
) -> Bytes raise ArchiveError {
  guard length >= 0 &&
    offset <= source.size &&
    length.to_uint64() <= source.size - offset else {
    raise Truncated("requested byte range exceeds source")
  }
  if length == 0 {
    return b""
  }
  let result = (source.read)(offset, length)
  guard result.length() == length else {
    raise Truncated("source returned a short range")
  }
  result
}

///|
fn archive_reader_u32(data : Bytes) -> UInt32 {
  (data[0].to_uint() << 24) |
  (data[1].to_uint() << 16) |
  (data[2].to_uint() << 8) |
  data[3].to_uint()
}

///|
fn archive_entry_shape(
  entry : Entry,
  info : TileInfo,
  limits : Limits,
) -> Unit raise ArchiveError {
  guard entry.width == info.width &&
    entry.height == info.height &&
    entry.frame == info.frame &&
    entry.x == info.x &&
    entry.y == info.y &&
    entry.sample_count == info.sample_count() else {
    raise Invalid("index entry geometry disagrees with canonical tile order")
  }
  guard entry.jls_length >= 0 && entry.mask_length >= 0 else {
    raise Invalid("negative tile payload length")
  }
  let bytes = entry.jls_length.to_uint64() + entry.mask_length.to_uint64()
  guard bytes <= limits.max_tile_bytes.to_uint64() else {
    raise Limit("tile payload exceeds compressed byte budget")
  }
  match entry.mask_kind {
    0 => {
      guard entry.jls_length > 0 &&
        entry.mask_length == 0 &&
        entry.mask_crc == 0U else {
        raise Invalid("all-valid tile has an invalid payload description")
      }
    }
    1 => {
      let pixels = info.pixel_count()
      guard entry.jls_length > 0 && entry.mask_length == 1 + (pixels - 1) / 8 else {
        raise Invalid("bit-packed mask length disagrees with tile geometry")
      }
    }
    2 => {
      guard entry.jls_length > 0 else {
        raise Invalid("RLE tile has an invalid payload description")
      }
      check_run_mask_size(entry.mask_length, info.pixel_count())
    }
    3 => {
      guard entry.jls_length == 0 &&
        entry.mask_length == 0 &&
        entry.jls_crc == 0U &&
        entry.mask_crc == 0U else {
        raise Invalid("all-missing tile must have no compressed payload")
      }
    }
    _ => raise Invalid("unknown mask encoding in index")
  }
}

///|
/// Opens only the checked header, metadata, footer and index. No tile payload is
/// read or decoded until a region is requested or verify() is called.
pub fn Reader::open(
  source : Source,
  limits~ : Limits = Limits::default(),
) -> Reader raise ArchiveError {
  limits.validate()
  guard source.size <= limits.max_archive_bytes else {
    raise Limit("archive source exceeds byte budget")
  }
  guard source.size >= 108UL else {
    raise Truncated("archive framing is incomplete")
  }
  let header = archive_read_exact(source, 0UL, 64)
  let (initial, metadata_length) = read_header(header, limits)
  let footer = archive_read_exact(source, source.size - 40UL, 40)
  let (index_offset, count, index_length, index_checksum) = read_footer(footer)
  let expected_count = initial.tile_count()
  guard count == expected_count && count > 0 else {
    raise Invalid("footer entry count disagrees with frame tiling")
  }
  guard count <= limits.max_tiles &&
    count <= limits.max_index_bytes / 56 &&
    index_length == count.to_uint64() * 56UL else {
    raise Limit("archive index exceeds budget or has an inconsistent length")
  }
  guard index_length <= source.size - 40UL &&
    index_offset == source.size - 40UL - index_length else {
    raise Invalid("index is not immediately before the final footer")
  }
  let body_start = 68UL + metadata_length.to_uint64()
  guard body_start <= index_offset else {
    raise Invalid("metadata overlaps the index")
  }
  let metadata_checksum = archive_reader_u32(
    archive_read_exact(source, 64UL, 4),
  )
  let metadata = archive_read_exact(source, 68UL, metadata_length)
  guard crc32(metadata) == metadata_checksum else {
    raise Integrity("metadata CRC32 differs")
  }
  let spec = { ..initial, metadata, }
  spec.validate(limits~)
  let index = archive_read_exact(source, index_offset, index_length.to_int())
  guard crc32(index) == index_checksum else {
    raise Integrity("index CRC32 differs")
  }
  let entries : Array[Entry] = []
  let mut cursor = body_start
  for i in 0..<count {
    let entry = read_entry(index[i * 56:(i + 1) * 56].to_owned())
    archive_entry_shape(entry, spec.tile_info(i), limits)
    guard entry.offset == cursor else {
      raise Invalid("tile payload ranges are not contiguous in canonical order")
    }
    let length = entry.jls_length.to_uint64() + entry.mask_length.to_uint64()
    guard cursor <= index_offset && length <= index_offset - cursor else {
      raise Invalid("tile payload exceeds the body boundary")
    }
    cursor += length
    entries.push(entry)
  }
  guard cursor == index_offset else {
    raise Invalid("unindexed bytes precede the index")
  }
  {
    source,
    spec,
    entries,
    limits,
    opened: {
      range_reads: if metadata_length == 0 {
        4
      } else {
        5
      },
      tiles_decoded: 0,
      tiles_selected: 0,
      compressed_bytes: 108UL + metadata_length.to_uint64() + index_length,
      decoded_samples: 0UL,
    },
  }
}

///|
pub fn Reader::from_bytes(
  bytes : Bytes,
  limits~ : Limits = Limits::default(),
) -> Reader raise ArchiveError {
  let source : Source = {
    size: bytes.length().to_uint64(),
    read: (offset, length) => {
      guard offset <= bytes.length().to_uint64() &&
        length >= 0 &&
        length.to_uint64() <= bytes.length().to_uint64() - offset else {
        raise Truncated("byte source range exceeds archive")
      }
      let start = offset.to_int()
      bytes[start:start + length].to_owned()
    },
  }
  Reader::open(source, limits~)
}

///|
pub fn Reader::spec(self : Reader) -> Spec {
  self.spec
}

///|
/// Entry records contain only value fields, so copying the array prevents
/// consumers from changing the reader's index by replacing array elements.
pub fn Reader::entries(self : Reader) -> Array[Entry] {
  self.entries.copy()
}

///|
pub fn Reader::open_stats(self : Reader) -> ReadStats {
  self.opened
}

///|
fn Reader::load_tile(
  self : Reader,
  index : Int32,
  codec : Codec,
) -> (Array[Int32], Array[Bool], ReadStats) raise ArchiveError {
  let entry = self.entries[index]
  let info = self.spec.tile_info(index)
  let data = archive_read_exact(self.source, entry.offset, entry.jls_length)
  guard crc32(data) == entry.jls_crc else {
    raise Integrity("JPEG-LS tile CRC32 differs")
  }
  let mask_data = archive_read_exact(
    self.source,
    entry.offset + entry.jls_length.to_uint64(),
    entry.mask_length,
  )
  guard crc32(mask_data) == entry.mask_crc else {
    raise Integrity("NoData mask CRC32 differs")
  }
  let valid = decode_mask(
    entry.mask_kind,
    mask_data,
    info.pixel_count(),
    self.limits,
  )
  let values = (codec.decode)(info, data)
  guard values.length() == entry.sample_count else {
    raise Codec("decoded tile sample count disagrees with its index")
  }
  for value in values {
    guard value >= 0 && value <= info.maximum else {
      raise Codec("decoded sample is outside the declared coding domain")
    }
  }
  (
    values,
    valid,
    {
      range_reads: if entry.mask_length == 0 {
        1
      } else {
        2
      },
      tiles_decoded: 1,
      tiles_selected: 1,
      compressed_bytes: entry.jls_length.to_uint64() +
      entry.mask_length.to_uint64(),
      decoded_samples: entry.sample_count.to_uint64(),
    },
  )
}

///|
fn archive_add_stats(a : ReadStats, b : ReadStats) -> ReadStats {
  {
    range_reads: a.range_reads + b.range_reads,
    tiles_decoded: a.tiles_decoded + b.tiles_decoded,
    tiles_selected: a.tiles_selected + b.tiles_selected,
    compressed_bytes: a.compressed_bytes + b.compressed_bytes,
    decoded_samples: a.decoded_samples + b.decoded_samples,
  }
}

///|
fn archive_empty_stats() -> ReadStats {
  {
    range_reads: 0,
    tiles_decoded: 0,
    tiles_selected: 0,
    compressed_bytes: 0UL,
    decoded_samples: 0UL,
  }
}

///|
fn Reader::plan_indices(
  self : Reader,
  frame : Int32,
  region : Region,
) -> Array[Int32] raise ArchiveError {
  guard frame >= 0 && frame < self.spec.frames else {
    raise Invalid("requested frame is outside the archive")
  }
  region.validate(self.spec)
  guard region.width <=
    self.limits.max_output_samples / self.spec.channels / region.height else {
    raise Limit("requested region exceeds output sample budget")
  }
  let columns = self.spec.tile_columns()
  let rows = self.spec.tile_rows()
  let left = region.x / self.spec.tile_width
  let right = (region.x + region.width - 1) / self.spec.tile_width
  let top = region.y / self.spec.tile_height
  let bottom = (region.y + region.height - 1) / self.spec.tile_height
  guard right - left + 1 <= self.limits.max_query_tiles / (bottom - top + 1) else {
    raise Limit("requested region exceeds tile query budget")
  }
  let selected : Array[Int32] = []
  let mut work_remaining = self.limits.max_query_work_samples
  for ty in top..<=bottom {
    for tx in left..<=right {
      let index = frame * columns * rows + ty * columns + tx
      let entry = self.entries[index]
      if entry.mask_kind != 3 {
        guard entry.sample_count.to_uint64() <= work_remaining else {
          raise Limit("requested region exceeds decoded sample-work budget")
        }
        work_remaining -= entry.sample_count.to_uint64()
      }
      selected.push(index)
    }
  }
  selected
}

///|
/// Returns the exact payload ranges needed for a bounded region without reading
/// them. An asynchronous host may fetch these ranges into a cache before using
/// a synchronous Source. This method itself performs no network operation.
pub fn Reader::plan_region(
  self : Reader,
  frame : Int32,
  region : Region,
) -> Array[Entry] raise ArchiveError {
  self.plan_indices(frame, region).map(index => self.entries[index])
}

///|
/// Copy only the requested intersection. Invalid pixels keep the caller's
/// NoData initialization, including when a valid sample equals NoData.
fn archive_copy_overlap(
  entry : Entry,
  region : Region,
  channels : Int32,
  tile_values : Array[Int32],
  tile_valid : Array[Bool],
  values : Array[Int32],
  valid : Array[Bool],
) -> Unit {
  let x0 = region.x.max(entry.x)
  let y0 = region.y.max(entry.y)
  let x1 = (region.x + region.width).min(entry.x + entry.width)
  let y1 = (region.y + region.height).min(entry.y + entry.height)
  for y in y0..<y1 {
    for x in x0..<x1 {
      let input_pixel = (y - entry.y) * entry.width + (x - entry.x)
      let output_pixel = (y - region.y) * region.width + (x - region.x)
      if tile_valid[input_pixel] {
        valid[output_pixel] = true
        for c in 0..<channels {
          values[output_pixel * channels + c] = tile_values[input_pixel *
            channels +
            c]
        }
      }
    }
  }
}

///|
/// Reads and reconstructs only tiles intersecting one frame's requested region.
/// JPEG-LS prediction is resolved within each selected tile; no claim is made
/// that a sample can be sought independently inside a JPEG-LS tile.
pub fn Reader::read_region(
  self : Reader,
  frame : Int32,
  region : Region,
  codec : Codec,
) -> Block raise ArchiveError {
  let selected = self.plan_indices(frame, region)
  let pixels = region.width * region.height
  let values = Array::make(pixels * self.spec.channels, self.spec.nodata)
  let valid = Array::make(pixels, false)
  let mut stats = archive_empty_stats()
  for index in selected {
    let entry = self.entries[index]
    if entry.mask_kind == 3 {
      stats = { ..stats, tiles_selected: stats.tiles_selected + 1, }
      continue
    }
    let (tile_values, tile_valid, measured) = self.load_tile(index, codec)
    stats = archive_add_stats(stats, measured)
    archive_copy_overlap(
      entry,
      region,
      self.spec.channels,
      tile_values,
      tile_valid,
      values,
      valid,
    )
  }
  {
    width: region.width,
    height: region.height,
    channels: self.spec.channels,
    values,
    valid,
    stats,
  }
}

///|
/// Checks every payload and decodes each nonempty tile without allocating full
/// frames. Query tile and sample-work budgets also bound this explicit scan.
pub fn Reader::verify(
  self : Reader,
  codec : Codec,
) -> ReadStats raise ArchiveError {
  guard self.entries.length() <= self.limits.max_query_tiles else {
    raise Limit("full verification exceeds tile query budget")
  }
  let mut remaining = self.limits.max_query_work_samples
  for entry in self.entries {
    if entry.mask_kind != 3 {
      guard entry.sample_count.to_uint64() <= remaining else {
        raise Limit("full verification exceeds decoded sample-work budget")
      }
      remaining -= entry.sample_count.to_uint64()
    }
  }
  let mut stats = archive_empty_stats()
  for i in 0..<self.entries.length() {
    if self.entries[i].mask_kind == 3 {
      stats = { ..stats, tiles_selected: stats.tiles_selected + 1, }
    } else {
      let (_, _, measured) = self.load_tile(i, codec)
      stats = archive_add_stats(stats, measured)
    }
  }
  stats
}
