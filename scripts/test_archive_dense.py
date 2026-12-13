#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Cross the verification batch boundary using 8,320 nonempty JPEG-LS tiles."""

from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
W, H, SIDE, FRAMES = 1025, 1024, 16, 2
SAMPLES = W * H * FRAMES
TILES = ((W + SIDE - 1) // SIDE) * (H // SIDE) * FRAMES


def cli(*args, failure=None):
    run = subprocess.run(["node", "scripts/archive.mjs", *map(str, args)], cwd=ROOT,
                         encoding="utf-8", capture_output=True, timeout=240)
    if failure is not None:
        assert run.returncode != 0 and failure in run.stderr, (args, run.stderr)
        return run.stderr.strip()
    assert run.returncode == 0, (args, run.stderr)
    result = json.loads(run.stdout)
    assert result["success"] and result["codec"] == "ZSY2221/moon_jpegls@0.10.1"
    return result


def pixel(f, x, y):
    return ((x * 23 + y * 13 + f * 341) ^ ((x * y) >> 4)) & 4095


def verify_dense(folder: Path) -> dict:
    frames = []
    for f in range(FRAMES):
        raw = folder / f"{f}.raw"
        with raw.open("wb") as dest:
            for y in range(H):
                dest.write(struct.pack(f"<{W}H", *(pixel(f, x, y) for x in range(W))))
        frames.append(dict(path=raw.name, format="u16le"))
    spec = dict(width=W, height=H, channels=1, bits=12, maximum=4095, near=0,
                tile_width=SIDE, tile_height=SIDE)
    manifest, path = folder / "manifest.json", folder / "series.mjar"
    manifest.write_text(json.dumps(dict(spec=spec, frames=frames)), encoding="utf-8")
    packed = cli("pack", manifest, path)
    assert packed["verified_on_write"]
    data = path.read_bytes()
    assert data[:8] == b"MJLSAR01" and data[-40:-32] == b"MJLSEND1"
    index, count, item, length, checksum = struct.unpack_from(">QIIQI", data, len(data) - 32)
    assert (count, item, length) == (TILES, 56, 56*TILES)
    assert index + length + 40 == len(data) and zlib.crc32(data[index:-40]) == checksum
    assert zlib.crc32(data[-40:-4]) == struct.unpack_from(">I", data, len(data) - 4)[0]
    pos = 68 + struct.unpack_from(">I", data, 56)[0]
    total = 0
    for i in range(count):
        at, size, mask, n, w, h, f, x, y, kind, crc, mask_crc, r = struct.unpack_from(">Q12I", data, index+i*item)
        assert at == pos and size > 0 and mask == kind == mask_crc == r == 0
        assert (f, y, x) == (i // 4160, i // 65 % 64 * SIDE, i % 65 * SIDE)
        assert (w, h, n) == (min(SIDE, W-x), SIDE, w * h)
        assert zlib.crc32(data[pos:pos+size]) == crc
        pos += size
        total += n
    assert pos == index and total == SAMPLES
    print("PASS: independently parsed", count, "nonempty tile records", flush=True)
    cli("verify", path, failure="tile query budget")
    prefix = cli("verify", path, "--next", 0)
    suffix = cli("verify", path, "--next", prefix["next"])
    assert prefix["next"] == 8192 and not prefix["reached_end"]
    assert suffix["next"] == TILES and suffix["reached_end"] and not suffix["fully_verified"]
    full = cli("verify", path, "--batched", SAMPLES)
    assert full["fully_verified"] and full["batches"] == 2
    assert full["stats"]["tiles_decoded"] == TILES and int(full["stats"]["decoded_samples"]) == total
    assert int(full["host_read_bytes"]) == len(data)
    for field, value in full["stats"].items():
        assert int(prefix["stats"][field]) + int(suffix["stats"][field]) == int(value)
    regions = [(0, 0, 0, 17, 17), (1, 28, 991, 10, 21), (1, 1021, 1007, 4, 17)]
    checked = 0
    for i, (f, x, y, w, h) in enumerate(regions):
        dest = folder / f"{i}.json"
        cli("crop", path, f, x, y, w, h, dest)
        values = json.loads(dest.read_bytes())
        assert all(values["valid"])
        assert values["values"] == [pixel(f, xx, yy) for yy in range(y, y+h) for xx in range(x, x+w)]
        checked += w*h
    damaged = bytearray(data)
    damaged[index - 1] ^= 1
    path.write_bytes(damaged)
    bad = cli("verify", path, "--batched", SAMPLES, failure="tile 8319 (frame=1, x=1024, y=1008)")
    assert "CRC32" in bad
    assert cli("verify", path, "--next", 0)["stats"] == prefix["stats"]
    damaged[70] ^= 1
    path.write_bytes(damaged)
    cli("verify", path, "--batched", SAMPLES-1, failure="total decoded sample budget")
    return dict(result="PASS", checked_at=datetime.now(timezone.utc).isoformat(),
                scope="Synthetic integer data, actual upstream codec, locally produced file",
                codec=packed["codec"], spec=spec, frames=FRAMES, bytes=len(data),
                sha256=hashlib.sha256(data).hexdigest(), sample_count=SAMPLES,
                tile_crc_checked=TILES, batches=[prefix["stats"],suffix["stats"]], full=full["stats"],
                host_read_bytes=full["host_read_bytes"], budget_one_short_rejected=True,
                decoded_roi_samples_compared=checked, damaged_tail=bad)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run with Python assertions enabled")
    if not (ROOT / "scripts/archive.mjs").is_file():
        raise RuntimeError("Start in the MoonJLS source root")
    (ROOT / "work/validation").mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "work", prefix="dense-") as tmp:
        report = verify_dense(Path(tmp))
    (ROOT / "work/validation/archive-dense.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print("PASS:", report["full"], report["damaged_tail"])
