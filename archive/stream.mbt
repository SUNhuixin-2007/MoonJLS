// SPDX-License-Identifier: BSD-3-Clause

///|
/// Counts delivered intersections, including the one that requested a stop.
/// Only the compressed payload and decode work are counted, not Reader::open.
/// output_samples includes all channels, including samples filled with NoData.
pub(all) struct StreamResult {
  completed : Bool
  stats : ReadStats
  output_samples : UInt64
}

///|
/// Visit each tile intersection in row-major tile order. The rectangle is in
/// absolute frame coordinates. The block owns its samples and validity mask.
/// Return true to continue, or false to stop without reading the next tile.
/// completed means every intersection was delivered, even if the last visit
/// returned false.
///
/// Before payload I/O, check max_query_tiles and max_query_work_samples for
/// the whole request and max_output_samples for each individual block.
/// No full ROI or list of selected tiles is allocated. The visitor may retain
/// blocks at its own expense. A source, codec, integrity or visitor error
/// aborts immediately and propagates to the caller. Already delivered blocks
/// cannot be rolled back, so stage external writes if atomicity is required.
pub fn Reader::stream_region(
  self : Reader,
  frame : Int32,
  region : Region,
  codec : Codec,
  visit : (Region, Block) -> Bool raise ArchiveError,
) -> StreamResult raise ArchiveError {
  self.walk_region(frame, region, codec, None, visit)
}

///|
/// A reduction may count a wholly missing rectangle by area. Public visitors
/// still receive a complete, independently owned NoData block in that case.
fn Reader::walk_region(
  self : Reader,
  frame : Int32,
  region : Region,
  codec : Codec,
  on_missing : ((Region) -> Unit)?,
  visit : (Region, Block) -> Bool raise ArchiveError,
) -> StreamResult raise ArchiveError {
  let spec = self.spec
  guard frame >= 0 && frame < spec.frames else {
    raise Invalid("requested frame is outside the archive")
  }
  region.validate(spec)
  let left = region.x / spec.tile_width
  let top = region.y / spec.tile_height
  let end_x = region.x + region.width
  let end_y = region.y + region.height
  let columns = (end_x - 1) / spec.tile_width - left + 1
  let rows = (end_y - 1) / spec.tile_height - top + 1
  guard columns <= self.limits.max_query_tiles / rows else {
    raise Limit("stream exceeds tile query budget")
  }
  // The validated index bounds every ordinal. Never multiply the full
  // region dimensions, which may exceed the range of an array index.
  let count = columns * rows
  let stride = spec.tile_columns()
  let first = (frame * spec.tile_rows() + top) * stride + left
  let intersection = (i : Int32) => {
    let entry = self.entries[first + i / columns * stride + i % columns]
    let x = region.x.max(entry.x)
    let y = region.y.max(entry.y)
    let clipped : Region = {
      x,
      y,
      width: end_x.min(entry.x + entry.width) - x,
      height: end_y.min(entry.y + entry.height) - y,
    }
    (entry, clipped)
  }
  let mut work = self.limits.max_query_work_samples
  for i in 0..<count {
    let (entry, part) = intersection(i)
    guard part.width <=
      self.limits.max_output_samples / spec.channels / part.height else {
      raise Limit("stream intersection exceeds output sample budget")
    }
    if entry.mask_kind != 3 {
      guard entry.sample_count.to_uint64() <= work else {
        raise Limit("stream exceeds decoded sample-work budget")
      }
      work -= entry.sample_count.to_uint64()
    }
  }
  let mut stats = archive_empty_stats()
  let mut output_samples = 0UL
  for i in 0..<count {
    let (entry, part) = intersection(i)
    if entry.mask_kind == 3 && on_missing is Some(count_missing) {
      count_missing(part)
      stats = { ..stats, tiles_selected: stats.tiles_selected + 1, }
      output_samples += part.width.to_uint64() *
        part.height.to_uint64() *
        spec.channels.to_uint64()
      continue
    }
    // A clipped request touches exactly one tile. Use the same checked
    // decode, mask restoration and crop path as a standalone read.
    let block = self.read_region(frame, part, codec)
    stats = archive_add_stats(stats, block.stats)
    output_samples += block.values.length().to_uint64()
    if !visit(part, block) {
      break
    }
  }
  { completed: stats.tiles_selected == count, stats, output_samples, }
}
