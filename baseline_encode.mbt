// SPDX-License-Identifier: BSD-3-Clause

///|
#derive(Eq, @debug.Debug)
pub(all) struct BaselineScanOptions {
  components : Array[Int32]
  near : Int32
  interleave : Interleave
  preset : Preset
  point_transform : Int32
  mapping_selectors : Array[Int32]
  restart_interval : UInt64
  tables : Array[MappingTable]
}

///|
pub fn BaselineScanOptions::new(
  components : Array[Int32],
  near~ : Int32 = 0,
  interleave~ : Interleave = None,
  preset~ : Preset = Preset::automatic(),
  point_transform~ : Int32 = 0,
  mapping_selectors~ : Array[Int32] = [],
  restart_interval~ : UInt64 = 0UL,
  tables~ : Array[MappingTable] = [],
) -> BaselineScanOptions {
  {
    components,
    near,
    interleave,
    preset,
    point_transform,
    mapping_selectors,
    restart_interval,
    tables,
  }
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct BaselineEncodeOptions {
  scans : Array[BaselineScanOptions]
  tables : Array[MappingTable]
  abbreviated : Bool
  dimensions_before_frame : Bool
  deferred_height : Bool
  dimension_bytes : Int32
  restart_bytes : Int32
  dnl_bytes : Int32
}

///|
pub fn BaselineEncodeOptions::default() -> BaselineEncodeOptions {
  {
    scans: [],
    tables: [],
    abbreviated: false,
    dimensions_before_frame: false,
    deferred_height: false,
    dimension_bytes: 0,
    restart_bytes: 0,
    dnl_bytes: 0,
  }
}

///|
fn baseline_write_unsigned(
  value : UInt64,
  width : Int32,
) -> Bytes raise JlsError {
  guard value <= 4294967295UL && width >= 0 && width <= 4 && width != 1 else {
    raise Invalid(0, "marker value/width outside unsigned 16/24/32-bit range")
  }
  let bytes = if width != 0 {
    width
  } else if value <= 65535UL {
    2
  } else if value <= 16777215UL {
    3
  } else {
    4
  }
  guard bytes == 4 || value < 1UL << (bytes * 8) else {
    raise Invalid(0, "marker value does not fit requested width")
  }
  let out = @buffer.Buffer::Buffer()
  for i in 0..<bytes {
    out.write_byte((value >> ((bytes - 1 - i) * 8)).to_byte())
  }
  out.to_bytes()
}

///|
fn baseline_write_tables(
  out : @buffer.Buffer,
  tables : Array[MappingTable],
  cache : MappingTables,
  limits : Limits,
  emit : Bool,
) -> Unit raise JlsError {
  for table in tables {
    cache.install(table)
    if emit {
      for payload in table.to_lse_payloads() {
        append_segment(out, 0xF8, payload[:], limits.compressed_bytes)
      }
    }
  }
}

///|
/// Produces a table-only abbreviated stream for BaselineDecoder.install().
pub fn encode_mapping_tables(
  tables : Array[MappingTable],
  limits~ : Limits = Limits::default(),
) -> Bytes raise JlsError {
  let cache = MappingTables::new(limits~)
  let out = @buffer.Buffer::Buffer()
  out.write_bytesview(b"\xff\xd8"[:])
  baseline_write_tables(out, tables, cache, limits, true)
  guard out.length() <= limits.compressed_bytes - 2 else {
    raise Limit(0, "table stream exceeds budget")
  }
  out.write_bytesview(b"\xff\xd9"[:])
  let bytes = out.to_bytes()
  ignore(inspect_baseline(bytes[:], limits~))
  bytes
}

///|
pub fn encode_baseline(
  image : BaselineImage,
  options~ : BaselineEncodeOptions = BaselineEncodeOptions::default(),
  limits~ : Limits = Limits::default(),
) -> Bytes raise JlsError {
  image.validate(limits~)
  let frame = image.frame
  let scans = if options.scans.is_empty() {
    Array::makei(frame.components.length(), i => BaselineScanOptions::new([i]))
  } else {
    options.scans
  }
  let cache = MappingTables::new(limits~)
  let out = @buffer.Buffer::Buffer()
  out.write_bytesview(b"\xff\xd8"[:])
  baseline_write_tables(
    out,
    options.tables,
    cache,
    limits,
    !options.abbreviated,
  )
  // Only the initial external environment is available before an abbreviated
  // image. Per-scan replacements require in-band LSE markers.
  let external_tables = cache.copy()
  let extended = options.dimension_bytes != 0 ||
    frame.width > 65535 ||
    frame.height > 65535
  let dimension_payload = @buffer.Buffer::Buffer()
  if extended {
    let size = frame.width.max(
      if options.deferred_height {
        0
      } else {
        frame.height
      },
    )
    let size_bytes = baseline_write_unsigned(
      size.to_uint64(),
      options.dimension_bytes,
    ).length()
    let width = baseline_write_unsigned(frame.width.to_uint64(), size_bytes)
    let height = baseline_write_unsigned(
      if options.deferred_height {
        0UL
      } else {
        frame.height.to_uint64()
      },
      width.length(),
    )
    dimension_payload.write_byte(b'\x04')
    dimension_payload.write_byte(width.length().to_byte())
    dimension_payload.write_bytesview(height[:])
    dimension_payload.write_bytesview(width[:])
  }
  if extended && options.dimensions_before_frame {
    append_segment(
      out,
      0xF8,
      dimension_payload.to_bytes()[:],
      limits.compressed_bytes,
    )
  }
  let sof = @buffer.Buffer::Buffer()
  sof.write_byte(frame.bits_per_sample.to_byte())
  marker_write_u16(
    sof,
    if extended || options.deferred_height {
      0
    } else {
      frame.height
    },
  )
  marker_write_u16(sof, if extended { 0 } else { frame.width })
  sof.write_byte(frame.components.length().to_byte())
  for component in frame.components {
    sof.write_byte(component.id.to_byte())
    sof.write_byte(
      ((component.horizontal_sampling << 4) | component.vertical_sampling).to_byte(),
    )
    sof.write_byte(b'\x00')
  }
  append_segment(out, 0xF7, sof.to_bytes()[:], limits.compressed_bytes)
  if extended && !options.dimensions_before_frame {
    append_segment(
      out,
      0xF8,
      dimension_payload.to_bytes()[:],
      limits.compressed_bytes,
    )
  }
  let seen = Array::make(frame.components.length(), false)
  let mut previous_preset : Preset? = None
  let mut previous_restart = 0UL
  for scan_index in 0..<scans.length() {
    let scan = scans[scan_index]
    let count = scan.components.length()
    guard count >= 1 && count <= 4 else {
      raise Invalid(0, "scan must select 1..4 components")
    }
    let selectors = if scan.mapping_selectors.is_empty() {
      Array::make(count, 0)
    } else {
      scan.mapping_selectors
    }
    guard selectors.length() == count else {
      raise Invalid(0, "mapping selector count mismatch")
    }
    point_transform_validate(
      frame.bits_per_sample,
      scan.point_transform,
      selectors,
    )
    let preset = scan.preset.resolve(frame.bits_per_sample, scan.near)
    guard !options.abbreviated || scan.tables.is_empty() else {
      raise Invalid(
        0, "abbreviated image tables must be supplied in options.tables",
      )
    }
    baseline_write_tables(out, scan.tables, cache, limits, !options.abbreviated)
    // Preserve parameter state explicitly, without redundant between-scan LSE
    // markers that older independent decoders do not accept.
    if previous_preset != Some(preset) {
      write_preset(out, preset, limits)
      previous_preset = Some(preset)
    }
    let dri = baseline_write_unsigned(
      scan.restart_interval,
      options.restart_bytes,
    )
    if scan.restart_interval != previous_restart ||
      (scan_index == 0 && options.restart_bytes != 0) {
      append_segment(out, 0xDD, dri[:], limits.compressed_bytes)
      previous_restart = scan.restart_interval
    }
    let transformed = image.planes.copy()
    for i in 0..<count {
      let c = scan.components[i]
      guard c >= 0 && c < seen.length() && !seen[c] else {
        raise Invalid(0, "invalid/repeated scan component")
      }
      guard i == 0 || c > scan.components[i - 1] else {
        raise Invalid(0, "scan components must follow frame component order")
      }
      seen[c] = true
      let plane = image.planes[c]
      let values = point_transform_encode(
        plane.samples,
        frame.bits_per_sample,
        scan.point_transform,
      )
      for value in values {
        guard value <= preset.maximum else {
          raise Invalid(0, "coded sample exceeds MAXVAL")
        }
      }
      transformed[c] = { ..plane, samples: values, }
      if selectors[i] != 0 {
        ignore(cache.require(selectors[i], preset.maximum))
      }
    }
    let sos = @buffer.Buffer::Buffer()
    sos.write_byte(count.to_byte())
    for i in 0..<count {
      sos.write_byte(frame.components[scan.components[i]].id.to_byte())
      sos.write_byte(selectors[i].to_byte())
    }
    sos.write_byte(scan.near.to_byte())
    sos.write_byte(scan.interleave.code().to_byte())
    sos.write_byte(scan.point_transform.to_byte())
    append_segment(out, 0xDA, sos.to_bytes()[:], limits.compressed_bytes)
    let interval = if scan.restart_interval > 2147483647UL {
      2147483647
    } else {
      scan.restart_interval.to_int()
    }
    let entropy = encode_plane_scan(
      { frame, planes: transformed, },
      scan.components,
      preset,
      scan.near,
      scan.interleave,
      interval,
      limits,
    )
    guard entropy.length() <= limits.compressed_bytes - out.length() else {
      raise Limit(0, "scan entropy exceeds byte budget")
    }
    out.write_bytesview(entropy[:])
    if options.deferred_height && scan_index == 0 {
      let dnl = baseline_write_unsigned(
        frame.height.to_uint64(),
        options.dnl_bytes,
      )
      append_segment(out, 0xDC, dnl[:], limits.compressed_bytes)
    }
  }
  for present in seen {
    guard present else { raise Invalid(0, "frame component was not encoded") }
  }
  guard out.length() <= limits.compressed_bytes - 2 else {
    raise Limit(0, "EOI exceeds output budget")
  }
  out.write_bytesview(b"\xff\xd9"[:])
  let bytes = out.to_bytes()
  // Inspection of abbreviated output needs the same supplied external tables.
  ignore(
    baseline_parse(
      bytes[:],
      if options.abbreviated {
        external_tables
      } else {
        MappingTables::new(limits~)
      },
      limits,
    ),
  )
  bytes
}
