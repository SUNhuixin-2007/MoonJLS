// SPDX-License-Identifier: BSD-3-Clause

///|
test "baseline JSON decodes the published H12 palette without losing Wt bytes" {
  // T.87 H.4.5/H.12's independently published 49-byte image, not a local
  // encode/decode roundtrip. The four entries are white/red/green/blue.
  let prefix = "ffd8fff7000b020004000301011100"
  let table = "fff80011020503ffffffff000000ff000000ff"
  let scan = "ffda0008010105000000db95f0ffd9"
  let request : Json = { "hex": prefix + table + scan }
  let output = image_json_object(baseline_bridge("decode_baseline", request))
  let planes = image_json_array(image_json_field(output, "planes"))
  assert_eq(planes, [
    {
      "width": 3,
      "height": 4,
      "entry_width": 3,
      "hex": "ffffffffffffff0000ff0000ff000000ff0000ff0000ff000000ff0000ff0000ff0000ff",
    },
  ])
  assert_eq(image_json_field(output, "entropy_validated"), Json::boolean(true))
  let abbreviated : Json = {
    "hex": prefix + scan,
    "install_tables": ["ffd8" + table + "ffd9"],
  }
  let reused = image_json_object(
    baseline_bridge("decode_baseline", abbreviated),
  )
  assert_eq(
    image_json_field(reused, "planes"),
    image_json_field(output, "planes"),
  )
  expect_jls_error(() => {
    ignore(baseline_bridge("decode_baseline", { "hex": prefix + scan }))
  })
}

///|
test "baseline JSON point transform uses independent coded-domain golden reconstruction" {
  // Official Pt=0 entropy plus a standard-derived Pt=3 header; the old
  // reference cannot decode nonzero Pt, so expected output is explicitly shifted.
  let output = image_json_object(
    baseline_bridge("decode_baseline", {
      "hex": "ffd8fff7000b080001000901011100ffda0008010100010003e7b80180ffd9",
    }),
  )
  assert_eq(
    image_json_field(output, "planes"),
    Json::array([
      {
        "width": 9,
        "height": 1,
        "samples": [0, 0, 0, 48, 72, 128, 128, 248, 248],
      },
    ]),
  )
  assert_eq(
    image_json_field(output, "coded_planes"),
    Json::array([
      { "width": 9, "height": 1, "samples": [0, 0, 0, 6, 9, 16, 16, 31, 31] },
    ]),
  )
}

///|
test "baseline JSON restart values retain unsigned 32-bit precision and reject invalid domains" {
  assert_eq(baseline_json_restart(Json::number(4294967295.0)), 4294967295UL)
  assert_eq(baseline_json_restart(Json::string("4294967295")), 4294967295UL)
  for
    value in [
      Json::number(-1.0),
      Json::number(0.5),
      Json::number(4294967296.0),
      Json::string("4294967296"),
      Json::string("99999999999"),
      Json::string("-1"),
      Json::string("1.5"),
      Json::string(""),
      Json::boolean(true),
    ] {
    expect_jls_error(() => ignore(baseline_json_restart(value)))
  }
}

///|
test "baseline JSON validates sampling counts and budgets before materializing samples" {
  let frame : Json = {
    "width": 8,
    "height": 3,
    "bits": 8,
    "components": [{ "id": 1, "h": 2, "v": 2 }, { "id": 2, "h": 1, "v": 1 }],
  }
  expect_jls_error(() => {
    ignore(
      BaselineFrame::from_json(frame, limits={
        ..Limits::default(),
        samples: 29,
      }),
    )
  })
  expect_jls_error(() => {
    ignore(
      BaselineImage::from_json({
        "frame": frame,
        "planes": [{ "width": 8, "height": 3, "samples": [] }],
      }),
    )
  })
  expect_jls_error(() => {
    ignore(
      BaselineEncodeOptions::from_json({
        "scans": [{ "components": [0, 1], "mapping": [0] }],
      }),
    )
  })
  expect_jls_error(() => {
    ignore(
      baseline_bridge(
        "encode_mapping_tables",
        { "tables": [{ "id": 1, "width": 1, "hex": "00010203" }] },
        limits={ ..Limits::default(), metadata_bytes: 3, },
      ),
    )
  })
}
