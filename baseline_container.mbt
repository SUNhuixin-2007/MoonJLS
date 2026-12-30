// JPEG-LS interchange and abbreviated formats, ITU-T T.87 Annex C.
// SPDX-License-Identifier: BSD-3-Clause

///|
#derive(Eq, @debug.Debug)
pub(all) struct BaselineScan {
  components : Array[Int32]
  mapping_selectors : Array[Int32]
  mapping_tables : Array[MappingTable?]
  point_transform : Int32
  near : Int32
  interleave : Interleave
  preset : Preset
  entropy_offset : Int32
  entropy_end : Int32
  restart_interval : UInt64
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct BaselineInfo {
  frame : BaselineFrame?
  scans : Array[BaselineScan]
  metadata : Array[Segment]
  consumed : Int32
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct MappedPlane {
  width : Int32
  height : Int32
  entry_width : Int32
  data : Bytes
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum BaselineOutput {
  Samples(Plane)
  Mapped(MappedPlane)
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct BaselineDecoded {
  coded_image : BaselineImage
  planes : Array[BaselineOutput]
  info : BaselineInfo
}

///|
pub struct BaselineDecoder {
  mut tables : MappingTables
  limits : Limits
}

///|
pub fn BaselineDecoder::new(
  limits~ : Limits = Limits::default(),
) -> BaselineDecoder raise JlsError {
  check_limits(limits)
  { tables: MappingTables::new(limits~), limits, }
}

///|
fn baseline_unsigned(data : BytesView, at : Int32) -> UInt64 raise JlsError {
  guard data.length() >= 2 && data.length() <= 4 else {
    raise Invalid(at, "unsigned marker field must contain two to four bytes")
  }
  let mut value = 0UL
  for byte in data {
    value = (value << 8) | byte.to_uint64()
  }
  value
}

///|
fn baseline_index(value : UInt64, at : Int32) -> Int32 raise JlsError {
  guard value > 0UL else {
    raise Invalid(at, "image dimension must be positive")
  }
  guard value <= 2147483647UL else {
    raise Limit(at, "image dimension exceeds addressable indices")
  }
  value.to_int()
}

///|
fn baseline_dimensions(
  payload : BytesView,
  at : Int32,
) -> (Int32, Int32) raise JlsError {
  marker_range(payload, 0, 2)
  let bytes = payload[1].to_int()
  guard payload[0] == b'\x04' &&
    bytes >= 2 &&
    bytes <= 4 &&
    payload.length() == 2 + bytes * 2 else {
    raise Invalid(at, "invalid LSE4 dimensions")
  }
  let height = baseline_unsigned(payload[2:2 + bytes], at + 2)
  let width = baseline_unsigned(payload[2 + bytes:], at + 2 + bytes)
  guard height <= 2147483647UL else {
    raise Limit(at, "height exceeds addressable indices")
  }
  (baseline_index(width, at), height.to_int())
}

///|
fn baseline_merge_dimensions(
  frame : BaselineFrame,
  dimensions : (Int32, Int32),
  at : Int32,
) -> BaselineFrame raise JlsError {
  let (width, specified_height) = dimensions
  let height = if specified_height == 0 {
    frame.height
  } else {
    specified_height
  }
  guard (frame.width == 0 || frame.width == width) &&
    (frame.height == 0 || frame.height == height) else {
    raise Invalid(at, "LSE4 changes a defined frame dimension")
  }
  { ..frame, width, height, }
}

///|
fn baseline_read_frame(
  payload : BytesView,
  at : Int32,
  limits : Limits,
) -> BaselineFrame raise JlsError {
  marker_range(payload, 0, 6)
  let count = payload[5].to_int()
  guard count > 0 && payload.length() == 6 + 3 * count else {
    raise Invalid(at, "SOF55 component count disagrees with length")
  }
  let components : Array[BaselineComponent] = []
  for i in 0..<count {
    let sampling = payload[7 + 3 * i].to_int()
    guard payload[8 + 3 * i] == b'\x00' else {
      raise Invalid(at + 8 + 3 * i, "SOF55 quantization selector must be zero")
    }
    components.push({
      id: payload[6 + 3 * i].to_int(),
      horizontal_sampling: sampling >> 4,
      vertical_sampling: sampling & 15,
    })
  }
  let frame : BaselineFrame = {
    width: marker_u16(payload, 3),
    height: marker_u16(payload, 1),
    bits_per_sample: payload[0].to_int(),
    components,
  }
  // The initial nonzero Y can be redefined by DNL after the first scan. Validate
  // only the minimum grid here; final dimensions are budgeted before allocation.
  { ..frame, width: frame.width.max(1), height: 1, }.validate(limits~)
  frame
}

///|
fn baseline_read_scan(
  payload : BytesView,
  at : Int32,
  frame : BaselineFrame,
  preset : Preset,
  start : Int32,
  end : Int32,
  restart_interval : UInt64,
  tables : MappingTables,
) -> BaselineScan raise JlsError {
  marker_range(payload, 0, 1)
  let count = payload[0].to_int()
  guard count >= 1 &&
    count <= 4 &&
    count <= frame.components.length() &&
    payload.length() == 4 + count * 2 else {
    raise Invalid(at, "invalid SOS component count")
  }
  let components : Array[Int32] = []
  let mapping_selectors : Array[Int32] = []
  for i in 0..<count {
    let id = payload[1 + 2 * i].to_int()
    let mut index = -1
    for c in 0..<frame.components.length() {
      if frame.components[c].id == id {
        index = c
      }
    }
    guard index >= 0 && !components.contains(index) else {
      raise Invalid(at, "unknown or repeated SOS component")
    }
    guard components.is_empty() || index > components[components.length() - 1] else {
      raise Invalid(at, "SOS components must follow frame component order")
    }
    components.push(index)
    mapping_selectors.push(payload[2 + 2 * i].to_int())
  }
  let near = payload[1 + 2 * count].to_int()
  let interleave = interleave_from_code(payload[2 + 2 * count].to_int(), at)
  let transform = payload[3 + 2 * count].to_int()
  point_transform_validate(frame.bits_per_sample, transform, mapping_selectors)
  guard (count == 1 && interleave == None) || (count > 1 && interleave != None) else {
    raise Invalid(at, "interleave mode disagrees with scan component count")
  }
  let preset = preset.resolve(frame.bits_per_sample, near)
  let mapping_tables : Array[MappingTable?] = []
  for id in mapping_selectors {
    mapping_tables.push(
      if id == 0 {
        None
      } else {
        Some(tables.require(id, preset.maximum, at~))
      },
    )
  }
  guard end > start else { raise Invalid(start, "empty scan entropy") }
  {
    components,
    mapping_selectors,
    mapping_tables,
    point_transform: transform,
    near,
    interleave,
    preset,
    entropy_offset: start,
    entropy_end: end,
    restart_interval,
  }
}

///|
fn baseline_parse(
  data : BytesView,
  tables : MappingTables,
  limits : Limits,
) -> BaselineInfo raise JlsError {
  check_limits(limits)
  guard data.length() <= limits.compressed_bytes else {
    raise Limit(0, "compressed input exceeds budget")
  }
  marker_range(data, 0, 2)
  guard data[0] == b'\xff' else { raise Invalid(0, "expected SOI") }
  let mut at = 1
  // T.81 B.1.1.2 permits FF fill before any marker, including SOI.
  while at < data.length() && data[at] == b'\xff' {
    at += 1
  }
  marker_range(data, at, 1)
  guard data[at] == b'\xd8' else { raise Invalid(at, "expected SOI") }
  at += 1
  tables.interrupt()
  let mut frame : BaselineFrame? = None
  let mut dimensions : (Int32, Int32)? = None
  let scans : Array[BaselineScan] = []
  let metadata : Array[Segment] = []
  let seen : Array[Int32] = []
  let mut preset = Preset::automatic()
  let mut restart_interval = 0UL
  let mut segments = 0
  // Count the external environment and every metadata byte introduced by this
  // stream. Replaced tables may remain alive in earlier SOS snapshots.
  let mut metadata_size = tables.byte_count()
  let mut height_due = false
  let mut dnl_seen = false
  while at < data.length() {
    segments += 1
    guard segments <= limits.segments else {
      raise Limit(at, "segment budget exceeded")
    }
    let offset = at
    guard data[at] == b'\xff' else { raise Invalid(at, "expected marker") }
    while at < data.length() && data[at] == b'\xff' {
      at += 1
    }
    marker_range(data, at, 1)
    let code = data[at].to_int()
    at += 1
    guard code >= 128 else { raise Invalid(offset, "stuffing outside entropy") }
    if code == 0xD9 {
      guard !height_due else {
        raise Invalid(offset, "missing first-scan height definition")
      }
      tables.interrupt()
      if frame is Some(value) {
        value.validate(limits~)
        guard seen.length() == value.components.length() else {
          raise Invalid(offset, "frame components missing from scans")
        }
        for scan in scans {
          if scan.interleave == Sample {
            let grid = value.plane_dimensions(scan.components[0])
            for c in scan.components {
              guard value.plane_dimensions(c) == grid else {
                raise Invalid(
                  scan.entropy_offset,
                  "sample interleave requires equal component grids",
                )
              }
            }
          }
        }
      }
      let info : BaselineInfo = { frame, scans, metadata, consumed: at, }
      ignore(baseline_metadata_transform(info, limits))
      return info
    }
    guard code != 0xD8 && !(code >= 0xD0 && code <= 0xD7) else {
      raise Invalid(offset, "standalone marker outside scan")
    }
    let length = marker_u16(data, at)
    guard length >= 2 else { raise Invalid(at, "invalid marker length") }
    marker_range(data, at, length)
    let payload = data[at + 2:at + length]
    let payload_at = at + 2
    at += length
    let mapping_segment = code == 0xF8 &&
      payload.length() > 0 &&
      (payload[0] == b'\x02' || payload[0] == b'\x03')
    if !mapping_segment {
      tables.interrupt()
    }
    if height_due {
      guard code == 0xDC ||
        (code == 0xF8 && payload.length() > 0 && payload[0] == b'\x04') else {
        raise Invalid(
          offset, "height must be defined immediately after first scan",
        )
      }
    }
    if code == 0xF7 {
      guard frame is None && scans.is_empty() else {
        raise Invalid(offset, "duplicate SOF55")
      }
      let mut value = baseline_read_frame(payload, payload_at, limits)
      if dimensions is Some(size) {
        value = baseline_merge_dimensions(value, size, offset)
      }
      frame = Some(value)
    } else if code == 0xF8 {
      marker_range(payload, 0, 1)
      match payload[0].to_int() {
        1 => preset = read_preset(payload, payload_at)
        2 | 3 => {
          let introduced = (payload.length() - 3).max(0)
          guard introduced <= limits.metadata_bytes - metadata_size else {
            raise Limit(
              offset, "mapping and application metadata exceed shared budget",
            )
          }
          tables.consume(payload, payload_at)
          metadata_size += introduced
        }
        4 => {
          let size = baseline_dimensions(payload, payload_at)
          if frame is Some(value) {
            let updated = baseline_merge_dimensions(value, size, offset)
            frame = Some(updated)
            if height_due {
              guard updated.height > 0 else {
                raise Invalid(offset, "height remains undefined")
              }
              height_due = false
            }
          } else if dimensions is Some(old) {
            guard old.0 == size.0 &&
              (old.1 == 0 || size.1 == 0 || old.1 == size.1) else {
              raise Invalid(offset, "conflicting pre-frame dimensions")
            }
            dimensions = Some(
              (size.0, if size.1 == 0 { old.1 } else { size.1 }),
            )
          } else {
            dimensions = Some(size)
          }
        }
        _ => raise Unsupported(offset, "unknown LSE type")
      }
    } else if code == 0xDD {
      restart_interval = baseline_unsigned(payload, payload_at)
    } else if code == 0xDC {
      guard scans.length() == 1 && !dnl_seen && offset == scans[0].entropy_end else {
        raise Invalid(offset, "misplaced DNL")
      }
      let height = baseline_index(
        baseline_unsigned(payload, payload_at),
        offset,
      )
      let value = match frame {
        Some(value) => value
        None => raise Invalid(offset, "DNL has no frame")
      }
      // T.81 B.2.5 permits DNL to define or redefine the frame line count at
      // this one position. Buffer allocation is deferred until it is resolved.
      frame = Some({ ..value, height, })
      height_due = false
      dnl_seen = true
    } else if code == 0xDA {
      let value = match frame {
        Some(value) => value
        None => raise Invalid(offset, "SOS before frame")
      }
      guard value.width > 0 && (value.height > 0 || scans.is_empty()) else {
        raise Invalid(offset, "scan dimensions undefined")
      }
      let (end, restarts) = entropy_end(
        data,
        at,
        if restart_interval == 0UL {
          0
        } else {
          1
        },
        limits.segments - segments,
      )
      segments += restarts
      let scan = baseline_read_scan(
        payload, payload_at, value, preset, at, end, restart_interval, tables,
      )
      for index in scan.components {
        guard !seen.contains(index) else {
          raise Invalid(offset, "component coded twice")
        }
        seen.push(index)
      }
      scans.push(scan)
      height_due = value.height == 0
      at = end
    } else if (code >= 0xE0 && code <= 0xEF) || code == 0xFE {
      guard payload.length() <= limits.metadata_bytes - metadata_size else {
        raise Limit(offset, "metadata budget exceeded")
      }
      metadata_size += payload.length()
      metadata.push({ marker: code, offset, data: payload.to_owned(), })
    } else {
      raise Unsupported(offset, "marker outside JPEG-LS baseline")
    }
  }
  raise Truncated(at, "missing EOI")
}

///|
// Optional SPIFF/HP metadata must never silently alter the meaning of pixels.
// Reuse the existing extension validators on the uniform component model.
fn baseline_metadata_transform(
  info : BaselineInfo,
  limits : Limits,
) -> ColorTransform raise JlsError {
  let special = info.metadata.any(segment => {
    is_spiff(segment) || is_spiff_end(segment) || is_hp(segment)
  })
  if !special {
    return Identity
  }
  let frame = match info.frame {
    Some(frame) => frame
    None => raise Invalid(0, "image extension metadata has no image frame")
  }
  guard frame.components.length() <= 4 else {
    raise Unsupported(
      0, "SPIFF/HP extension requires a supported uniform image",
    )
  }
  for i in 0..<frame.components.length() {
    guard frame.plane_dimensions(i) == (frame.width, frame.height) else {
      raise Unsupported(0, "SPIFF/HP extension with subsampled components")
    }
  }
  let legacy : Info = {
    frame: {
      width: frame.width,
      height: frame.height,
      bits_per_sample: frame.bits_per_sample,
      components: frame.components.length(),
    },
    scans: info.scans.map(scan => {
      components: scan.components,
      near: scan.near,
      interleave: scan.interleave,
      preset: scan.preset,
      entropy_offset: scan.entropy_offset,
      entropy_end: scan.entropy_end,
      restart_interval: if scan.restart_interval > 2147483647UL {
        2147483647
      } else {
        scan.restart_interval.to_int()
      },
    }),
    metadata: info.metadata,
    consumed: info.consumed,
  }
  ignore(legacy.spiff_header(limits~))
  let transform = detected_transform(legacy)
  if transform != Identity {
    for segment in info.metadata {
      if is_hp(segment) {
        guard !info.scans.is_empty() &&
          segment.offset < info.scans[0].entropy_offset else {
          raise Invalid(
            segment.offset,
            "HP transform must precede the first scan",
          )
        }
      }
    }
    for scan in info.scans {
      guard scan.point_transform == 0 &&
        scan.mapping_selectors.all(id => id == 0) else {
        raise Unsupported(
          0, "HP transform cannot combine mapping or point transform",
        )
      }
    }
  }
  transform
}

///|
pub fn BaselineDecoder::inspect(
  self : BaselineDecoder,
  data : BytesView,
) -> BaselineInfo raise JlsError {
  baseline_parse(data, self.tables.copy(), self.limits)
}

///|
pub fn inspect_baseline(
  data : BytesView,
  limits~ : Limits = Limits::default(),
) -> BaselineInfo raise JlsError {
  BaselineDecoder::new(limits~).inspect(data)
}

///|
pub fn BaselineDecoder::install(
  self : BaselineDecoder,
  data : BytesView,
) -> Unit raise JlsError {
  let working = self.tables.copy()
  let info = baseline_parse(data, working, self.limits)
  guard info.frame is None && info.consumed == data.length() else {
    raise Invalid(0, "table installation requires a complete table-only stream")
  }
  self.tables = working
}

///|
pub fn BaselineDecoder::decode(
  self : BaselineDecoder,
  data : BytesView,
) -> BaselineDecoded raise JlsError {
  let working = self.tables.copy()
  let info = baseline_parse(data, working, self.limits)
  guard info.consumed == data.length() else {
    raise Invalid(info.consumed, "trailing image data")
  }
  let frame = match info.frame {
    Some(value) => value
    None => raise Invalid(0, "table-only stream contains no image")
  }
  let planes : Array[Plane] = []
  for i in 0..<frame.components.length() {
    let (width, height) = frame.plane_dimensions(i)
    planes.push({ width, height, samples: Array::make(width * height, 0), })
  }
  let output : Array[BaselineOutput] = Array::makei(planes.length(), i => {
    Samples(planes[i])
  })
  let mut mapped_budget = self.limits.compressed_bytes
  for scan in info.scans {
    let interval = if scan.restart_interval > 2147483647UL {
      2147483647
    } else {
      scan.restart_interval.to_int()
    }
    decode_plane_scan(
      data,
      scan.entropy_offset,
      scan.entropy_end,
      frame,
      planes,
      scan.components,
      scan.preset,
      scan.near,
      scan.interleave,
      interval,
      self.limits,
    )
    for i in 0..<scan.components.length() {
      let c = scan.components[i]
      let plane = planes[c]
      let id = scan.mapping_selectors[i]
      if id == 0 {
        output[c] = Samples({
          ..plane,
          samples: point_transform_decode(
            plane.samples,
            frame.bits_per_sample,
            scan.point_transform,
          ),
        })
      } else {
        let table = match scan.mapping_tables[i] {
          Some(table) => table
          None =>
            raise Invalid(scan.entropy_offset, "scan mapping table is absent")
        }
        let mapped = table.map_samples(
          plane.samples,
          maximum_bytes=mapped_budget,
        )
        mapped_budget -= mapped.length()
        output[c] = Mapped({
          width: plane.width,
          height: plane.height,
          entry_width: table.entry_width,
          data: mapped,
        })
      }
    }
  }
  let transform = baseline_metadata_transform(info, self.limits)
  if transform != Identity {
    for i in 0..<planes[0].samples.length() {
      let (a, b, c) = transform_triplet(
        planes[0].samples[i],
        planes[1].samples[i],
        planes[2].samples[i],
        transform,
        frame.bits_per_sample,
        true,
      )
      // Keep coded_image in the encoded domain and expose reconstructed RGB in
      // the output planes, matching the public legacy decoder's semantics.
      for (channel, value) in [(0, a), (1, b), (2, c)] {
        match output[channel] {
          Samples(plane) => plane.samples[i] = value
          Mapped(_) =>
            raise Invalid(0, "HP output unexpectedly uses a mapping table")
        }
      }
    }
  }
  self.tables = working
  { coded_image: { frame, planes, }, planes: output, info, }
}

///|
pub fn decode_baseline(
  data : BytesView,
  limits~ : Limits = Limits::default(),
) -> BaselineDecoded raise JlsError {
  BaselineDecoder::new(limits~).decode(data)
}
