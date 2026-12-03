///|
fn writer_test_spec() -> Spec {
  {
    width: 5,
    height: 3,
    frames: 2,
    channels: 1,
    bits: 10,
    maximum: 1000,
    tile_width: 3,
    tile_height: 2,
    near: 0,
    nodata: 65535,
    metadata: b"{\"unit\":\"counts\"}",
  }
}

///|
// This deterministic stand-in tests framing, ownership and callback behavior.
// Production JPEG-LS reuse is exercised by test_archive_upstream.py separately.
fn writer_test_codec() -> Codec {
  {
    name: "test-only-unsigned16",
    encode: (_info, values) => {
      let data : Array[Byte] = []
      for value in values {
        data.push((value >> 8).to_byte())
        data.push(value.to_byte())
      }
      Bytes::from_array(data)
    },
    decode: (info, bytes) => {
      guard bytes.length() == info.sample_count() * 2 else {
        raise Codec("test-only payload length mismatch")
      }
      Array::makei(info.sample_count(), i => {
        (bytes[i * 2].to_int() << 8) | bytes[i * 2 + 1].to_int()
      })
    },
  }
}

///|
fn writer_expect_error(f : () -> Unit raise ArchiveError) -> Unit raise {
  let rejected = try {
    f()
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
test "archive writer rejects incomplete tiles and remains failed after callbacks" {
  let spec = writer_test_spec()
  let bytes : Array[Byte] = []
  let writer = Writer::new(spec, writer_test_codec(), b => {
    for value in b {
      bytes.push(value)
    }
  })
  assert_eq(writer.tiles_written(), 0)
  writer_expect_error(() => writer.finish())
  writer_expect_error(() => writer.push([1], [true]))
  assert_true(Bytes::from_array(bytes).length() < 108)
  let failing = Writer::new(spec, writer_test_codec(), b => {
    if b.length() == 12 {
      raise Codec("destination write failed")
    }
  })
  let tile = spec.tile_info(0)
  writer_expect_error(() => {
    failing.push(
      Array::make(tile.sample_count(), 1),
      Array::make(tile.pixel_count(), true),
    )
  })
  assert_eq(failing.tiles_written(), 0)
  writer_expect_error(() => failing.finish())
}

///|
test "archive writer missing tiles skip the codec and preserve explicit validity" {
  let spec = writer_test_spec()
  let mut calls = 0
  let basic = writer_test_codec()
  let codec : Codec = {
    ..basic,
    encode: (info, values) => {
      calls += 1
      (basic.encode)(info, values)
    },
  }
  let packed = pack(spec, codec, info => {
    (
      Array::make(info.sample_count(), -999),
      Array::make(info.pixel_count(), false),
    )
  })
  assert_eq(calls, 0)
  assert_eq(
    packed.length(),
    108 + spec.metadata.length() + 56 * spec.tile_count(),
  )
  let reader = Reader::open({
    size: packed.length().to_uint64(),
    read: (offset, length) => {
      packed[offset.to_int():offset.to_int() + length].to_owned()
    },
  })
  let block = reader.read_region(1, { x: 1, y: 1, width: 3, height: 2, }, codec)
  assert_eq(block.values, Array::make(6, 65535))
  assert_eq(block.valid, Array::make(6, false))
  assert_eq(block.stats.tiles_decoded, 0)
  assert_eq(block.stats.range_reads, 0)
}

///|
test "archive writer verifies declared error bounds and rejects output over budget" {
  let spec = writer_test_spec()
  let basic = writer_test_codec()
  let wrong : Codec = {
    ..basic,
    decode: (info, _) => Array::make(info.sample_count(), 17),
  }
  let writer = Writer::new(spec, wrong, _ => ())
  let info = spec.tile_info(0)
  writer_expect_error(() => {
    writer.push(
      Array::make(info.sample_count(), 1),
      Array::make(info.pixel_count(), true),
    )
  })
  assert_eq(writer.tiles_written(), 0)
  writer_expect_error(() => writer.finish())
  let minimum = 108 + spec.metadata.length() + spec.tile_count() * 56
  let bounded = Writer::new(spec, basic, _ => (), limits={
    ..Limits::default(),
    max_archive_bytes: minimum.to_uint64(),
  })
  writer_expect_error(() => {
    bounded.push(
      Array::make(info.sample_count(), 1),
      Array::make(info.pixel_count(), true),
    )
  })
  writer_expect_error(() => bounded.finish())
  writer_expect_error(() => {
    ignore(
      Writer::new(spec, basic, _ => (), limits={
        ..Limits::default(),
        max_archive_bytes: (minimum - 1).to_uint64(),
      }),
    )
  })
}

///|
test "archive writer rejects reentrant mutation without changing the active tile" {
  let spec = writer_test_spec()
  let slot : Array[Writer] = []
  let mut rejected = 0
  let writer = Writer::new(spec, writer_test_codec(), bytes => {
    if !slot.is_empty() && bytes.length() > 0 {
      let failed = try {
        slot[0].finish()
        false
      } catch {
        Invalid(_) => true
        other => raise other
      }
      guard failed else {
        raise Invalid("reentrant finish unexpectedly succeeded")
      }
      rejected += 1
    }
  })
  slot.push(writer)
  for index in 0..<spec.tile_count() {
    let info = spec.tile_info(index)
    writer.push(
      Array::make(info.sample_count(), index),
      Array::make(info.pixel_count(), true),
    )
  }
  writer.finish()
  assert_eq(writer.tiles_written(), spec.tile_count())
  assert_true(rejected > 0)
  writer_expect_error(() => writer.finish())
}
