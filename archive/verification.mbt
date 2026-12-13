// SPDX-License-Identifier: BSD-3-Clause

///|
/// One successful verification interval [first, next) in canonical tile order.
/// The next call starts at next unless completed is true. completed means
/// that this interval reached the archive's end; it says nothing about earlier
/// calls. Only an uninterrupted sequence starting at zero covers the file.
pub(all) struct VerificationBatch {
  first : Int32
  next : Int32
  total : Int32
  stats : ReadStats
  completed : Bool
}

///|
/// Preserve the error class so callers can distinguish a damaged payload
/// from a deployment limit, a short source read or an unavailable codec.
fn Reader::verification_error(
  self : Reader,
  index : Int32,
  error : ArchiveError,
) -> ArchiveError {
  let e = self.entries[index]
  let location = "tile \{index} (frame=\{e.frame}, x=\{e.x}, y=\{e.y}): "
  match error {
    Invalid(message) => Invalid(location + message)
    Truncated(message) => Truncated(location + message)
    Integrity(message) => Integrity(location + message)
    Codec(message) => Codec(location + message)
    Limit(message) => Limit(location + message)
  }
}

///|
/// Preflight just the requested interval or the longest fitting prefix.
/// Splitting a batch is opt-in. Never turn a failed exact scan into success
/// for a shorter interval, even if its first tiles would fit.
fn Reader::verification_end(
  self : Reader,
  first : Int32,
  count : Int32?,
) -> Int32 raise ArchiveError {
  let total = self.entries.length()
  guard first >= 0 && first < total else {
    raise Invalid("first verification tile is outside the archive")
  }
  let cap = self.limits.max_query_tiles
  let length = match count {
    None => cap.min(total - first)
    Some(n) => {
      guard n > 0 && n <= total - first else {
        raise Invalid(
          "verification requires a nonempty range within the archive",
        )
      }
      guard n <= cap else {
        raise self.verification_error(
          first + cap,
          Limit("verification exceeds tile query budget"),
        )
      }
      n
    }
  }
  let end = first + length
  let mut remaining = self.limits.max_query_work_samples
  for i in first..<end {
    let entry = self.entries[i]
    if entry.mask_kind == 3 {
      continue
    }
    let cost = entry.sample_count.to_uint64()
    if cost > remaining {
      if count is None && i > first {
        return i
      }
      raise self.verification_error(
        i,
        Limit("verification exceeds decoded sample-work budget"),
      )
    }
    remaining -= cost
  }
  end
}

///|
fn Reader::verify_checked(
  self : Reader,
  first : Int32,
  end : Int32,
  codec : Codec,
) -> ReadStats raise ArchiveError {
  let mut stats = archive_empty_stats()
  for i in first..<end {
    if self.entries[i].mask_kind == 3 {
      stats = { ..stats, tiles_selected: stats.tiles_selected + 1, }
    } else {
      let (_, _, measured) = self.load_tile(i, codec) catch {
        error => raise self.verification_error(i, error)
      }
      stats = archive_add_stats(stats, measured)
    }
  }
  stats
}

///|
/// Verify exactly count consecutive tiles starting at zero-based ordinal first.
/// Count includes all-missing tiles. They need neither a read nor a decode.
/// Bounds and work budgets are checked before any payload I/O. No frame or
/// region output is materialized. A failure returns no partial success.
pub fn Reader::verify_tiles(
  self : Reader,
  first : Int32,
  count : Int32,
  codec : Codec,
) -> ReadStats raise ArchiveError {
  let end = self.verification_end(first, Some(count))
  self.verify_checked(first, end, codec)
}

///|
/// Verify the largest consecutive batch from first under both query budgets.
/// Fails if first is outside the index or if that tile alone exceeds the work
/// budget. Every success advances by at least one tile. Keep the same immutable
/// source across calls and budget total work separately when scanning a file.
/// Failed calls leave no cursor on the reader; retry from the same first.
pub fn Reader::verify_next(
  self : Reader,
  first : Int32,
  codec : Codec,
) -> VerificationBatch raise ArchiveError {
  let next = self.verification_end(first, None)
  let stats = self.verify_checked(first, next, codec)
  let total = self.entries.length()
  { first, next, total, stats, completed: next == total, }
}

///|
/// Verify a complete archive as consecutive bounded batches. In addition to
/// the reader's per-batch limits, the caller must specify a cumulative decoded
/// sample budget (zero is sufficient only for an entirely missing archive).
/// Check all limits using the immutable index before the first payload read.
/// Returns total payload statistics and batch count, excluding Reader::open.
/// No intermediate batch list or decoded frame is retained. Integrity, codec
/// and source errors stop the operation and discard partial verification stats.
pub fn Reader::verify_batched(
  self : Reader,
  codec : Codec,
  max_total_samples~ : UInt64,
) -> (ReadStats, Int32) raise ArchiveError {
  let mut remaining = max_total_samples
  for i, entry in self.entries {
    if entry.mask_kind == 3 {
      continue
    }
    let cost = entry.sample_count.to_uint64()
    guard cost <= self.limits.max_query_work_samples else {
      raise self.verification_error(
        i,
        Limit("tile exceeds a single batch's decoded sample-work budget"),
      )
    }
    guard cost <= remaining else {
      raise self.verification_error(
        i,
        Limit("verification exceeds total decoded sample budget"),
      )
    }
    remaining -= cost
  }
  let mut stats = archive_empty_stats()
  let mut count = 0
  let mut first = 0
  while first < self.entries.length() {
    let batch = self.verify_next(first, codec)
    stats = archive_add_stats(stats, batch.stats)
    count += 1
    first = batch.next
  }
  (stats, count)
}
