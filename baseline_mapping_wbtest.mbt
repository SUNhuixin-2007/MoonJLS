// SPDX-License-Identifier: BSD-3-Clause

///|
fn mapping_test_bytes(values : Array[Int32]) -> Bytes {
  Bytes::from_array(values.map(value => value.to_byte()))
}

///|
fn mapping_test_table(
  id : Int32,
  width : Int32,
  entries : Int32,
) -> MappingTable {
  {
    id,
    entry_width: width,
    data: Bytes::from_array(
      Array::makei(width * entries, i => (i % 251).to_byte()),
    ),
  }
}

///|
test "mapping preserves arbitrary width bytes and validates SOS MAXVAL" {
  let tables = MappingTables::new()
  // A palette's bytes need not be interpreted as numeric samples or RGB.
  let payload = mapping_test_bytes([
    2, 5, 3, 255, 255, 255, 255, 0, 0, 0, 255, 0, 0, 0, 255,
  ])
  tables.consume(payload[:], 19)
  let table = tables.require(5, 3)
  assert_eq(table.entry_width, 3)
  assert_eq(
    table.map_samples([3, 0, 2]),
    mapping_test_bytes([0, 0, 255, 255, 255, 255, 0, 255, 0]),
  )
  expect_jls_error(() => ignore(tables.require(5, 2)))
  expect_jls_error(() => ignore(tables.require(4, 3)))
  expect_jls_error(() => ignore(tables.require(0, 3)))
  expect_jls_error(() => ignore(tables.require(5, 65536)))
  expect_jls_error(() => ignore(table.map_samples([4])))
  expect_jls_error(() => ignore(table.map_samples([-1])))
  expect_jls_error(() => ignore(table.map_samples([0, 1], maximum_bytes=5)))
  assert_eq(table.map_samples([], maximum_bytes=0), b"")
}

///|
test "mapping continuation roundtrips at the 16-bit segment length boundary" {
  for width in [1, 2, 3, 7, 255] {
    let capacity = 65530 / width
    let entries = (capacity + 6).min(65536)
    let original = mapping_test_table(width, width, entries)
    let segments = original.to_lse_payloads()
    assert_eq(segments.length(), 2)
    assert_eq(segments[0].length(), 3 + capacity * width)
    assert_eq(segments[0][0].to_int(), 2)
    assert_eq(segments[1][0].to_int(), 3)
    assert_true(segments[0].length() + 2 <= 65535)
    let tables = MappingTables::new()
    tables.consume(segments[0][:], 0)
    expect_jls_error(() => ignore(tables.require(width, entries - 1)))
    tables.consume(segments[1][:], segments[0].length() + 4)
    let restored = tables.require(width, entries - 1)
    assert_eq(restored, original)
    assert_eq(
      restored.map_samples([capacity - 1, capacity, entries - 1]).length(),
      3 * width,
    )
  }
}

///|
test "mapping continuation requires adjacent matching full-sized segments" {
  let original = mapping_test_table(17, 3, 21845)
  let segments = original.to_lse_payloads()
  let tables = MappingTables::new()
  expect_jls_error(() => tables.consume(segments[1][:], 0))
  tables.consume(segments[0][:], 0)
  let wrong_width = mapping_test_bytes([3, 17, 1, 9])
  expect_jls_error(() => tables.consume(wrong_width[:], 0))
  let wrong_id = mapping_test_bytes([3, 18, 3, 0, 0, 0])
  expect_jls_error(() => tables.consume(wrong_id[:], 0))
  tables.interrupt()
  expect_jls_error(() => tables.consume(segments[1][:], 0))
  // The mere presence of an old table does not allow an orphan continuation.
  assert_eq(tables.tables().length(), 1)
  let small = mapping_test_bytes([2, 17, 3, 1, 2, 3, 4, 5, 6])
  let extra = mapping_test_bytes([3, 17, 3, 7, 8, 9])
  tables.consume(small[:], 0)
  expect_jls_error(() => tables.consume(extra[:], 0))
  assert_eq(tables.require(17, 1).data, mapping_test_bytes([1, 2, 3, 4, 5, 6]))
}

///|
test "mapping continuation cannot exceed the maximum possible sample domain" {
  let table = mapping_test_table(1, 1, 65536)
  let segments = table.to_lse_payloads()
  let tables = MappingTables::new()
  tables.consume(segments[0][:], 0)
  let too_many = mapping_test_bytes([3, 1, 1, 1, 2, 3, 4, 5, 6, 7])
  expect_jls_error(() => tables.consume(too_many[:], 0))
  tables.consume(segments[1][:], 0)
  assert_eq(tables.require(1, 65535), table)
}

///|
test "mapping cache copies isolate partial and failed replacement transactions" {
  let original = mapping_test_table(7, 1, 65536)
  let segments = original.to_lse_payloads()
  let tables = MappingTables::new()
  tables.consume(segments[0][:], 0)
  let transaction = tables.copy()
  transaction.consume(segments[1][:], 0)
  assert_eq(transaction.require(7, 65535), original)
  expect_jls_error(() => ignore(tables.require(7, 65535)))
  tables.consume(segments[1][:], 0)
  let replacement = mapping_test_table(7, 2, 2)
  let second_transaction = tables.copy()
  second_transaction.install(replacement)
  assert_eq(second_transaction.require(7, 1), replacement)
  assert_eq(tables.require(7, 65535), original)
  second_transaction.interrupt()
  assert_eq(second_transaction.tables(), [replacement])
}

///|
test "mapping installation budgets are bounded and replacement is atomic" {
  let tables = MappingTables::new(limits={
    ..Limits::default(),
    metadata_bytes: 8,
  })
  let first = mapping_test_table(1, 1, 4)
  let second = mapping_test_table(2, 1, 4)
  tables.install(first)
  tables.install(second)
  expect_jls_error(() => tables.install(mapping_test_table(3, 1, 2)))
  expect_jls_error(() => tables.install(mapping_test_table(1, 1, 5)))
  assert_eq(tables.require(1, 3), first)
  assert_eq(tables.require(2, 3), second)
  let replacement = mapping_test_table(1, 2, 2)
  tables.install(replacement)
  assert_eq(tables.require(1, 1), replacement)
  let payload = mapping_test_bytes([2, 1, 1, 0, 1, 2, 3, 4])
  expect_jls_error(() => tables.consume(payload[:], 37))
  assert_eq(tables.require(1, 1), replacement)
  expect_jls_error(() => {
    ignore(
      MappingTables::new(limits={ ..Limits::default(), metadata_bytes: -1, }),
    )
  })
}

///|
test "mapping rejects malformed segment syntax and incomplete entries" {
  let tables = MappingTables::new()
  for
    values in [
      [],
      [2],
      [2, 1],
      [2, 0, 1, 0, 1],
      [2, 1, 0, 0, 1],
      [1, 1, 1, 0, 1],
      [2, 1, 1],
      [2, 1, 2, 0, 1, 2],
    ] {
    let wire = mapping_test_bytes(values)
    expect_jls_error(() => tables.consume(wire[:], 53))
  }
  for
    table in [
      mapping_test_table(0, 1, 2),
      mapping_test_table(256, 1, 2),
      mapping_test_table(1, 0, 2),
      mapping_test_table(1, 256, 2),
      mapping_test_table(1, 1, 1),
      mapping_test_table(1, 1, 65537),
    ] {
    expect_jls_error(() => tables.install(table))
    expect_jls_error(() => ignore(table.to_lse_payloads()))
  }
  assert_eq(tables.tables().length(), 0)
}

///|
test "point transform has the full inherited Al domain and mapping exclusion" {
  for precision in 2..<=16 {
    for pt in 0..<=15 {
      point_transform_validate(precision, pt, [0, 0])
      let full = (1 << precision) - 1
      let coded = point_transform_encode([0, full], precision, pt)
      assert_eq(coded, [0, full >> pt])
      let restored = point_transform_decode(coded, precision, pt)
      assert_eq(restored, [0, full >> pt << pt])
      assert_true(full - restored[1] <= point_transform_error_bound(0, pt))
    }
  }
  point_transform_validate(8, 0, [0, 255])
  expect_jls_error(() => point_transform_validate(8, 1, [5]))
  expect_jls_error(() => point_transform_validate(1, 0, []))
  expect_jls_error(() => point_transform_validate(17, 0, []))
  expect_jls_error(() => point_transform_validate(8, -1, []))
  expect_jls_error(() => point_transform_validate(8, 16, []))
  expect_jls_error(() => point_transform_validate(8, 0, [-1]))
  expect_jls_error(() => point_transform_validate(8, 0, [256]))
}

///|
test "inverse point transform preserves full preset output without clipping" {
  assert_eq(point_transform_decode([0, 1000, 4095], 12, 3), [0, 8000, 32760])
  assert_eq(point_transform_decode([65535], 16, 15), [2147450880])
  assert_eq(point_transform_encode([7, 4095], 12, 3), [0, 511])
  assert_eq(point_transform_error_bound(3, 3), 31)
  assert_eq(point_transform_error_bound(255, 15), 8388607)
  expect_jls_error(() => ignore(point_transform_encode([4096], 12, 0)))
  expect_jls_error(() => ignore(point_transform_encode([-1], 12, 0)))
  expect_jls_error(() => ignore(point_transform_decode([4096], 12, 3)))
  expect_jls_error(() => ignore(point_transform_decode([-1], 12, 3)))
  expect_jls_error(() => ignore(point_transform_error_bound(256, 0)))
}
