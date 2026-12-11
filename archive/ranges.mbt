// SPDX-License-Identifier: BSD-3-Clause

///|
/// Bound each physical source request and the number of planned requests.
/// Crossing an unselected gap requires both gap and total overread budgets.
/// The default combines only strictly contiguous data.
pub(all) struct RangePolicy {
  max_range_bytes : Int32
  max_gap_bytes : Int32
  max_overread_bytes : UInt64
  max_ranges : Int32
}

///|
pub fn RangePolicy::default() -> RangePolicy {
  {
    max_range_bytes: 1048576,
    max_gap_bytes: 0,
    max_overread_bytes: 0UL,
    max_ranges: 16384,
  }
}

///|
/// A half-open source interval [offset, offset + length). Each length is
/// positive and fits the Source.read API even when the archive exceeds 4 GiB.
pub(all) struct ReadRange {
  offset : UInt64
  length : Int32
}

///|
/// Ordered, disjoint physical payload reads, excluding the cost of Reader::open.
/// payload_bytes counts selected tiles once, including their masks.
/// fetched_bytes = payload_bytes + overread_bytes. Gap contents are ignored.
pub(all) struct RangePlan {
  ranges : Array[ReadRange]
  payload_bytes : UInt64
  fetched_bytes : UInt64
  overread_bytes : UInt64
}

///|
/// Block and aggregate stats have the same logical costs as read_regions.
/// On success plan.ranges.length() is the actual number of Source.read calls
/// and plan.fetched_bytes is the actual transferred byte count.
pub(all) struct RangeBatch {
  blocks : Array[Block]
  stats : ReadStats
  plan : RangePlan
}

///|
/// Append one nonempty contiguous run of selected payloads. Bridging a gap
/// must save a request: the free space after the gap must hold at least the
/// last (possibly partial) chunk of the new run. This keeps a small byte cap
/// from causing speculative overread with no reduction in source calls.
fn archive_append_run(
  ranges : Array[ReadRange],
  start : UInt64,
  length : UInt64,
  policy : RangePolicy,
  budget : UInt64,
) -> UInt64 raise ArchiveError {
  let cap = policy.max_range_bytes.to_uint64()
  let mut offset = start
  let mut left = length
  let mut extra = 0UL
  if !ranges.is_empty() {
    let last = ranges.length() - 1
    let prev = ranges[last]
    let gap = start - (prev.offset + prev.length.to_uint64())
    let room = cap - prev.length.to_uint64()
    let tail = (length - 1UL) % cap + 1UL
    if gap <= policy.max_gap_bytes.to_uint64() &&
      gap <= budget &&
      gap < room &&
      tail <= room - gap {
      let take = if left < room - gap { left } else { room - gap }
      ranges[last] = { ..prev, length: prev.length + (gap + take).to_int(), }
      offset += take
      left -= take
      extra = gap
    }
  }
  // Count before allocating. A one-byte policy on a large tile must fail
  // without constructing millions of descriptors or touching the source.
  if left > 0UL {
    let needed = (left - 1UL) / cap + 1UL
    guard needed <= (policy.max_ranges - ranges.length()).to_uint64() else {
      raise Limit("coalesced read exceeds physical range count budget")
    }
  }
  while left > 0UL {
    let take = if left < cap { left } else { cap }
    ranges.push({ offset, length: take.to_int(), })
    offset += take
    left -= take
  }
  extra
}

///|
/// The checked archive index guarantees contiguous, ordered payloads within
/// the source. Canonical selected indices therefore yield monotone offsets.
/// Accumulate entire runs in UInt64 before splitting them at the host cap.
fn Reader::schedule_ranges(
  self : Reader,
  schedule : RegionSchedule,
  policy : RangePolicy,
) -> RangePlan raise ArchiveError {
  guard policy.max_range_bytes > 0 &&
    policy.max_ranges > 0 &&
    policy.max_gap_bytes >= 0 else {
    raise Invalid("invalid physical range size, count or gap budget")
  }
  let ranges : Array[ReadRange] = []
  let mut payload_bytes = 0UL
  let mut overread_bytes = 0UL
  let mut start = 0UL
  let mut length = 0UL
  for index in schedule.indices {
    let entry = self.entries[index]
    let size = entry.jls_length.to_uint64() + entry.mask_length.to_uint64()
    if size == 0UL {
      continue
    }
    if length > 0UL && start + length != entry.offset {
      overread_bytes += archive_append_run(
        ranges,
        start,
        length,
        policy,
        policy.max_overread_bytes - overread_bytes,
      )
      length = 0UL
    }
    if length == 0UL {
      start = entry.offset
    }
    length += size
    payload_bytes += size
  }
  if length > 0UL {
    overread_bytes += archive_append_run(
      ranges,
      start,
      length,
      policy,
      policy.max_overread_bytes - overread_bytes,
    )
  }
  {
    ranges,
    payload_bytes,
    fetched_bytes: payload_bytes + overread_bytes,
    overread_bytes,
  }
}

///|
/// Plan an entire multi-frame batch without fetching payloads. Limits on
/// aggregate outputs, tile intersections and unique decode work apply first.
/// Adjacent bytes may cross tile, mask and frame boundaries. Optional gaps
/// are considered greedily in source order; this is not a global optimizer.
/// A returned plan is independent of the reader and may be used by an async
/// host to prefetch the exact intervals for an immutable source.
pub fn Reader::plan_ranges(
  self : Reader,
  requests : Array[RegionRequest],
  policy~ : RangePolicy = RangePolicy::default(),
) -> RangePlan raise ArchiveError {
  self.schedule_ranges(self.schedule_regions(requests), policy)
}

///|
/// A single forward-only cursor per batch. The tile decoder still requests
/// individual JLS and mask fields, so all existing integrity checks apply.
priv struct RangeCursor {
  source : Source
  ranges : Array[ReadRange]
  mut next : Int32
  mut start : UInt64
  mut data : Bytes
}

///|
/// Return an in-buffer index only after bounding the UInt64 difference.
/// Every new physical range starts exactly at a requested payload byte.
fn RangeCursor::locate(
  self : RangeCursor,
  offset : UInt64,
) -> Int32 raise ArchiveError {
  if offset >= self.start &&
    offset - self.start < self.data.length().to_uint64() {
    return (offset - self.start).to_int()
  }
  guard self.next < self.ranges.length() &&
    self.ranges[self.next].offset == offset else {
    raise Invalid("coalesced read disagrees with the selected payload order")
  }
  let span = self.ranges[self.next]
  self.data = b""
  self.data = archive_read_exact(self.source, span.offset, span.length)
  self.start = span.offset
  self.next += 1
  0
}

///|
/// Most fields fit in one range. Only a field crossing a physical boundary
/// needs a stitching buffer, bounded by the checked max_tile_bytes limit.
fn RangeCursor::read(
  self : RangeCursor,
  offset : UInt64,
  length : Int32,
) -> Bytes raise ArchiveError {
  let mut at = self.locate(offset)
  if length <= self.data.length() - at {
    if at == 0 && length == self.data.length() {
      return self.data
    }
    return self.data[at:at + length].to_owned()
  }
  let buffer : FixedArray[Byte] = FixedArray::make(length, 0)
  let mut written = 0
  while written < length {
    let count = (length - written).min(self.data.length() - at)
    buffer.blit_from_bytes(written, self.data, at, count)
    written += count
    if written < length {
      at = self.locate(offset + written.to_uint64())
    }
  }
  Bytes::from_array(buffer[:])
}

///|
/// Read the preflighted physical plan lazily. No table of payload bytes or
/// decoded tiles is retained. A short range, CRC mismatch or codec failure
/// stops the batch and is never cached. Bytes inside skipped gaps are not
/// decoded or verified; use Reader::verify to check the complete archive.
pub fn Reader::read_regions_coalesced(
  self : Reader,
  requests : Array[RegionRequest],
  codec : Codec,
  policy~ : RangePolicy = RangePolicy::default(),
) -> RangeBatch raise ArchiveError {
  let schedule = self.schedule_regions(requests)
  let plan = self.schedule_ranges(schedule, policy)
  let cursor : RangeCursor = {
    source: self.source,
    ranges: plan.ranges,
    next: 0,
    start: 0UL,
    data: b"",
  }
  let source : Source = {
    size: self.source.size,
    read: (offset, length) => cursor.read(offset, length),
  }
  let reader = { ..self, source, }
  let batch = reader.read_scheduled(requests, codec, schedule)
  guard cursor.next == plan.ranges.length() &&
    batch.stats.compressed_bytes == plan.payload_bytes else {
    raise Invalid("coalesced plan was not fully consumed")
  }
  { blocks: batch.blocks, stats: batch.stats, plan, }
}
