#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Replay verified streaming queries in an offline HTML inspection panel."""
import json
import math
from pathlib import Path
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import test_archive_upstream as archive

SPEC = dict(width=144, height=96, frames=3, channels=1, bits=12, maximum=4095,
            tile_width=24, tile_height=24, near=3, nodata=65535, metadata_hex="")
RECTS = [(58, 35, 28, 23), (76, 25, 14, 16), (0, 0, 24, 24), (0, 0, 144, 96)]


def frame_data(frame):
    values, valid = [], []
    for y in range(96):
        for x in range(144):
            left = (x - 45 - 13 * frame) ** 2 + (y - 46 + frame * 6) ** 2
            right = (x - 102) ** 2 + (y - 62) ** 2
            sample = (300 + 2700 * math.exp(-left / 690) + 1650 * math.exp(-right / 540)
                      + 200 * math.sin(.13 * x + .04 * y + frame - .6 * math.cos(.15 * y)))
            values.append(round(sample))
            valid.append(not (x < 24 and y < 24) and (x * 31 + y * 47 + frame) % 251 != 0)
    return dict(values=values, valid=valid)


def measure(directory):
    inputs = [frame_data(i) for i in range(3)]
    path = directory / "demonstration.mjar"
    packed = archive.invoke("pack", dict(spec=SPEC, frames_data=inputs, output=str(path)), directory)
    assert packed["success"] and packed["verified_on_write"]
    request = dict(input=str(path), size=str(path.stat().st_size))
    frames = []
    for frame in range(3):
        measurements = []
        whole = None
        for x, y, width, height in RECTS:
            region = dict(x=x, y=y, width=width, height=height)
            query = dict(request, frame=frame, region=region)
            crop = archive.invoke("crop", query, directory)
            summary = archive.invoke("summarize", query, directory)
            assert crop["success"] and summary["success"] and crop["stats"] == summary["stats"]
            error = archive.check_block(SPEC, inputs, query, crop)
            valid = [s for s, ok in zip(crop["values"], crop["valid"], strict=True) if ok]
            ordered = sorted(valid)
            n = len(ordered)
            band = summary["bands"][0]
            assert n == int(summary["valid_pixels"]) and width * height - n == int(summary["missing_pixels"])
            assert band == dict(min=min(valid, default=None), max=max(valid, default=None),
                                sum=str(sum(valid)), p50=ordered[(n-1)//2] if n else None,
                                p95=ordered[(95*n + 99)//100-1] if n else None)
            opened = int(summary["open_stats"]["compressed_bytes"])
            payload = int(summary["stats"]["compressed_bytes"])
            assert sum(r["length"] for r in summary["host_reads"]) == opened + payload
            bins = [0] * 32
            for value in valid:
                bins[value // 128] += 1
            stats = summary["stats"]
            assert stats["tiles_selected"] == ((x+width-1)//24 - x//24 + 1) * ((y+height-1)//24 - y//24 + 1)
            measurements.append(dict(region=region, n=n, error=error if n else None,
                                     opened=opened, payload=payload, decoded=stats["tiles_decoded"],
                                     selected=stats["tiles_selected"], bins=bins, **band))
            if (width, height) == (144, 96):
                whole = [v if ok else -1 for v, ok in zip(crop["values"], crop["valid"], strict=True)]
        frames.append(dict(values=whole, runs=measurements))
    return dict(codec=packed["codec"], frames=frames)


def main():
    archive.prepare()
    with tempfile.TemporaryDirectory(dir=archive.WORK) as tmp:
        data = measure(Path(tmp))
    template = Path(__file__).with_name("preview.html.template").read_text(encoding="utf-8")
    assert template.count("__MEASUREMENTS__") == 1
    output = ROOT / "out/MoonJLS-Archive-0.5.0-demo.html"
    output.parent.mkdir(exist_ok=True)
    payload = json.dumps(data, separators=(",", ":")).replace("<", r"\u003c")
    output.write_text(template.replace("__MEASUREMENTS__", payload), encoding="utf-8")
    print("PASS: 12 streaming summaries with independent sorted crops and counted source reads")
    print(output)


if __name__ == "__main__":
    main()
