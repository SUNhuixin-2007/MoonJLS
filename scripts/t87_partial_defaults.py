#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Independently exercise mixed explicit/zero coding thresholds (T.87 C.5).

The original inputs are synthetic project data. Golden entropy and expected
reconstructions come from the hash-pinned official encoder/decoder. A selected
LSE threshold is then set to its standard zero/default selector and independently
decoded again. No MoonJLS result is used to generate an expectation.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess

import t87_conformance as conformance
import t87_interop as reference


ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "fixtures/t87-partial-defaults"
GOLDEN = FIXTURES / "golden.json"
REPORT = ROOT / "docs/T87_PARTIAL_DEFAULTS_VALIDATION.json"


def requests() -> list[dict]:
    rows = []
    for maximum in (100, 255, 65535):
        for near in (0, 3):
            for field in ("threshold2", "threshold3"):
                # The actual preceding threshold exceeds the standard's basic
                # formula result, so CLAMP must use that preceding value.
                high_first = 100 if maximum == 65535 else maximum // 3
                high_later = 400 if maximum == 65535 else maximum // 2
                t1 = high_first if field == "threshold2" else near + 1
                t2 = 0 if field == "threshold2" else high_later
                t3 = high_later if field == "threshold2" else 0
                width, height = 19, 7
                rows.append(dict(
                    label=f"max{maximum}-near{near}-zero-{field}",
                    width=width, height=height, bits=max(2, maximum.bit_length()),
                    components=1, interleave=0, near=near,
                    preset=dict(maximum=maximum, threshold1=t1, threshold2=t2,
                                threshold3=t3, reset=31),
                    samples=[((i * 331 + i * i * 7) ^ (i << 5)) % (maximum + 1)
                             for i in range(width * height)],
                    default_field=field,
                ))
    return rows


def baseline_request(request: dict) -> dict:
    return dict(
        frame=dict(width=request["width"], height=request["height"], bits=request["bits"],
                   components=[dict(id=1, h=1, v=1)]),
        planes=[dict(width=request["width"], height=request["height"], samples=request["samples"])],
        scans=[dict(components=[0], near=request["near"], interleave=0, preset=request["preset"])],
    )


def marker_preset(wire: bytes) -> dict:
    at = wire.index(b"\xff\xf8")
    assert wire[at + 2:at + 5] == b"\x00\x0d\x01"
    names = ("maximum", "threshold1", "threshold2", "threshold3", "reset")
    return dict(zip(names, (int.from_bytes(wire[at + p:at + p + 2], "big")
                            for p in (5, 7, 9, 11, 13))))


def generate() -> None:
    assert reference.verified_reference(), "Pinned official Windows reference required"
    rows = []
    for request in requests():
        directory = ROOT / "work/conformance/partial-default-generation" / request["label"]
        original = reference.encode(request, directory / "encode")
        effective = marker_preset(original)
        selected = request["default_field"]
        preceding = "threshold1" if selected == "threshold2" else "threshold2"
        assert effective[selected] == effective[preceding], (request["label"], effective)
        expected = reference.decode(original, request, directory / "decode-explicit")
        mutable = bytearray(original)
        at = mutable.index(b"\xff\xf8")
        field_offset = 9 if selected == "threshold2" else 11
        mutable[at + field_offset:at + field_offset + 2] = b"\x00\x00"
        zero_wire = bytes(mutable)
        independently_decoded = reference.decode(zero_wire, request, directory / "decode-zero")
        assert independently_decoded == expected, "Official zero/default decoding changed samples"
        error = reference.maximum_error(request["samples"], expected)
        assert error <= request["near"]
        rows.append(dict(request=request, effective_preset=effective,
                         reference_hex=zero_wire.hex(), reference_sha256=reference.sha256(zero_wire),
                         explicit_reference_sha256=reference.sha256(original),
                         expected_samples=expected, maximum_error=error))
    FIXTURES.mkdir(parents=True, exist_ok=True)
    GOLDEN.write_text(json.dumps(dict(
        format="moonjls.t87.partial-defaults.v1", standard="T.87 C.2.4.1.1.1 / C.5 CLAMP",
        provenance="Project synthetic inputs; official encoded entropy and two independent official decodes per case; selected LSE threshold changed to zero/default selector",
        reference=reference.reference_metadata(), cases=rows,
    ), separators=(",", ":")) + "\n", encoding="utf-8")
    (FIXTURES / "README.md").write_text(
        "# Mixed explicit and zero/default thresholds\n\n"
        "These 12 synthetic cases cover MAXVAL=100/255/65535, NEAR=0/3, "
        "and a zero T2 or T3 following an explicit preceding threshold. T.87 C.5 "
        "CLAMP uses the actual preceding threshold, so default T2/T3 must remain "
        "ordered even when another threshold is explicitly overridden.\n\n"
        "Expected entropy and reconstructed samples come from the pinned official "
        "T.87 reference. The encoder first writes an explicit resolved threshold; "
        "the declared field is changed to zero, and the official decoder separately "
        "verifies that this default selector has the same reconstruction. Original "
        "reference software is not redistributed, and MoonJLS does not generate "
        "the expectations. SHA-256 identifies both the explicit and edited streams.\n\n"
        "Generate and verify on Windows: `python scripts/t87_partial_defaults.py --generate`. "
        "Replay incoming expectations in CI: "
        "`python scripts/t87_partial_defaults.py --golden-only`. Full baseline "
        "conformance has separate image, parameter and syntax matrices.\n",
        encoding="utf-8",
    )
    print(f"Generated {len(rows)} official partial-default cases", flush=True)


def verify(live: bool, report_path: Path) -> bool:
    document = json.loads(GOLDEN.read_text(encoding="utf-8"))
    assert document["reference"]["inner_archive_sha256"] == reference.REFERENCE_ZIP_SHA256
    assert [row["request"] for row in document["cases"]] == requests()
    subprocess.run(["moon", "build", "cmd/interop", "--target", "js", "--deny-warn"], cwd=ROOT, check=True)
    bridge = ROOT / "_build/js/debug/build/cmd/interop/interop.js"
    before = conformance.source_metadata()
    results = []
    for row in document["cases"]:
        request = row["request"]
        directory = ROOT / "work/conformance/partial-default-verification" / request["label"]
        item = dict(label=request["label"], reference_sha256=row["reference_sha256"])
        try:
            wire = bytes.fromhex(row["reference_hex"])
            assert reference.sha256(wire) == row["reference_sha256"]
            expected = row["expected_samples"]
            if live:
                assert reference.decode(wire, request, directory / "incoming-reference") == expected
            decoded = conformance.moonbit(bridge, "decode_baseline", dict(hex=wire.hex()), directory)
            wanted = baseline_request(request)
            assert decoded["frame"] == wanted["frame"]
            assert decoded["planes"] == [dict(width=request["width"], height=request["height"], samples=expected)]
            assert decoded["info"]["scans"][0]["preset"] == row["effective_preset"]
            item["incoming"] = "PASS"
            outgoing = bytes.fromhex(conformance.moonbit(bridge, "encode_baseline", wanted, directory)["hex"])
            # Compare entropy to a stream independently encoded before the zero
            # selector mutation. Marker serialization may validly differ.
            assert conformance.inspect_parameters(outgoing)[2] == conformance.inspect_parameters(wire)[2]
            item["outgoing_golden_entropy"] = "PASS"
            if live:
                external = reference.decode(outgoing, request, directory / "outgoing-reference")
                assert external == expected
                assert reference.maximum_error(request["samples"], external) <= request["near"]
                item["outgoing_live_reference"] = "PASS"
            else:
                item["outgoing_live_reference"] = "NOT_RUN_NO_LIVE_REFERENCE"
            item["output_sha256"] = reference.sha256(outgoing)
            item["result"] = "PASS"
        except Exception as error:
            item.update(result="FAIL", error=str(error))
        results.append(item)
        print(f"{request['label']}: {item['result']} {item.get('error', '')}", flush=True)
    unchanged = before["production_source_sha256"] == conformance.source_metadata()["production_source_sha256"]
    passed = unchanged and all(row["result"] == "PASS" for row in results)
    report = dict(
        recorded_at=datetime.now(timezone(timedelta(hours=8))).isoformat(),
        result=("PASS_LIVE_BIDIRECTIONAL" if live else "PASS_GOLDEN_INPUT_AND_ENTROPY") if passed else "FAIL",
        source=before, source_unchanged_during_run=unchanged, tools=conformance.tool_metadata(),
        fixture_sha256=reference.sha256(GOLDEN.read_bytes()), reference=document["reference"],
        cases=len(results), incoming_pass=sum(row.get("incoming") == "PASS" for row in results),
        outgoing_live_pass=sum(row.get("outgoing_live_reference") == "PASS" for row in results),
        results=results,
    )
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"{report['result']}: {len(results)} partial-default cases", flush=True)
    return passed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--generate", action="store_true")
    parser.add_argument("--golden-only", action="store_true")
    parser.add_argument("--report", type=Path, default=REPORT)
    args = parser.parse_args()
    live = not args.golden_only and reference.verified_reference()
    assert live or args.golden_only, "Windows reference is unavailable; use --golden-only explicitly"
    if args.generate:
        generate()
    return 0 if verify(live, args.report) else 1


if __name__ == "__main__":
    raise SystemExit(main())
