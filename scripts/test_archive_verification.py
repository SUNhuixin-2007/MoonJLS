#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Independently frame real JPEG-LS bytes across the 8,192 tile boundary."""
from __future__ import annotations

import json
from pathlib import Path
import struct
import tempfile
import zlib

from test_archive_file_cli import ROOT, command


def make_sparse(seed: bytes, frames: int, columns: int, side: int, present: set[int]) -> bytes:
    # Reuse only a one-pixel JPEG-LS stream and its sample representation.
    # Compute all interval offsets, geometry, checksums and index bytes here.
    start = 68 + struct.unpack_from(">I", seed, 56)[0]
    end = struct.unpack_from(">Q", seed, len(seed) - 32)[0]
    jls = seed[start:end]
    assert jls[:2] == b"\xff\xd8" and jls[-2:] == b"\xff\xd9"
    assert not present or side == 1
    body = bytearray(seed[:64])
    struct.pack_into(">III", body, 16, columns * side, side, frames)
    struct.pack_into(">II", body, 36, side, side)
    struct.pack_into(">I", body, 56, 0)
    struct.pack_into(">I", body, 60, zlib.crc32(body[:60]))
    body.extend(b"\0" * 4)
    index = bytearray()
    count = columns * frames
    for i in range(count):
        data = jls if i in present else b""
        frame, x = divmod(i, columns)
        index.extend(struct.pack(">Q12I", len(body), len(data), 0, side * side, side, side,
                                 frame, x * side, 0, 0 if data else 3, zlib.crc32(data), 0, 0))
        body.extend(data)
    footer = struct.pack(">8sQIIQI", b"MJLSEND1", len(body), count, 56, len(index), zlib.crc32(index))
    return bytes(body + index + footer + struct.pack(">I", zlib.crc32(footer)))


def run(directory: Path) -> None:
    (directory / "sample.raw").write_bytes(b"\x2a")
    manifest = directory / "sample.json"
    manifest.write_text(json.dumps(dict(
        spec=dict(width=1, height=1, channels=1, bits=8, maximum=255, tile_width=1, tile_height=1),
        frames=[dict(path="sample.raw", format="u8")])), encoding="utf-8")
    seed = directory / "seed.mjar"
    command("pack", manifest, seed)
    assert command("verify", seed)["fully_verified"] is True
    wire = make_sparse(seed.read_bytes(), 8193, 1, 1, {0, 8191, 8192})
    path = directory / "stack.mjar"
    path.write_bytes(wire)
    assert "tile query budget" in command("verify", path, success=False)
    first = command("verify", path, "--next", 0)
    assert (first["first"], first["next"], first["total"]) == (0, 8192, 8193)
    assert not first["fully_verified"] and not first["reached_end"]
    assert first["stats"]["tiles_selected"] == 8192 and first["stats"]["tiles_decoded"] == 2
    tail = command("verify", path, "--next", first["next"])
    assert tail["next"] == 8193 and tail["reached_end"] and not tail["fully_verified"]
    assert tail["stats"]["tiles_decoded"] == 1
    part = command("verify", path, "--tiles", 1, 8190)
    assert part["stats"]["tiles_decoded"] == 0 and part["stats"]["range_reads"] == 0
    assert not part["fully_verified"] and part["next"] == 8191
    full = command("verify", path, "--batched", 3)
    assert full["fully_verified"] and full["batches"] == 2 and full["next"] == 8193
    assert int(full["host_read_bytes"]) == len(wire)
    for key, amount in full["stats"].items():
        assert int(amount) == int(first["stats"][key]) + int(tail["stats"][key]), key
    for args in (("--tiles", 0, 0), ("--tiles", 8192, 2), ("--next", 8193),
                 ("--next", "-1"), ("--tiles", 0, 8193), ("--next", "1.0"),
                 ("--batched", 1 << 64), ("--batched", "2e3"), ("--batched",),
                 ("--tiles", 0, 1, "--next", 1)):
        command("verify", path, *args, success=False)
    broken = bytearray(wire)
    end = struct.unpack_from(">Q", wire, len(wire) - 32)[0]
    broken[end - 1] ^= 1
    path.write_bytes(broken)
    assert command("verify", path, "--next", 0)["stats"] == first["stats"]
    error = command("verify", path, "--batched", 3, success=False)
    assert "tile 8192 (frame=8192, x=0, y=0)" in error and "CRC32" in error, error
    broken[68] ^= 1  # Even the first tile must not be read if the total budget fails.
    path.write_bytes(broken)
    assert "total decoded sample budget" in command("verify", path, "--batched", 2, success=False)
    path.write_bytes(make_sparse(seed.read_bytes(), 1, 2, 2048, set()))
    assert command("verify", path, "--batched", 0)["stats"]["tiles_decoded"] == 0
    assert command("verify", path, "--batched", (1 << 64) - 1)["fully_verified"]
    output = directory / "oversized.json"
    error = command("crop", path, 0, 0, 0, 4096, 2048, output, success=False)
    assert "output sample budget" in error and not output.exists(), error
    print("PASS: 8193 tiles, exact and progressive scans, aggregate budget, CRC location and CLI output cap")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Tests require Python assertions enabled")
    base = ROOT / "work/archive-file-tests"
    base.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="verification-", dir=base) as tmp:
        run(Path(tmp))
