#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Benchmark file-backed archive reads in separate Node processes.

Prepare the upstream driver first with scripts/test_archive_upstream.py
--prepare-only. No package manager, toolchain build or input generation runs
inside a timed read. Each trial independently opens and checks the index.
"""
from __future__ import annotations

import argparse
from array import array
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import tempfile

from test_archive_upstream import DRIVER, MODULE, PACKAGE_SHA, ROOT, VERSION, WORK

BASE = ROOT / "work/archive-benchmark"
SPEC = dict(width=1024, height=1024, frames=32, channels=1, bits=16,
            maximum=65535, near=0, nodata=65535, tile_width=128, tile_height=128)
ROI = dict(x=502, y=506, width=33, height=25)
FRAME = 19
# One independent process per operation. Use the prepared archive driver
# directly, so the timings never include installing or rebuilding dependencies.
WORKER = r"""
import fs from 'node:fs';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {archive_request} from './driver.mjs';

const {mode, spec, frame, roi, codec} = JSON.parse(process.argv[2]);
const pack = mode === 'pack';
const fd = fs.openSync(pack ? 'stack.u16le' : 'stack.mjar', 'r');
const output = pack ? fs.openSync('stack.mjar', 'wx') : undefined;
let reads = 0, bytes = 0;
function read(at, n) {
  const buf = Buffer.alloc(n);
  let done = 0;
  while (done < n) {
    const count = fs.readSync(fd, buf, done, n - done, at + done);
    assert(count > 0, 'short input');
    done += count;
  }
  reads++;
  bytes += done;
  return buf;
}
const host = {
  read(offset, n) { return read(Number(offset), n); },
  write(buf) {
    let at = 0;
    while (at < buf.length) {
      const n = fs.writeSync(output, buf, at, buf.length - at);
      assert(n > 0, 'short output');
      at += n;
    }
    return at;
  },
  tile(text) {
    const t = JSON.parse(text);
    const values = [];
    for (let y = 0; y < t.height; y++) {
      const first = (t.frame * spec.height + t.y + y) * spec.width + t.x;
      const data = read(first * 2, t.width * 2);
      for (let x = 0; x < t.width; x++) values.push(data.readUInt16LE(2 * x));
    }
    return JSON.stringify({values, valid: Array(values.length).fill(true)});
  }
};
const region = mode === 'roi' ? roi : {x:0,y:0,width:spec.width,height:spec.height};
const request = pack ? {spec, verify_on_write:true}
                     : {size:String(fs.fstatSync(fd).size), frame, region};
const start = process.hrtime.bigint();
const op = pack ? 'pack' : mode === 'summary' ? 'summarize' : 'crop';
const result = JSON.parse(archive_request(op, JSON.stringify(request), host));
assert.equal(result.success, true, result.error);
assert.equal(result.codec, codec);
if (pack) {
  fs.fsyncSync(output);
  fs.closeSync(output);
  assert.equal(bytes, spec.frames * spec.height * spec.width * 2);
  assert.equal(result.verified_on_write, true);
  assert.equal(Number(result.written_bytes), fs.statSync('stack.mjar').size);
  console.log(JSON.stringify({tiles:result.tile_count, raw_bytes:bytes, verified_on_write:true}));
} else {
  let selected, summary;
  if (mode === 'summary') {
    assert.equal(result.bands.length, 1);
    summary = {...result.bands[0], valid_pixels:result.valid_pixels, missing_pixels:result.missing_pixels};
  } else if (mode === 'full_summary') {
    const bins = new Uint32Array(65536);
    let valid = 0, sum = 0;
    for (let i = 0; i < result.values.length; i++) {
      if (result.valid[i]) {
        const v = result.values[i];
        valid++;
        sum += v;
        bins[v]++;
      }
    }
    function rank(k) {
      for (let v = 0; v < bins.length; v++) if ((k -= bins[v]) <= 0) return v;
      throw new Error('missing histogram rank');
    }
    summary = {min:rank(1), max:rank(valid), sum:String(sum), p50:rank(Math.ceil(valid / 2)),
      p95:rank(Math.ceil(valid * 95 / 100)), valid_pixels:String(valid),
      missing_pixels:String(result.values.length - valid)};
  } else {
    selected = Buffer.alloc(roi.width * roi.height * 2);
    for (let y = 0; y < roi.height; y++) {
      for (let x = 0; x < roi.width; x++) {
        const i = (roi.y - region.y + y) * region.width + roi.x - region.x + x;
        assert.equal(result.valid[i], true);
        selected.writeUInt16LE(result.values[i], 2 * (y * roi.width + x));
      }
    }
  }
  const ms = Number(process.hrtime.bigint() - start) / 1e6;
  const peak = process.resourceUsage().maxRSS;
  const {stats, open_stats: opened} = result;
  assert.equal(result.width, region.width);
  assert.equal(result.height, region.height);
  if (mode !== 'summary') {
    assert.equal(result.channels, 1);
    assert.equal(result.values.length, region.width * region.height);
    assert.equal(result.valid.length, result.values.length);
  }
  assert.equal(bytes, Number(opened.compressed_bytes) + Number(stats.compressed_bytes));
  assert.equal(reads, opened.range_reads + stats.range_reads);
  const sample_hash = selected && createHash('sha256').update(selected).digest('hex');
  console.log(JSON.stringify({mode, ms, peak_kib:peak, read_calls:reads,
    logical_bytes:bytes, open_bytes:Number(opened.compressed_bytes),
    decoded_tiles:stats.tiles_decoded, decoded_samples:Number(stats.decoded_samples), sample_hash, summary}));
}
fs.closeSync(fd);
"""


def check(condition: bool, message: str) -> None:
    if not condition:
        raise RuntimeError(message)


def sha(path: Path) -> str:
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def fixture(directory: Path, driver_sha: str) -> dict:
    raw = directory / "stack.u16le"
    with raw.open("xb") as out:
        for i in range(SPEC["frames"]):
            key = f"MoonJLS Archive uint16 frame {i}".encode("ascii")
            out.write(hashlib.shake_256(key).digest(SPEC["width"] * SPEC["height"] * 2))
    pack = run(directory, "pack")
    archive = directory / "stack.mjar"
    info = dict(**pack, spec=SPEC, raw_sha256=sha(raw), archive_sha256=sha(archive),
                archive_bytes=archive.stat().st_size, pack_driver_sha256=driver_sha)
    (directory / "fixture.json").write_text(json.dumps(info, indent=2), encoding="utf-8")
    return info


def run(directory: Path, mode: str) -> dict:
    args = dict(mode=mode, spec=SPEC, frame=FRAME, roi=ROI, codec=f"{MODULE}@{VERSION}")
    proc = subprocess.run(["node", "worker.mjs", json.dumps(args)], cwd=directory,
                          text=True, stdout=subprocess.PIPE, check=True, timeout=600)
    return json.loads(proc.stdout)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reuse", type=Path, help="reuse a printed work/archive-benchmark/run-* directory")
    parser.add_argument("--pack-only", action="store_true")
    parser.add_argument("--record", action="store_true", help="update the project benchmark report")
    args = parser.parse_args()
    hint = "run python scripts/test_archive_upstream.py --prepare-only first"
    receipt_path = WORK / "reuse-receipt.json"
    check(DRIVER.is_file() and receipt_path.is_file(), hint)
    receipt = json.loads(receipt_path.read_text(encoding="utf-8"))
    for name, digest in receipt["archive_source_files"].items():
        if name.startswith(("archive/", "integrations/zsy_archive/adapter/", "integrations/zsy_archive/cmd/driver/")):
            check(sha(ROOT / name) == digest, f"stale driver input {name}, {hint}")
    check(receipt["module"] == MODULE and receipt["version"] == VERSION
          and receipt["package_sha256"] == PACKAGE_SHA, "unexpected JPEG-LS package")
    driver = DRIVER.read_bytes()
    driver_sha = hashlib.sha256(driver).hexdigest()
    check(driver_sha == receipt["driver_sha256"], f"driver differs from prepared backend, {hint}")
    BASE.mkdir(parents=True, exist_ok=True)
    directory = args.reuse.resolve() if args.reuse else Path(tempfile.mkdtemp(prefix="run-", dir=BASE))
    check(directory.parent == BASE.resolve() and directory.name.startswith("run-"), "invalid fixture path")
    print("Fixture:", directory.relative_to(ROOT), flush=True)
    if args.reuse:
        info = json.loads((directory / "fixture.json").read_text(encoding="utf-8"))
        check(info["spec"] == SPEC and info["raw_sha256"] == sha(directory / "stack.u16le")
              and info["archive_sha256"] == sha(directory / "stack.mjar"), "fixture differs")
        check(info["pack_driver_sha256"] == driver_sha, "reuse requires the same prepared driver")
        check(sha(directory / "driver.mjs") == driver_sha, "cached driver differs")
        check((directory / "worker.mjs").read_text(encoding="utf-8") == WORKER, "cached worker differs")
    else:
        (directory / "driver.mjs").write_bytes(driver)
        (directory / "worker.mjs").write_text(WORKER, encoding="utf-8")
        info = fixture(directory, driver_sha)
    if args.pack_only:
        print(json.dumps(info, indent=2))
        return
    expected = hashlib.sha256()
    with (directory / "stack.u16le").open("rb") as source:
        for y in range(ROI["y"], ROI["y"] + ROI["height"]):
            source.seek(2 * ((FRAME * SPEC["height"] + y) * SPEC["width"] + ROI["x"]))
            expected.update(source.read(2 * ROI["width"]))
        source.seek(2 * FRAME * SPEC["width"] * SPEC["height"])
        samples = array("H")
        samples.fromfile(source, SPEC["width"] * SPEC["height"])
        if sys.byteorder != "little":
            samples.byteswap()
    ordered = sorted(samples)
    count = len(samples)
    expected_summary = dict(valid_pixels=str(count), missing_pixels="0", sum=str(sum(samples)),
                            min=ordered[0], max=ordered[-1], p50=ordered[(count - 1) // 2],
                            p95=ordered[(count * 95 - 1) // 100])
    del samples, ordered
    trials = []
    modes = ["full", "roi", "full_summary", "summary"]
    for repeat in range(5):
        shift = repeat % len(modes)
        for mode in modes[shift:] + modes[:shift]:
            trial = run(directory, mode)
            if mode in ("full", "roi"):
                check(trial["sample_hash"] == expected.hexdigest(), "raw ROI mismatch")
            else:
                check(trial["summary"] == expected_summary, "raw summary mismatch")
                del trial["summary"]
            tiles = 4 if mode == "roi" else 64
            check(trial["decoded_tiles"] == tiles and trial["decoded_samples"] == tiles * 128**2,
                  "unexpected tile count or sample count")
            check(trial["peak_kib"] > 0 and trial["ms"] > 0, "missing resource measurement")
            trials.append(trial)
    medians = {}
    for mode in modes:
        rows = [t for t in trials if t["mode"] == mode]
        medians[mode] = {field: statistics.median(t[field] for t in rows)
                         for field in ("ms", "peak_kib", "logical_bytes", "decoded_tiles")}
    check(len({t["logical_bytes"] for t in trials if t["mode"] != "roi"}) == 1,
          "full-frame queries read different byte counts")
    node_version = subprocess.check_output(["node", "--version"], text=True).strip()
    report = dict(result="PASS", measured_at=datetime.now(timezone.utc).isoformat(),
                  environment=dict(system=platform.system(), machine=platform.machine(),
                                   python=platform.python_version(), node=node_version,
                                   toolchain=receipt["toolchain"], codec=f"{MODULE}@{VERSION}",
                                   codec_sha256=PACKAGE_SHA, driver_sha256=driver_sha),
                  fixture=info, frame=FRAME, roi=ROI, raw_roi_sha256=expected.hexdigest(),
                  raw_summary=expected_summary, medians=medians, trials=trials)
    print(json.dumps(medians, indent=2))
    (directory / "results.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    if args.record:
        path = ROOT / "docs/ARCHIVE_BENCHMARK.json"
        path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
