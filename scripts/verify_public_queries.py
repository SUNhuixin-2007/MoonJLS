#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Verify ranges, temporal reduction and byte-preserving subsets on pinned SDO previews.

The source JPEGs stay in the existing private cache. Raw pixels, masks, archives
and query outputs live only inside a temporary directory. Retain just metrics,
provenance and hashes. The synthetic gaps do not describe instrument quality.
"""
from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import platform
import struct
import subprocess
import tempfile
import zlib

from verify_public_frames import (
    CODEC, CREDIT, PILLOW, QUERIES, ROOT, SIDE, WORK, check, cli, features, fetch,
    sha, validate_region, write_json,
)

TILE, NEAR, NODATA = 64, 3, 65535
JOBS = [dict(frame=f, region=dict(x=x, y=y, width=w, height=h)) for f, x, y, w, h in QUERIES]
WINDOW = JOBS[0]["region"]
CROP = dict(x=192, y=192, width=128, height=128)
ORDER = [2, 0]


def pack(directory: Path, images: list[bytes]) -> tuple[Path, list[bytes]]:
    masks, frames = [], []
    for f, raw in enumerate(images):
        mask = bytearray(b"\x01" * SIDE**2)
        if f == 0:
            for y in range(TILE):
                mask[y * SIDE:y * SIDE + TILE] = bytes(TILE)
        # One column absent in all frames; overlapping stripes remove different
        # endpoints. The central window now has 0, 1, 2 and 3 valid observations.
        left, right = [(249, 252), (250, 255), (253, 256)][f]
        for y in range(240, 270):
            mask[y * SIDE + 248] = 0
            mask[y * SIDE + left:y * SIDE + right] = bytes(right - left)
        frame = dict(path=f"{f}.rgb", format="u8", validity=f"{f}.mask")
        (directory / frame["path"]).write_bytes(raw)
        (directory / frame["validity"]).write_bytes(mask)
        masks.append(bytes(mask))
        frames.append(frame)
    manifest, archive = directory / "inputs.json", directory / "sdo.mjar"
    spec = dict(width=SIDE, height=SIDE, channels=3, bits=8, maximum=255,
                near=NEAR, nodata=NODATA, tile_width=TILE, tile_height=TILE)
    write_json(manifest, dict(spec=spec, frames=frames, metadata=dict(credit=CREDIT)))
    result = cli("pack", manifest, archive)
    check(result["verified_on_write"] is True and result["tile_count"] == 192, "Pack verification")
    return archive, masks


def index(path: Path, width: int, height: int, frames: int) -> tuple[dict, int]:
    """Independent wire decoder for this experiment's full 64x64 RGB tiles."""
    data = path.read_bytes()
    check(data[:8] == b"MJLSAR01" and data[-40:-32] == b"MJLSEND1", "Archive magic")
    check(zlib.crc32(data[:60]) == struct.unpack_from(">I", data, 60)[0], "Header checksum")
    check(struct.unpack_from(">IIIHHIIIH", data, 16) ==
          (width, height, frames, 3, 8, 255, TILE, TILE, NEAR), "Archive shape or precision")
    start, count, size, length, crc, tail = struct.unpack_from(">QIIQII", data, len(data) - 32)
    check(zlib.crc32(data[-40:-4]) == tail and zlib.crc32(data[start:-40]) == crc, "Index checksum")
    check(start + length + 40 == len(data) and length == count * size and size == 56
          and count == frames * (width // TILE) * (height // TILE), "Index extent")
    metadata = struct.unpack_from(">I", data, 56)[0]
    cursor = 68 + metadata
    check(zlib.crc32(data[68:cursor]) == struct.unpack_from(">I", data, 64)[0], "Metadata checksum")
    entries = {}
    for i, row in enumerate(struct.iter_unpack(">Q12I", data[start:-40])):
        off, n, m, samples, w, h, frame, x, y, kind, checksum, mask_crc, reserved = row
        check(off == cursor and reserved == 0 and (w, h, samples) == (TILE, TILE, TILE**2 * 3)
              and x % TILE == y % TILE == 0 and 0 <= x < width and 0 <= y < height
              and (frame * (height // TILE) + y // TILE) * (width // TILE) + x // TILE == i,
              f"Tile geometry at entry {i}")
        image, mask = data[off:off + n], data[off + n:off + n + m]
        check(zlib.crc32(image) == checksum and zlib.crc32(mask) == mask_crc, "Payload checksums")
        entries[frame, x, y] = (off, image, mask, kind)
        cursor += n + m
    check(cursor == start and len(entries) == count, "Unindexed or duplicate tile")
    return entries, 108 + metadata + length


def verify_ranges(archive: Path, images: list[bytes], masks: list[bytes],
                  entries: dict, opening: int) -> tuple[dict, list[dict]]:
    folder = archive.parent
    request, out = folder / "jobs.json", folder / "ranges.jsonl"
    write_json(request, dict(queries=JOBS))
    result = cli("ranges", archive, request, out)
    rows = [json.loads(line) for line in out.read_text(encoding="utf-8").splitlines()]
    write_json(request, JOBS)
    batch = cli("batch", archive, request, folder / "batch.jsonl")
    reference = [json.loads(line) for line in (folder / "batch.jsonl").read_text(encoding="utf-8").splitlines()]
    check(len(rows) == len(JOBS) == result["queries"] and reference == rows, "Ranges vs ordinary batch")
    selected = set()
    metrics = []
    for i, row in enumerate(rows):
        f, x, y, w, h = QUERIES[i]
        metrics.append(validate_region(row, i, images[f], masks[f], NEAR))
        for tx in range(x // TILE, (x + w - 1) // TILE + 1):
            for ty in range(y // TILE, (y + h - 1) // TILE + 1):
                selected.add((f, tx * TILE, ty * TILE))
    spans = []
    decoded = reads = 0
    for key in sorted(selected, key=lambda k: entries[k][0]):
        offset, image, mask, _ = entries[key]
        if not image:
            continue
        decoded += 1
        reads += 1 + bool(mask)
        length = len(image) + len(mask)
        if spans and spans[-1][0] + spans[-1][1] == offset:
            spans[-1][1] += length
        else:
            spans.append([offset, length])
    plan = result["plan"]
    actual = [[int(r["offset"]), r["length"]] for r in plan["ranges"]]
    check(actual == spans, "Physical plan does not equal the contiguous union of selected tile bytes")
    payload = sum(length for _, length in spans)
    check(int(plan["overread_bytes"]) == 0 and int(plan["payload_bytes"]) == int(plan["fetched_bytes"]) == payload
          and int(result["host_read_bytes"]) == opening + payload
          and result["host_reads"] == result["open_stats"]["range_reads"] + len(spans), "Physical accounting")
    stats = result["stats"]
    check((stats["tiles_selected"], stats["tiles_decoded"], stats["range_reads"]) == (len(selected), decoded, reads)
          and int(stats["compressed_bytes"]) == payload and int(stats["decoded_samples"]) == decoded * TILE**2 * 3,
          "Logical accounting")
    check(result["host_reads"] < batch["host_reads"] and int(result["host_read_bytes"]) < int(batch["host_read_bytes"]),
          "Expected sharing across overlapping requests")
    return dict(queries=len(rows), valid_samples=sum(m["valid_samples"] for m in metrics),
                missing_pixels=sum(m["missing_pixels"] for m in metrics), max_error=max(m["max_error"] for m in metrics),
                batch_host_reads=batch["host_reads"], batch_host_bytes=int(batch["host_read_bytes"]),
                ranges_host_reads=result["host_reads"], ranges_host_bytes=opening + payload,
                unique_selected_tiles=len(selected), unique_decoded_tiles=decoded, physical_payload_reads=len(spans),
                payload_bytes=payload, overread_bytes=0), reference[:3]


def verify_temporal(archive: Path, images: list[bytes], rows: list[dict]) -> dict:
    job, out = archive.parent / "time.json", archive.parent / "series.json"
    write_json(job, dict(frames=[0, 1, 2], region=WINDOW))
    report = cli("temporal", archive, job, out)
    block = json.loads(out.read_text(encoding="utf-8"))
    check(block["frames"] == [0, 1, 2] and block["channels"] == 3
          and all(block[k] == v for k, v in WINDOW.items()), "Temporal selection")
    x, y, width, height = (WINDOW[k] for k in ("x", "y", "width", "height"))
    expected = {k: [] for k in ("counts", "first_frames", "last_frames", "minimum", "maximum",
                                 "first_values", "last_values", "sums", "changes")}
    directions = Counter()
    for p in range(width * height):
        valid = [i for i, row in enumerate(rows) if row["valid"][p]]
        expected["counts"].append(len(valid))
        expected["first_frames"].append(valid[0] if valid else -1)
        expected["last_frames"].append(valid[-1] if valid else -1)
        for c in range(3):
            data = [rows[f]["values"][p * 3 + c] for f in valid]
            expected["minimum"].append(min(data, default=NODATA))
            expected["maximum"].append(max(data, default=NODATA))
            expected["first_values"].append(data[0] if data else NODATA)
            expected["last_values"].append(data[-1] if data else NODATA)
            expected["sums"].append(str(sum(data)))
            if len(data) < 2:
                expected["changes"].append(None)
                directions["insufficient"] += 1
                continue
            a, b = data[0], data[-1]
            lower = max(0, b - NEAR) - min(255, a + NEAR)
            upper = min(255, b + NEAR) - max(0, a - NEAR)
            expected["changes"].append(dict(delta=b - a, lower=lower, upper=upper))
            offset = ((y + p // width) * SIDE + x + p % width) * 3 + c
            source_delta = images[valid[-1]][offset] - images[valid[0]][offset]
            check(lower <= source_delta <= upper, f"Source difference excluded at {p}, channel {c}")
            directions["increase" if lower > 0 else "decrease" if upper < 0 else "uncertain"] += 1
    for name, values in expected.items():
        check(block[name] == values, f"Temporal result differs for {name}")
    counts = Counter(expected["counts"])
    check(set(counts) == {0, 1, 2, 3}, "Missing observation-count case")
    expected_cost = {k: sum(int(r["stats"][k]) for r in rows) for k in report["stats"]}
    check(expected_cost == {k: int(v) for k, v in report["stats"].items()}, "Temporal work differs")
    return dict(region=WINDOW, frames=block["frames"], pixels=width * height,
                pixels_by_valid_count={str(k): counts[k] for k in sorted(counts)},
                channel_differences=dict(directions), source_bounds_checked=width * height * 3 - directions["insufficient"],
                tiles_decoded=report["stats"]["tiles_decoded"], host_bytes=int(report["host_read_bytes"]))


def verify_subset(archive: Path, entries: dict, opening: int, rows: list[dict]) -> dict:
    job, sub = archive.parent / "subset.json", archive.parent / "subset.mjar"
    write_json(job, dict(frames=ORDER, region=CROP))
    # Byte-for-byte copying does not invoke a codec, unlike the other commands.
    proc = subprocess.run(["node", "scripts/archive.mjs", "subset", str(archive), str(job), str(sub)],
                          cwd=ROOT, timeout=300, capture_output=True, encoding="utf-8")
    check(proc.returncode == 0, proc.stderr[-2000:])
    report = json.loads(proc.stdout)
    check(report["success"] is True and report["reencoded"] is False and report["frames"] == ORDER,
          "Unexpected subset mode or frame order")
    copied, framing = index(sub, CROP["width"], CROP["height"], len(ORDER))
    check(framing == 108 + len(copied) * 56, "Old metadata was not cleared")
    payload = mixed = 0
    for (f, x, y), (_, image, mask, kind) in copied.items():
        original = entries[ORDER[f], x + CROP["x"], y + CROP["y"]]
        check((image, mask, kind) == original[1:], f"Reordered tile differs at {f}, {x}, {y}")
        payload += len(image) + len(mask)
        mixed += bool(mask)
    stats = report["stats"]
    check(mixed > 0 and stats["tiles_selected"] == len(copied) and stats["tiles_decoded"] == 0
          and int(stats["decoded_samples"]) == 0 and int(report["host_read_bytes"]) == opening + payload
          and int(report["host_written_bytes"]) == sub.stat().st_size == framing + payload, "Subset accounting")
    verified = cli("verify", sub)
    check(verified["stats"]["tiles_decoded"] == len(copied), "Subset full verification")
    local = dict(WINDOW, x=WINDOW["x"] - CROP["x"], y=WINDOW["y"] - CROP["y"])
    write_json(job, [dict(frame=i, region=local) for i in range(len(ORDER))])
    output = archive.parent / "sub.jsonl"
    cli("batch", sub, job, output)
    results = [json.loads(line) for line in output.read_text(encoding="utf-8").splitlines()]
    check(len(results) == len(ORDER), "Missing subset results")
    for i, row in enumerate(results):
        check(row["frame"] == i and all(row[k] == rows[ORDER[i]][k] for k in ("values", "valid")),
              "Subset changed reconstructed samples or validity")
    return dict(region=CROP, source_order=ORDER, identical_tile_payloads=len(copied), mixed_masks=mixed,
                copied_bytes=payload, decodes_during_copy=0, verified_tiles=verified["stats"]["tiles_decoded"],
                reread_pixels=len(ORDER) * WINDOW["width"] * WINDOW["height"],
                archive_bytes=sub.stat().st_size, archive_sha256=sha(sub.read_bytes()))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache-only", action="store_true", help="Require the three cached browse JPEGs")
    parser.add_argument("--record", action="store_true", help="Replace checked-in metrics after all checks succeed")
    args = parser.parse_args()
    images, sources = fetch(args.cache_only)
    with tempfile.TemporaryDirectory(prefix="queries-", dir=WORK) as tmp:
        archive, masks = pack(Path(tmp), images)
        entries, opening = index(archive, SIDE, SIDE, len(images))
        ranges, rows = verify_ranges(archive, images, masks, entries, opening)
        temporal = verify_temporal(archive, images, rows)
        subset = verify_subset(archive, entries, opening, rows)
        source = dict(archive_sha256=sha(archive.read_bytes()), archive_bytes=archive.stat().st_size,
                      tile=TILE, near=NEAR, simulated_masks=True, index_and_framing_bytes=opening)
    receipt = json.loads((ROOT / "work/archive-upstream/reuse-receipt.json").read_text(encoding="utf-8"))
    check(f"{receipt['module']}@{receipt['version']}" == CODEC, "Unexpected backend")
    env = dict(system=platform.system(), architecture=platform.machine(), python=platform.python_version(),
               node=receipt["node"], moonc=receipt["toolchain"], pillow=PILLOW,
               libjpeg_turbo=features.version("libjpeg_turbo"))
    report = dict(result="PASS", credit=CREDIT, data_rules="https://sdo.gsfc.nasa.gov/data/rules.php",
                  scope="Software checks on browse RGB with simulated gaps, not a solar physics analysis.",
                  sources=sources, codec=CODEC, sha256_upstream=receipt["package_sha256"],
                  source=source, ranges=ranges, temporal=temporal, subset=subset)
    observed = dict(environment=env, **report)
    dest = ROOT / "docs/PUBLIC_QUERIES.json"
    write_json(WORK / "observed-queries.json", observed)
    if args.record:
        write_json(dest, observed)
    else:
        expected = json.loads(dest.read_text(encoding="utf-8"))
        check(all(expected[k] == v for k, v in report.items()), "Compare observed-queries.json to PUBLIC_QUERIES.json")
    print(CREDIT)
    print("PASS: ranges, temporal and subset", json.dumps([ranges, temporal, subset]))


if __name__ == "__main__":
    main()
