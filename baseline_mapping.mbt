// T.87 C.2.4.1.2/3 and C.3/4 mapping-table syntax, and 4.3.2 point transforms.
// SPDX-License-Identifier: BSD-3-Clause

///|
/// Mapping entries are uninterpreted byte sequences, not integer colour values.
#derive(Eq, @debug.Debug)
pub(all) struct MappingTable {
  id : Int32
  entry_width : Int32
  data : Bytes
}

///|
struct MappingAssembly {
  id : Int32
  entry_width : Int32
  mut data : Bytes
  chunk_entries : Array[Int32]
}

///|
/// Application-owned table state can persist between table-only and abbreviated
/// image streams. Decoders should parse into copy() and commit only on success.
pub struct MappingTables {
  tables : Array[MappingAssembly]
  limits : Limits
  mut used_bytes : Int32
  mut last_id : Int32?
}

///|
pub fn MappingTables::new(
  limits~ : Limits = Limits::default(),
) -> MappingTables raise JlsError {
  check_limits(limits)
  { tables: [], limits, used_bytes: 0, last_id: None, }
}

///|
pub fn MappingTables::copy(self : MappingTables) -> MappingTables {
  {
    tables: self.tables.map(table => {
      id: table.id,
      entry_width: table.entry_width,
      data: table.data,
      chunk_entries: table.chunk_entries.map(n => n),
    }),
    limits: self.limits,
    used_bytes: self.used_bytes,
    last_id: self.last_id,
  }
}

///|
fn MappingTables::index(self : MappingTables, id : Int32) -> Int32 {
  for i in 0..<self.tables.length() {
    if self.tables[i].id == id {
      return i
    }
  }
  -1
}

///|
/// Ends the immediate LSE2/LSE3 continuation chain without clearing installed
/// tables. Call for every non-mapping marker, including SOI and EOI.
pub fn MappingTables::interrupt(self : MappingTables) -> Unit {
  self.last_id = None
}

///|
fn MappingTable::check_shape(
  self : MappingTable,
  at : Int32,
) -> Int32 raise JlsError {
  guard self.id >= 1 && self.id <= 255 else {
    raise Invalid(at, "mapping table identifier must be in 1..255")
  }
  guard self.entry_width >= 1 && self.entry_width <= 255 else {
    raise Invalid(at, "mapping table entry width must be in 1..255")
  }
  guard self.data.length() > 0 && self.data.length() % self.entry_width == 0 else {
    raise Invalid(at, "mapping table has an empty or partial entry")
  }
  let count = self.data.length() / self.entry_width
  guard count >= 2 && count <= 65536 else {
    raise Invalid(at, "complete mapping table must contain 2..65536 entries")
  }
  count
}

///|
/// Installs a complete table atomically, replacing a previous definition of the
/// same ID. Programmatic installation supplies the external table environment
/// permitted by abbreviated JPEG-LS image streams.
pub fn MappingTables::install(
  self : MappingTables,
  table : MappingTable,
  at~ : Int32 = 0,
) -> Unit raise JlsError {
  let count = table.check_shape(at)
  let index = self.index(table.id)
  let old_bytes = if index >= 0 { self.tables[index].data.length() } else { 0 }
  let retained_bytes = self.used_bytes - old_bytes
  guard table.data.length() <= self.limits.metadata_bytes - retained_bytes else {
    raise Limit(at, "installed mapping tables exceed metadata byte budget")
  }
  let capacity = 65530 / table.entry_width
  let chunks : Array[Int32] = []
  let mut remaining = count
  while remaining > 0 {
    let size = remaining.min(capacity)
    chunks.push(size)
    remaining -= size
  }
  let assembly = {
    id: table.id,
    entry_width: table.entry_width,
    data: table.data,
    chunk_entries: chunks,
  }
  if index < 0 {
    self.tables.push(assembly)
  } else {
    self.tables[index] = assembly
  }
  self.used_bytes = retained_bytes + table.data.length()
  self.last_id = None
}

///|
/// Processes the payload after the LSE length field. Both definition (ID=2) and
/// continuation (ID=3) carry TID, Wt and whole entries. MAXVAL is checked later,
/// when the table is selected by SOS, as required by T.87 C.2.4.1.2.
pub fn MappingTables::consume(
  self : MappingTables,
  payload : BytesView,
  offset : Int32,
) -> Unit raise JlsError {
  guard payload.length() >= 3 && payload.length() <= 65533 else {
    raise Invalid(offset, "invalid mapping LSE payload length")
  }
  let kind = payload[0].to_int()
  let id = payload[1].to_int()
  let width = payload[2].to_int()
  guard (kind == 2 || kind == 3) && id >= 1 && width >= 1 else {
    raise Invalid(offset, "invalid mapping LSE type, identifier or entry width")
  }
  let bytes = payload.length() - 3
  guard bytes > 0 && bytes % width == 0 else {
    raise Invalid(offset, "mapping LSE contains an empty or partial entry")
  }
  let count = bytes / width
  let capacity = 65530 / width
  let index = self.index(id)
  if kind == 2 {
    let old_bytes = if index >= 0 {
      self.tables[index].data.length()
    } else {
      0
    }
    let retained_bytes = self.used_bytes - old_bytes
    guard bytes <= self.limits.metadata_bytes - retained_bytes else {
      raise Limit(offset, "mapping tables exceed metadata byte budget")
    }
    let table = {
      id,
      entry_width: width,
      data: payload[3:].to_owned(),
      chunk_entries: [count],
    }
    if index < 0 {
      self.tables.push(table)
    } else {
      self.tables[index] = table
    }
    self.used_bytes = retained_bytes + bytes
  } else {
    guard self.last_id == Some(id) && index >= 0 else {
      raise Invalid(offset, "mapping continuation is not adjacent to its table")
    }
    let table = self.tables[index]
    guard table.entry_width == width else {
      raise Invalid(offset, "mapping continuation changes entry width")
    }
    let previous_count = table.chunk_entries[table.chunk_entries.length() - 1]
    guard previous_count == capacity else {
      raise Invalid(
        offset, "mapping continuation follows a short table segment",
      )
    }
    guard count <= 65536 - table.data.length() / width else {
      raise Invalid(offset, "mapping table exceeds the sample domain")
    }
    guard bytes <= self.limits.metadata_bytes - self.used_bytes else {
      raise Limit(offset, "mapping tables exceed metadata byte budget")
    }
    let out = @buffer.Buffer::Buffer()
    out.write_bytesview(table.data[:])
    out.write_bytesview(payload[3:])
    table.data = out.to_bytes()
    table.chunk_entries.push(count)
    self.used_bytes += bytes
  }
  self.last_id = Some(id)
}

///|
/// Resolves a nonzero SOS table selector against the MAXVAL currently in force.
pub fn MappingTables::require(
  self : MappingTables,
  id : Int32,
  maximum : Int32,
  at~ : Int32 = 0,
) -> MappingTable raise JlsError {
  guard id >= 1 && id <= 255 && maximum >= 1 && maximum <= 65535 else {
    raise Invalid(at, "invalid mapping selector or MAXVAL")
  }
  let index = self.index(id)
  guard index >= 0 else {
    raise Invalid(at, "selected mapping table is not installed")
  }
  let assembly = self.tables[index]
  guard assembly.data.length() / assembly.entry_width == maximum + 1 else {
    raise Invalid(at, "mapping table entry count disagrees with scan MAXVAL")
  }
  { id: assembly.id, entry_width: assembly.entry_width, data: assembly.data, }
}

///|
pub fn MappingTables::tables(self : MappingTables) -> Array[MappingTable] {
  self.tables.map(table => {
    id: table.id,
    entry_width: table.entry_width,
    data: table.data,
  })
}

///|
/// Total retained mapping-entry bytes, for a shared table/APP/COM budget.
pub fn MappingTables::byte_count(self : MappingTables) -> Int32 {
  self.used_bytes
}

///|
/// Produces LSE payloads (ID, TID, Wt, data), without marker or length bytes.
pub fn MappingTable::to_lse_payloads(
  self : MappingTable,
) -> Array[Bytes] raise JlsError {
  let count = self.check_shape(0)
  let capacity = 65530 / self.entry_width
  let payloads : Array[Bytes] = []
  let mut start = 0
  while start < count {
    let entries = (count - start).min(capacity)
    let out = @buffer.Buffer::Buffer()
    out.write_byte((if start == 0 { 2 } else { 3 }).to_byte())
    out.write_byte(self.id.to_byte())
    out.write_byte(self.entry_width.to_byte())
    let first = start * self.entry_width
    out.write_bytesview(self.data[first:first + entries * self.entry_width])
    payloads.push(out.to_bytes())
    start += entries
  }
  payloads
}

///|
/// Applies the sample-to-entry mapping. The caller chooses the byte-output
/// allocation limit; each entry is copied unchanged and has no assumed colour
/// space, byte order or numeric interpretation.
pub fn MappingTable::map_samples(
  self : MappingTable,
  samples : Array[Int32],
  maximum_bytes~ : Int32 = 268435456,
) -> Bytes raise JlsError {
  let count = self.check_shape(0)
  guard maximum_bytes >= 0 &&
    samples.length() <= maximum_bytes / self.entry_width else {
    raise Limit(0, "mapped sample output exceeds byte budget")
  }
  let out = @buffer.Buffer::Buffer()
  for value in samples {
    guard value >= 0 && value < count else {
      raise Invalid(0, "decoded sample exceeds selected mapping table")
    }
    let start = value * self.entry_width
    out.write_bytesview(self.data[start:start + self.entry_width])
  }
  out.to_bytes()
}

///|
/// Validates the inherited T.81 lossless Al/Pt domain and T.87's prohibition on
/// selecting a mapping table together with a nonzero point transform.
pub fn point_transform_validate(
  precision : Int32,
  point_transform : Int32,
  mapping_ids : Array[Int32],
) -> Unit raise JlsError {
  guard precision >= 2 &&
    precision <= 16 &&
    point_transform >= 0 &&
    point_transform <= 15 else {
    raise Invalid(0, "invalid precision or point transform (Al must be 0..15)")
  }
  for id in mapping_ids {
    guard id >= 0 && id <= 255 else {
      raise Invalid(0, "mapping selector must be in 0..255")
    }
    guard point_transform == 0 || id == 0 else {
      raise Invalid(0, "point transform cannot select a mapping table")
    }
  }
}

///|
pub fn point_transform_encode(
  samples : Array[Int32],
  precision : Int32,
  point_transform : Int32,
) -> Array[Int32] raise JlsError {
  point_transform_validate(precision, point_transform, [])
  let maximum = (1 << precision) - 1
  let transformed : Array[Int32] = []
  for value in samples {
    guard value >= 0 && value <= maximum else {
      raise Invalid(0, "point transform input exceeds sample precision")
    }
    transformed.push(value >> point_transform)
  }
  transformed
}

///|
pub fn point_transform_decode(
  samples : Array[Int32],
  precision : Int32,
  point_transform : Int32,
) -> Array[Int32] raise JlsError {
  point_transform_validate(precision, point_transform, [])
  // MAXVAL defaults to 2^P-1, even when Al is nonzero. T.87 4.3.2
  // prescribes multiplication, not clipping to the original sample precision.
  // The maximum product 65535 * 2^15 still fits a signed 32-bit Int.
  let maximum = (1 << precision) - 1
  let restored : Array[Int32] = []
  for value in samples {
    guard value >= 0 && value <= maximum else {
      raise Invalid(0, "coded sample exceeds frame precision")
    }
    restored.push(value << point_transform)
  }
  restored
}

///|
/// Absolute error bound after inverse point transform for ordinary integer
/// samples. The JPEG-LS NEAR bound itself applies before inverse transform.
pub fn point_transform_error_bound(
  near : Int32,
  point_transform : Int32,
) -> Int32 raise JlsError {
  guard near >= 0 &&
    near <= 255 &&
    point_transform >= 0 &&
    point_transform <= 15 else {
    raise Invalid(0, "invalid NEAR or point transform")
  }
  (near << point_transform) + (1 << point_transform) - 1
}
