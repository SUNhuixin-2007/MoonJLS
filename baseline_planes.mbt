// Component grids and scan scheduling follow ITU-T T.87 clauses 4.3.1 and Annex B.
// The scalar/joint line codec reused here is the existing CharLS-derived core.
// SPDX-License-Identifier: BSD-3-Clause

///|
#derive(Eq, @debug.Debug)
pub(all) struct BaselineComponent {
  id : Int32
  horizontal_sampling : Int32
  vertical_sampling : Int32
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct BaselineFrame {
  width : Int32
  height : Int32
  bits_per_sample : Int32
  components : Array[BaselineComponent]
}

///|
/// One component's coded-domain samples in row-major order.
#derive(Eq, @debug.Debug)
pub(all) struct Plane {
  width : Int32
  height : Int32
  samples : Array[Int32]
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct BaselineImage {
  frame : BaselineFrame
  planes : Array[Plane]
}

///|
fn scaled_plane_dimension(
  size : Int32,
  factor : Int32,
  maximum : Int32,
) -> Int32 {
  // The quotient form avoids overflowing size*factor for large valid dimensions.
  size / maximum * factor + (size % maximum * factor + maximum - 1) / maximum
}

///|
pub fn BaselineFrame::plane_dimensions(
  self : BaselineFrame,
  index : Int32,
) -> (Int32, Int32) raise JlsError {
  guard self.width > 0 && self.width <= 2147483645 && self.height > 0 else {
    raise Invalid(0, "baseline frame dimensions must be positive")
  }
  guard index >= 0 && index < self.components.length() else {
    raise Invalid(0, "component index outside baseline frame")
  }
  let mut horizontal = 0
  let mut vertical = 0
  for component in self.components {
    guard component.horizontal_sampling >= 1 &&
      component.horizontal_sampling <= 4 &&
      component.vertical_sampling >= 1 &&
      component.vertical_sampling <= 4 else {
      raise Invalid(0, "component sampling factors must be in 1..4")
    }
    horizontal = horizontal.max(component.horizontal_sampling)
    vertical = vertical.max(component.vertical_sampling)
  }
  let component = self.components[index]
  (
    scaled_plane_dimension(
      self.width,
      component.horizontal_sampling,
      horizontal,
    ),
    scaled_plane_dimension(self.height, component.vertical_sampling, vertical),
  )
}

///|
pub fn BaselineFrame::validate(
  self : BaselineFrame,
  limits~ : Limits = Limits::default(),
) -> Unit raise JlsError {
  check_limits(limits)
  guard self.width > 0 && self.width <= 2147483645 && self.height > 0 else {
    raise Invalid(0, "baseline frame dimensions must be positive")
  }
  guard self.bits_per_sample >= 2 && self.bits_per_sample <= 16 else {
    raise Invalid(0, "baseline precision must be in 2..16")
  }
  guard self.components.length() >= 1 && self.components.length() <= 255 else {
    raise Invalid(0, "baseline frame component count must be in 1..255")
  }
  guard self.width <= limits.pixels / self.height else {
    raise Limit(0, "baseline frame exceeds pixel budget")
  }
  let mut remaining = limits.samples
  for i in 0..<self.components.length() {
    let component = self.components[i]
    guard component.id >= 0 && component.id <= 255 else {
      raise Invalid(0, "component identifier must fit one byte")
    }
    for previous in 0..<i {
      guard self.components[previous].id != component.id else {
        raise Invalid(0, "duplicate baseline component identifier")
      }
    }
    let (width, height) = self.plane_dimensions(i)
    guard width <= remaining / height else {
      raise Limit(0, "component planes exceed sample budget")
    }
    remaining -= width * height
  }
}

///|
pub fn BaselineImage::validate(
  self : BaselineImage,
  maximum? : Int32,
  limits~ : Limits = Limits::default(),
) -> Unit raise JlsError {
  self.frame.validate(limits~)
  guard self.planes.length() == self.frame.components.length() else {
    raise Invalid(0, "plane count disagrees with baseline frame")
  }
  let bound = (1 << self.frame.bits_per_sample) - 1
  let maximum = maximum.unwrap_or(bound)
  guard maximum >= 1 && maximum <= bound else {
    raise Invalid(0, "plane sample maximum exceeds baseline precision")
  }
  for i in 0..<self.planes.length() {
    let plane = self.planes[i]
    let (width, height) = self.frame.plane_dimensions(i)
    guard plane.width == width &&
      plane.height == height &&
      plane.samples.length() == width * height else {
      raise Invalid(0, "plane dimensions disagree with component sampling")
    }
    for value in plane.samples {
      guard value >= 0 && value <= maximum else {
        raise Invalid(0, "plane sample exceeds permitted range")
      }
    }
  }
}

///|
fn validate_plane_scan(
  image : BaselineImage,
  components : Array[Int32],
  interleave : Interleave,
  limits : Limits,
) -> Int32 raise JlsError {
  image.frame.validate(limits~)
  guard image.planes.length() == image.frame.components.length() else {
    raise Invalid(0, "plane count disagrees with baseline frame")
  }
  guard components.length() >= 1 && components.length() <= 4 else {
    raise Invalid(0, "scan component count must be in 1..4")
  }
  guard (interleave == None && components.length() == 1) ||
    (interleave != None && components.length() >= 2) else {
    raise Invalid(0, "scan component count disagrees with interleave")
  }
  for i in 0..<components.length() {
    let c = components[i]
    guard c >= 0 && c < image.planes.length() else {
      raise Invalid(0, "scan selects component outside baseline frame")
    }
    for previous in 0..<i {
      guard components[previous] != c else {
        raise Invalid(0, "duplicate component in baseline scan")
      }
    }
    let plane = image.planes[c]
    let (width, height) = image.frame.plane_dimensions(c)
    guard plane.width == width &&
      plane.height == height &&
      plane.samples.length() == width * height else {
      raise Invalid(0, "scan plane dimensions disagree with frame")
    }
  }
  let first = image.planes[components[0]]
  if interleave == Sample {
    for c in components {
      let plane = image.planes[c]
      guard plane.width == first.width && plane.height == first.height else {
        raise Invalid(0, "sample-interleaved planes require equal dimensions")
      }
    }
  }
  if interleave != Line {
    return first.height
  }
  let mut mcus = 0
  for c in components {
    let height = image.planes[c].height
    let vertical = image.frame.components[c].vertical_sampling
    mcus = mcus.max(1 + (height - 1) / vertical)
  }
  mcus
}

///|
fn encode_plane_interval(
  image : BaselineImage,
  components : Array[Int32],
  preset : Preset,
  near : Int32,
  interleave : Interleave,
  first_mcu : Int32,
  mcus : Int32,
  limits : Limits,
) -> Bytes raise JlsError {
  let state = ScanContexts::new(preset, near)
  let writer = BitWriter::new(limits.compressed_bytes)
  let count = components.length()
  let previous = Array::makei(count, c => {
    Array::make(image.planes[components[c]].width + 2, 0)
  })
  let current = Array::makei(count, c => {
    Array::make(image.planes[components[c]].width + 2, 0)
  })
  let indices = Array::make(count, 0)
  for mcu in first_mcu..<(first_mcu + mcus) {
    if interleave == Sample {
      let width = image.planes[components[0]].width
      for c in 0..<count {
        let plane = image.planes[components[c]]
        previous[c][width + 1] = previous[c][width]
        current[c][0] = previous[c][1]
        for x in 0..<width {
          let value = plane.samples[mcu * width + x]
          guard value >= 0 && value <= preset.maximum else {
            raise Invalid(0, "scan sample exceeds actual MAXVAL")
          }
          current[c][x + 1] = value
        }
      }
      indices[0] = encode_joint_line(
        state,
        writer,
        previous,
        current,
        width,
        indices[0],
      )
      for c in 0..<count {
        let swap = previous[c]
        previous[c] = current[c]
        current[c] = swap
      }
    } else {
      for c in 0..<count {
        let selected = components[c]
        let plane = image.planes[selected]
        let vertical = if interleave == Line {
          image.frame.components[selected].vertical_sampling
        } else {
          1
        }
        for line in 0..<vertical {
          let base = mcu * vertical
          let row = if line < plane.height - base {
            base + line
          } else {
            plane.height - 1
          }
          previous[c][plane.width + 1] = previous[c][plane.width]
          current[c][0] = previous[c][1]
          for x in 0..<plane.width {
            let value = plane.samples[row * plane.width + x]
            guard value >= 0 && value <= preset.maximum else {
              raise Invalid(0, "scan sample exceeds actual MAXVAL")
            }
            current[c][x + 1] = value
          }
          indices[c] = encode_scalar_line(
            state,
            writer,
            previous[c],
            current[c],
            plane.width,
            indices[c],
          )
          let swap = previous[c]
          previous[c] = current[c]
          current[c] = swap
        }
      }
    }
  }
  writer.finish()
}

///|
fn decode_plane_interval(
  data : BytesView,
  start : Int32,
  end : Int32,
  image : BaselineImage,
  components : Array[Int32],
  preset : Preset,
  near : Int32,
  interleave : Interleave,
  first_mcu : Int32,
  mcus : Int32,
) -> Unit raise JlsError {
  let state = ScanContexts::new(preset, near)
  let reader = BitsReader::new(data, start, end)
  let count = components.length()
  let previous = Array::makei(count, c => {
    Array::make(image.planes[components[c]].width + 2, 0)
  })
  let current = Array::makei(count, c => {
    Array::make(image.planes[components[c]].width + 2, 0)
  })
  let indices = Array::make(count, 0)
  for mcu in first_mcu..<(first_mcu + mcus) {
    if interleave == Sample {
      let width = image.planes[components[0]].width
      for c in 0..<count {
        previous[c][width + 1] = previous[c][width]
        current[c][0] = previous[c][1]
      }
      indices[0] = decode_joint_line(
        state,
        reader,
        previous,
        current,
        width,
        indices[0],
      )
      for c in 0..<count {
        let plane = image.planes[components[c]]
        for x in 0..<width {
          plane.samples[mcu * width + x] = current[c][x + 1]
        }
        let swap = previous[c]
        previous[c] = current[c]
        current[c] = swap
      }
    } else {
      for c in 0..<count {
        let selected = components[c]
        let plane = image.planes[selected]
        let vertical = if interleave == Line {
          image.frame.components[selected].vertical_sampling
        } else {
          1
        }
        for line in 0..<vertical {
          let base = mcu * vertical
          previous[c][plane.width + 1] = previous[c][plane.width]
          current[c][0] = previous[c][1]
          indices[c] = decode_scalar_line(
            state,
            reader,
            previous[c],
            current[c],
            plane.width,
            indices[c],
          )
          if line < plane.height - base {
            let row = base + line
            for x in 0..<plane.width {
              plane.samples[row * plane.width + x] = current[c][x + 1]
            }
          }
          let swap = previous[c]
          previous[c] = current[c]
          current[c] = swap
        }
      }
    }
  }
  reader.finish()
}

///|
fn encode_plane_scan(
  image : BaselineImage,
  components : Array[Int32],
  preset : Preset,
  near : Int32,
  interleave : Interleave,
  restart_interval : Int32,
  limits : Limits,
) -> Bytes raise JlsError {
  let mcus = validate_plane_scan(image, components, interleave, limits)
  guard restart_interval >= 0 else {
    raise Invalid(0, "negative restart interval")
  }
  let interval = if restart_interval == 0 {
    mcus
  } else {
    restart_interval.min(mcus)
  }
  let count = 1 + (mcus - 1) / interval
  guard count <= limits.segments else {
    raise Limit(0, "restart intervals exceed segment budget")
  }
  let out = @buffer.Buffer::Buffer()
  let mut first = 0
  let mut sequence = 0
  while first < mcus {
    let amount = interval.min(mcus - first)
    let bytes = encode_plane_interval(
      image, components, preset, near, interleave, first, amount, limits,
    )
    guard bytes.length() <= limits.compressed_bytes - out.length() else {
      raise Limit(0, "plane scan exceeds compressed byte budget")
    }
    out.write_bytesview(bytes[:])
    first += amount
    if first < mcus {
      guard out.length() <= limits.compressed_bytes - 2 else {
        raise Limit(0, "restart marker exceeds compressed byte budget")
      }
      out.write_byte(b'\xff')
      out.write_byte((0xD0 + sequence).to_byte())
      sequence = (sequence + 1) % 8
    }
  }
  out.to_bytes()
}

///|
fn decode_plane_scan(
  data : BytesView,
  start : Int32,
  end : Int32,
  frame : BaselineFrame,
  planes : Array[Plane],
  components : Array[Int32],
  preset : Preset,
  near : Int32,
  interleave : Interleave,
  restart_interval : Int32,
  limits : Limits,
) -> Unit raise JlsError {
  let image = { frame, planes, }
  let mcus = validate_plane_scan(image, components, interleave, limits)
  guard restart_interval >= 0 else {
    raise Invalid(0, "negative restart interval")
  }
  let interval = if restart_interval == 0 {
    mcus
  } else {
    restart_interval.min(mcus)
  }
  let count = 1 + (mcus - 1) / interval
  guard count <= limits.segments else {
    raise Limit(0, "restart intervals exceed segment budget")
  }
  marker_range(data, start, end - start)
  let mut first = 0
  let mut section_start = start
  let mut at = start
  let mut sequence = 0
  while at < end {
    if data[at] != b'\xff' {
      at += 1
      continue
    }
    marker_range(data, at, 2)
    if data[at + 1].to_int() < 128 {
      at += 2
      continue
    }
    let marker_start = at
    while at < end && data[at] == b'\xff' {
      at += 1
    }
    guard at < end &&
      data[at].to_int() == 0xD0 + sequence % 8 &&
      interval < mcus - first &&
      marker_start > section_start else {
      raise Invalid(
        marker_start, "invalid baseline restart marker or interval count",
      )
    }
    decode_plane_interval(
      data, section_start, marker_start, image, components, preset, near, interleave,
      first, interval,
    )
    first += interval
    sequence += 1
    at += 1
    section_start = at
  }
  guard sequence == count - 1 && end > section_start else {
    raise Invalid(end, "baseline restart count disagrees with MCU count")
  }
  decode_plane_interval(
    data,
    section_start,
    end,
    image,
    components,
    preset,
    near,
    interleave,
    first,
    mcus - first,
  )
}
