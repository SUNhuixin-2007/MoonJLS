// SPDX-License-Identifier: BSD-3-Clause

///|
/// Signed last minus first reconstructed value and inclusive bounds on the
/// corresponding source difference. A positive lower bound certifies an
/// increase. A negative upper bound certifies a decrease. When zero belongs
/// to [lower, upper], the endpoint error budget alone cannot prove a change.
pub struct TemporalChange {
  delta : Int32
  lower : Int32
  upper : Int32
}

///|
/// Statistics for the same rectangle in a strictly increasing frame list.
/// Pixel p = y * width + x indexes counts and the absolute first/last valid
/// frame IDs (-1 when absent). Index p * channels + c addresses each band.
/// When counts[p] is zero, the sum is zero and the remaining sample fields
/// contain NoData. A valid measurement may itself equal NoData.
/// All statistics are over reconstructed samples. The arrays belong to this
/// result; no source tile, frame stack or caller-supplied frame list is kept.
pub struct TemporalBlock {
  width : Int32
  height : Int32
  channels : Int32
  near : Int32
  maximum_value : Int32
  counts : Array[Int32]
  first_frames : Array[Int32]
  last_frames : Array[Int32]
  minimum : Array[Int32]
  maximum : Array[Int32]
  sums : Array[UInt64]
  first_values : Array[Int32]
  last_values : Array[Int32]
  stats : ReadStats
}

///|
/// No difference is reported for fewer than two valid observations. Bounds
/// assume that each valid sample respected the archive's declared NEAR.
/// Clamp endpoints individually to [0, MAXVAL] before subtraction; using
/// delta +/- 2*NEAR alone would overstate uncertainty at the domain edges.
pub fn TemporalBlock::change(
  self : TemporalBlock,
  pixel : Int32,
  channel : Int32,
) -> TemporalChange? raise ArchiveError {
  guard pixel >= 0 &&
    pixel < self.width * self.height &&
    channel >= 0 &&
    channel < self.channels else {
    raise Invalid("temporal pixel or channel outside the block")
  }
  let i = pixel * self.channels + channel
  // Public result arrays can be resized by their owner after delivery.
  guard pixel < self.counts.length() &&
    i < self.first_values.length() &&
    i < self.last_values.length() else {
    raise Invalid("temporal observation arrays were shortened")
  }
  if self.counts[pixel] < 2 {
    return None
  }
  let a = self.first_values[i]
  let b = self.last_values[i]
  let high = self.maximum_value
  guard a >= 0 && a <= high && b >= 0 && b <= high else {
    raise Invalid("temporal endpoint outside the coding domain")
  }
  let n = self.near
  Some({
    delta: b - a,
    lower: (b - n).max(0) - (a + n).min(high),
    upper: (b + n).min(high) - (a - n).max(0),
  })
}

///|
priv struct TemporalGrid {
  frames : Array[Int32]
  region : Region
  start : Int32
  columns : Int32
  stride : Int32
  per_frame : Int32
  count : Int32
}

///|
/// Geometry is identical for every frame. The first frame's index gives
/// the clipped extent even when that spatial tile is entirely missing.
fn Reader::temporal_part(
  self : Reader,
  plan : TemporalGrid,
  ordinal : Int32,
) -> (Int32, Region) {
  let n = plan.start +
    ordinal / plan.columns * plan.stride +
    ordinal % plan.columns
  let e = self.entries[n]
  let r = plan.region
  let x = r.x.max(e.x)
  let y = r.y.max(e.y)
  (
    n,
    {
      x,
      y,
      width: (r.x + r.width).min(e.x + e.width) - x,
      height: (r.y + r.height).min(e.y + e.height) - y,
    },
  )
}

///|
fn Reader::check_temporal_output(
  self : Reader,
  region : Region,
) -> Unit raise ArchiveError {
  // 3 Int32 fields per pixel, 4 Int32 and one UInt64 per channel.
  let slots = 3 + 6 * self.spec.channels
  guard region.width <= self.limits.max_output_samples / slots / region.height else {
    raise Limit("temporal result exceeds output storage budget")
  }
}

///|
fn Reader::temporal_grid(
  self : Reader,
  frames : Array[Int32],
  region : Region,
  streaming : Bool,
) -> TemporalGrid raise ArchiveError {
  let spec = self.spec
  region.validate(spec)
  guard !frames.is_empty() else {
    raise Invalid("a temporal query requires at least one frame")
  }
  let left = region.x / spec.tile_width
  let top = region.y / spec.tile_height
  let columns = (region.x + region.width - 1) / spec.tile_width - left + 1
  let rows = (region.y + region.height - 1) / spec.tile_height - top + 1
  guard columns <= self.limits.max_query_tiles / rows / frames.length() else {
    raise Limit("temporal query exceeds aggregate tile budget")
  }
  let mut previous = -1
  for frame in frames {
    guard frame > previous && frame < spec.frames else {
      raise Invalid("temporal frames must be in range and strictly increasing")
    }
    previous = frame
  }
  if !streaming {
    self.check_temporal_output(region)
  }
  let stride = spec.tile_columns()
  let plan : TemporalGrid = {
    frames: frames.copy(),
    region,
    start: top * stride + left,
    columns,
    stride,
    per_frame: stride * spec.tile_rows(),
    count: columns * rows,
  }
  // Never allocate an array proportional to frames * intersections. Deduct
  // complete decoded tiles (including crop margins) before the first read.
  let mut remaining = self.limits.max_query_work_samples
  for i in 0..<plan.count {
    let (base, part) = self.temporal_part(plan, i)
    if streaming {
      self.check_temporal_output(part)
    }
    for frame in plan.frames {
      let entry = self.entries[base + frame * plan.per_frame]
      if entry.mask_kind != 3 {
        let cost = entry.sample_count.to_uint64()
        guard cost <= remaining else {
          raise Limit("temporal query exceeds aggregate decode work budget")
        }
        remaining -= cost
      }
    }
  }
  plan
}

///|
fn TemporalBlock::empty(spec : Spec, region : Region) -> TemporalBlock {
  let pixels = region.width * region.height
  let n = pixels * spec.channels
  {
    width: region.width,
    height: region.height,
    channels: spec.channels,
    near: spec.near,
    maximum_value: spec.maximum,
    counts: Array::make(pixels, 0),
    first_frames: Array::make(pixels, -1),
    last_frames: Array::make(pixels, -1),
    minimum: Array::make(n, spec.nodata),
    maximum: Array::make(n, spec.nodata),
    sums: Array::make(n, 0UL),
    first_values: Array::make(n, spec.nodata),
    last_values: Array::make(n, spec.nodata),
    stats: archive_empty_stats(),
  }
}

///|
/// Fold the intersection directly into the destination. Values and mask are
/// borrowed only until the next codec call. Counts fit the validated frame
/// count; a channel sum is at most Int32.MAX * 65535, safely below UInt64.MAX.
fn TemporalBlock::observe(
  self : TemporalBlock,
  target : Region,
  part : Region,
  tile : Entry,
  values : Array[Int32],
  valid : Array[Bool],
) -> Unit {
  for row in 0..<part.height {
    let src = (part.y - tile.y + row) * tile.width + (part.x - tile.x)
    let dst = (part.y - target.y + row) * self.width + (part.x - target.x)
    for col in 0..<part.width {
      if !valid[src + col] {
        continue
      }
      let p = dst + col
      let first = self.counts[p] == 0
      if first {
        self.first_frames[p] = tile.frame
      }
      self.last_frames[p] = tile.frame
      self.counts[p] += 1
      for c in 0..<self.channels {
        let v = values[(src + col) * self.channels + c]
        let k = p * self.channels + c
        if first {
          self.first_values[k] = v
          self.minimum[k] = v
          self.maximum[k] = v
        } else {
          self.minimum[k] = self.minimum[k].min(v)
          self.maximum[k] = self.maximum[k].max(v)
        }
        self.last_values[k] = v
        self.sums[k] += v.to_uint64()
      }
    }
  }
}

///|
fn Reader::fold_temporal_part(
  self : Reader,
  plan : TemporalGrid,
  base : Int32,
  part : Region,
  target : Region,
  output : TemporalBlock,
  codec : Codec,
) -> ReadStats raise ArchiveError {
  let mut stats = archive_empty_stats()
  for frame in plan.frames {
    let index = base + frame * plan.per_frame
    let entry = self.entries[index]
    if entry.mask_kind == 3 {
      stats = { ..stats, tiles_selected: stats.tiles_selected + 1, }
      continue
    }
    let (values, valid, cost) = self.load_tile(index, codec)
    output.observe(target, part, entry, values, valid)
    stats = archive_add_stats(stats, cost)
  }
  stats
}

///|
/// Reduce selected frames at each spatial position, decoding one tile at a
/// time. Frames must be nonempty, strictly increasing and zero-based. Missing
/// observations never enter the extrema, sums or endpoints. The entire list
/// shares max_query_tiles and max_query_work_samples. max_output_samples
/// counts 3 + 6 * channels logical 32-bit slots per output pixel.
pub fn Reader::temporal_region(
  self : Reader,
  frames : Array[Int32],
  region : Region,
  codec : Codec,
) -> TemporalBlock raise ArchiveError {
  let plan = self.temporal_grid(frames, region, false)
  let output = TemporalBlock::empty(self.spec, region)
  let mut stats = archive_empty_stats()
  for i in 0..<plan.count {
    let (base, part) = self.temporal_part(plan, i)
    let cost = self.fold_temporal_part(plan, base, part, region, output, codec)
    stats = archive_add_stats(stats, cost)
  }
  { ..output, stats, }
}

///|
/// Deliver independently owned temporal results in spatial tile order. Each
/// visit receives absolute image coordinates and all selected frames have
/// already been reduced for that intersection. Only the output storage bound
/// is per intersection. Tile and work limits cover the entire query, even if
/// the visitor stops early. output_samples counts delivered pixels * channels.
/// Returning false stops after the current visit. A read or visitor error
/// propagates immediately; previously delivered intersections remain visible.
pub fn Reader::stream_temporal_region(
  self : Reader,
  frames : Array[Int32],
  region : Region,
  codec : Codec,
  visit : (Region, TemporalBlock) -> Bool raise ArchiveError,
) -> StreamResult raise ArchiveError {
  let plan = self.temporal_grid(frames, region, true)
  let mut stats = archive_empty_stats()
  let mut output_samples = 0UL
  for i in 0..<plan.count {
    let (base, part) = self.temporal_part(plan, i)
    let block = TemporalBlock::empty(self.spec, part)
    let cost = self.fold_temporal_part(plan, base, part, part, block, codec)
    stats = archive_add_stats(stats, cost)
    output_samples += block.sums.length().to_uint64()
    if !visit(part, { ..block, stats: cost, }) {
      return { completed: i + 1 == plan.count, stats, output_samples, }
    }
  }
  { completed: true, stats, output_samples, }
}
