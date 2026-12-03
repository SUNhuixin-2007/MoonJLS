#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Independent custom-parameter/interleave matrix beyond Annex E.

Synthetic inputs are this project's own data. Committed expected codestreams and
reconstructions come exclusively from the hash-pinned official T.87 reference.
Windows runs both live directions; other hosts replay the independent incoming
goldens without claiming that a live outgoing decoder ran there.
"""
from __future__ import annotations

import argparse
from collections import Counter
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess

import t87_conformance as conformance
import t87_interop as reference


ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "fixtures/t87-baseline-parameters"
GOLDEN = FIXTURES / "golden.json"
REPORT = ROOT / "docs/T87_PARAMETER_VALIDATION.json"
LAYOUTS = ((1, 0), (2, 1), (3, 2), (4, 1))


def cases() -> list[dict]:
    result = []
    for maximum in (100, 255, 1000, 65535):
        for near in (0, 3):
            # T.87 C.2.4.1.1 bounds RESET by max(255, MAXVAL). In particular,
            # 65535 is deliberately not applied to the smaller alphabets.
            for reset in (3, 31, max(255, maximum)):
                for pattern in ("gradient", "runs", "noise"):
                    index = len(result)
                    components, mode = LAYOUTS[index % len(LAYOUTS)]
                    width, height = ((1, 11) if index % 6 == 0 else
                                     (17, 1) if index % 6 == 1 else (19, 7))
                    values = []
                    for y in range(height):
                        for x in range(width):
                            for c in range(components):
                                i = y * width + x
                                if pattern == "gradient":
                                    value = x * 23 + y * 37 + c * 71
                                elif pattern == "runs":
                                    value = (0 if (x // 6 + y // 3 + c) % 2 == 0 else maximum)
                                else:
                                    value = ((i * 331 + i * i * 7 + c * 137) ^ (i << (c + 1)))
                                values.append(value % (maximum + 1))
                    result.append(dict(
                        label=f"max{maximum}-near{near}-reset{reset}-c{components}-ilv{mode}-{pattern}",
                        width=width, height=height, bits=max(2, maximum.bit_length()),
                        components=components, interleave=mode, near=near, samples=values,
                        preset=dict(maximum=maximum, threshold1=max(3, near + 1),
                                    threshold2=7, threshold3=21, reset=reset),
                    ))
    assert len(result) == 72
    # A large legal RESET must not be curtailed by a private 24-bit accumulator
    # guard. This input independently reproduced that former decoder failure.
    width, height = 320, 256
    result.append(dict(
        label="max65535-near0-reset65535-gray-long-noise",
        width=width, height=height, bits=16, components=1, interleave=0, near=0,
        preset=dict(maximum=65535, threshold1=3, threshold2=7, threshold3=21, reset=65535),
        samples=[((i * 1103515245 + 12345) ^ (i * i * 7)) & 65535
                 for i in range(width * height)],
    ))
    # The legacy reference supports a single P7 carrier for four samples per
    # position. This is its private raw format, not the modern PAM P7 grammar.
    result.extend(request for request in extra_sample_cases() if request["components"] == 4)
    return result


def baseline_request(request: dict) -> dict:
    count = request["components"]
    groups = [[c] for c in range(count)] if request["interleave"] == 0 else [list(range(count))]
    return dict(
        frame=dict(width=request["width"], height=request["height"], bits=request["bits"],
                   components=[dict(id=c + 1, h=1, v=1) for c in range(count)]),
        planes=[dict(width=request["width"], height=request["height"],
                     samples=request["samples"][c::count]) for c in range(count)],
        scans=[dict(components=group, near=request["near"], interleave=request["interleave"],
                    preset=request["preset"], pt=0, mapping=[0] * len(group), restart="0")
               for group in groups],
    )


def sample_planes(values: list[int], request: dict) -> list[dict]:
    count = request["components"]
    return [dict(width=request["width"], height=request["height"], samples=values[c::count])
            for c in range(count)]


def write_json(path: Path, document: dict, *, compact: bool = False) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(document, indent=None if compact else 2,
                               separators=(",", ":") if compact else None) + "\n", encoding="utf-8")


def encode_reference(request: dict, directory: Path) -> bytes:
    if request["components"] != 4 or request["interleave"] != 2:
        return reference.encode(request, directory)
    directory.mkdir(parents=True, exist_ok=True)
    source = directory / "input.legacy-p7"
    maximum = request["preset"]["maximum"]
    samples = request["samples"]
    raster = bytes(samples) if maximum < 256 else b"".join(value.to_bytes(2, "big") for value in samples)
    source.write_bytes(f"P7\n{request['width']} {request['height']}\n{maximum}\n".encode() + raster)
    output = directory / "reference.jls"
    command = [reference.program(request, True), "-c2"]
    if request["near"]:
        command.append(f"-e{request['near']}")
    for name, flag in (("reset", "-r"), ("threshold1", "-Ta"),
                       ("threshold2", "-Tb"), ("threshold3", "-Tc")):
        if request["preset"].get(name):
            command.append(flag + str(request["preset"][name]))
    reference.run(command + [source, "-o" + str(output)], directory)
    return output.read_bytes()


def decode_reference(data: bytes, request: dict, directory: Path) -> list[int]:
    if request["components"] not in (2, 4) or request["interleave"] != 2:
        return reference.decode(data, request, directory)
    directory.mkdir(parents=True, exist_ok=True)
    source, output = directory / "source.jls", directory / "decoded.legacy-raw"
    source.write_bytes(data)
    reference.run([reference.program(request, False), source, output], directory)
    # Pixel interleave requires one output file even for N!=3. The decoder's
    # private P12/P7 headers explicitly preserve 2/4 samples per position. Never
    # route those files through PPM parsing or compare only three channels.
    magic, dimensions, maximum_text, raster = output.read_bytes().split(b"\n", 3)
    expected_magic = b"P12" if request["components"] == 2 else b"P7"
    assert magic == expected_magic, ("Unexpected legacy reference carrier", magic)
    assert [int(x) for x in dimensions.split()] == [request["width"], request["height"]]
    maximum = int(maximum_text)
    assert maximum == request["preset"]["maximum"]
    step = 1 if maximum < 256 else 2
    expected = request["width"] * request["height"] * request["components"]
    assert len(raster) == expected * step, "Reference raster did not preserve every component"
    samples = list(raster) if step == 1 else [int.from_bytes(raster[i:i + 2], "big")
                                             for i in range(0, len(raster), 2)]
    assert len(samples) == expected and all(value <= maximum for value in samples)
    return samples


def generate(requests: list[dict]) -> None:
    assert reference.verified_reference(), "The verified official Windows reference is required"
    rows = []
    base = ROOT / "work/conformance/parameter-generation"
    for index, request in enumerate(requests, 1):
        directory = base / request["label"]
        wire = encode_reference(request, directory / "encode")
        reconstructed = decode_reference(wire, request, directory / "decode")
        error = reference.maximum_error(request["samples"], reconstructed)
        assert error <= request["near"], (request["label"], error)
        rows.append(dict(request=request, reference_hex=wire.hex(),
                         reference_sha256=reference.sha256(wire),
                         reference_decoded=reconstructed, maximum_error=error))
        if index % 12 == 0:
            print(f"Generated {index}/{len(requests)} independent parameter cases", flush=True)
    write_json(GOLDEN, dict(
        format="moonjls.t87.parameters.v1", reference=reference.reference_metadata(),
        source="Project-defined synthetic arrays; official reference encoding and reconstruction only",
        cases=rows,
    ), compact=True)
    (FIXTURES / "README.md").write_text(
        "# Independent T.87 parameter vectors\n\n"
        f"These {len(requests)} project-defined synthetic inputs cover MAXVAL 100/255/1000/65535, "
        "NEAR 0/3, RESET 3/31/the legal upper bound, gradient/run/noise patterns, "
        "narrow dimensions, grayscale, two/four-component line interleave, and "
        "three/four-component sample interleave, and a 320x256 high-RESET 16-bit noise regression. Expected codestreams and all reconstructed "
        "samples come from the hash-pinned official T.87 reference; MoonJLS is not used "
        "to produce expectations. The original reference software is not redistributed.\n\n"
        "Generate privately on Windows: `python scripts/t87_parameter_matrix.py --generate`. "
        "Run live bidirectional checks: `python scripts/t87_parameter_matrix.py`. "
        "Replay independent incoming vectors in CI: "
        "`python scripts/t87_parameter_matrix.py --golden-only`.\n\n"
        "RESET 65535 is valid here only for MAXVAL=65535; other upper bounds are "
        "max(255, MAXVAL). The old reference decoder requires a single output file for "
        "sample interleave: its private P12 carrier contains two samples per position "
        "and its private P7 carrier contains four (this P7 is not PAM). All channel "
        "counts, dimensions, maxima, raster lengths and samples are checked. The encoder "
        "accepts four-component P7 but rejects P12; two-component sample results are "
        "therefore reported separately as independently decoded outgoing cases, not "
        "bidirectional coverage.\n\n"
        "`large-reset-regression-before-fix.json` records the original high-RESET "
        "failure, the exact old context source hash (also present at its recorded "
        "Git HEAD), and the official input checksum. The current report independently "
        "retests both directions for that same input.\n",
        encoding="utf-8",
    )


def extra_sample_cases() -> list[dict]:
    result = []
    for count in (2, 4):
        for near in (0, 3):
            for reset in (3, 31, 65535):
                maximum = 65535
                width, height = 13, 5
                result.append(dict(
                    label=f"outgoing-sample-c{count}-near{near}-reset{reset}",
                    width=width, height=height, bits=16, components=count,
                    interleave=2, near=near,
                    preset=dict(maximum=maximum, threshold1=max(3, near + 1),
                                threshold2=7, threshold3=21, reset=reset),
                    samples=[((i * 331 + i * i * 7) ^ (i << 3)) % (maximum + 1)
                             for i in range(width * height * count)],
                ))
    return result


def verify(requests: list[dict], live: bool) -> dict:
    document = json.loads(GOLDEN.read_text(encoding="utf-8"))
    assert document["reference"]["inner_archive_sha256"] == reference.REFERENCE_ZIP_SHA256
    rows = {row["request"]["label"]: row for row in document["cases"]}
    assert set(rows) == {request["label"] for request in requests}, "Golden matrix differs from declared cases"
    subprocess.run(["moon", "build", "cmd/interop", "--target", "js", "--deny-warn"], cwd=ROOT, check=True)
    bridge = ROOT / "_build/js/debug/build/cmd/interop/interop.js"
    source_before = conformance.source_metadata()
    base = ROOT / "work/conformance/parameter-verification"
    results, failures = [], []
    for index, request in enumerate(requests, 1):
        row = rows[request["label"]]
        assert row["request"] == request
        wire = bytes.fromhex(row["reference_hex"])
        assert reference.sha256(wire) == row["reference_sha256"]
        directory = base / request["label"]
        item = dict(label=request["label"], maximum=request["preset"]["maximum"],
                    near=request["near"], reset=request["preset"]["reset"],
                    components=request["components"], interleave=request["interleave"],
                    dimensions=[request["width"], request["height"]],
                    reference_sha256=row["reference_sha256"])
        try:
            if live:
                assert encode_reference(request, directory / "incoming-encode") == wire
                assert decode_reference(wire, request, directory / "incoming-decode") == row["reference_decoded"]
            incoming = conformance.moonbit(bridge, "decode_baseline", dict(hex=wire.hex()), directory)
            assert incoming["frame"] == baseline_request(request)["frame"]
            assert incoming["planes"] == sample_planes(row["reference_decoded"], request), "Incoming reconstruction mismatch"
            assert reference.maximum_error(request["samples"], row["reference_decoded"]) <= request["near"]
            item["incoming"] = "PASS"
            if live:
                outgoing = bytes.fromhex(conformance.moonbit(bridge, "encode_baseline", baseline_request(request), directory)["hex"])
                external = decode_reference(outgoing, request, directory / "outgoing-decode")
                local = conformance.moonbit(bridge, "decode_baseline", dict(hex=outgoing.hex()), directory / "outgoing-local")
                assert local["planes"] == sample_planes(external, request), "Outgoing independent reconstruction mismatch"
                # These deterministic inputs use matching coding parameters, so compare
                # the independent official reconstruction as well as the error bound.
                assert external == row["reference_decoded"], "Output reconstruction differs from reference encoding"
                error = reference.maximum_error(request["samples"], external)
                assert error <= request["near"]
                item.update(outgoing="PASS", output_sha256=reference.sha256(outgoing), maximum_error=error)
            else:
                item["outgoing"] = "NOT_RUN_NO_LIVE_REFERENCE"
        except Exception as error:
            item["result"] = "FAIL"
            item["error"] = str(error)
            failures.append(request["label"])
            print(f"FAIL {request['label']}: {error}", flush=True)
        results.append(item)
        if index % 12 == 0:
            print(f"Verified {index}/{len(requests)} parameter cases", flush=True)
    probes = []
    if live:
        for request in extra_sample_cases():
            if request["components"] != 2:
                continue
            directory = base / request["label"]
            item = dict(label=request["label"], components=request["components"], near=request["near"],
                        reset=request["preset"]["reset"], direction="MoonJLS -> official reference",
                        incoming="NOT_AVAILABLE_REFERENCE_ENCODER_REJECTS_TWO_COMPONENT_P12")
            try:
                outgoing = bytes.fromhex(conformance.moonbit(bridge, "encode_baseline", baseline_request(request), directory)["hex"])
                external = decode_reference(outgoing, request, directory / "outgoing-decode")
                local = conformance.moonbit(bridge, "decode_baseline", dict(hex=outgoing.hex()), directory / "local")
                assert local["planes"] == sample_planes(external, request)
                error = reference.maximum_error(request["samples"], external)
                assert error <= request["near"]
                item.update(outgoing="PASS", maximum_error=error, output_sha256=reference.sha256(outgoing))
            except Exception as error:
                # A failed probe is reported verbatim for review; it is never
                # automatically reclassified as an independent pass or a codec gap.
                item.update(outgoing="FAIL", error=str(error))
                failures.append(request["label"])
            probes.append(item)
            print(f"Probe {request['label']}: {item['outgoing']}", flush=True)
    source_unchanged = source_before["production_source_sha256"] == conformance.source_metadata()["production_source_sha256"]
    if not source_unchanged:
        failures.append("production_source_changed_during_run")
    report = dict(
        recorded_at=datetime.now(timezone(timedelta(hours=8))).isoformat(),
        result="FAIL" if failures else ("PASS_LIVE_BIDIRECTIONAL" if live else "PASS_GOLDEN_INCOMING_ONLY"),
        reference=reference.reference_metadata(),
        source=source_before, source_unchanged_during_run=source_unchanged,
        tools=conformance.tool_metadata(),
        source_fixture_sha256=reference.sha256(GOLDEN.read_bytes()),
        historical_failure_receipt=dict(
            path="fixtures/t87-baseline-parameters/large-reset-regression-before-fix.json",
            sha256=reference.sha256((FIXTURES / "large-reset-regression-before-fix.json").read_bytes()),
            case="max65535-near0-reset65535-gray-long-noise",
        ),
        cases=len(results), incoming_pass=sum(x.get("incoming") == "PASS" for x in results),
        outgoing_pass=sum(x.get("outgoing") == "PASS" for x in results),
        layout_counts=dict(Counter(f"c{x['components']}-ilv{x['interleave']}" for x in results)),
        independently_decoded_two_component_sample_pass=sum(x.get("outgoing") == "PASS" for x in probes),
        failures=failures, results=results, additional_sample_probes=probes,
        limitations=[
            "This supplements Annex E and does not independently establish complete T.87 conformance.",
            "Linux and other golden-only runs validate official inputs; live outgoing decoding is not claimed there.",
            "The legacy official encoder rejects its decoder's two-component P12 carrier; two-component sample results are independently decoded outgoing-only cases, not independent incoming-encoder coverage.",
            "MAXVAL<128 uses explicit legal thresholds to avoid the old reference's differing implicit defaults.",
        ],
    )
    target = REPORT if live else ROOT / "work/validation/t87-parameters-golden.json"
    write_json(target, report)
    print(f"{report['result']}: {report['incoming_pass']}/{len(results)} incoming, {report['outgoing_pass']}/{len(results)} outgoing", flush=True)
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--generate", action="store_true", help="Generate independent goldens using the pinned Windows reference")
    mode.add_argument("--golden-only", action="store_true", help="Replay committed incoming vectors without claiming live outgoing validation")
    args = parser.parse_args()
    requests = cases()
    live = not args.golden_only
    if live:
        assert reference.verified_reference(), "Use --golden-only when the pinned Windows reference is unavailable"
    if args.generate:
        generate(requests)
        return 0
    report = verify(requests, live)
    return 1 if report["failures"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
