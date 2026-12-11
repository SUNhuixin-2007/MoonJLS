#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Compare two tile sizes on three pinned NASA/SDO browse images via the real CLI."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
from pathlib import Path
import platform
import subprocess
import tempfile
import urllib.request

from PIL import Image, features, __version__ as PILLOW

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "work/public-frames"
BASE = "https://sdo.gsfc.nasa.gov/assets/img/browse/2024/04/08/"
CREDIT = "Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams."
# Every entry pins both the downloaded file and the decoded input used by the archive.
IMAGES = [
    ("000610", "1c263d6a60dcf1b566176f737df58cbb921edc7b0903a937a6a3c52af6aef06a",
     "1d11b79095a3a1dc42a4af569b33ba391d1ecbfb6aecff065bdf89b4c9e26fbf"),
    ("082558", "676b053fde9ec245bea4f8dd322caeee9d5df72cdc39660710234608d155d012",
     "9f844a74e4fe10d10f12f37ca811d84983f275bbc1928a4804f89a4399383dbc"),
    ("164634", "57ca7d8c3020624507a5da6c08c0257a672db4e26573e544f1ae847e6643a69c",
     "ff7bbe26e71cc697f172d3838bc92c24d0180c671cabd897fa942530d01c3b82"),
]
SIDE = 512
CODEC = "ZSY2221/moon_jpegls@0.10.1"
# The first three requests use the same cross-tile rectangle in each frame.
QUERIES = [(i, 245, 244, 32, 24) for i in range(3)] + [
    (1, 207, 218, 12, 15), (2, 503, 503, 9, 9), (0, 0, 0, 64, 64),
]


def check(ok: bool, context: str) -> None:
    if not ok:
        raise ValueError(context)


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def fetch(cache_only: bool) -> tuple[list[bytes], list[dict]]:
    cache = WORK / "cache"
    cache.mkdir(parents=True, exist_ok=True)
    images, records = [], []
    for stamp, source_hash, pixel_hash in IMAGES:
        name = f"20240408_{stamp}_512_0171.jpg"
        path = cache / name
        if not path.exists():
            if cache_only:
                raise FileNotFoundError(path)
            with urllib.request.urlopen(BASE + name, timeout=60) as response:
                data = response.read(1 << 20)
            check(sha(data) == source_hash, f"Download hash mismatch for {name}")
            path.write_bytes(data)
        data = path.read_bytes()
        check(sha(data) == source_hash, f"Cache hash mismatch for {name}")
        with Image.open(io.BytesIO(data)) as image:
            check((image.size, image.format, image.mode) == ((SIDE, SIDE), "JPEG", "RGB"), name)
            raw = image.tobytes()
        check(sha(raw) == pixel_hash, f"Decoded RGB differs for {name}. See docs/PUBLIC_DATA.md")
        images.append(raw)
        records.append(dict(url=BASE + name, jpeg_bytes=len(data), jpeg_sha256=source_hash,
                            rgb_sha256=pixel_hash))
    return images, records


def cli(*args: object) -> dict:
    proc = subprocess.run(["node", "scripts/archive.mjs", *map(str, args)], cwd=ROOT,
                          timeout=300, capture_output=True, encoding="utf-8")
    if proc.returncode:
        raise RuntimeError(f"{args[0]} failed: {proc.stderr[-2000:]}")
    result = json.loads(proc.stdout)
    check(result["success"] is True and result["codec"] == CODEC, str(args[0]))
    return result


def write_json(path: Path, content: object) -> None:
    path.write_text(json.dumps(content, indent=2) + "\n", encoding="utf-8")


def validate_region(record: dict, index: int, raw: bytes, mask: bytes, near: int) -> dict:
    frame, x, y, w, h = QUERIES[index]
    check([record[k] for k in ("index", "frame", "x", "y", "width", "height", "channels")]
          == [index, frame, x, y, w, h, 3], "Unexpected result order or shape")
    values, valid = record["values"], record["valid"]
    check(len(values) == w * h * 3 and len(valid) == w * h, "Truncated query result")
    missing, largest = 0, 0
    for dst in range(w * h):
        src = (y + dst // w) * SIDE + x + dst % w
        check(valid[dst] is bool(mask[src]), f"Mask mismatch in query {index}, pixel {dst}")
        if valid[dst]:
            for c in range(3):
                v = values[3 * dst + c]
                check(type(v) is int and 0 <= v <= 255, "Invalid RGB channel")
                largest = max(largest, abs(v - raw[3 * src + c]))
        else:
            check(values[3 * dst:3 * dst + 3] == [65535] * 3, "Missing NoData replacement")
            missing += 1
    check(largest <= near, f"NEAR exceeded in query {index}")
    return dict(valid_samples=(w * h - missing) * 3, missing_pixels=missing, max_error=largest)


def check_summary(archive: Path, query: tuple[int, ...], values: bytes | list[int],
                  mask: list[bool] | None = None) -> dict:
    """Check the streaming histogram against independent, sorted channel vectors."""
    frame, x, y, w, h = query
    result = cli("summarize", archive, *query)
    valid = w * h if mask is None else sum(mask)
    check(int(result["valid_pixels"]) == valid and int(result["missing_pixels"]) == w * h - valid,
          "Streaming validity counts differ")
    bands = []
    for c in range(3):
        samples = sorted(v for i, v in enumerate(values[c::3]) if mask is None or mask[i])
        check(len(samples) == valid, "Incorrect reference channel length")
        bands.append(dict(min=samples[0] if valid else None, max=samples[-1] if valid else None,
                          sum=str(sum(samples)), p50=samples[(valid * 50 - 1) // 100] if valid else None,
                          p95=samples[(valid * 95 - 1) // 100] if valid else None))
    check(result["bands"] == bands, "Streaming channel summary differs from sorted values")
    return dict(frame=frame, rect=[x, y, w, h], valid_pixels=valid, missing_pixels=w * h - valid,
                bands_checked=len(bands), tiles_decoded=result["stats"]["tiles_decoded"],
                reference="input RGB" if mask is None else "validated reconstructed RGB and mask")


def run(folder: Path, images: list[bytes], tile: int, near: int) -> dict:
    folder.mkdir()
    frames, masks = [], []
    for i, raw in enumerate(images):
        # Only the optional stress case has artificial dropouts. Keep the original RGB unchanged.
        mask = bytearray(b"\x01" * (SIDE * SIDE))
        if near and i == 0:
            for y in range(64):
                mask[y * SIDE:y * SIDE + 64] = bytes(64)
        if near and i == 1:
            for y in range(240, 270):
                mask[y * SIDE + 250:y * SIDE + 255] = bytes(5)
        masks.append(bytes(mask))
        frame = dict(path=f"{i}.rgb", format="u8")
        (folder / frame["path"]).write_bytes(raw)
        if near:
            frame["validity"] = f"{i}.mask"
            (folder / frame["validity"]).write_bytes(mask)
        frames.append(frame)
    spec = dict(width=SIDE, height=SIDE, channels=3, bits=8, maximum=255,
                tile_width=tile, tile_height=tile, near=near, nodata=65535)
    manifest, archive = folder / "manifest.json", folder / "sdo.mjar"
    write_json(manifest, dict(spec=spec, frames=frames, metadata=dict(credit=CREDIT)))
    pack = cli("pack", manifest, archive)
    count = len(images) * (SIDE // tile) ** 2
    size = archive.stat().st_size
    check(pack["verified_on_write"] is True and pack["tile_count"] == count
          and size == int(pack["host_written_bytes"]), "Archive packing failed")
    verify = cli("verify", archive)
    check(int(verify["host_read_bytes"]) == size and verify["stats"]["tiles_selected"] == count,
          "Whole-archive verification did not cover every tile")
    jobs, output = folder / "jobs.json", folder / "results.jsonl"
    write_json(jobs, [dict(frame=f, region=dict(x=x, y=y, width=w, height=h))
                      for f, x, y, w, h in QUERIES])
    batch = cli("batch", archive, jobs, output)
    lines = output.read_text(encoding="utf-8").splitlines()
    check(len(lines) == batch["queries"] == len(QUERIES), "Incomplete batch")
    payload = reads = decoded = selected = 0
    rows, summaries = [], []
    if near == 0:
        summaries.append(check_summary(archive, (1, 0, 0, SIDE, SIDE), images[1]))
    for i, line in enumerate(lines):
        record = json.loads(line)
        f, x, y, w, h = QUERIES[i]
        row = validate_region(record, i, images[f], masks[f], near)
        if near and i in (1, 5):
            summaries.append(check_summary(archive, QUERIES[i], record["values"], record["valid"]))
        hits = ((x + w - 1) // tile - x // tile + 1) * ((y + h - 1) // tile - y // tile + 1)
        expected = 0 if row["missing_pixels"] == w * h else hits
        stats = record["stats"]
        check(stats["tiles_selected"] == hits and stats["tiles_decoded"] == expected
              and int(stats["decoded_samples"]) == expected * tile * tile * 3, "Tile accounting")
        length = int(stats["compressed_bytes"])
        check((length == 0) == (expected == 0), "Unexpected tile payload")
        rows.append(dict(frame=f, rect=[x, y, w, h], **row, tiles_decoded=expected, payload_bytes=length))
        payload += length
        reads += stats["range_reads"]
        decoded += expected
        selected += hits
    opened = int(batch["open_stats"]["compressed_bytes"])
    check(opened == int(verify["open_stats"]["compressed_bytes"])
          and payload + opened == int(batch["host_read_bytes"])
          and reads + batch["open_stats"]["range_reads"] == batch["host_reads"]
          and payload == int(batch["stats"]["compressed_bytes"])
          and (decoded, selected) == (batch["stats"]["tiles_decoded"], batch["stats"]["tiles_selected"]),
          "Batch totals do not agree with host counters")
    return dict(tile=tile, near=near, simulated_mask=bool(near), archive_bytes=size,
                archive_sha256=sha(archive.read_bytes()), tiles_verified=count,
                index_and_framing_bytes=opened, batch_payload_bytes=payload,
                batch_host_read_bytes=opened + payload, batch_tiles_decoded=decoded,
                queries=rows, streaming_summaries=summaries)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache-only", action="store_true", help="Never download the three source JPEGs")
    parser.add_argument("--record", action="store_true", help="Replace the checked-in measurement after success")
    args = parser.parse_args()
    images, sources = fetch(args.cache_only)
    with tempfile.TemporaryDirectory(dir=WORK) as tmp:
        whole = run(Path(tmp) / "whole", images, SIDE, 0)
        tiled = run(Path(tmp) / "tiled", images, 64, 0)
        masked = run(Path(tmp) / "masked", images, 64, 3)
    receipt = json.loads((ROOT / "work/archive-upstream/reuse-receipt.json").read_text(encoding="utf-8"))
    check(f"{receipt['module']}@{receipt['version']}" == CODEC, "Wrong upstream package")
    report = dict(credit=CREDIT, data_rules="https://sdo.gsfc.nasa.gov/data/rules.php",
                  sources=sources, codec=CODEC, sha256_upstream=receipt["package_sha256"],
                  measurements=[whole, tiled, masked])
    env = dict(system=platform.system(), architecture=platform.machine(), python=platform.python_version(),
               node=receipt["node"], moonc=receipt["toolchain"], pillow=PILLOW,
               libjpeg_turbo=features.version("libjpeg_turbo"))
    checked_in = ROOT / "docs/PUBLIC_DATA.json"
    observed = dict(result="PASS", environment=env, **report)
    write_json(WORK / "observed.json", observed)
    if args.record:
        write_json(checked_in, observed)
    else:
        expected = json.loads(checked_in.read_text(encoding="utf-8"))
        check(all(expected[k] == v for k, v in report.items()),
              "Measurements changed. Compare work/public-frames/observed.json with docs/PUBLIC_DATA.json")
    print(CREDIT)
    print("PASS: same six ROI queries, whole-frame vs 64x64 logical bytes incl. open:",
          whole["batch_host_read_bytes"], tiled["batch_host_read_bytes"])
    print("PASS: synthetic dropouts and NEAR=3 on the same public RGB inputs")


if __name__ == "__main__":
    main()
