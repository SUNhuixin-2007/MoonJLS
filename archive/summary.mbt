// SPDX-License-Identifier: BSD-3-Clause

///|
/// Exact frequencies in the reconstructed sample domain of one channel.
/// Only pixels marked valid participate, even if their value equals NoData.
pub struct BandSummary {
  count : UInt64
  sum : UInt64
  minimum : Int32?
  maximum : Int32?
  priv bins : Array[UInt64]
}

///|
/// Return zero for absent values, including values outside the coding domain.
pub fn BandSummary::frequency(self : BandSummary, value : Int32) -> UInt64 {
  if value >= 0 && value < self.bins.length() {
    self.bins[value]
  } else {
    0UL
  }
}

///|
/// Exact nearest-rank percentile, with p=0 defined as the minimum.
/// The empty distribution has no percentile.
pub fn BandSummary::percentile(
  self : BandSummary,
  p : Int32,
) -> Int32? raise ArchiveError {
  guard p >= 0 && p <= 100 else {
    raise Invalid("percentile must be in 0..100")
  }
  guard self.count > 0UL else { return None }
  if p == 0 {
    return self.minimum
  }
  if p == 100 {
    return self.maximum
  }
  // ceil(count * p / 100) without overflow or floating point rounding.
  let scale = p.to_uint64()
  let mut rank = self.count / 100UL * scale +
    (self.count % 100UL * scale + 99UL) / 100UL
  for value, n in self.bins {
    if n >= rank {
      return Some(value)
    }
    rank -= n
  }
  raise Invalid("inconsistent region histogram")
}

///|
/// One per-pixel mask applies to every channel. Counts cover only the ROI,
/// whereas decoded_samples in stats includes tile margins outside the ROI.
pub(all) struct RegionSummary {
  valid_pixels : UInt64
  missing_pixels : UInt64
  bands : Array[BandSummary]
  stats : ReadStats
}

///|
/// Inspect a region without allocating an array proportional to its area.
/// Histograms use channels * (MAXVAL + 1) UInt64 counters plus one current
/// stream block. No partial result is exposed after a read or codec failure.
pub fn Reader::summarize_region(
  self : Reader,
  frame : Int32,
  region : Region,
  codec : Codec,
) -> RegionSummary raise ArchiveError {
  let channels = self.spec.channels
  let histograms : Array[Array[UInt64]] = []
  let mut valid = 0UL
  let mut missing = 0UL
  let count_missing = (part : Region) => {
    missing += part.width.to_uint64() * part.height.to_uint64()
  }
  let result = self.walk_region(frame, region, codec, Some(count_missing), (
    _,
    block,
  ) => {
    if histograms.is_empty() {
      for _ in 0..<channels {
        histograms.push(Array::make(self.spec.maximum + 1, 0UL))
      }
    }
    for pixel, present in block.valid {
      if present {
        valid += 1UL
        for channel in 0..<channels {
          let sample = block.values[pixel * channels + channel]
          histograms[channel][sample] += 1UL
        }
      } else {
        missing += 1UL
      }
    }
    true
  })
  let bands : Array[BandSummary] = []
  for channel in 0..<channels {
    let bins = if histograms.is_empty() { [] } else { histograms[channel] }
    let mut sum = 0UL
    let mut minimum : Int32? = None
    let mut maximum : Int32? = None
    for value, n in bins {
      if n == 0UL {
        continue
      }
      if minimum is None {
        minimum = Some(value)
      }
      maximum = Some(value)
      if value != 0 {
        let v = value.to_uint64()
        guard n <= (18446744073709551615UL - sum) / v else {
          raise Limit("band sum exceeds UInt64")
        }
        sum += n * v
      }
    }
    bands.push({ count: valid, sum, minimum, maximum, bins, })
  }
  { valid_pixels: valid, missing_pixels: missing, bands, stats: result.stats, }
}
