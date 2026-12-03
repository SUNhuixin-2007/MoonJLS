// SPDX-License-Identifier: BSD-3-Clause

///|
/// Copies a conventional pixel-interleaved image into component planes. The
/// generated component IDs are 1..N and all sampling factors are one.
pub fn Image::to_baseline(
  self : Image,
  limits~ : Limits = Limits::default(),
) -> BaselineImage raise JlsError {
  self.validate(limits~)
  let count = self.frame.components
  let pixels = self.frame.width * self.frame.height
  let frame : BaselineFrame = {
    width: self.frame.width,
    height: self.frame.height,
    bits_per_sample: self.frame.bits_per_sample,
    components: Array::makei(count, c => {
      id: c + 1,
      horizontal_sampling: 1,
      vertical_sampling: 1,
    }),
  }
  {
    frame,
    planes: Array::makei(count, c => {
      width: frame.width,
      height: frame.height,
      samples: Array::makei(pixels, p => self.samples[p * count + c]),
    }),
  }
}

///|
/// Converts only results that the conventional Image type can represent without
/// guessing mapped-entry meaning, resampling grids or truncating point output.
/// Other results remain available in BaselineDecoded.planes.
pub fn BaselineDecoded::to_image(
  self : BaselineDecoded,
  limits~ : Limits = Limits::default(),
) -> Image raise JlsError {
  let source = self.coded_image.frame
  source.validate(limits~)
  let count = source.components.length()
  guard count <= 4 && self.planes.length() == count else {
    raise Unsupported(0, "Image requires one to four output components")
  }
  let frame : Frame = {
    width: source.width,
    height: source.height,
    bits_per_sample: source.bits_per_sample,
    components: count,
  }
  let samples = Array::make(frame.sample_count(limits~), 0)
  for c in 0..<count {
    let plane = match self.planes[c] {
      Samples(plane) => plane
      Mapped(_) =>
        raise Unsupported(
          0, "mapped output requires explicit entry interpretation",
        )
    }
    guard plane.width == frame.width &&
      plane.height == frame.height &&
      plane.samples.length() == frame.width * frame.height else {
      raise Unsupported(
        0, "Image requires equal full-resolution component grids",
      )
    }
    for p in 0..<plane.samples.length() {
      samples[p * count + c] = plane.samples[p]
    }
  }
  let image : Image = { frame, samples, }
  image.validate(limits~)
  image
}
