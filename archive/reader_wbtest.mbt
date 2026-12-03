// Framing tests deliberately use a small reversible byte codec. Independent
// JPEG-LS backend/file tests exercise the same Reader API separately.
// SPDX-License-Identifier: BSD-3-Clause

///|
fn reader_test_error(run : () -> Unit raise ArchiveError) -> Unit raise {
  let failed = try {
    run()
    false
  } catch {
    _ => true
  }
  assert_true(failed)
}

///|
fn reader_test_codec(calls : Array[Int32]) -> Codec {
  {
    name: "test-only-u16",
    encode: (_info, values) => {
      let data : Array[Byte] = []
      for value in values {
        data.push((value >> 8).to_byte())
        data.push(value.to_byte())
      }
      Bytes::from_array(data)
    },
    decode: (info, data) => {
      calls[0] += 1
      let count = info.sample_count()
      guard data.length() == count * 2 else {
        raise Codec("test raw tile length")
      }
      Array::makei(count, i => {
        (data[i * 2].to_int() << 8) | data[i * 2 + 1].to_int()
      })
    },
  }
}

///|
fn reader_test_spec() -> Spec {
  {
    width: 5,
    height: 3,
    frames: 2,
    channels: 2,
    bits: 10,
    maximum: 1000,
    tile_width: 3,
    tile_height: 2,
    near: 0,
    nodata: 65535,
    metadata: b"testmeta",
  }
}

///|
fn reader_test_value(
  frame : Int32,
  x : Int32,
  y : Int32,
  channel : Int32,
) -> Int32 {
  (frame * 107 + y * 31 + x * 17 + channel * 43) % 1001
}

///|
fn reader_test_tile(
  info : TileInfo,
) -> (Array[Int32], Array[Bool]) raise ArchiveError {
  let values = Array::makei(info.sample_count(), i => {
    let p = i / info.channels
    reader_test_value(
      info.frame,
      info.x + p % info.width,
      info.y + p / info.width,
      i % info.channels,
    )
  })
  let valid = Array::makei(info.pixel_count(), p => {
    info.index != 2 && !(info.index == 0 && p == 1)
  })
  (values, valid)
}

///|
fn reader_test_bytes() -> Bytes raise ArchiveError {
  pack(reader_test_spec(), reader_test_codec([0]), reader_test_tile)
}

///|
fn reader_test_source(bytes : Bytes, reads : Array[(UInt64, Int32)]) -> Source {
  {
    size: bytes.length().to_uint64(),
    read: (offset, length) => {
      reads.push((offset, length))
      guard length >= 0 &&
        offset <= bytes.length().to_uint64() &&
        length.to_uint64() <= bytes.length().to_uint64() - offset else {
        raise Truncated("test source range")
      }
      let at = offset.to_int()
      bytes[at:at + length].to_owned()
    },
  }
}

///|
fn reader_test_changed(bytes : Bytes, offset : Int32) -> Bytes {
  let changed = bytes.to_array()
  changed[offset] = (changed[offset].to_int() ^ 1).to_byte()
  Bytes::from_array(changed)
}

///|
fn reader_test_reindex(
  bytes : Bytes,
  entries : Array[Entry],
) -> Bytes raise ArchiveError {
  let (offset, _, _, _) = read_footer(bytes[bytes.length() - 40:].to_owned())
  let index : Array[Byte] = []
  for entry in entries {
    for byte in write_entry(entry) {
      index.push(byte)
    }
  }
  let coded_index = Bytes::from_array(index)
  let result = bytes[:offset.to_int()].to_array()
  for byte in coded_index {
    result.push(byte)
  }
  for byte in write_footer(offset, entries.length(), crc32(coded_index)) {
    result.push(byte)
  }
  Bytes::from_array(result)
}

///|
test "reader opening reads checked metadata and index without touching tile payloads" {
  let bytes = reader_test_bytes()
  let reads : Array[(UInt64, Int32)] = []
  let reader = Reader::open(reader_test_source(bytes, reads))
  let entries = reader.entries()
  assert_eq(reads.length(), 5)
  assert_eq(reader.open_stats().range_reads, 5)
  assert_eq(reader.open_stats().tiles_decoded, 0)
  assert_eq(reader.spec().metadata, b"testmeta")
  let body = 68UL + reader.spec().metadata.length().to_uint64()
  let (index_offset, _, _, _) = read_footer(
    bytes[bytes.length() - 40:].to_owned(),
  )
  for (offset, length) in reads {
    assert_true(offset + length.to_uint64() <= body || offset >= index_offset)
  }
  entries[0] = entries[1]
  assert_eq(reader.entries()[0].x, 0)
  assert_eq(reader.entries()[0].sample_count, 12)
}

///|
test "reader crops across edge tiles and frames using only intersecting payload ranges" {
  let bytes = reader_test_bytes()
  let reads : Array[(UInt64, Int32)] = []
  let reader = Reader::open(reader_test_source(bytes, reads))
  let before = reads.length()
  let calls = [0]
  let region : Region = { x: 2, y: 1, width: 3, height: 2, }
  let planned = reader.plan_region(1, region)
  assert_eq(planned.length(), 4)
  assert_eq(reads.length(), before)
  assert_eq(calls[0], 0)
  assert_true(planned.all(entry => entry.frame == 1))
  let block = reader.read_region(1, region, reader_test_codec(calls))
  assert_eq(block.values.length(), 12)
  for y in 0..<2 {
    for x in 0..<3 {
      assert_true(block.valid[y * 3 + x])
      for c in 0..<2 {
        assert_eq(
          block.values[(y * 3 + x) * 2 + c],
          reader_test_value(1, x + 2, y + 1, c),
        )
      }
    }
  }
  assert_eq(block.stats.tiles_selected, 4)
  assert_eq(block.stats.tiles_selected, planned.length())
  assert_eq(block.stats.tiles_decoded, 4)
  assert_eq(block.stats.decoded_samples, 30UL)
  assert_eq(calls[0], 4)
  assert_eq(reads.length() - before, 4)
  let entries = reader.entries()
  for i in before..<reads.length() {
    let (offset, length) = reads[i]
    assert_true(
      entries[4:].any(entry => {
        entry.offset == offset && entry.jls_length == length
      }),
    )
  }
}

///|
test "reader restores explicit NoData and all-missing tiles perform no reads or decoding" {
  let bytes = reader_test_bytes()
  let reads : Array[(UInt64, Int32)] = []
  let reader = Reader::open(reader_test_source(bytes, reads), limits={
    ..Limits::default(),
    max_query_work_samples: 1UL,
  })
  let calls = [0]
  let before = reads.length()
  let missing = reader.read_region(
    0,
    { x: 0, y: 2, width: 3, height: 1, },
    reader_test_codec(calls),
  )
  assert_eq(missing.values, [65535, 65535, 65535, 65535, 65535, 65535])
  assert_eq(missing.valid, [false, false, false])
  assert_eq(missing.stats.tiles_selected, 1)
  assert_eq(missing.stats.tiles_decoded, 0)
  assert_eq(missing.stats.decoded_samples, 0UL)
  assert_eq(reads.length(), before)
  assert_eq(calls[0], 0)
  let ordinary = Reader::from_bytes(bytes).read_region(
    0,
    { x: 0, y: 0, width: 3, height: 2, },
    reader_test_codec(calls),
  )
  assert_eq(ordinary.valid, [true, false, true, true, true, true])
  assert_eq(ordinary.values[2], 65535)
  assert_eq(ordinary.values[3], 65535)
  assert_eq(ordinary.values[0], reader_test_value(0, 0, 0, 0))
}

///|
test "reader enforces query budgets before performing payload I/O" {
  let bytes = reader_test_bytes()
  let region : Region = { x: 0, y: 0, width: 5, height: 2, }
  for
    limits in [
      { ..Limits::default(), max_output_samples: 19, },
      { ..Limits::default(), max_query_tiles: 1, },
      { ..Limits::default(), max_query_work_samples: 19UL, },
    ] {
    let reads : Array[(UInt64, Int32)] = []
    let reader = Reader::open(reader_test_source(bytes, reads), limits~)
    let before = reads.length()
    let calls = [0]
    reader_test_error(() => ignore(reader.plan_region(0, region)))
    reader_test_error(() => {
      ignore(reader.read_region(0, region, reader_test_codec(calls)))
    })
    assert_eq(reads.length(), before)
    assert_eq(calls[0], 0)
  }
}

///|
test "reader rejects source framing geometry and range corruption with valid index checksums" {
  let bytes = reader_test_bytes()
  let reader = Reader::from_bytes(bytes)
  let entries = reader.entries()
  let bad_offset = entries.copy()
  bad_offset[1] = { ..bad_offset[1], offset: bad_offset[1].offset + 1UL, }
  reader_test_error(() => {
    ignore(Reader::from_bytes(reader_test_reindex(bytes, bad_offset)))
  })
  let bad_geometry = entries.copy()
  bad_geometry[0] = { ..bad_geometry[0], x: 1, }
  reader_test_error(() => {
    ignore(Reader::from_bytes(reader_test_reindex(bytes, bad_geometry)))
  })
  let bad_samples = entries.copy()
  bad_samples[0] = { ..bad_samples[0], sample_count: 11, }
  reader_test_error(() => {
    ignore(Reader::from_bytes(reader_test_reindex(bytes, bad_samples)))
  })
  for position in [5, 68, bytes.length() - 1, bytes.length() - 41] {
    reader_test_error(() => {
      ignore(Reader::from_bytes(reader_test_changed(bytes, position)))
    })
  }
  let short : Source = {
    size: bytes.length().to_uint64(),
    read: (_offset, _length) => b"",
  }
  reader_test_error(() => ignore(Reader::open(short)))
  reader_test_error(() => {
    ignore(
      Reader::from_bytes(bytes, limits={
        ..Limits::default(),
        max_index_bytes: 56,
      }),
    )
  })
}

///|
test "reader isolates unselected corruption and checks selected payload before codec invocation" {
  let bytes = reader_test_bytes()
  let entries = Reader::from_bytes(bytes).entries()
  let corrupted = reader_test_changed(bytes, entries[0].offset.to_int())
  let reader = Reader::from_bytes(corrupted)
  let calls = [0]
  let unrelated = reader.read_region(
    0,
    { x: 3, y: 0, width: 2, height: 2, },
    reader_test_codec(calls),
  )
  assert_eq(unrelated.stats.tiles_decoded, 1)
  calls[0] = 0
  reader_test_error(() => {
    ignore(
      reader.read_region(
        0,
        { x: 0, y: 0, width: 1, height: 1, },
        reader_test_codec(calls),
      ),
    )
  })
  assert_eq(calls[0], 0)
  let corrupt_mask = reader_test_changed(
    bytes,
    (entries[0].offset + entries[0].jls_length.to_uint64()).to_int(),
  )
  let mask_reader = Reader::from_bytes(corrupt_mask)
  reader_test_error(() => {
    ignore(
      mask_reader.read_region(
        0,
        { x: 0, y: 0, width: 1, height: 1, },
        reader_test_codec(calls),
      ),
    )
  })
  assert_eq(calls[0], 0)
  reader_test_error(() => ignore(reader.verify(reader_test_codec(calls))))
}

///|
test "reader full verification is explicit and rejects malformed codec output" {
  let bytes = reader_test_bytes()
  let reader = Reader::from_bytes(bytes)
  let calls = [0]
  let verified = reader.verify(reader_test_codec(calls))
  assert_eq(verified.tiles_selected, 8)
  assert_eq(verified.tiles_decoded, 7)
  assert_eq(verified.decoded_samples, 54UL)
  assert_eq(calls[0], 7)
  let broken = { ..reader_test_codec(calls), decode: (_info, _data) => [0], }
  reader_test_error(() => {
    ignore(reader.read_region(0, { x: 0, y: 0, width: 1, height: 1, }, broken))
  })
}

///|
test "reader preserves offsets above four GiB without reading unrelated body bytes" {
  let spec : Spec = {
    width: 1,
    height: 1,
    frames: 3,
    channels: 1,
    bits: 8,
    maximum: 255,
    tile_width: 1,
    tile_height: 1,
    near: 0,
    nodata: 255,
    metadata: b"",
  }
  let large_length = 2147483647
  let selected_offset = 68UL + large_length.to_uint64() * 2UL
  let tile_bytes = b"\x00\x07"
  let entries = Array::makei(3, i => {
    offset: if i == 0 {
      68UL
    } else if i == 1 {
      68UL + large_length.to_uint64()
    } else {
      selected_offset
    },
    jls_length: if i < 2 {
      large_length
    } else {
      2
    },
    mask_length: 0,
    sample_count: 1,
    width: 1,
    height: 1,
    frame: i,
    x: 0,
    y: 0,
    mask_kind: 0,
    jls_crc: if i == 2 {
      crc32(tile_bytes)
    } else {
      0U
    },
    mask_crc: 0U,
  })
  let index_data : Array[Byte] = []
  for entry in entries {
    for byte in write_entry(entry) {
      index_data.push(byte)
    }
  }
  let index_data = Bytes::from_array(index_data)
  let index_offset = selected_offset + 2UL
  let footer = write_footer(index_offset, 3, crc32(index_data))
  let header = write_header(spec)
  let size = index_offset + 168UL + 40UL
  let reads : Array[(UInt64, Int32)] = []
  let source : Source = {
    size,
    read: (offset, length) => {
      reads.push((offset, length))
      if offset == 0UL && length == 64 {
        header
      } else if offset == 64UL && length == 4 {
        b"\x00\x00\x00\x00"
      } else if offset == index_offset && length == 168 {
        index_data
      } else if offset == size - 40UL && length == 40 {
        footer
      } else if offset == selected_offset && length == 2 {
        tile_bytes
      } else {
        raise Invalid("virtual source forbids unrelated range reads")
      }
    },
  }
  let reader = Reader::open(source, limits={
    ..Limits::default(),
    max_tile_bytes: 2147483647,
  })
  let output = reader.read_region(
    2,
    { x: 0, y: 0, width: 1, height: 1, },
    reader_test_codec([0]),
  )
  assert_eq(output.values, [7])
  assert_eq(output.stats.range_reads, 1)
  assert_eq(output.stats.compressed_bytes, 2UL)
  assert_true(selected_offset > 4294967295UL)
  assert_eq(reads[reads.length() - 1], (selected_offset, 2))
}
