#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Exercise manifest fidelity and frame descriptor lifetimes through the real CLI."""
from __future__ import annotations

import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

from test_archive_file_cli import ROOT, command


# Track only the test's raster/mask descriptors. No global OS limits are
# changed. Count simultaneous opens, including repeated paths with different
# descriptors, and fail immediately if the CLI keeps old frames open.
PROBE = r"""
import fs from 'node:fs';
import { syncBuiltinESMExports } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const root = path.dirname(fileURLToPath(import.meta.url));
const open = fs.openSync, close = fs.closeSync;
const active = new Set();
let peak = 0, opened = 0, changed = false;
fs.openSync = function (name, ...args) {
  const raster = typeof name === 'string' && path.dirname(path.resolve(name)) === root &&
    /\.(raw|valid)$/.test(name);
  if (raster && active.size >= 2) throw new Error('Too many live frame descriptors');
  if (raster && path.basename(name) === '1.raw' && process.argv[3].endsWith('change.json') && !changed) {
    if (active.size || !opened) throw new Error('Expected the first frame to be closed');
    const first = path.join(root, '0.raw');
    const old = fs.statSync(first);
    const edit = open(first, 'r+');
    try { fs.writeSync(edit, Buffer.from([99]), 0, 1, 0); } finally { close(edit); }
    // Same file and length, but a deterministic change even on coarse clocks.
    fs.utimesSync(first, old.atime, new Date(old.mtimeMs + 10000));
    changed = true;
  }
  const fd = open(name, ...args);
  if (raster) {
    active.add(fd);
    opened++;
    peak = Math.max(peak, active.size);
  }
  return fd;
};
fs.closeSync = function (fd) {
  const result = close(fd);
  active.delete(fd);
  return result;
};
syncBuiltinESMExports();
process.on('exit', () => fs.writeSync(2, 'FRAME_IO ' +
  JSON.stringify({opened, peak, live: active.size, changed}) + '\n'));
"""


def pack_with_probe(manifest: Path, destination: Path, probe: Path, *, fail=False) -> dict:
    result = subprocess.run(
        ["node", "--import", probe.as_uri(), "scripts/archive.mjs", "pack", manifest, destination],
        cwd=ROOT, capture_output=True, encoding="utf-8", timeout=180,
    )
    message, marker, report = result.stderr.rpartition("FRAME_IO ")
    assert marker and "Too many live frame descriptors" not in message, result.stderr
    counts = json.loads(report)
    assert counts["live"] == 0 and counts["peak"] <= 2, counts
    if fail:
        assert result.returncode != 0 and message.strip() and not destination.exists(), result
        if counts["changed"]:
            assert "Source changed during operation" in message, message
    else:
        assert result.returncode == 0 and json.loads(result.stdout)["success"], result
    return counts


def run(folder: Path) -> None:
    probe = folder / "frames.mjs"
    probe.write_text(PROBE, encoding="utf-8")
    manifest = folder / "input.json"
    archive = folder / "frames.mjar"
    failed = folder / "partial.mjar"
    spec = dict(width=5, height=3, channels=1, bits=8, maximum=255,
                tile_width=3, tile_height=2, nodata=65535)
    # Multiple tiles per frame, distinct rasters and masks, and deliberate
    # path reuse in nonconsecutive frames. One frame has no validity file.
    frames, rasters, masks = [], [], []
    for i in range(4):
        raster = bytes(40 * i + j for j in range(15))
        mask = bytes((j + i) % 5 != 0 for j in range(15)) if i != 2 else bytes([1] * 15)
        raw = folder / f"{i}.raw"
        raw.write_bytes(raster)
        frame = dict(path=raw.name, format="u8")
        if i != 2:
            validity = folder / f"{i}.valid"
            validity.write_bytes(mask)
            frame["validity"] = validity.name
        rasters.append(raster)
        masks.append(mask)
        frames.append(frame)

    meta = '{"id":9007199254740993,"cal":[1e400,0.1000000000000000001],"note":"采集 向量"}'
    sequence = [0, 1, 2, 3, 2, 1, 3, 0] * 8
    body = json.dumps(dict(spec=spec, frames=[frames[i] for i in sequence]), separators=(",", ":"))
    text = body[:-1] + ',"metadata":' + meta + '}'
    manifest.write_text(text, encoding="utf-8")
    counts = pack_with_probe(manifest, archive, probe)
    assert 1 <= counts["peak"] <= 2 and counts["opened"] >= len(sequence), counts

    # Parse metadata directly from the archive without converting JSON numbers
    # to binary floating point or trusting the driver's own metadata report.
    wire = archive.read_bytes()
    assert wire[:8] == b"MJLSAR01"
    length = struct.unpack_from(">I", wire, 56)[0]
    saved = wire[68:68 + length]
    assert zlib.crc32(saved) == struct.unpack_from(">I", wire, 64)[0]

    def numeric_token(token):
        return ("number", token)

    tokens = json.loads(saved, parse_float=numeric_token, parse_int=numeric_token)
    assert tokens == json.loads(meta, parse_float=numeric_token, parse_int=numeric_token), tokens
    assert json.loads(saved)["id"] == 9007199254740993
    queries = folder / "queries.json"
    results = folder / "results.jsonl"
    queries.write_text(json.dumps([dict(frame=i, region=dict(x=0, y=0, width=5, height=3))
                                   for i in range(len(sequence))]), encoding="utf-8")
    command("batch", archive, queries, results)
    rows = results.read_text(encoding="utf-8").splitlines()
    for number, (line, source) in enumerate(zip(rows, sequence, strict=True)):
        row = json.loads(line)
        assert row["frame"] == number and row["valid"] == list(map(bool, masks[source]))
        assert row["values"] == [v if ok else 65535 for v, ok in zip(rasters[source], masks[source])]

    small = json.dumps(dict(spec=spec, frames=frames[:1]), separators=(",", ":"))
    bad = {
        "unknown manifest field": small[:-1] + ',"metdata":{"lost":true}}',
        "unknown frame field": small.replace('"path":', '"validty":"ignored.mask","path":'),
        "frame count mismatch": small.replace('"width":5', '"frames":2,"width":5'),
        "duplicate root": '{"frames":[],' + small[1:],
        "escaped duplicate spec key": small.replace('"width":5', r'"w\u0069dth":1,"width":5'),
        "duplicate frame path": small.replace('"path":', '"path":"missing.raw","path":'),
        "duplicate metadata": small[:-1] + ',"metadata":{"site":"X","site":"Y"}}',
        "rounded width": small.replace('"width":5', '"width":4.999999999999999999'),
        "rounded near": small.replace('"width":5', '"near":1e-400,"width":5'),
        "deep metadata": small[:-1] + ',"metadata":{"nested":' + '[' * 32 + '0' + ']' * 32 + '}}',
    }
    for name, source in bad.items():
        manifest.write_text(source, encoding="utf-8")
        trace = pack_with_probe(manifest, failed, probe, fail=True)
        assert trace["opened"] == 0, (name, trace)
    manifest.write_bytes(small[:-1].encode() + b',"metadata":{"site":"\xff"}}')
    assert pack_with_probe(manifest, failed, probe, fail=True)["opened"] == 0

    # An absent validity file is rejected during input preflight.
    # A late, malformed mask also exercises cleanup after earlier tile writes.
    (folder / "bad.valid").write_bytes(bytes([1] * 14 + [2]))
    for filename in ("absent.valid", "bad.valid"):
        manifest.write_text(json.dumps(dict(spec=spec, frames=[
            frames[0], frames[1], dict(frames[3], validity=filename),
        ])), encoding="utf-8")
        trace = pack_with_probe(manifest, failed, probe, fail=True)
        if filename == "bad.valid":
            assert trace["opened"] >= 6, trace
    # Modify an already closed input while packing a different frame. Its
    # descriptor is gone and the manifest never asks for the first path again.
    transition = folder / "change.json"
    transition.write_text(json.dumps(dict(spec=spec, frames=frames[:2])), encoding="utf-8")
    trace = pack_with_probe(transition, failed, probe, fail=True)
    assert trace["changed"] and (folder / "0.raw").read_bytes() == bytes([99]) + rasters[0][1:]
    assert archive.read_bytes() == wire
    print(f"PASS: {len(sequence)} frames, peak {counts['peak']} raw/mask descriptors, "
          f"lossless JSON numbers, {len(bad) + 4} rejected inputs and cleanup")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run without -O to enable assertions")
    (ROOT / "work").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="archive inputs ", dir=ROOT / "work") as temp:
        run(Path(temp).resolve())
