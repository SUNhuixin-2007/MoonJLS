#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Create independently sourced samples for baseline mechanisms outside Annex E.

Golden entropy comes from the pinned official encoder. Point-transform and table
headers/outputs are then derived from the standard. The old reference decoder
does not implement these mechanisms, so its coverage is reported explicitly.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess
import tempfile

import t87_interop as reference
import t87_conformance as conformance


ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "fixtures/t87-baseline-syntax"
SOURCE = "https://www.itu.int/rec/T-REC-T.87-199806-I/en"


def segment(payload: bytes) -> bytes:
    assert len(payload) <= 65533
    return b"\xff\xf8" + (len(payload) + 2).to_bytes(2, "big") + payload


def marker_segment(marker: int, payload: bytes) -> bytes:
    return bytes([255, marker]) + (len(payload) + 2).to_bytes(2, "big") + payload


def generate() -> dict:
    assert reference.verified_reference(), "Pinned official Windows reference is required"
    cache = ROOT / "work/conformance/syntax-vectors"
    cache.mkdir(parents=True, exist_ok=True)
    cases = []
    transform_settings = [(8, pt, near) for pt in range(16) for near in (0, 1)]
    transform_settings += [(16, pt, near) for pt in range(16) for near in (0, 1)]
    transform_settings += [(2, pt, 0) for pt in (0, 1, 2, 15)]
    for precision, point_transform, near in transform_settings:
        original = ([0, 1, 2, 3] if precision == 2 else
                    [0, 7, 8, 63, 64, 127, 128, 247, 255] if precision == 8 else
                    [0, 1, 255, 256, 4095, 32767, 32768, 65534, 65535])
        maximum = (1 << precision) - 1
        coded = [value >> point_transform for value in original]
        request = dict(width=len(original), height=1, bits=precision, components=1, interleave=0,
                       near=near, preset=dict(maximum=maximum), samples=coded)
        label = f"point-transform-p{precision}-pt{point_transform}-near{near}"
        base = reference.encode(request, cache / label / "encode")
        reconstructed = reference.decode(base, request, cache / label / "decode-coded-domain")
        wire = bytearray(base)
        sos = wire.index(b"\xff\xda")
        length = int.from_bytes(wire[sos + 2:sos + 4], "big")
        wire[sos + 2 + length - 1] = point_transform
        cases.append(dict(
            label=label, source_kind="official-entropy-plus-standard-derived-transform",
            source_clause="T.87 4.3.2, C.2.3 and C.2.4.1.1; T.81 B.2.3 point-transform field",
            frame=dict(width=len(original), height=1, bits=precision, components=[dict(id=1, h=1, v=1)]),
            near=near, pt=point_transform, maximum=maximum,
            source_samples=original, encoded_domain_samples=coded,
            coded_reference_reconstruction=reconstructed,
            expected_samples=[value << point_transform for value in reconstructed],
            official_coded_domain_hex=base.hex(), wire_hex=bytes(wire).hex(),
            sha256=reference.sha256(bytes(wire)),
        ))

    # Small synthetic inputs retain independent official coded data. Only the
    # marker syntax (not entropy coding) is changed for these format vectors.
    basis = next(case for case in cases if case["label"] == "point-transform-p8-pt0-near0")
    base = bytes.fromhex(basis["official_coded_domain_hex"])
    for width in (2, 3, 4):
        for mechanism in ("dnl", "dri", "lse4-before", "lse4-after"):
            wire = bytearray(base)
            sof = wire.index(b"\xff\xf7")
            options = {}
            restart = 0
            if mechanism == "dnl":
                wire[sof + 5:sof + 7] = b"\0\0"
                wire[-2:-2] = marker_segment(0xDC, (1).to_bytes(width, "big"))
                options = dict(deferred_height=True, dnl_bytes=width)
            elif mechanism == "dri":
                restart = {2: 65535, 3: 16777215, 4: 4294967295}[width]
                sos = wire.index(b"\xff\xda")
                wire[sos:sos] = marker_segment(0xDD, restart.to_bytes(width, "big"))
                options = dict(restart_bytes=width)
            else:
                wire[sof + 5:sof + 9] = b"\0\0\0\0"
                payload = bytes([4, width]) + (1).to_bytes(width, "big") + (9).to_bytes(width, "big")
                position = sof if mechanism.endswith("before") else sof + 2 + int.from_bytes(wire[sof + 2:sof + 4], "big")
                wire[position:position] = segment(payload)
                options = dict(dimension_bytes=width, dimensions_before_frame=mechanism.endswith("before"))
            cases.append(dict(
                label=f"{mechanism}-{width * 8}bit", source_kind="official-entropy-plus-standard-derived-marker-syntax",
                source_clause="T.87 C.2.2, C.2.4.1.4 and C.2.4.2",
                frame=basis["frame"], near=0, pt=0, maximum=255,
                source_samples=basis["coded_reference_reconstruction"],
                expected_samples=basis["coded_reference_reconstruction"],
                official_coded_domain_hex=base.hex(), wire_hex=bytes(wire).hex(),
                encode_options=options, restart=str(restart),
                sha256=reference.sha256(bytes(wire)),
            ))

    indices = [0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3, 3]
    palette = bytes.fromhex("ffffff ff0000 00ff00 0000ff")
    # The published 49-byte example in T.87 informative Annex H.4.5/H.12.
    standard_example = bytes.fromhex(
        "ffd8fff7000b020004000301011100"
        "fff80011020503ffffff ff0000 00ff00 0000ff"
        "ffda0008010105000000db95f0ffd9"
    )
    cases.append(dict(
        label="published-palette-example-h12", source_kind="published-standard-example",
        source_clause="T.87 informative Annex H.4.5, Figures H.10-H.13",
        frame=dict(width=3, height=4, bits=2, components=[dict(id=1, h=1, v=1)]),
        near=0, pt=0, maximum=3, source_samples=indices,
        expected_samples=indices, table=dict(id=5, width=3, hex=palette.hex()),
        expected_mapped_hex=b"".join(palette[3 * i:3 * i + 3] for i in indices).hex(),
        expected_entropy_hex="db95f0", wire_hex=standard_example.hex(),
        sha256=reference.sha256(standard_example),
    ))

    request = dict(width=4, height=1, bits=16, components=1, interleave=0, near=0,
                   preset=dict(maximum=65535), samples=[0, 32768, 65535, 1])
    base = reference.encode(request, cache / "continued-table/encode")
    assert reference.decode(base, request, cache / "continued-table/decode") == request["samples"]
    table = bytes((17 * i + 19) % 256 for i in range(65536))
    table_segments = segment(bytes([2, 7, 1]) + table[:65530])
    table_segments += segment(bytes([3, 7, 1]) + table[65530:])
    sos = base.index(b"\xff\xda")
    wire = bytearray(base[:sos] + table_segments + base[sos:])
    new_sos = sos + len(table_segments)
    wire[new_sos + 6] = 7
    abbreviated = bytearray(base)
    abbreviated[sos + 6] = 7
    cases.append(dict(
        label="continued-table-and-abbreviated-image", source_kind="official-entropy-plus-standard-derived-table",
        source_clause="T.87 C.2.4.1.2/C.2.4.1.3 and C.3/C.4",
        frame=dict(width=4, height=1, bits=16, components=[dict(id=1, h=1, v=1)]),
        near=0, pt=0, maximum=65535, source_samples=request["samples"],
        expected_samples=request["samples"], table=dict(id=7, width=1, entries=65536),
        expected_mapped_hex=bytes(table[i] for i in request["samples"]).hex(),
        table_segment_entries=[65530, 6], wire_hex=bytes(wire).hex(),
        abbreviated_hex=bytes(abbreviated).hex(),
        table_only_hex=(b"\xff\xd8" + table_segments + b"\xff\xd9").hex(),
        official_coded_domain_hex=base.hex(), sha256=reference.sha256(bytes(wire)),
    ))
    return dict(
        format="moonjls.t87.baseline-syntax.v1",
        generated_at=datetime.now(timezone(timedelta(hours=8))).isoformat(),
        standard=SOURCE, reference=reference.reference_metadata(), cases=cases,
        coverage="Standard-derived baseline syntax/transform checks supplementing Annex E; not a replacement for clauses 8.2/8.3",
        reference_limits=[
            "The official locod binary rejects nonzero Pt with exit 10: Got shift != 0: not implemented.",
            "The official locod binary rejects the published H.12 mapping example with exit 10: bad marker length 17.",
            "Official raw-entropy encoding/decoding is used only with Pt=0 and no sample mapping, followed by explicitly described standard-derived headers and expected transformations.",
        ],
    )


def marker_records(wire: bytes) -> list[dict]:
    """Independent syntax walk, retaining exact entropy and raw marker payloads."""
    assert wire[:2] == b"\xff\xd8", "Missing SOI"
    records = []
    at = 2
    while at < len(wire):
        assert wire[at] == 255, ("Expected marker", at)
        while at < len(wire) and wire[at] == 255:
            at += 1
        assert at < len(wire)
        marker = wire[at]
        at += 1
        if marker == 217:
            assert at == len(wire), "Trailing image data"
            return records
        assert at + 2 <= len(wire)
        size = int.from_bytes(wire[at:at + 2], "big")
        assert size >= 2 and at + size <= len(wire)
        payload = wire[at + 2:at + size]
        at += size
        record = dict(marker=marker, payload=payload)
        if marker == 218:
            start = at
            while at < len(wire):
                if wire[at] != 255:
                    at += 1
                elif at + 1 < len(wire) and (wire[at + 1] < 128 or 208 <= wire[at + 1] <= 215):
                    at += 2
                else:
                    break
            record["entropy"] = wire[start:at]
        records.append(record)
    raise AssertionError("Missing EOI")


def normalized_coded_wire(wire: bytes, case: dict) -> bytes:
    """Remove tested transforms/tables/extended syntax for coded-domain oracle.

    This does NOT assert that the old decoder supports the removed mechanism;
    it verifies product entropy with independent decoding and records that scope.
    """
    output = bytearray(b"\xff\xd8")
    frame = case["frame"]
    for record in marker_records(wire):
        marker, payload = record["marker"], bytearray(record["payload"])
        if marker in (0xDC, 0xDD):
            continue
        if marker == 0xF8 and payload[0] in (2, 3, 4):
            continue
        if marker == 0xF7:
            payload[1:3] = frame["height"].to_bytes(2, "big")
            payload[3:5] = frame["width"].to_bytes(2, "big")
        if marker == 0xDA:
            for i in range(payload[0]):
                payload[2 + 2 * i] = 0
            payload[-1] = 0
        output.extend(marker_segment(marker, payload))
        if marker == 0xDA:
            output.extend(record["entropy"])
    output.extend(b"\xff\xd9")
    return bytes(output)


def check_output_syntax(records: list[dict], case: dict, request: dict) -> None:
    """Verify encoder metadata independently of the product's own inspector."""
    scans = [record for record in records if record["marker"] == 0xDA]
    assert len(scans) == 1
    sos = scans[0]["payload"]
    expected_table = case.get("table", {}).get("id", 0)
    assert sos == bytes([1, 1, expected_table, case["near"], 0, case["pt"]]), "Wrong SOS parameters"
    sof_index = next(i for i, record in enumerate(records) if record["marker"] == 0xF7)
    sof = records[sof_index]["payload"]
    assert len(sof) == 9 and sof[0] == case["frame"]["bits"] and sof[5:] == b"\1\1\x11\0"
    current_preset = {}
    restart = 0
    tables = {}
    active_table = None
    for record in records:
        marker, payload = record["marker"], record["payload"]
        if marker == 0xDD:
            assert len(payload) in (2, 3, 4)
            restart = int.from_bytes(payload, "big")
        if marker == 0xF8:
            if payload[0] == 1:
                assert len(payload) == 11
                current_preset = dict(zip(("maximum", "threshold1", "threshold2", "threshold3", "reset"),
                                         (int.from_bytes(payload[i:i + 2], "big") for i in range(1, 11, 2))))
            elif payload[0] in (2, 3):
                assert len(payload) > 3
                tid, width = payload[1:3]
                assert width > 0 and (len(payload) - 3) % width == 0
                if payload[0] == 2:
                    tables[tid] = (width, payload[3:])
                else:
                    assert active_table == tid, "Nonadjacent mapping continuation"
                    old_width, data = tables[tid]
                    assert old_width == width
                    assert len(data) // width % (65530 // width) == 0, "Continuation did not follow a full segment"
                    tables[tid] = (width, data + payload[3:])
                active_table = tid
                continue
        active_table = None
    assert restart == int(case.get("restart", "0")), "Wrong raw DRI value"
    resolved = conformance.resolved_preset(current_preset, case["frame"]["bits"], case["near"])
    assert resolved["maximum"] == case["maximum"], "Encoder changed point-transform MAXVAL"
    for table in request["tables"]:
        assert tables[table["id"]] == (table["width"], bytes.fromhex(table["hex"])), "Encoder mapping data differs from requested table"
    options = case.get("encode_options", {})
    if "dnl_bytes" in options:
        dnl_index = next(i for i, record in enumerate(records) if record["marker"] == 0xDC)
        assert records[dnl_index]["payload"] == case["frame"]["height"].to_bytes(options["dnl_bytes"], "big")
        assert dnl_index == next(i for i, r in enumerate(records) if r["marker"] == 0xDA) + 1
        assert sof[1:3] == b"\0\0", "DNL output did not defer the frame height"
    if "restart_bytes" in options:
        dri = [record for record in records if record["marker"] == 0xDD]
        assert len(dri) == 1 and len(dri[0]["payload"]) == options["restart_bytes"]
    if "dimension_bytes" in options:
        lse_index = next(i for i, r in enumerate(records) if r["marker"] == 0xF8 and r["payload"][0] == 4)
        payload = records[lse_index]["payload"]
        width = options["dimension_bytes"]
        assert payload == bytes([4, width]) + case["frame"]["height"].to_bytes(width, "big") + case["frame"]["width"].to_bytes(width, "big")
        assert (lse_index < sof_index) == options["dimensions_before_frame"]
        assert sof[1:5] == b"\0\0\0\0", "Extended dimensions did not use zero SOF placeholders"


def case_request(case: dict) -> dict:
    frame = case["frame"]
    table = case.get("table")
    tables = []
    if table:
        if "hex" in table:
            tables = [table]
        else:
            tables = [dict(id=table["id"], width=table["width"],
                           hex=bytes((17 * i + 19) % 256 for i in range(table["entries"])).hex())]
    return dict(frame=frame,
                planes=[dict(width=frame["width"], height=frame["height"], samples=case["source_samples"])],
                tables=tables, scans=[dict(components=[0], near=case["near"], interleave=0,
                    preset=dict(maximum=case["maximum"]), pt=case["pt"],
                    mapping=[table["id"] if table else 0], restart=case.get("restart", "0"))],
                **case.get("encode_options", {}))


def check_case(case: dict, bridge: Path, cache: Path, live_reference: bool) -> dict:
    wire = bytes.fromhex(case["wire_hex"])
    assert reference.sha256(wire) == case["sha256"], "Golden vector checksum mismatch"
    result = dict(label=case["label"], source_kind=case["source_kind"],
                  input_sha256=case["sha256"], source_clause=case["source_clause"])
    frame = case["frame"]
    expected_coded = case.get("coded_reference_reconstruction", case["expected_samples"])
    expected_plane = dict(width=frame["width"], height=frame["height"])
    if "table" in case:
        expected_plane.update(entry_width=case["table"]["width"], hex=case["expected_mapped_hex"])
    else:
        expected_plane["samples"] = case["expected_samples"]
    errors = []
    try:
        decoded = conformance.moonbit(bridge, "decode_baseline", dict(hex=wire.hex()), cache)
        assert decoded["frame"] == frame
        assert decoded["planes"] == [expected_plane], "Sample transformation differs from declared independent expectation"
        assert decoded["coded_planes"][0]["samples"] == expected_coded
        assert decoded["info"]["scans"][0]["pt"] == case["pt"]
        assert decoded["info"]["scans"][0]["restart"] == case.get("restart", "0")
        result["incoming"] = "PASS"
    except Exception as error:
        result["incoming"] = "FAIL"
        errors.append("incoming: " + str(error))
    try:
        request = case_request(case)
        outgoing = bytes.fromhex(conformance.moonbit(bridge, "encode_baseline", request, cache)["hex"])
        records = marker_records(outgoing)
        check_output_syntax(records, case, request)
        reference_entropy = [r["entropy"] for r in marker_records(wire) if r["marker"] == 218]
        assert [r["entropy"] for r in records if r["marker"] == 218] == reference_entropy, "Encoded entropy differs from independent golden coded data"
        assert [r["payload"][-1] for r in records if r["marker"] == 218] == [case["pt"]]
        if live_reference:
            raw = normalized_coded_wire(outgoing, case)
            parameters = dict(width=frame["width"], height=frame["height"], bits=frame["bits"],
                              components=1, interleave=0, near=case["near"], preset=dict(maximum=case["maximum"]))
            actual = reference.decode(raw, parameters, cache / "outgoing-coded-domain")
            assert actual == expected_coded, "Independent coded-domain decoder reconstruction mismatch"
        result["outgoing"] = "PASS"
        result["output_sha256"] = reference.sha256(outgoing)
        result["coded_domain_live_reference"] = "PASS" if live_reference else "NOT_RUN"
    except Exception as error:
        result["outgoing"] = "FAIL"
        errors.append("outgoing: " + str(error))
    if "table_only_hex" in case:
        try:
            answer = conformance.moonbit(bridge, "decode_baseline", dict(
                hex=case["abbreviated_hex"], install_tables=[case["table_only_hex"]]), cache)
            assert answer["planes"] == [expected_plane], "External table installation changes mapped result"
            request = case_request(case)
            request["abbreviated"] = True
            encoded = conformance.moonbit(bridge, "encode_baseline", request, cache)
            assert not any(r["marker"] == 248 and r["payload"][0] in (2, 3)
                           for r in marker_records(bytes.fromhex(encoded["hex"]))), "Abbreviated image emitted mapping tables"
            answer = conformance.moonbit(bridge, "decode_baseline", dict(
                hex=encoded["hex"], install_tables=[case["table_only_hex"]]), cache)
            assert answer["planes"] == [expected_plane]
            result["table_only_and_abbreviated"] = "PASS"
        except Exception as error:
            result["table_only_and_abbreviated"] = "FAIL"
            errors.append("abbreviated: " + str(error))
    if errors:
        result["errors"] = errors
    return result


def check(require_reference: bool, report_path: Path) -> bool:
    manifest_path = FIXTURES / "golden.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    live_reference = reference.verified_reference()
    assert live_reference or not require_reference, "Pinned official reference required by --require-reference"
    subprocess.run(["moon", "build", "cmd/interop", "--target", "js", "--deny-warn"], cwd=ROOT, check=True)
    bridge = ROOT / "_build/js/debug/build/cmd/interop/interop.js"
    cache = ROOT / "work/conformance"
    cache.mkdir(parents=True, exist_ok=True)
    before = conformance.source_metadata()
    with tempfile.TemporaryDirectory(prefix="syntax-", dir=cache) as directory:
        results = [check_case(case, bridge, Path(directory) / case["label"], live_reference)
                   for case in manifest["cases"]]
    unchanged = before["production_source_sha256"] == conformance.source_metadata()["production_source_sha256"]
    passed = unchanged and all(r["incoming"] == r["outgoing"] == "PASS"
                               and r.get("table_only_and_abbreviated", "PASS") == "PASS" for r in results)
    report = dict(recorded_at=datetime.now(timezone(timedelta(hours=8))).isoformat(),
                  result="PASS" if passed else "FAIL", cases=len(results),
                  fixture_sha256=reference.sha256(manifest_path.read_bytes()),
                  source=before, source_unchanged_during_run=unchanged,
                  tools=conformance.tool_metadata(), reference=manifest["reference"],
                  live_coded_domain_reference=live_reference,
                  reference_limits=manifest["reference_limits"],
                  coverage="Published/standard-derived incoming syntax and transformed samples, independent golden entropy and optionally live independent coded-domain decoding of outgoing images. Removing headers for the old reference does not validate those removed mechanisms in that decoder.",
                  results=results)
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    for row in results:
        print(f"{row['label']}: incoming={row['incoming']} outgoing={row['outgoing']}")
        for error in row.get("errors", []):
            print("  " + error)
    if not unchanged:
        print("FAIL: production source changed during verification; rerun with a stable source tree")
    print(f"{report['result']}: {len(results)} supplemental baseline syntax cases")
    return passed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--generate", action="store_true",
                        help="Explicitly regenerate the reviewed independent vectors")
    parser.add_argument("--check", action="store_true", help="Check the committed golden vectors against the product bridge")
    parser.add_argument("--require-reference", action="store_true", help="Require the pinned Windows independent coded-domain decoder")
    parser.add_argument("--report", type=Path, default=ROOT / "docs/T87_SYNTAX_VALIDATION.json")
    args = parser.parse_args()
    if not args.generate and not args.check:
        parser.error("Select --generate and/or --check")
    if args.generate:
        FIXTURES.mkdir(parents=True, exist_ok=True)
        output = FIXTURES / "golden.json"
        output.write_text(json.dumps(generate(), indent=2) + "\n", encoding="utf-8")
        print("Generated baseline syntax/transform cases from declared independent sources")
    return 0 if not args.check or check(args.require_reference, args.report) else 1


if __name__ == "__main__":
    raise SystemExit(main())
