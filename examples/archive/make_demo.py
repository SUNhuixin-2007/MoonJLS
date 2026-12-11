#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Create deterministic raw inputs and a manifest under ignored work/archive-demo."""
import json
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parents[2]
TARGET = ROOT / "work/archive-demo"


def main() -> None:
    TARGET.mkdir(parents=True, exist_ok=True)
    width, height = 96, 64
    frames = []
    for frame in range(3):
        raw = bytearray()
        valid = bytearray()
        for y in range(height):
            for x in range(width):
                present = (x + y + frame) % 17 != 0 and not (frame == 0 and x < 16 and y < 16)
                value = (x * 13 + y * 29 + frame * 31) % 1001 if present else 65535
                raw.extend(struct.pack("<H", value))
                valid.append(int(present))
        (TARGET / f"frame{frame}.u16le").write_bytes(raw)
        (TARGET / f"frame{frame}.valid.u8").write_bytes(valid)
        frames.append({"path": f"frame{frame}.u16le", "format": "u16le",
                       "validity": f"frame{frame}.valid.u8"})
    manifest = {"spec": {"width": width, "height": height, "channels": 1, "bits": 10,
                         "maximum": 1000, "tile_width": 16, "tile_height": 16,
                         "near": 3, "nodata": 65535},
                "metadata": {"source": "synthetic runnable example", "unit": "counts"},
                "frames": frames}
    output = TARGET / "manifest.json"
    output.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    queries = [
        {"frame": 1, "region": {"x": 14, "y": 10, "width": 12, "height": 9}},
        {"frame": 0, "region": {"x": 0, "y": 0, "width": 16, "height": 16}},
        {"frame": 2, "region": {"x": 94, "y": 62, "width": 2, "height": 2}},
    ]
    (TARGET / "queries.json").write_text(json.dumps(queries, indent=2) + "\n", encoding="utf-8")
    options = {
        "ranges": {"queries": queries + [queries[0]]},
        "temporal": {"frames": [0, 1, 2], "region": queries[0]["region"]},
        "subset": {"frames": [2, 0], "region": {"x": 16, "y": 16, "width": 32, "height": 32}},
    }
    for name, data in options.items():
        (TARGET / f"{name}.json").write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    print(output)
    print("node scripts/archive.mjs pack work/archive-demo/manifest.json work/archive-demo/stack.mjar")
    print("node scripts/archive.mjs crop work/archive-demo/stack.mjar 1 14 10 12 9 work/archive-demo/region.json")
    print("node scripts/archive.mjs batch work/archive-demo/stack.mjar work/archive-demo/queries.json work/archive-demo/regions.jsonl")
    print("node scripts/archive.mjs summarize work/archive-demo/stack.mjar 0 0 0 96 64")
    print("node scripts/archive.mjs verify work/archive-demo/stack.mjar")
    for name, dest in [("ranges", "merged.jsonl"), ("temporal", "changes.json"), ("subset", "part.mjar")]:
        print(f"node scripts/archive.mjs {name} work/archive-demo/stack.mjar work/archive-demo/{name}.json work/archive-demo/{dest}")


if __name__ == "__main__":
    main()
