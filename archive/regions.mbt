// SPDX-License-Identifier: BSD-3-Clause

///|
/// A rectangle in one frame. Rectangles may overlap or repeat in a batch.
pub(all) struct RegionRequest {
  frame : Int32
  region : Region
}

///|
/// Blocks follow request order. Each block reports what it would cost alone.
/// Only the top-level stats count actual I/O and decodes after sharing tiles.
pub(all) struct RegionBatch {
  blocks : Array[Block]
  stats : ReadStats
}

///|
priv struct RegionSchedule {
  indices : Array[Int32]
  recipients : Map[Int32, Array[Int32]]
}

///|
/// Bound the number of tile-to-output links before coalescing. Bounding only
/// unique tiles would allow a repeated tiny ROI to grow the plan unchecked.
fn Reader::schedule_regions(
  self : Reader,
  requests : Array[RegionRequest],
) -> RegionSchedule raise ArchiveError {
  guard !requests.is_empty() else {
    raise Invalid("a region batch cannot be empty")
  }
  let mut links = self.limits.max_query_tiles
  guard requests.length() <= links else {
    raise Limit("region batch exceeds the tile intersection budget")
  }
  let mut outputs = self.limits.max_output_samples
  let mut work = self.limits.max_query_work_samples
  let recipients : Map[Int32, Array[Int32]] = Map([])
  let indices : Array[Int32] = []
  for slot, request in requests {
    let r = request.region
    let selected = self.plan_indices(request.frame, r)
    // plan_indices has already established that this product fits Int32.
    let count = r.width * r.height * self.spec.channels
    guard count <= outputs else {
      raise Limit("region batch exceeds the total output sample budget")
    }
    outputs -= count
    guard selected.length() <= links else {
      raise Limit("region batch exceeds the tile intersection budget")
    }
    links -= selected.length()
    for index in selected {
      match recipients.get(index) {
        Some(slots) => slots.push(slot)
        None => {
          let entry = self.entries[index]
          if entry.mask_kind != 3 {
            let samples = entry.sample_count.to_uint64()
            guard samples <= work else {
              raise Limit("region batch exceeds the unique decode work budget")
            }
            work -= samples
          }
          indices.push(index)
          recipients[index] = [slot]
        }
      }
    }
  }
  // Canonical indices are ordered by frame and by offset within each frame.
  indices.sort()
  { indices, recipients, }
}

///|
/// Return the canonical union of tiles without reading any payload. A missing
/// tile is included with zero length so the host need not prefetch its bytes.
pub fn Reader::plan_regions(
  self : Reader,
  requests : Array[RegionRequest],
) -> Array[Entry] raise ArchiveError {
  self.schedule_regions(requests).indices.map(index => self.entries[index])
}

///|
/// Check the entire batch before any payload I/O. Decode each selected tile
/// once, scatter its pixels to all interested outputs, then discard the tile.
/// No decoded samples or cached failures survive into the next request.
pub fn Reader::read_regions(
  self : Reader,
  requests : Array[RegionRequest],
  codec : Codec,
) -> RegionBatch raise ArchiveError {
  self.read_scheduled(requests, codec, self.schedule_regions(requests))
}

///|
/// The logical and coalesced paths share the same checked schedule, ordering,
/// integrity checks, scatter and per-output accounting.
fn Reader::read_scheduled(
  self : Reader,
  requests : Array[RegionRequest],
  codec : Codec,
  plan : RegionSchedule,
) -> RegionBatch raise ArchiveError {
  // A Source or Codec callback may change the caller's array during I/O.
  let snapshot = requests.copy()
  let channels = self.spec.channels
  let blocks : Array[Block] = snapshot.map(request => {
    let r = request.region
    let pixels = r.width * r.height
    {
      width: r.width,
      height: r.height,
      channels,
      values: Array::make(pixels * channels, self.spec.nodata),
      valid: Array::make(pixels, false),
      stats: archive_empty_stats(),
    }
  })
  let mut stats = archive_empty_stats()
  for index in plan.indices {
    let entry = self.entries[index]
    let (samples, validity, cost) = if entry.mask_kind == 3 {
      ([], [], { ..archive_empty_stats(), tiles_selected: 1, })
    } else {
      self.load_tile(index, codec)
    }
    stats = archive_add_stats(stats, cost)
    for slot in plan.recipients[index] {
      let block = blocks[slot]
      if entry.mask_kind != 3 {
        archive_copy_overlap(
          entry,
          snapshot[slot].region,
          channels,
          samples,
          validity,
          block.values,
          block.valid,
        )
      }
      blocks[slot] = { ..block, stats: archive_add_stats(block.stats, cost), }
    }
  }
  { blocks, stats, }
}
