#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Run the distinct T.87 clauses 8.2/8.3 tests using licensed official inputs.

The official programs and images stay in ignored work/. This script performs
host I/O and independent comparisons; all product coding runs in MoonBit.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import json
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

import t87_interop as reference


ROOT = Path(__file__).resolve().parents[1]
NODE_FILE_BRIDGE = """
const fs = require('node:fs');
const {pathToFileURL} = require('node:url');
const [program, operation, input] = process.argv.slice(1);
process.argv = [process.execPath, program, operation, fs.readFileSync(input, 'utf8')];
import(pathToFileURL(program).href).catch(error => {
  console.error(error.stack || error.message);
  process.exitCode = 1;
});
"""

# Transcribed from the actual PDF Table E.2 (page 44). The image-package README
# incorrectly describes tests 9/10 as TEST8 RGB; the normative table uses TEST8BS2.
CASES = (
    (1, "T8C0E0.JLS", "TEST8.PPM", 0, 0, False, False),
    (2, "T8C1E0.JLS", "TEST8.PPM", 0, 1, False, False),
    (3, "T8C2E0.JLS", "TEST8.PPM", 0, 2, False, False),
    (4, "T8C0E3.JLS", "TEST8.PPM", 3, 0, False, False),
    (5, "T8C1E3.JLS", "TEST8.PPM", 3, 1, False, False),
    (6, "T8C2E3.JLS", "TEST8.PPM", 3, 2, False, False),
    (7, "T8SSE0.JLS", None, 0, 1, True, False),
    (8, "T8SSE3.JLS", None, 3, 1, True, False),
    (9, "T8NDE0.JLS", "TEST8BS2.PGM", 0, 0, False, True),
    (10, "T8NDE3.JLS", "TEST8BS2.PGM", 3, 0, False, True),
    (11, "T16E0.JLS", "TEST16.PGM", 0, 0, False, False),
    (12, "T16E3.JLS", "TEST16.PGM", 3, 0, False, False),
)


def write_json(path: Path, value: object) -> None:
    path.write_text(json.dumps(value, separators=(",", ":")) + "\n", encoding="utf-8")


def source_metadata() -> dict:
    """Tie local (possibly uncommitted) verification to exact production sources."""
    paths = sorted(path for path in ROOT.glob("*.mbt")
                   if not path.name.endswith(("_test.mbt", "_wbtest.mbt", "_bench.mbt")))
    paths += [ROOT / name for name in ("moon.mod", "moon.pkg", "cmd/interop/main.mbt", "cmd/interop/moon.pkg")]
    hashes = {path.relative_to(ROOT).as_posix(): hashlib.sha256(
        path.read_bytes().replace(b"\r\n", b"\n")).hexdigest() for path in paths}
    digest = hashlib.sha256(json.dumps(hashes, sort_keys=True).encode()).hexdigest()
    head = subprocess.run(["git", "rev-parse", "HEAD"], cwd=ROOT,
                          capture_output=True, text=True, check=False)
    return dict(production_source_sha256=digest, files=hashes,
                git_head=head.stdout.strip() if head.returncode == 0 else None,
                note="File hashes include local uncommitted baseline implementation; git HEAD alone is not the tested revision.")


def tool_metadata() -> dict:
    versions = {}
    for name, command in (("moon", ["moon", "version", "--all"]), ("node", ["node", "--version"])):
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True,
                                encoding="utf-8", check=True)
        versions[name] = result.stdout.strip()
    return dict(platform=platform.platform(), python=platform.python_version(), **versions)


def moonbit(bridge: Path, operation: str, request: dict, directory: Path) -> dict:
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / f"{operation}.json"
    write_json(path, request)
    result = subprocess.run(
        ["node", "-e", NODE_FILE_BRIDGE, str(bridge), operation, str(path)],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=120,
    )
    if result.returncode:
        raise RuntimeError(result.stderr[-2500:])
    try:
        answer = json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise RuntimeError(f"Invalid MoonBit bridge response: {result.stdout[-1500:]}") from error
    if "error" in answer:
        raise RuntimeError(answer["error"])
    return answer


def source_request(case: tuple, image_dir: Path) -> tuple[dict, list[str]]:
    _, _, source_name, near, mode, subsampled, custom = case
    names = ["TEST8R.PGM", "TEST8GR4.PGM", "TEST8BS2.PGM"] if subsampled else [source_name]
    rasters = [reference.read_pnm(image_dir / name) for name in names]
    if len(rasters) == 1 and rasters[0]["components"] == 3:
        raster = rasters[0]
        planes = [dict(width=raster["width"], height=raster["height"], samples=raster["samples"][c::3]) for c in range(3)]
    else:
        planes = [dict(width=r["width"], height=r["height"], samples=r["samples"]) for r in rasters]
    maximum = rasters[0]["maximum"]
    assert all(r["maximum"] == maximum for r in rasters)
    sampling = [(2, 4), (2, 1), (1, 2)] if subsampled else [(1, 1)] * len(planes)
    components = [dict(id=i + 1, h=h, v=v) for i, (h, v) in enumerate(sampling)]
    preset = dict(maximum=maximum, threshold1=9 if custom else 0,
                  threshold2=9 if custom else 0, threshold3=9 if custom else 0,
                  reset=31 if custom else 0)
    groups = [[i] for i in range(len(planes))] if mode == 0 else [list(range(len(planes)))]
    scans = [dict(components=group, near=near, interleave=mode, preset=preset,
                  pt=0, mapping=[0] * len(group), restart="0") for group in groups]
    return dict(frame=dict(width=planes[0]["width"], height=planes[0]["height"],
                           bits=max(2, maximum.bit_length()), components=components),
                planes=planes, scans=scans, tables=[]), names


def official_decode(wire: bytes, request: dict, directory: Path) -> list[dict]:
    directory.mkdir(parents=True, exist_ok=True)
    source = directory / "input.jls"
    source.write_bytes(wire)
    planes = request["planes"]
    parameters = request["scans"][0]
    settings = dict(near=parameters["near"], preset=parameters["preset"])
    program = reference.program(settings, False)
    subsampled = any((p["width"], p["height"]) != (planes[0]["width"], planes[0]["height"]) for p in planes)
    ppm = len(planes) == 3 and not subsampled and parameters["interleave"] != 0
    if ppm:
        target = directory / "decoded.ppm"
        reference.run([program, "-P", source, target], directory)
        image = reference.read_pnm(target)
        assert image["maximum"] == parameters["preset"]["maximum"]
        return [dict(width=image["width"], height=image["height"], samples=image["samples"][i::3]) for i in range(3)]
    targets = [directory / f"plane-{i}.pgm" for i in range(len(planes))]
    reference.run([program, source, *targets], directory)
    outputs = [reference.read_pnm(path) for path in targets]
    assert all(p["maximum"] == parameters["preset"]["maximum"] for p in outputs)
    return [dict(width=p["width"], height=p["height"], samples=p["samples"]) for p in outputs]


def inspect_parameters(wire: bytes) -> tuple[dict, list[dict], list[bytes]]:
    """Read marker fields only, without interpreting any coded sample data."""
    assert wire[:2] == b"\xff\xd8"
    offset = 2
    frame = None
    preset = None
    scans, entropy = [], []
    while offset < len(wire):
        assert wire[offset] == 255, ("Expected marker", offset)
        while wire[offset] == 255:
            offset += 1
        marker = wire[offset]
        offset += 1
        if marker == 217:
            assert offset == len(wire)
            break
        assert marker not in range(208, 216), "Annex E shall not contain restart markers"
        length = int.from_bytes(wire[offset:offset + 2], "big")
        assert length >= 2 and offset + length <= len(wire)
        payload = wire[offset + 2:offset + length]
        offset += length
        if marker == 247:
            count = payload[5]
            assert len(payload) == 6 + 3 * count
            frame = dict(bits=payload[0], height=int.from_bytes(payload[1:3], "big"),
                         width=int.from_bytes(payload[3:5], "big"),
                         components=[dict(id=payload[6 + 3 * i], h=payload[7 + 3 * i] >> 4,
                                          v=payload[7 + 3 * i] & 15) for i in range(count)])
        elif marker == 248 and payload[0] == 1:
            assert len(payload) == 11
            preset = dict(zip(("maximum", "threshold1", "threshold2", "threshold3", "reset"),
                              (int.from_bytes(payload[i:i + 2], "big") for i in range(1, 11, 2))))
        elif marker == 218:
            count = payload[0]
            assert frame is not None and len(payload) == 4 + 2 * count
            scans.append(dict(component_ids=list(payload[1:1 + 2 * count:2]),
                              mapping=list(payload[2:1 + 2 * count:2]), near=payload[-3],
                              interleave=payload[-2], pt=payload[-1], preset=preset))
            start = offset
            while offset < len(wire):
                if wire[offset] != 255:
                    offset += 1
                elif offset + 1 < len(wire) and wire[offset + 1] < 128:
                    offset += 2
                else:
                    break
            entropy.append(wire[start:offset])
    assert frame is not None
    return frame, scans, entropy


def check_marker_parameters(wire: bytes, request: dict) -> list[bytes]:
    frame, scans, entropy = inspect_parameters(wire)
    assert frame == request["frame"], ("Output frame differs from requested frame", frame)
    assert len(scans) == len(request["scans"])
    for actual, wanted in zip(scans, request["scans"]):
        assert actual["component_ids"] == [frame["components"][i]["id"] for i in wanted["components"]]
        assert actual["near"] == wanted["near"]
        assert actual["interleave"] == wanted["interleave"]
        assert actual["mapping"] == wanted["mapping"]
        assert actual["pt"] == 0
        assert resolved_preset(actual["preset"] or {}, frame["bits"], wanted["near"]) == resolved_preset(wanted["preset"], frame["bits"], wanted["near"]), "Output LSE parameters differ from the Table E.2 configuration"
    return entropy


def resolved_preset(preset: dict, bits: int, near: int) -> dict:
    """Resolve marker zero/default fields according to T.87 C.5."""
    maximum = preset.get("maximum", 0) or (1 << bits) - 1
    def clamp(value: int, minimum: int) -> int:
        return minimum if value < minimum or value > maximum else value
    if maximum >= 128:
        factor = (min(maximum, 4095) + 128) // 256
        t1 = preset.get("threshold1", 0) or clamp(factor + 2 + 3 * near, near + 1)
        t2 = preset.get("threshold2", 0) or clamp(4 * factor + 3 + 5 * near, t1)
        t3 = preset.get("threshold3", 0) or clamp(17 * factor + 4 + 7 * near, t2)
    else:
        factor = 256 // (maximum + 1)
        t1 = preset.get("threshold1", 0) or clamp(max(2, 3 // factor + 3 * near), near + 1)
        t2 = preset.get("threshold2", 0) or clamp(max(3, 7 // factor + 5 * near), t1)
        t3 = preset.get("threshold3", 0) or clamp(max(4, 21 // factor + 7 * near), t2)
    defaults = dict(maximum=maximum, threshold1=t1, threshold2=t2, threshold3=t3, reset=64)
    return {key: preset.get(key, 0) or value for key, value in defaults.items()}


def run_case(case: tuple, image_dir: Path, bridge: Path, directory: Path) -> dict:
    number, name, _, near, _, _, _ = case
    request, sources = source_request(case, image_dir)
    official_wire = (image_dir / name).read_bytes()
    expected = official_decode(official_wire, request, directory / "official-input")
    for source, reference_plane in zip(request["planes"], expected):
        assert (source["width"], source["height"]) == (reference_plane["width"], reference_plane["height"])
        assert reference.maximum_error(source["samples"], reference_plane["samples"]) <= near
    item = dict(case=number, file=name, official_wire_sha256=reference.sha256(official_wire),
                source_files={name: reference.sha256((image_dir / name).read_bytes()) for name in sources},
                near=near, interleave=request["scans"][0]["interleave"])
    errors = []
    try:
        incoming = moonbit(bridge, "decode_baseline", dict(hex=official_wire.hex()), directory)
        assert incoming["frame"] == request["frame"], "Decoder frame differs from official source parameters"
        assert incoming["planes"] == expected, "Decoder differs from independent reference reconstruction"
        if near == 0:
            assert incoming["planes"] == request["planes"], "Lossless decoder differs from original source"
        item["decoder_8_3"] = "PASS"
    except Exception as error:
        item["decoder_8_3"] = "FAIL"
        errors.append("decoder: " + str(error))
    try:
        outgoing = bytes.fromhex(moonbit(bridge, "encode_baseline", request, directory)["hex"])
        entropy = check_marker_parameters(outgoing, request)
        reconstructed = official_decode(outgoing, request, directory / "official-output")
        assert reconstructed == (request["planes"] if near == 0 else expected), "Encoder output differs from clause 8.2 required reconstruction"
        item["encoder_8_2"] = "PASS"
        item["output_sha256"] = reference.sha256(outgoing)
        item["coded_data_exact_match"] = entropy == inspect_parameters(official_wire)[2]
    except Exception as error:
        item["encoder_8_2"] = "FAIL"
        errors.append("encoder: " + str(error))
    if errors:
        item["errors"] = errors
    return item


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image-dir", type=Path, default=ROOT / "work/standards/jlsimgV100")
    parser.add_argument("--reference-dir", type=Path, default=reference.REFERENCE)
    parser.add_argument("--case", type=int, choices=range(1, 13), action="append")
    parser.add_argument("--report", type=Path, default=ROOT / "docs/T87_BASELINE_CONFORMANCE.json")
    args = parser.parse_args()
    reference.REFERENCE = args.reference_dir.resolve()
    assert reference.verified_reference(), "Verified official Windows reference programs are required"
    subprocess.run(["moon", "build", "cmd/interop", "--target", "js", "--deny-warn"], cwd=ROOT, check=True)
    bridge = ROOT / "_build/js/debug/build/cmd/interop/interop.js"
    image_dir = args.image_dir.resolve()
    archive = image_dir.parent / "jlsimgV100.zip"
    assert archive.is_file()
    selected = [case for case in CASES if not args.case or case[0] in args.case]
    cache = ROOT / "work/conformance"
    cache.mkdir(parents=True, exist_ok=True)
    before = source_metadata()
    with tempfile.TemporaryDirectory(prefix="annex-e-", dir=cache) as directory:
        results = [run_case(case, image_dir, bridge, Path(directory) / f"case-{case[0]}") for case in selected]
    for item in results:
        print(f"E.{item['case']:02d} {item['file']}: encoder={item['encoder_8_2']} decoder={item['decoder_8_3']}")
        for error in item.get("errors", []):
            print("  " + error)
    after = source_metadata()
    unchanged = before["production_source_sha256"] == after["production_source_sha256"]
    passed = unchanged and all(r["encoder_8_2"] == r["decoder_8_3"] == "PASS" for r in results)
    report = dict(recorded_at=datetime.now(timezone(timedelta(hours=8))).isoformat(),
                  result=("PASS_ALL_12" if len(results) == 12 else "PASS_SELECTED") if passed else "FAIL",
                  standard="ITU-T T.87 clauses 8.2 and 8.3; normative Table E.2 order",
                  scope="The minimum 12-case conformance image set does not exhaust baseline mechanisms; mapping, point transform, restart and syntax tests are separately required.",
                  source=before, source_unchanged_during_run=unchanged,
                  tools=tool_metadata(),
                  source_archive_sha256=reference.sha256(archive.read_bytes()),
                  reference=reference.reference_metadata(),
                  source_note="Tests 9/10 use TEST8BS2.PGM as required by Table E.2; the image README has an incorrect RGB description.",
                  encoder_pass=sum(r["encoder_8_2"] == "PASS" for r in results),
                  decoder_pass=sum(r["decoder_8_3"] == "PASS" for r in results),
                  cases=len(results), results=results)
    target = ROOT / "work/validation/t87-conformance.json"
    target.parent.mkdir(parents=True, exist_ok=True)
    write_json(target, report)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"{report['result']}: {report['encoder_pass']} encoder and {report['decoder_pass']} decoder tests")
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
