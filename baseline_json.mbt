// SPDX-License-Identifier: BSD-3-Clause

///|
fn baseline_json_optional_integer(
  object : Map[String, Json],
  name : String,
  maximum : Int32,
  fallback : Int32,
) -> Int32 raise JlsError {
  match object.get(name) {
    Some(value) => image_json_integer(value, 0, maximum)
    None => fallback
  }
}

///|
fn baseline_json_optional_bool(
  object : Map[String, Json],
  name : String,
) -> Bool raise JlsError {
  match object.get(name) {
    None => false
    Some(True) => true
    Some(False) => false
    _ => raise Invalid(0, "expected baseline JSON boolean: " + name)
  }
}

///|
fn baseline_json_restart(json : Json) -> UInt64 raise JlsError {
  match json {
    Number(value, ..) => {
      guard value >= 0.0 && value <= 4294967295.0 && value == value.floor() else {
        raise Invalid(0, "restart interval must fit an unsigned 32-bit field")
      }
      value.to_uint64()
    }
    String(value) => {
      guard !value.is_empty() && value.length() <= 10 else {
        raise Invalid(0, "invalid decimal restart interval")
      }
      let mut result = 0UL
      for unit in value {
        guard unit >= '0' && unit <= '9' else {
          raise Invalid(0, "invalid decimal restart interval")
        }
        result = result * 10UL + (unit.to_int() - 48).to_uint64()
      }
      guard result <= 4294967295UL else {
        raise Invalid(0, "restart interval exceeds unsigned 32-bit range")
      }
      result
    }
    _ => raise Invalid(0, "expected restart interval number or decimal string")
  }
}

///|
pub fn BaselineFrame::to_json(self : BaselineFrame) -> Json {
  {
    "width": self.width,
    "height": self.height,
    "bits": self.bits_per_sample,
    "components": Json::array(
      self.components.map(component => {
        "id": component.id,
        "h": component.horizontal_sampling,
        "v": component.vertical_sampling,
      }),
    ),
  }
}

///|
pub fn BaselineFrame::from_json(
  json : Json,
  limits~ : Limits = Limits::default(),
) -> BaselineFrame raise JlsError {
  let object = image_json_object(json)
  let values = image_json_array(image_json_field(object, "components"))
  guard values.length() >= 1 && values.length() <= 255 else {
    raise Invalid(0, "baseline JSON frame must contain 1..255 components")
  }
  let frame : BaselineFrame = {
    width: image_json_integer(image_json_field(object, "width"), 1, 2147483645),
    height: image_json_integer(
      image_json_field(object, "height"),
      1,
      2147483647,
    ),
    bits_per_sample: image_json_integer(image_json_field(object, "bits"), 2, 16),
    components: values.map(value => {
      let component = image_json_object(value)
      {
        id: image_json_integer(image_json_field(component, "id"), 0, 255),
        horizontal_sampling: image_json_integer(
          image_json_field(component, "h"),
          1,
          4,
        ),
        vertical_sampling: image_json_integer(
          image_json_field(component, "v"),
          1,
          4,
        ),
      }
    }),
  }
  frame.validate(limits~)
  frame
}

///|
pub fn Plane::to_json(self : Plane) -> Json {
  {
    "width": self.width,
    "height": self.height,
    "samples": Json::array(
      self.samples.map(value => Json::number(value.to_double())),
    ),
  }
}

///|
pub fn BaselineImage::to_json(self : BaselineImage) -> Json {
  {
    "frame": self.frame.to_json(),
    "planes": Json::array(self.planes.map(plane => plane.to_json())),
  }
}

///|
pub fn BaselineImage::from_json(
  json : Json,
  limits~ : Limits = Limits::default(),
) -> BaselineImage raise JlsError {
  let object = image_json_object(json)
  let frame = BaselineFrame::from_json(
    image_json_field(object, "frame"),
    limits~,
  )
  let values = image_json_array(image_json_field(object, "planes"))
  guard values.length() == frame.components.length() else {
    raise Invalid(0, "baseline JSON plane count differs from frame")
  }
  let planes : Array[Plane] = []
  let maximum = (1 << frame.bits_per_sample) - 1
  for i in 0..<values.length() {
    let object = image_json_object(values[i])
    let (width, height) = frame.plane_dimensions(i)
    guard image_json_integer(image_json_field(object, "width"), 1, 2147483645) ==
      width &&
      image_json_integer(image_json_field(object, "height"), 1, 2147483647) ==
      height else {
      raise Invalid(0, "baseline JSON plane dimensions differ from sampling")
    }
    let values = image_json_array(image_json_field(object, "samples"))
    guard values.length() == width * height else {
      raise Invalid(0, "baseline JSON samples differ from plane dimensions")
    }
    planes.push({
      width,
      height,
      samples: values.map(value => image_json_integer(value, 0, maximum)),
    })
  }
  { frame, planes, }
}

///|
fn baseline_json_tables(
  object : Map[String, Json],
  limits : Limits,
) -> Array[MappingTable] raise JlsError {
  let values = match object.get("tables") {
    None => return []
    Some(value) => image_json_array(value)
  }
  guard values.length() <= limits.segments else {
    raise Limit(0, "baseline JSON table definitions exceed segment budget")
  }
  let cache = MappingTables::new(limits~)
  let tables : Array[MappingTable] = []
  let mut remaining = limits.metadata_bytes
  for value in values {
    let object = image_json_object(value)
    let text = image_json_string(image_json_field(object, "hex"))
    guard text.length() / 2 <= remaining else {
      raise Limit(0, "baseline JSON mapping tables exceed byte budget")
    }
    let table : MappingTable = {
      id: image_json_integer(image_json_field(object, "id"), 1, 255),
      entry_width: image_json_integer(image_json_field(object, "width"), 1, 255),
      data: hex_decode(text),
    }
    remaining -= table.data.length()
    cache.install(table)
    tables.push(table)
  }
  tables
}

///|
fn baseline_json_preset(object : Map[String, Json]) -> Preset raise JlsError {
  let object = match object.get("preset") {
    None => return Preset::automatic()
    Some(value) => image_json_object(value)
  }
  {
    maximum: baseline_json_optional_integer(object, "maximum", 65535, 0),
    threshold1: baseline_json_optional_integer(object, "threshold1", 65535, 0),
    threshold2: baseline_json_optional_integer(object, "threshold2", 65535, 0),
    threshold3: baseline_json_optional_integer(object, "threshold3", 65535, 0),
    reset: baseline_json_optional_integer(object, "reset", 65535, 0),
  }
}

///|
pub fn BaselineEncodeOptions::from_json(
  json : Json,
  limits~ : Limits = Limits::default(),
) -> BaselineEncodeOptions raise JlsError {
  let object = image_json_object(json)
  let values = match object.get("scans") {
    None => []
    Some(value) => image_json_array(value)
  }
  guard values.length() <= 255 else {
    raise Invalid(0, "baseline JSON contains too many scans")
  }
  let scans = values.map(value => {
    let object = image_json_object(value)
    let components = image_json_array(image_json_field(object, "components"))
    guard components.length() >= 1 && components.length() <= 4 else {
      raise Invalid(0, "baseline JSON scan must contain 1..4 components")
    }
    let mapping = match object.get("mapping") {
      None => []
      Some(value) => {
        let selectors = image_json_array(value)
        guard selectors.length() == components.length() else {
          raise Invalid(
            0, "baseline JSON mapping selector count differs from scan",
          )
        }
        selectors.map(value => image_json_integer(value, 0, 255))
      }
    }
    BaselineScanOptions::new(
      components.map(value => image_json_integer(value, 0, 254)),
      near=baseline_json_optional_integer(object, "near", 255, 0),
      interleave=interleave_from_code(
        baseline_json_optional_integer(object, "interleave", 2, 0),
        0,
      ),
      preset=baseline_json_preset(object),
      point_transform=baseline_json_optional_integer(object, "pt", 15, 0),
      mapping_selectors=mapping,
      restart_interval=match object.get("restart") {
        None => 0UL
        Some(value) => baseline_json_restart(value)
      },
      tables=baseline_json_tables(object, limits),
    )
  })
  {
    scans,
    tables: baseline_json_tables(object, limits),
    abbreviated: baseline_json_optional_bool(object, "abbreviated"),
    dimensions_before_frame: baseline_json_optional_bool(
      object, "dimensions_before_frame",
    ),
    deferred_height: baseline_json_optional_bool(object, "deferred_height"),
    dimension_bytes: baseline_json_optional_integer(
      object, "dimension_bytes", 4, 0,
    ),
    restart_bytes: baseline_json_optional_integer(object, "restart_bytes", 4, 0),
    dnl_bytes: baseline_json_optional_integer(object, "dnl_bytes", 4, 0),
  }
}

///|
pub fn BaselineInfo::to_json(self : BaselineInfo) -> Json {
  {
    "frame": match self.frame {
      None => Json::null()
      Some(frame) => frame.to_json()
    },
    "consumed": self.consumed,
    "entropy_validated": false,
    "scans": Json::array(
      self.scans.map(scan => {
        "components": Json::array(
          scan.components.map(c => Json::number(c.to_double())),
        ),
        "mapping": Json::array(
          scan.mapping_selectors.map(c => Json::number(c.to_double())),
        ),
        "near": scan.near,
        "interleave": scan.interleave.code(),
        "pt": scan.point_transform,
        "preset": scan.preset.to_json(),
        "restart": scan.restart_interval.to_string(),
        "entropy_offset": scan.entropy_offset,
        "entropy_end": scan.entropy_end,
      }),
    ),
    "metadata": Json::array(
      self.metadata.map(segment => {
        "marker": segment.marker,
        "offset": segment.offset,
        "hex": hex_encode(segment.data[:]),
      }),
    ),
  }
}

///|
pub fn BaselineDecoded::to_json(self : BaselineDecoded) -> Json {
  {
    "frame": self.coded_image.frame.to_json(),
    "planes": Json::array(
      self.planes.map(plane => {
        match plane {
          Samples(value) => value.to_json()
          Mapped(value) =>
            {
              "width": value.width,
              "height": value.height,
              "entry_width": value.entry_width,
              "hex": hex_encode(value.data[:]),
            }
        }
      }),
    ),
    "coded_planes": Json::array(
      self.coded_image.planes.map(plane => plane.to_json()),
    ),
    "entropy_validated": true,
    "info": self.info.to_json(),
  }
}

///|
/// Host-neutral JSON adapter. File and process I/O remain in the calling host.
/// install_tables accepts complete table-only streams, installed transactionally
/// by the same decoder before inspecting or decoding the requested image.
pub fn baseline_bridge(
  operation : String,
  input : Json,
  limits~ : Limits = Limits::default(),
) -> Json raise JlsError {
  check_limits(limits)
  let object = image_json_object(input)
  if operation == "encode_baseline" {
    let image = BaselineImage::from_json(input, limits~)
    let options = BaselineEncodeOptions::from_json(input, limits~)
    let bytes = encode_baseline(image, options~, limits~)
    return { "hex": hex_encode(bytes[:]) }
  }
  if operation == "encode_mapping_tables" {
    let bytes = encode_mapping_tables(
      baseline_json_tables(object, limits),
      limits~,
    )
    return { "hex": hex_encode(bytes[:]) }
  }
  guard operation == "decode_baseline" || operation == "inspect_baseline" else {
    raise Invalid(0, "unknown baseline bridge operation")
  }
  let decoder = BaselineDecoder::new(limits~)
  if object.get("install_tables") is Some(values) {
    let streams = image_json_array(values)
    guard streams.length() <= limits.segments else {
      raise Limit(
        0, "baseline JSON table installation count exceeds segment budget",
      )
    }
    for value in streams {
      let text = image_json_string(value)
      guard text.length() / 2 <= limits.compressed_bytes else {
        raise Limit(0, "baseline JSON table stream exceeds input budget")
      }
      let bytes = hex_decode(text)
      decoder.install(bytes[:])
    }
  }
  let text = image_json_string(image_json_field(object, "hex"))
  guard text.length() / 2 <= limits.compressed_bytes else {
    raise Limit(0, "baseline JSON image stream exceeds input budget")
  }
  let bytes = hex_decode(text)
  if operation == "inspect_baseline" {
    decoder.inspect(bytes[:]).to_json()
  } else {
    decoder.decode(bytes[:]).to_json()
  }
}
