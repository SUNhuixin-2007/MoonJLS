#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Check exact HTTP transfers against a real file and an independent range server."""
from __future__ import annotations

import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import struct
import tempfile
import threading

from test_archive_file_cli import ROOT, command, samples


def write(path: Path, contents) -> Path:
    path.write_text(json.dumps(contents), encoding="utf-8")
    return path


def run(directory: Path) -> None:
    frames = []
    for frame in range(3):
        raw = directory / f"{frame}.raw"
        valid = directory / f"{frame}.valid"
        raw.write_bytes(bytes(samples(96, 48, 1, frame, 255)))
        valid.write_bytes(bytes((i + frame) % 19 != 0 for i in range(96 * 48)))
        frames.append(dict(path=raw.name, validity=valid.name, format="u8"))
    spec = dict(width=96, height=48, channels=1, bits=8, maximum=255,
                tile_width=16, tile_height=16, near=0, nodata=255)
    archive = directory / "frames.mjar"
    command("pack", write(directory / "manifest.json", dict(spec=spec, frames=frames)), archive)
    wire = archive.read_bytes()
    tag = '"' + hashlib.sha256(wire).hexdigest() + '"'
    requests = []
    for frame, x, y, w, h in [(0, 1, 1, 45, 11), (0, 14, 3, 33, 9), (2, 49, 17, 43, 13)]:
        requests.append(dict(frame=frame, region=dict(x=x, y=y, width=w, height=h)))
    options = write(directory / "options.json", dict(queries=requests))
    local_path = directory / "local.jsonl"
    local = command("ranges", archive, options, local_path)
    batch_path = directory / "batch.jsonl"
    baseline = command("batch", archive, write(directory / "queries.json", requests), batch_path)
    assert local_path.read_bytes() == batch_path.read_bytes()
    for row, query in zip(map(json.loads, local_path.read_text().splitlines()), requests, strict=True):
        f = query["frame"]
        area = query["region"]
        original = samples(96, 48, 1, f, 255)
        indices = [y * 96 + x for y in range(area["y"], area["y"] + area["height"])
                   for x in range(area["x"], area["x"] + area["width"])]
        assert row["valid"] == [(i + f) % 19 != 0 for i in indices]
        assert row["values"] == [original[i] if (i + f) % 19 else 255 for i in indices]

    # Derive expected intervals from the file format, without using the planner.
    index = struct.unpack_from(">Q", wire, len(wire) - 32)[0]
    meta = struct.unpack_from(">I", wire, 56)[0]
    expected = [(0, 64), (len(wire) - 40, 40), (64, 4), (68, meta), (index, 54 * 56)]
    for first in (0, 45):
        start = struct.unpack_from(">Q", wire, index + first * 56)[0]
        end = struct.unpack_from(">Q", wire, index + (first + 3) * 56)[0]
        expected.append((start, end - start))
    assert local["plan"]["ranges"] == [dict(offset=str(at), length=n) for at, n in expected[5:]]
    assert int(local["plan"]["overread_bytes"]) == 0

    transfers = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            match = re.fullmatch(r"bytes=(\d+)-(\d+)", self.headers.get("Range", ""))
            if not match or (self.headers.get("If-Match") != (tag if transfers else None)):
                self.send_error(412)
                return
            start, end = map(int, match.groups())
            data = wire[start:end + 1]
            transfers.append((start, len(data)))
            fault = self.path
            current = tag
            if fault == "/weak":
                current = "W/" + tag
            if fault == "/changed" and len(transfers) >= 6:
                current = '"replacement"'
            if fault == "/short":
                data = data[:-1]
            if fault == "/corrupt" and len(transfers) == 6:
                data = bytes([data[0] ^ 1]) + data[1:]
            if fault == "/bad-range":
                end += 1
            total = len(wire) + int(fault == "/resized" and len(transfers) > 1)
            self.send_response(200 if fault == "/whole" else 206)
            self.send_header("ETag", current)
            self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
            if fault != "/short":
                self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        base = f"http://127.0.0.1:{server.server_port}/"
        try:
            out = directory / "remote.jsonl"
            remote = command("ranges", base + "valid", options, out)
            assert out.read_bytes() == local_path.read_bytes()
            assert transfers == expected, (transfers, expected)
            assert remote["host_reads"] == len(expected)
            assert remote["plan"] == local["plan"]
            assert int(remote["host_read_bytes"]) == sum(n for _, n in transfers) < len(wire)
            assert remote["stats"]["tiles_decoded"] == 6 < baseline["stats"]["tiles_decoded"]
            assert remote["stats"]["range_reads"] == 12
            saved = out.read_bytes()
            command("ranges", archive, options, out, success=False)
            assert out.read_bytes() == saved
            failed = directory / "failed.jsonl"
            faults = {"whole": "206", "weak": "ETag", "changed": "ETag", "bad-range": "Content-Range",
                      "resized": "Content-Range", "short": "too short", "corrupt": "CRC"}
            for fault, reason in faults.items():
                transfers.clear()
                message = command("ranges", base + fault, options, failed, success=False)
                assert reason.lower() in message.lower() and not failed.exists(), (fault, message)
            too_many = write(directory / "excess.json", dict(queries=requests, policy=dict(max_range_bytes=1)))
            transfers.clear()
            message = command("ranges", base + "valid", too_many, failed, success=False)
            assert "1024 requests" in message and transfers == expected[:5] and not failed.exists()
        finally:
            server.shutdown()
            worker.join()

    # A tiny decimal fraction must not be silently rounded to a different frame.
    malformed = directory / "invalid.json"
    for source in ['{"queries":[],"queries":[]}', options.read_text().replace('"frame": 0', '"frame": 0.999999999999999999')]:
        malformed.write_text(source)
        command("ranges", archive, malformed, failed, success=False)
        assert not failed.exists()
    for op, obj in [("subset", dict(frames=[0, 0])),
                    ("subset", dict(frames=[1], region=requests[0]["region"])),
                    ("temporal", dict(frames=[2, 0], region=requests[0]["region"]))]:
        command(op, archive, write(malformed, obj), failed, success=False)
        assert not failed.exists()

    # Source damage after the first tile must not leave a publishable partial archive.
    damaged = directory / "damaged.mjar"
    at = struct.unpack_from(">Q", wire, index + 56)[0]
    damaged.write_bytes(wire[:at] + bytes([wire[at] ^ 1]) + wire[at + 1:])
    assert "crc" in command("subset", damaged, write(malformed, dict(frames=[0])), failed, success=False).lower()
    assert not failed.exists()
    result = dict(result="PASS", transport="loopback HTTP/1.0 with strong ETag and If-Match",
                  codec=remote["codec"], archive_bytes=len(wire), archive_sha256=tag.strip('"'),
                  queries=len(requests), http_gets=len(expected), http_bytes=int(remote["host_read_bytes"]),
                  open_gets=5, payload_gets=2, logical_payload_reads=remote["stats"]["range_reads"],
                  intervals=[dict(offset=at, length=n) for at, n in expected],
                  comparisons=["source pixels and validity", "sequential batch", "local coalesced",
                               "HTTP coalesced", "independently parsed offsets and byte counts"],
                  sequential_tile_decodes=baseline["stats"]["tiles_decoded"],
                  shared_tile_decodes=remote["stats"]["tiles_decoded"], overread_bytes=0,
                  errors_checked=list(faults) + ["preflight HTTP budget", "no overwrite", "duplicate key",
                        "rounded frame", "duplicate frame", "unaligned crop", "unordered frames", "partial subset"])
    write_path = ROOT / "docs/ARCHIVE_HTTP.json"
    write_path.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print("PASS", result["http_gets"], "GETs,", result["http_bytes"], "of", len(wire), "bytes")


if __name__ == "__main__":
    (ROOT / "work").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "work") as temp:
        run(Path(temp))
