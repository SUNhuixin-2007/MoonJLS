// SPDX-License-Identifier: BSD-3-Clause

///|
fn expect_archive_limit(run : () -> Unit raise ArchiveError) -> Unit raise {
  let limited = try {
    run()
    false
  } catch {
    Limit(_) => true
    other => raise other
  }
  assert_true(limited)
}

///|
test "spec header and writer agree on the exact framing cost including metadata" {
  let spec = reader_test_spec()
  let header = write_header(spec)
  let minimum = 108UL +
    spec.metadata.length().to_uint64() +
    56UL * spec.tile_count().to_uint64()
  let exact = { ..Limits::default(), max_archive_bytes: minimum, }
  let short = { ..exact, max_archive_bytes: minimum - 1UL, }
  expect_archive_limit(() => spec.validate(limits=short))
  expect_archive_limit(() => ignore(read_header(header, short)))
  let calls = [0]
  let codec = reader_test_codec(calls)
  let writes : Array[Int32] = []
  let sink : (Bytes) -> Unit raise ArchiveError = bytes => {
    writes.push(bytes.length())
  }
  expect_archive_limit(() => {
    ignore(Writer::new(spec, codec, sink, limits=short))
  })
  assert_eq(writes.length(), 0)
  spec.validate(limits=exact)
  let (_, length) = read_header(header, exact)
  assert_eq(length, spec.metadata.length())
  let writer = Writer::new(spec, codec, sink, limits=exact)
  for i in 0..<spec.tile_count() {
    let info = spec.tile_info(i)
    writer.push(
      Array::make(info.sample_count(), -1),
      Array::make(info.pixel_count(), false),
    )
  }
  assert_eq(writes, [64, 4, length])
  writer.finish()
  assert_eq(writes, [64, 4, length, 56 * spec.tile_count(), 40])
  assert_eq(writer.bytes_written(), minimum)
  assert_eq(calls[0], 0)
}

///|
test "writer accounts for the mask before encoding and reserves the tail on each tile" {
  let spec = {
    ..writer_test_spec(),
    width: 2,
    height: 1,
    frames: 1,
    metadata: b"",
  }
  let basic = writer_test_codec()
  let mut encodes = 0
  let codec : Codec = {
    ..basic,
    encode: (info, samples) => {
      encodes += 1
      (basic.encode)(info, samples)
    },
  }
  // 164 framing bytes plus one mask byte and four test-codec bytes.
  let exact = {
    ..Limits::default(),
    max_tile_bytes: 5,
    max_archive_bytes: 169UL,
  }
  for
    limits in [
      { ..exact, max_tile_bytes: 1, },
      { ..exact, max_archive_bytes: 165UL, },
      { ..exact, max_tile_bytes: 4, },
      { ..exact, max_archive_bytes: 168UL, },
    ] {
    let writes : Array[Int32] = []
    let before = encodes
    let writer = Writer::new(spec, codec, b => writes.push(b.length()), limits~)
    expect_archive_limit(() => writer.push([42, -1], [true, false]))
    let impossible = limits.max_tile_bytes == 1 ||
      limits.max_archive_bytes == 165UL
    assert_eq(encodes - before, if impossible { 0 } else { 1 })
    assert_eq(writes, [64, 4])
    assert_eq(writer.bytes_written(), 68UL)
    assert_eq(writer.tiles_written(), 0)
    writer_expect_error(() => writer.finish())
    writer_expect_error(() => writer.push([0, 0], [false, false]))
  }
  let bytes = pack(spec, codec, _ => ([42, -1], [true, false]), limits=exact)
  assert_eq(bytes.length(), 169)
  let reader = Reader::from_bytes(bytes, limits=exact)
  assert_eq(reader.verify(codec).compressed_bytes, 5UL)
}

///|
test "index rejects impossible RLE sizes before payload I/O and accepts varint boundaries" {
  let bytes = reader_test_bytes()
  let entries = Reader::from_bytes(bytes).entries()
  let first = entries[0]
  // Keep the body length, every offset, and the index and footer CRCs valid.
  // Six pixels can encode at most six one-byte runs plus the state byte.
  entries[0] = {
    ..first,
    mask_kind: 2,
    mask_length: 8,
    jls_length: first.jls_length + first.mask_length - 8,
  }
  let malformed = reader_test_reindex(bytes, entries)
  let reads : Array[(UInt64, Int32)] = []
  let rejected = try {
    ignore(Reader::open(reader_test_source(malformed, reads)))
    false
  } catch {
    Invalid(_) => true
    other => raise other
  }
  assert_true(rejected)
  let (index_offset, _, _, _) = read_footer(
    bytes[bytes.length() - 40:].to_owned(),
  )
  for (offset, size) in reads {
    assert_true(
      offset + size.to_uint64() <= first.offset || offset >= index_offset,
    )
  }
  for pixels in [1, 2, 127, 128, 129, 16383, 16384, 16385, 2147483647] {
    let run : Array[Byte] = [b'\x00']
    push_run(run, pixels)
    check_run_mask_size(run.length(), pixels)
    format_expect_error(() => check_run_mask_size(run.length() - 1, pixels))
    if pixels < 2147483646 {
      check_run_mask_size(pixels + 1, pixels)
      format_expect_error(() => check_run_mask_size(pixels + 2, pixels))
    }
  }
  assert_eq(decode_mask(2, b"\x01\x01\x01\x01", 3, Limits::default()), [
    true, false, true,
  ])
}

///|
test "verification plans all work before I/O and a rejected scan leaves the reader reusable" {
  let bytes = reader_test_bytes()
  let exact = {
    ..Limits::default(),
    max_query_tiles: 8,
    max_query_work_samples: 54UL,
  }
  for
    limits in [
      { ..exact, max_query_tiles: 7, },
      { ..exact, max_query_work_samples: 53UL, },
    ] {
    let reads : Array[(UInt64, Int32)] = []
    let calls = [0]
    let codec = reader_test_codec(calls)
    let reader = Reader::open(reader_test_source(bytes, reads), limits~)
    let opened = reads.length()
    expect_archive_limit(() => ignore(reader.verify(codec)))
    assert_eq(reads.length(), opened)
    assert_eq(calls[0], 0)
    let area : Region = { x: 0, y: 0, width: 1, height: 1, }
    let plan = reader.plan_region(0, area)
    plan.clear()
    reader.entries().clear()
    let result = reader.read_region(0, area, codec)
    assert_eq(result.values, [0, 43])
    assert_eq(result.stats.range_reads, 2)
    assert_eq(reads.length(), opened + 2)
    assert_eq(calls[0], 1)
  }
  let stats = Reader::from_bytes(bytes, limits=exact).verify(
    reader_test_codec([0]),
  )
  assert_eq(stats.tiles_selected, 8)
  assert_eq(stats.tiles_decoded, 7)
  assert_eq(stats.decoded_samples, 54UL)
}

///|
test "failed index or footer writes never count the failed bytes or allow a retry" {
  let spec = {
    ..writer_test_spec(),
    width: 1,
    height: 1,
    frames: 1,
    metadata: b"",
  }
  for fail_at in [56, 40] {
    let output : Array[Byte] = []
    let writer = Writer::new(spec, writer_test_codec(), data => {
      if data.length() == fail_at {
        raise Invalid("test sink refused the tail")
      }
      for byte in data {
        output.push(byte)
      }
    })
    writer.push([99], [true])
    writer_expect_error(() => writer.finish())
    let expected = if fail_at == 56 { 70 } else { 126 }
    assert_eq(output.length(), expected)
    assert_eq(writer.bytes_written(), expected.to_uint64())
    writer_expect_error(() => writer.finish())
    writer_expect_error(() => writer.push([7], [true]))
    assert_eq(output.length(), expected)
    reader_test_error(() => {
      ignore(Reader::from_bytes(Bytes::from_array(output)))
    })
  }
}
