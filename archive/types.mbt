// SPDX-License-Identifier: BSD-3-Clause

///|
pub(all) suberror ArchiveError {
  Invalid(String)
  Truncated(String)
  Limit(String)
  Integrity(String)
  Codec(String)
}

///|
pub fn ArchiveError::describe(self : ArchiveError) -> String {
  match self {
    Invalid(s) => "invalid archive: " + s
    Truncated(s) => "truncated archive: " + s
    Limit(s) => "archive resource limit: " + s
    Integrity(s) => "archive integrity error: " + s
    Codec(s) => "archive codec error: " + s
  }
}

///|
pub(all) struct Limits {
  max_tiles : Int32
  max_index_bytes : Int32
  max_metadata_bytes : Int32
  max_tile_samples : Int32
  max_tile_bytes : Int32
  max_output_samples : Int32
  max_query_tiles : Int32
  max_query_work_samples : UInt64
  max_archive_bytes : UInt64
}

///|
pub fn Limits::default() -> Limits {
  {
    max_tiles: 262144,
    max_index_bytes: 16777216,
    max_metadata_bytes: 1048576,
    max_tile_samples: 4194304,
    max_tile_bytes: 16777216,
    max_output_samples: 67108864,
    max_query_tiles: 8192,
    max_query_work_samples: 268435456UL,
    max_archive_bytes: 1099511627776UL,
  }
}

///|
pub fn Limits::validate(self : Limits) -> Unit raise ArchiveError {
  guard self.max_tiles >= 1 &&
    self.max_index_bytes >= 56 &&
    self.max_metadata_bytes >= 0 &&
    self.max_tile_samples >= 1 &&
    self.max_tile_bytes >= 1 &&
    self.max_output_samples >= 1 &&
    self.max_query_tiles >= 1 &&
    self.max_query_work_samples >= 1UL &&
    self.max_archive_bytes >= 108UL else {
    raise Invalid("invalid resource budgets")
  }
}

///|
pub(all) struct Spec {
  width : Int32
  height : Int32
  frames : Int32
  channels : Int32
  bits : Int32
  maximum : Int32
  tile_width : Int32
  tile_height : Int32
  near : Int32
  nodata : Int32
  metadata : Bytes
}

///|
fn Spec::validate_fields(self : Spec) -> Unit raise ArchiveError {
  guard self.width > 0 &&
    self.height > 0 &&
    self.frames > 0 &&
    self.channels >= 1 &&
    self.channels <= 4 &&
    self.bits >= 2 &&
    self.bits <= 16 &&
    self.tile_width > 0 &&
    self.tile_width <= 65535 &&
    self.tile_height > 0 &&
    self.tile_height <= 65535 else {
    raise Invalid("invalid geometry, precision or JPEG-LS tile dimensions")
  }
  guard self.maximum >= 1 &&
    self.maximum < 1 << self.bits &&
    self.near >= 0 &&
    self.near <= 255 &&
    self.near <= self.maximum / 2 &&
    self.nodata >= 0 &&
    self.nodata <= 65535 else {
    raise Invalid("invalid sample maximum, NEAR or NoData value")
  }
}

///|
pub fn Spec::tile_columns(self : Spec) -> Int32 raise ArchiveError {
  self.validate_fields()
  1 + (self.width - 1) / self.tile_width
}

///|
pub fn Spec::tile_rows(self : Spec) -> Int32 raise ArchiveError {
  self.validate_fields()
  1 + (self.height - 1) / self.tile_height
}

///|
pub fn Spec::tile_count(self : Spec) -> Int32 raise ArchiveError {
  let columns = self.tile_columns()
  let rows = self.tile_rows()
  guard columns <= 2147483647 / rows else {
    raise Limit("per-frame tile count exceeds addressable index")
  }
  let per_frame = columns * rows
  guard per_frame <= 2147483647 / self.frames else {
    raise Limit("tile count exceeds addressable index")
  }
  per_frame * self.frames
}

///|
pub fn Spec::validate(
  self : Spec,
  limits~ : Limits = Limits::default(),
) -> Unit raise ArchiveError {
  self.validate_layout(self.metadata.length(), limits)
}

///|
// Reading the header must budget its declared metadata before fetching it.
// Even an archive of entirely missing tiles still has an entry for each tile.
fn Spec::validate_layout(
  self : Spec,
  metadata_length : Int32,
  limits : Limits,
) -> Unit raise ArchiveError {
  limits.validate()
  let count = self.tile_count()
  guard count <= limits.max_tiles && count <= limits.max_index_bytes / 56 else {
    raise Limit("tile index exceeds tile or byte budget")
  }
  guard metadata_length <= limits.max_metadata_bytes else {
    raise Limit("metadata exceeds budget")
  }
  let minimum = 108UL + metadata_length.to_uint64() + count.to_uint64() * 56UL
  guard minimum <= limits.max_archive_bytes else {
    raise Limit("archive framing and index exceed byte budget")
  }
  let w = self.width.min(self.tile_width)
  let h = self.height.min(self.tile_height)
  guard w <= limits.max_tile_samples / self.channels / h else {
    raise Limit("one tile exceeds decoded sample budget")
  }
}

///|
pub(all) struct TileInfo {
  index : Int32
  frame : Int32
  x : Int32
  y : Int32
  width : Int32
  height : Int32
  channels : Int32
  bits : Int32
  maximum : Int32
  near : Int32
  nodata : Int32
}

///|
pub fn TileInfo::pixel_count(self : TileInfo) -> Int32 raise ArchiveError {
  guard self.width > 0 &&
    self.height > 0 &&
    self.width <= 2147483647 / self.height else {
    raise Limit("tile pixel count exceeds addressable array")
  }
  self.width * self.height
}

///|
pub fn TileInfo::sample_count(self : TileInfo) -> Int32 raise ArchiveError {
  let pixels = self.pixel_count()
  guard self.channels >= 1 &&
    self.channels <= 4 &&
    pixels <= 2147483647 / self.channels else {
    raise Limit("tile sample count exceeds addressable array")
  }
  pixels * self.channels
}

///|
pub fn Spec::tile_info(
  self : Spec,
  index : Int32,
) -> TileInfo raise ArchiveError {
  let count = self.tile_count()
  guard index >= 0 && index < count else {
    raise Invalid("tile index outside archive")
  }
  let columns = self.tile_columns()
  let rows = self.tile_rows()
  let per_frame = columns * rows
  let within_frame = index % per_frame
  let x = within_frame % columns * self.tile_width
  let y = within_frame / columns * self.tile_height
  {
    index,
    frame: index / per_frame,
    x,
    y,
    width: (self.width - x).min(self.tile_width),
    height: (self.height - y).min(self.tile_height),
    channels: self.channels,
    bits: self.bits,
    maximum: self.maximum,
    near: self.near,
    nodata: self.nodata,
  }
}

///|
pub(all) struct Tile {
  info : TileInfo
  values : Array[Int32]
  valid : Array[Bool]
}

///|
pub(all) struct Codec {
  name : String
  encode : (TileInfo, Array[Int32]) -> Bytes raise ArchiveError
  decode : (TileInfo, Bytes) -> Array[Int32] raise ArchiveError
}

///|
pub(all) struct Entry {
  offset : UInt64
  jls_length : Int32
  mask_length : Int32
  sample_count : Int32
  width : Int32
  height : Int32
  frame : Int32
  x : Int32
  y : Int32
  mask_kind : Int32
  jls_crc : UInt32
  mask_crc : UInt32
}

///|
pub(all) struct Source {
  size : UInt64
  read : (UInt64, Int32) -> Bytes raise ArchiveError
}

///|
pub(all) struct ReadStats {
  range_reads : Int32
  tiles_decoded : Int32
  tiles_selected : Int32
  compressed_bytes : UInt64
  decoded_samples : UInt64
}

///|
pub(all) struct Block {
  width : Int32
  height : Int32
  channels : Int32
  values : Array[Int32]
  valid : Array[Bool]
  stats : ReadStats
}

///|
pub(all) struct Region {
  x : Int32
  y : Int32
  width : Int32
  height : Int32
}

///|
pub fn Region::validate(self : Region, spec : Spec) -> Unit raise ArchiveError {
  guard self.x >= 0 &&
    self.y >= 0 &&
    self.width > 0 &&
    self.height > 0 &&
    self.x <= spec.width &&
    self.y <= spec.height &&
    self.width <= spec.width - self.x &&
    self.height <= spec.height - self.y else {
    raise Invalid("region must be a nonempty rectangle inside the image")
  }
}
