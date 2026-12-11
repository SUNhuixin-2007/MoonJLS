// SPDX-License-Identifier: BSD-3-Clause

///|
/// The new geometry, actual payload I/O excluding Reader::open, and the total
/// archive size including framing, metadata, index and footer.
pub(all) struct SubsetResult {
  spec : Spec
  stats : ReadStats
  written_bytes : UInt64
}

///|
/// Plan using only the checked index. Freeze the source ordinals before any
/// callback can mutate the caller's frame list. No frame-sized product is
/// needed, even if the image has more pixels than fit in an array.
fn Reader::plan_subset(
  self : Reader,
  frames : Array[Int32],
  area : Region,
  metadata : Bytes,
) -> (Spec, Array[Int32], UInt64) raise ArchiveError {
  let src = self.spec
  guard !frames.is_empty() && frames.length() <= src.frames else {
    raise Invalid("a subset requires a nonempty selection of distinct frames")
  }
  area.validate(src)
  let right = area.x + area.width
  let bottom = area.y + area.height
  guard area.x % src.tile_width == 0 &&
    area.y % src.tile_height == 0 &&
    (right == src.width || right % src.tile_width == 0) &&
    (bottom == src.height || bottom % src.tile_height == 0) else {
    raise Invalid("subset must follow tile boundaries or the actual image edge")
  }
  let spec = {
    ..src,
    width: area.width,
    height: area.height,
    frames: frames.length(),
    metadata,
  }
  spec.validate(limits=self.limits)
  let count = spec.tile_count()
  guard count <= self.limits.max_query_tiles else {
    raise Limit("subset exceeds tile query budget")
  }
  let stride = src.tile_columns()
  let rows = src.tile_rows()
  let left = area.x / src.tile_width
  let top = area.y / src.tile_height
  let width = spec.tile_columns()
  let height = spec.tile_rows()
  let mut size = 108UL +
    metadata.length().to_uint64() +
    count.to_uint64() * 56UL
  let mut work = self.limits.max_query_work_samples
  let seen : Map[Int32, Bool] = Map([])
  let indices : Array[Int32] = []
  for frame in frames {
    guard frame >= 0 && frame < src.frames else {
      raise Invalid("subset frame is outside the archive")
    }
    guard seen.get(frame) is None else {
      raise Invalid("duplicate subset frame")
    }
    seen[frame] = true
    for y in 0..<height {
      // Source tile_count() was checked before opening the index.
      let first = (frame * rows + top + y) * stride + left
      for x in 0..<width {
        let index = first + x
        let entry = self.entries[index]
        let length = entry.jls_length.to_uint64() +
          entry.mask_length.to_uint64()
        guard length <= self.limits.max_archive_bytes - size else {
          raise Limit("subset exceeds archive byte budget")
        }
        size += length
        if entry.mask_length > 0 {
          let pixels = entry.width.to_uint64() * entry.height.to_uint64()
          guard pixels <= work else {
            raise Limit("subset mask validation exceeds sample-work budget")
          }
          work -= pixels
        }
        indices.push(index)
      }
    }
  }
  (spec, indices, size)
}

///|
/// Reader::open already checked the combined length against max_tile_bytes
/// and validated the uniform mask and empty-tile invariants. Read both parts
/// together so a bad mask cannot leave its image in the output.
fn Reader::subset_payload(
  self : Reader,
  entry : Entry,
) -> Bytes raise ArchiveError {
  let payload = archive_read_exact(
    self.source,
    entry.offset,
    entry.jls_length + entry.mask_length,
  )
  let image = if entry.mask_length == 0 {
    payload
  } else {
    payload[:entry.jls_length].to_owned()
  }
  guard crc32(image) == entry.jls_crc else {
    raise Integrity("JPEG-LS tile CRC32 differs")
  }
  if entry.mask_length > 0 {
    let mask = payload[entry.jls_length:].to_owned()
    guard crc32(mask) == entry.mask_crc else {
      raise Integrity("NoData mask CRC32 differs")
    }
    // Share all packed-padding and canonical RLE checks with read_region.
    ignore(
      decode_mask(
        entry.mask_kind,
        mask,
        entry.width * entry.height,
        self.limits,
      ),
    )
  }
  payload
}

///|
/// Stream a new MJLSAR01 archive in the given order of distinct zero-based
/// frames. The optional rectangle is shared by all frames. Its edges must be
/// tile boundaries or the actual image edges. Omitted metadata is cleared:
/// pass metadata=self.spec().metadata only if it still describes the subset.
///
/// JPEG-LS and mask bytes are copied exactly, including for NEAR > 0. The
/// checked index, payload CRCs and mask structure are verified. JPEG-LS
/// entropy and reconstructed samples require separate verify(codec).
///
/// Preflight bounds selected tiles, index, metadata and total archive bytes
/// before any payload read or sink call. Each mixed mask costs one unit per
/// pixel from max_query_work_samples. No output sample array is materialized,
/// so max_output_samples does not apply. Each nonempty tile takes one read.
/// A read, integrity or sink error aborts immediately. The host must discard
/// partial output and keep the input source stable until this call returns.
pub fn Reader::copy_subset(
  self : Reader,
  frames : Array[Int32],
  sink : (Bytes) -> Unit raise ArchiveError,
  region? : Region,
  metadata~ : Bytes = b"",
) -> SubsetResult raise ArchiveError {
  let area = match region {
    Some(r) => r
    None => { x: 0, y: 0, width: self.spec.width, height: self.spec.height, }
  }
  let (spec, indices, size) = self.plan_subset(frames, area, metadata)
  let per_frame = spec.tile_columns() * spec.tile_rows()
  sink(write_header(spec))
  sink(encode_u32(crc32(metadata)))
  if !metadata.is_empty() {
    sink(metadata)
  }
  let body = 68UL + metadata.length().to_uint64()
  let mut offset = body
  let mut reads = 0
  let index : Array[Byte] = []
  for i, ordinal in indices {
    let entry = self.entries[ordinal]
    let relocated = {
      ..entry,
      offset,
      frame: i / per_frame,
      x: entry.x - area.x,
      y: entry.y - area.y,
    }
    if entry.mask_kind != 3 {
      let payload = self.subset_payload(entry)
      sink(payload)
      offset += payload.length().to_uint64()
      reads += 1
    }
    for byte in write_entry(relocated) {
      index.push(byte)
    }
  }
  let data = Bytes::from_array(index)
  let footer = write_footer(offset, indices.length(), crc32(data))
  sink(data)
  sink(footer)
  {
    spec,
    stats: {
      range_reads: reads,
      tiles_selected: indices.length(),
      tiles_decoded: 0,
      compressed_bytes: offset - body,
      decoded_samples: 0UL,
    },
    written_bytes: size,
  }
}
