// SPDX-License-Identifier: BSD-3-Clause

///|
fn subset_sink(data : Array[Byte]) -> (Bytes) -> Unit raise ArchiveError {
  chunk => {
    for b in chunk {
      data.push(b)
    }
  }
}

///|
test "subset identity preserves payloads and index even if the sink edits the supplied selection" {
  let data = reader_test_bytes()
  let reads = []
  let reader = Reader::open(reader_test_source(data, reads))
  let before = reads.length()
  let frames = [0, 1]
  let out = []
  let sink = subset_sink(out)
  let result = reader.copy_subset(
    frames,
    part => {
      frames[0] = 2
      frames[1] = -1
      sink(part)
    },
    metadata=reader.spec().metadata,
  )
  assert_eq(Bytes::from_array(out), data)
  assert_eq(result.written_bytes, data.length().to_uint64())
  assert_eq(result.stats.tiles_selected, 8)
  assert_eq(result.stats.range_reads, 7)
  assert_eq(result.stats.tiles_decoded, 0)
  assert_eq(result.stats.decoded_samples, 0UL)
  assert_eq(reads.length(), before + 7)
  let mut at = before
  let mut cost = 0UL
  for entry in reader.entries() {
    if entry.mask_kind != 3 {
      let length = entry.jls_length + entry.mask_length
      assert_eq(reads[at], (entry.offset, length))
      cost += length.to_uint64()
      at += 1
    }
  }
  assert_eq(result.stats.compressed_bytes, cost)
}

///|
test "subset every aligned crop on a three-by-three grid matches source pixels and reordered payloads" {
  let spec = {
    ..reader_test_spec(),
    width: 11,
    height: 8,
    tile_width: 4,
    tile_height: 3,
    frames: 3,
    near: 3,
  }
  let codec = reader_test_codec([0])
  let src = pack(spec, codec, reader_test_tile)
  let source = Reader::from_bytes(src)
  let originals = source.entries()
  let frames = [2, 0]
  let xs = [0, 4, 8, 11]
  let ys = [0, 3, 6, 8]
  for left in 0..<3 {
    for right in (left + 1)..<4 {
      for top in 0..<3 {
        for bottom in (top + 1)..<4 {
          let region : Region = {
            x: xs[left],
            y: ys[top],
            width: xs[right] - xs[left],
            height: ys[bottom] - ys[top],
          }
          let out = []
          let result = source.copy_subset(
            frames,
            subset_sink(out),
            region~,
            metadata=b"selected",
          )
          let dst = Bytes::from_array(out)
          let target = Reader::from_bytes(dst)
          let actual = target.spec()
          assert_eq(result.written_bytes, dst.length().to_uint64())
          assert_eq(result.spec.width, region.width)
          assert_eq(actual.height, region.height)
          assert_eq(actual.metadata, b"selected")
          assert_eq(actual.frames, 2)
          assert_eq(actual.near, 3)
          assert_eq(actual.maximum, 1000)
          assert_eq(actual.nodata, spec.nodata)
          assert_eq(
            result.stats.tiles_selected,
            (right - left) * (bottom - top) * 2,
          )
          for tile in target.entries() {
            let row = (region.y + tile.y) / spec.tile_height
            let col = (region.x + tile.x) / spec.tile_width
            let old = originals[frames[tile.frame] * 9 + row * 3 + col]
            let a = old.offset.to_int()
            let b = tile.offset.to_int()
            let length = old.jls_length + old.mask_length
            assert_eq(tile.jls_length, old.jls_length)
            assert_eq(tile.mask_length, old.mask_length)
            assert_eq(tile.mask_kind, old.mask_kind)
            assert_eq(
              src[a:a + length].to_owned(),
              dst[b:b + length].to_owned(),
            )
          }
          for i, frame in frames {
            let original = source.read_region(frame, region, codec)
            let copied = target.read_region(i, { ..region, x: 0, y: 0, }, codec)
            assert_eq(copied.values, original.values)
            assert_eq(copied.valid, original.valid)
          }
        }
      }
    }
  }
}

///|
test "subset a missing edge tile has no payload reads and clears stale metadata by default" {
  let reads = []
  let source = Reader::open(reader_test_source(reader_test_bytes(), reads))
  let before = reads.length()
  let out = []
  let region : Region = { x: 0, y: 2, width: 3, height: 1, }
  let result = source.copy_subset([0], subset_sink(out), region~)
  assert_eq(result.stats.tiles_selected, 1)
  assert_eq(result.stats.range_reads, 0)
  assert_eq(result.stats.compressed_bytes, 0UL)
  assert_eq(result.written_bytes, 164UL)
  assert_eq(reads.length(), before)
  let target = Reader::from_bytes(Bytes::from_array(out))
  assert_eq(target.spec().metadata, b"")
  assert_eq(target.entries()[0].offset, 68UL)
  let block = target.read_region(0, { ..region, y: 0, }, reader_test_codec([0]))
  assert_eq(block.valid, [false, false, false])
  assert_true(block.values.all(x => x == 65535))
}

///|
test "subset invalid frames and cuts fail before first payload or sink callback" {
  let reads = []
  let source = Reader::open(reader_test_source(reader_test_bytes(), reads))
  let before = reads.length()
  let out = []
  let sink = subset_sink(out)
  for frames in [[], [-1], [2], [0, 0], [0, 1, 0]] {
    reader_test_error(() => ignore(source.copy_subset(frames, sink)))
  }
  let full : Region = { x: 0, y: 0, width: 5, height: 3, }
  for
    region in [
      { ..full, x: 1, width: 4, },
      { ..full, y: 1, height: 2, },
      { ..full, width: 4, },
      { ..full, height: 1, },
      { ..full, x: 3, width: 1, },
      { ..full, y: 2, height: 0, },
      { ..full, x: 3, width: 2147483647, },
      { ..full, y: 2, height: 2147483647, },
    ] {
    reader_test_error(() => ignore(source.copy_subset([0], sink, region~)))
  }
  assert_eq(reads.length(), before)
  assert_eq(out.length(), 0)
}

///|
test "subset checks exact output size, all selected tiles and mask work up front" {
  let data = reader_test_bytes()
  let exact = {
    ..Limits::default(),
    max_archive_bytes: data.length().to_uint64(),
    max_output_samples: 1,
    max_query_work_samples: 6UL,
    max_query_tiles: 8,
    max_metadata_bytes: 8,
  }
  let reads = []
  let out = []
  let sink = subset_sink(out)
  for
    limits in [
      { ..exact, max_query_work_samples: 5UL, },
      { ..exact, max_query_tiles: 7, },
      { ..exact, max_metadata_bytes: 9, },
      { ..exact, max_archive_bytes: exact.max_archive_bytes + 1UL, },
    ] {
    let source = Reader::open(reader_test_source(data, reads), limits~)
    let before = reads.length()
    let metadata = if limits.max_query_tiles < 8 ||
      limits.max_query_work_samples < 6UL {
      b"testmeta"
    } else {
      b"testmeta!"
    }
    expect_archive_limit(() => {
      ignore(source.copy_subset([0, 1], sink, metadata~))
    })
    assert_eq(reads.length(), before)
    assert_eq(out.length(), 0)
  }
  let source = Reader::from_bytes(data, limits=exact)
  let result = source.copy_subset([0, 1], sink, metadata=b"testmeta")
  assert_eq(result.written_bytes, exact.max_archive_bytes)
  assert_eq(Bytes::from_array(out), data)
}

///|
test "subset reads only selected tiles and withholds corrupt image or mask bytes" {
  let data = reader_test_bytes()
  let first = Reader::from_bytes(data).entries()[0]
  let start = first.offset.to_int()
  for pos in [start, start + first.jls_length] {
    let reads = []
    let source = Reader::open(
      reader_test_source(reader_test_changed(data, pos), reads),
    )
    let before = reads.length()
    let out = []
    let ok = source.copy_subset([1], subset_sink(out))
    assert_eq(ok.stats.range_reads, 4)
    assert_eq(reads.length(), before + 4)
    let copied = Reader::from_bytes(Bytes::from_array(out))
    assert_eq(copied.verify(reader_test_codec([0])).tiles_decoded, 4)
    let bad = []
    let rejected = try {
      ignore(source.copy_subset([0], subset_sink(bad)))
      false
    } catch {
      Integrity(_) => true
      other => raise other
    }
    assert_true(rejected)
    assert_eq(bad.length(), 68)
    assert_eq(reads.length(), before + 5)
  }
}

///|
test "subset rejects malformed packed and RLE masks with valid checksums" {
  let codec = reader_test_codec([0])
  let spec = {
    ..reader_test_spec(),
    width: 128,
    height: 1,
    tile_width: 128,
    frames: 1,
  }
  let runs = pack(spec, codec, _ => {
    (Array::make(256, 23), Array::makei(128, p => p < 64))
  })
  for data in [reader_test_bytes(), runs] {
    let entries = Reader::from_bytes(data).entries()
    let tile = entries[0]
    let at = tile.offset.to_int() + tile.jls_length
    let changed = data.to_array()
    if tile.mask_kind == 1 {
      changed[at] = b'\xff'
    } else {
      assert_eq(tile.mask_kind, 2)
      assert_eq(tile.mask_length, 3)
      changed[at + 2] = b'\x41'
    }
    let encoded = Bytes::from_array(changed)
    entries[0] = {
      ..tile,
      mask_crc: crc32(encoded[at:at + tile.mask_length].to_owned()),
    }
    let source = Reader::from_bytes(reader_test_reindex(encoded, entries))
    let out = []
    reader_test_error(() => ignore(source.copy_subset([0], subset_sink(out))))
    assert_eq(out.length(), 68)
  }
  let out = []
  ignore(
    Reader::from_bytes(runs).copy_subset(
      [0],
      subset_sink(out),
      metadata=spec.metadata,
    ),
  )
  assert_eq(Bytes::from_array(out), runs)
}

///|
test "subset propagates a short source read and a failing payload sink without further I/O" {
  let bytes = reader_test_bytes()
  let reads = []
  let input = reader_test_source(bytes, reads)
  let mut shorten = false
  let source = Reader::open({
    ..input,
    read: (at, n) => (input.read)(at, if shorten { n - 1 } else { n }),
  })
  let before = reads.length()
  shorten = true
  let out = []
  let short = try {
    ignore(source.copy_subset([1], subset_sink(out)))
    false
  } catch {
    Truncated(_) => true
    other => raise other
  }
  assert_true(short)
  assert_eq(out.length(), 68)
  assert_eq(reads.length(), before + 1)
  shorten = false
  let chunks = []
  let failed = try {
    ignore(
      source.copy_subset([1, 0], chunk => {
        chunks.push(chunk.length())
        if chunks.length() == 4 {
          raise Invalid("closed output")
        }
      }),
    )
    false
  } catch {
    Invalid(reason) => reason == "closed output"
    other => raise other
  }
  assert_true(failed)
  assert_eq(chunks, [64, 4, 24, 16])
  assert_eq(reads.length(), before + 3)
}

///|
test "subset copies CRC-valid coded bytes without promising valid reconstructed samples" {
  let data = reader_test_bytes()
  let entries = Reader::from_bytes(data).entries()
  let first = entries[0]
  let pos = first.offset.to_int()
  let raw = data.to_array()
  raw[pos] = b'\xff'
  let changed = Bytes::from_array(raw)
  entries[0] = {
    ..first,
    jls_crc: crc32(changed[pos:pos + first.jls_length].to_owned()),
  }
  let source = Reader::from_bytes(reader_test_reindex(changed, entries))
  let out = []
  let result = source.copy_subset([0], subset_sink(out))
  assert_eq(result.stats.tiles_decoded, 0)
  let target = Reader::from_bytes(Bytes::from_array(out))
  let calls = [0]
  reader_test_error(() => ignore(target.verify(reader_test_codec(calls))))
  assert_eq(calls[0], 1)
}
