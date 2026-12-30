#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Build and exercise the indexed archive with a real published ecosystem codec.

The new archive sources are copied byte-for-byte into an isolated consumer of
ZSY2221/moon_jpegls@0.10.1. No reference codec source is copied into that consumer.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import re
import stat
import struct
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import urllib.request
import zipfile
import zlib

if not __debug__:
    raise RuntimeError("Archive verification requires assertions. Disable -O and PYTHONOPTIMIZE.")

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "work/archive-upstream"
CONSUMER = ROOT / "work/archive-upstream-consumer"
TEMPLATES = ROOT / "integrations/zsy_archive"
MODULE = "ZSY2221/moon_jpegls"
VERSION = "0.10.1"
PACKAGE_SHA = "1e94666b88c09654f7d2eb31bfe58962a1833a5ac745764998714dd90779ccaa"
CORE_SHA = "29b5deb23d0deee17dfac59f71a68e74df41d5c6fc3a94a8029a50404c88c5e8"
WINDOWS_SHA = "185e2d51d0e8f64fbd08b78927f5f3ef10c88b7207adcb3771ecd3222edae1b2"
LINUX_SHA = "578dae6dfa7abb5d2a3e7c5072457daeacfeb0ae025623a987a576d43cc10e74"
TOOLCHAIN_VERSION = "1.0.0-rc3+59b6157b9"
SDK_VERSION = urllib.parse.quote(TOOLCHAIN_VERSION)
DRIVER = CONSUMER / "_build/js/debug/build/cmd/driver/driver.js"
REPORT = ROOT / "docs/ARCHIVE_UPSTREAM_VALIDATION.json"


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_url(url: str) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": "MoonJLS-archive-reuse-validation"})
    with urllib.request.urlopen(request, timeout=90) as response:
        return response.read()


def download(url: str, path: Path, expected: str, fallback: Path | None = None) -> bytes:
    """Reuse only a verified cache entry. Publish new bytes after verification."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file():
        data = path.read_bytes()
        if sha(data) == expected:
            return data
    data = fallback.read_bytes() if fallback and fallback.is_file() else None
    if data is None or sha(data) != expected:
        data = read_url(url)
    if sha(data) != expected:
        raise RuntimeError(f"Hash mismatch for {path.name}")
    # Use a sibling file so replacement stays on one filesystem, even when
    # the process or an interrupted update left an invalid entry behind.
    tmp = tempfile.NamedTemporaryFile(dir=path.parent, delete=False)
    pending = Path(tmp.name)
    try:
        with tmp:
            tmp.write(data)
        pending.replace(path)
    finally:
        pending.unlink(missing_ok=True)
    return data


def toolchain(moon_home: Path | None) -> tuple[Path, dict]:
    binary_name = "moon.exe" if os.name == "nt" else "moon"
    cached = WORK / f"toolchain-{TOOLCHAIN_VERSION}"
    home = moon_home.resolve() if moon_home else cached
    executable = home / "bin" / binary_name
    installing = not executable.is_file()
    if installing:
        home.mkdir(parents=True, exist_ok=True)
        base_url = f"https://cli.moonbitlang.com/binaries/{SDK_VERSION}/"
        if platform.system() == "Windows":
            data = download(base_url + "moonbit-windows-x86_64.zip", WORK / "windows.zip", WINDOWS_SHA)
            with zipfile.ZipFile(io.BytesIO(data)) as archive:
                for member in archive.infolist():
                    assert (home / member.filename).resolve().is_relative_to(home.resolve())
                    archive.extract(member, home)
        elif platform.system() == "Linux" and platform.machine() in {"x86_64", "AMD64"}:
            data = download(base_url + "moonbit-linux-x86_64.tar.gz", WORK / "linux.tar.gz", LINUX_SHA)
            with tarfile.open(fileobj=io.BytesIO(data)) as archive:
                archive.extractall(home, filter="data")
        else:
            raise RuntimeError("Supply --moon-home with the pinned toolchain on this platform")
    # A failed core download can leave a perfectly usable compiler executable.
    # Retry the missing component independently on automatically managed homes.
    core_files = (home / "lib/core/moon.mod", home / "lib/core/builtin/moon.pkg")
    if installing or (moon_home is None and not all(p.is_file() for p in core_files)):
        core = download(f"https://cli.moonbitlang.com/cores/core-{SDK_VERSION}.tar.gz", WORK / "core.tar.gz", CORE_SHA)
        (home / "lib").mkdir(exist_ok=True)
        with tarfile.open(fileobj=io.BytesIO(core)) as archive:
            archive.extractall(home / "lib", filter="data")
    if not all(p.is_file() for p in core_files):
        raise RuntimeError(f"Incomplete MoonBit core sources under {home / 'lib/core'}")
    if platform.system() == "Linux":
        # The pinned official Linux tar stores its ELF tools as mode 0664,
        # including bin/internal/tcc. Repair first installs and existing caches
        # without adding execute bits to data files or following symlinks.
        bin_root = (home / "bin").resolve()
        for binary in bin_root.rglob("*"):
            if binary.is_symlink() or not binary.is_file():
                continue
            assert binary.resolve().is_relative_to(bin_root)
            with binary.open("rb") as stream:
                magic = stream.read(4)
            if (magic == b"\x7fELF" or magic.startswith(b"#!")) and not os.access(binary, os.X_OK):
                binary.chmod(binary.stat().st_mode | stat.S_IXUSR)
    env = dict(os.environ, MOON_HOME=str(home))
    env["PATH"] = str(home / "bin") + os.pathsep + env.get("PATH", "")
    result = subprocess.run([str(executable), "version", "--all"], env=env, capture_output=True, text=True, check=True)
    if not re.search(r"(?m)^moonc v" + re.escape(TOOLCHAIN_VERSION) + r"(?:\s|$)", result.stdout):
        raise RuntimeError("Unexpected compiler: " + result.stdout)
    if not re.search(r'(?m)^version\s*=\s*"' + re.escape(TOOLCHAIN_VERSION) + r'"\s*$',
                     core_files[0].read_text(encoding="utf-8")):
        raise RuntimeError("Core version does not match " + TOOLCHAIN_VERSION)
    return executable, env


def sync_consumer_sources() -> dict[str, str]:
    """Check the generated source set before refreshing any consumer file."""
    inputs = {Path(name): ROOT / name for name in ("archive/moon.pkg", "cmd/bridge/moon.pkg", "cmd/bridge/json.mbt")}
    for path in sorted((ROOT / "archive").glob("*.mbt")):
        if path.name.endswith(("_wbtest.mbt", "_test.mbt", "_bench.mbt")):
            continue
        inputs[Path("archive") / path.name] = path
    for path in sorted(TEMPLATES.rglob("*.template")):
        inputs[path.relative_to(TEMPLATES).with_suffix("")] = path
    expected = set(inputs) | {Path("moon.pkg")}
    # Only direct children of the generated packages participate in the build.
    # An older, independent cmd package may coexist with cmd/driver and cmd/regions.
    for folder in sorted({name.parent for name in expected}):
        for path in (CONSUMER / folder).glob("*"):
            if not path.is_file():
                continue
            filename = path.name
            name = path.relative_to(CONSUMER)
            manifest = filename in {"moon.mod", "moon.mod.json", "moon.pkg", "moon.pkg.json", "moon.work"}
            if name not in expected and (manifest or filename.endswith((".mbt", ".mbt.md"))):
                raise RuntimeError(f"Unexpected consumer source {name}. Move it outside {CONSUMER} and retry.")
    source_hashes = {}
    for name, path in inputs.items():
        destination = CONSUMER / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        data = path.read_bytes()
        destination.write_bytes(data)
        if destination.read_bytes() != data:
            raise RuntimeError(f"Consumer copy differs from {path}")
        source_hashes[path.relative_to(ROOT).as_posix()] = sha(data)
    (CONSUMER / "moon.pkg").write_bytes(b"\n")
    return source_hashes


def verify_dependency(data: bytes, installed: Path) -> tuple[dict[str, str], dict[str, str]]:
    """Keep the nine production sources separate from the build manifests."""
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        sources = {name for name in archive.namelist() if name.startswith("core/")
                   and name.endswith(".mbt") and not name.endswith(("_wbtest.mbt", "_test.mbt"))}
        present = {p.relative_to(installed).as_posix() for p in (installed / "core").glob("*.mbt")
                   if not p.name.endswith(("_wbtest.mbt", "_test.mbt"))}
        if len(sources) != 9 or sources != present:
            raise RuntimeError("Pinned dependency must have exactly the nine published production core sources")
        hashes = {}
        for name in [*sorted(sources), "moon.mod", "core/moon.pkg"]:
            content = (installed / name).read_bytes()
            if content != archive.read(name):
                raise RuntimeError("Installed dependency differs from published package: " + name)
            hashes[name] = sha(content)
    manifests = {name: hashes.pop(name) for name in ("moon.mod", "core/moon.pkg")}
    return hashes, manifests


def prepare(moon_home: Path | None = None) -> dict:
    WORK.mkdir(parents=True, exist_ok=True)
    CONSUMER.mkdir(parents=True, exist_ok=True)
    source_hashes = sync_consumer_sources()
    moon, env = toolchain(moon_home)
    # Official core archives contain source, not prebuilt backend bundles.
    # Build incrementally so a warm cache cannot hide a clean-checkout failure.
    subprocess.run([str(moon), "bundle", "--target", "js"],
                   cwd=Path(env["MOON_HOME"]) / "lib/core", env=env, check=True)
    installed = CONSUMER / ".mooncakes" / MODULE
    index = Path(env["MOON_HOME"]) / "registry/index"
    if not (installed / "moon.mod").is_file() or not index.is_dir():
        subprocess.run([str(moon), "update"], cwd=CONSUMER, env=env, check=True)
    package_url = f"https://download.mooncakes.io/user/{MODULE}/{VERSION}.zip"
    package_cache = WORK / f"upstream-{VERSION}.zip"
    previous_cache = ROOT / "work/overlap-audit" / f"upstream-{VERSION}.zip"
    data = download(package_url, package_cache, PACKAGE_SHA, fallback=previous_cache)
    # In this CLI version update refreshes the index; the first build installs
    # module files. Compile first, then verify installed sources before running
    # any codec or smoke test. This also repairs manifest-only partial caches.
    subprocess.run([str(moon), "build", "cmd/driver", "--target", "js", "--deny-warn"], cwd=CONSUMER, env=env, check=True)
    dependency_hashes, manifest_hashes = verify_dependency(data, installed)
    for directory in (CONSUMER / "core", CONSUMER / "reference"):
        assert not directory.exists(), "A copied reference codec must not replace the registry dependency"
    current = {}
    observed = WORK / "current-upstream.json"
    if observed.is_file():
        current = json.loads(observed.read_text(encoding="utf-8"))
        current = {name: dict(url=row["url"], sha=row.get("response", {}).get("sha"),
                              version=row.get("response", {}).get("version"), error=row.get("error"))
                   for name, row in current.items()}
    receipt = dict(module=MODULE, version=VERSION, package_url=package_url, package_sha256=PACKAGE_SHA,
                   kind="real MoonBit registry dependency; no vendored codec", dependency_files=dependency_hashes,
                   dependency_manifests=manifest_hashes, archive_source_files=source_hashes,
                   driver_sha256=sha(DRIVER.read_bytes()), current_upstream=current,
                   toolchain=TOOLCHAIN_VERSION, node=subprocess.check_output(["node", "--version"], text=True).strip())
    (WORK / "reuse-receipt.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
    return receipt


def cold_consumer(moon_home: Path | None) -> dict:
    """Prove installation in a new module directory, independent of warm state."""
    global CONSUMER, DRIVER
    WORK.mkdir(parents=True, exist_ok=True)
    previous_consumer, previous_driver = CONSUMER, DRIVER
    directory = Path(tempfile.mkdtemp(prefix="cold-consumer-", dir=WORK))
    assert directory.resolve().is_relative_to(WORK.resolve())
    try:
        CONSUMER = directory
        DRIVER = directory / "_build/js/debug/build/cmd/driver/driver.js"
        assert not (directory / ".mooncakes").exists()
        receipt = prepare(moon_home)
        assert len(receipt["dependency_files"]) == 9
        # Inspect the complete isolated consumer, free of unrelated local packages.
        moon, env = toolchain(moon_home)
        subprocess.run([moon, "fmt", "--check"], cwd=directory, env=env, check=True)
        subprocess.run([moon, "info"], cwd=directory, env=env, check=True)
        return dict(result="PASS", initially_empty_dependency_directory=True,
                    production_core_files_verified=9, driver_built=True,
                    module=MODULE, version=VERSION,
                    scope="Fresh consumer directory; registry/package download caches may already exist")
    finally:
        CONSUMER, DRIVER = previous_consumer, previous_driver


NODE_HOST = r"""
const fs = require('node:fs');
const {pathToFileURL} = require('node:url');
const [program, operation, requestFile] = process.argv.slice(1);
const request = JSON.parse(fs.readFileSync(requestFile, 'utf8'));
(async () => {
 const module = await import(pathToFileURL(program).href);
 let inputFd, outputFd, created=false, complete=false;
 const reads=[], lines=[], boundaries=[]; let written=0;
 const host = {
  result(line) {
   lines.push(JSON.parse(line));
   boundaries.push(reads.length);
  },
  read(offset, length) {
   const start=BigInt(offset); reads.push({offset:String(start),length});
   if (request.virtual) {
    const model=request.virtual;
    const prefix=Buffer.from(model.prefix_hex,'hex'), blob=Buffer.from(model.blob_hex,'hex'), suffix=Buffer.from(model.suffix_hex,'hex');
    const bodyEnd=BigInt(prefix.length)+BigInt(blob.length)*BigInt(model.tiles);
    const total=bodyEnd+BigInt(suffix.length);
    if(start<0n||start+BigInt(length)>total)throw new Error('Virtual source range exceeds file');
    const out=Buffer.alloc(length);let done=0;
    while(done<length){
     const p=start+BigInt(done);let part;
     if(p<BigInt(prefix.length))part=prefix.subarray(Number(p));
     else if(p<bodyEnd)part=blob.subarray(Number((p-BigInt(prefix.length))%BigInt(blob.length)));
     else part=suffix.subarray(Number(p-bodyEnd));
     const n=Math.min(part.length,length-done);if(!n)throw new Error('Empty virtual source piece');part.copy(out,done,0,n);done+=n;
    }
    return out;
   }
   if (!request.input) throw new Error('Input file is missing');
   const data=Buffer.alloc(length);let done=0;
   while(done<length){const n=fs.readSync(inputFd,data,done,length-done,start+BigInt(done));if(!n)throw new Error('Short read');done+=n;}
   return data;
  },
  write(bytes) {
   if(outputFd===undefined)throw new Error('Output file is missing');
   let done=0;while(done<bytes.length){const n=fs.writeSync(outputFd,bytes,done,bytes.length-done);if(!n)throw new Error('Short write');done+=n;}
   written+=done;return done;
  },
  tile(text) {
   const info=JSON.parse(text);const frame=request.frames_data[info.frame];
   const values=[],valid=[];const width=request.spec.width;
   for(let y=0;y<info.height;y++)for(let x=0;x<info.width;x++){
    const p=(info.y+y)*width+info.x+x;valid.push(frame.valid[p]);
    for(let c=0;c<info.channels;c++)values.push(frame.values[p*info.channels+c]);
   }
   return JSON.stringify({values,valid});
  }
 };
 try {
  if(request.input)inputFd=fs.openSync(request.input,'r');
  if(request.output){outputFd=fs.openSync(request.output,'wx');created=true;}
  const answer=JSON.parse(module.archive_request(operation,JSON.stringify(request),host));
  if(answer.success){if(outputFd!==undefined)fs.fsyncSync(outputFd);complete=true;}
  answer.host_reads=reads;answer.host_written_bytes=written;
  if(operation==='batch'){answer.lines=lines;answer.boundaries=boundaries;}
  process.stdout.write(JSON.stringify(answer));
 } finally {
  if(inputFd!==undefined)fs.closeSync(inputFd);
  if(outputFd!==undefined)fs.closeSync(outputFd);
  if(created&&!complete)fs.unlinkSync(request.output);
 }
})().catch(error=>{console.error(error.stack||error.message);process.exitCode=1;});
"""


def invoke(operation: str, request: dict, directory: Path) -> dict:
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / (operation + ".json")
    path.write_text(json.dumps(request, separators=(",", ":")), encoding="utf-8")
    result = subprocess.run(["node", "-e", NODE_HOST, str(DRIVER), operation, str(path)], cwd=ROOT,
                            capture_output=True, text=True, encoding="utf-8", timeout=180)
    assert result.returncode == 0, result.stderr[-3000:]
    return json.loads(result.stdout)


def synthetic(spec: dict) -> list[dict]:
    frames = []
    width, height, channels, maximum = (spec[k] for k in ("width", "height", "channels", "maximum"))
    for frame in range(spec["frames"]):
        values, valid = [], []
        for y in range(height):
            for x in range(width):
                p = y * width + x
                present = not ((x < spec["tile_width"] and y < spec["tile_height"] and frame == 0)
                               or (x + 3 * y + frame) % 29 == 0)
                valid.append(present)
                for c in range(channels):
                    value = ((x * 97 + y * 193 + frame * 211 + c * 307) ^ (p * 7)) % (maximum + 1)
                    # Valid and invalid pixels can share the same sentinel. The
                    # explicit mask, rather than value comparison, defines NoData.
                    if (x + y) % 17 == 0 and spec["nodata"] <= maximum:
                        value = spec["nodata"]
                    values.append(value if present else 65535)
        frames.append(dict(values=values, valid=valid))
    return frames


def expected_region(spec: dict, frames: list[dict], frame: int, region: dict) -> tuple[list[int], list[bool]]:
    values, valid = [], []
    source = frames[frame]
    for y in range(region["y"], region["y"] + region["height"]):
        for x in range(region["x"], region["x"] + region["width"]):
            p = y * spec["width"] + x
            valid.append(source["valid"][p])
            for c in range(spec["channels"]):
                values.append(source["values"][p * spec["channels"] + c] if source["valid"][p] else spec["nodata"])
    return values, valid


def check_block(spec: dict, frames: list[dict], query: dict, block: dict) -> int:
    expected, validity = expected_region(spec, frames, query["frame"], query["region"])
    assert block["valid"] == validity and len(block["values"]) == len(expected)
    maximum_error = 0
    for i, (actual, original) in enumerate(zip(block["values"], expected)):
        if validity[i // spec["channels"]]:
            maximum_error = max(maximum_error, abs(actual - original))
        else:
            assert actual == spec["nodata"]
    assert maximum_error <= spec["near"]
    return maximum_error


def repeated_queries(directory: Path, spec: dict, frames: list[dict], source: Path,
                     frame: int, region: dict, first: dict, opening: list[dict]) -> dict:
    # Reuse the original ROI twice, switch frame at the lower-right edge, then
    # select an entirely missing tile. Identical ROIs should still reread payloads.
    queries = [
        dict(frame=frame, region=region),
        dict(frame=frame, region=region),
        dict(frame=(frame + 1) % spec["frames"],
             region=dict(x=spec["width"] - 2, y=spec["height"] - 2, width=2, height=2)),
        dict(frame=0, region=dict(x=0, y=0, width=2, height=2)),
    ]
    base = dict(input=str(source), size=str(source.stat().st_size))
    request = dict(base, queries=json.dumps(queries))
    result = invoke("batch", request, directory)
    assert result["success"] and result["queries"] == len(queries), result
    assert result["open_stats"] == first["open_stats"]
    assert result["host_reads"][:len(opening)] == opening
    assert len(result["lines"]) == len(result["boundaries"]) == len(queries)
    assert len(opening) == first["open_stats"]["range_reads"]
    open_bytes = sum(row["length"] for row in opening)
    assert open_bytes == int(first["open_stats"]["compressed_bytes"])
    cursor, reopened_bytes, reopened_reads = len(opening), 0, 0
    details, totals = [], {key: 0 for key in first["stats"]}
    for index, query in enumerate(queries):
        independent = first if index == 0 else invoke("crop", dict(base, **query), directory / f"reopen-{index}")
        line = result["lines"][index]
        end = result["boundaries"][index]
        observed = result["host_reads"][cursor:end]
        assert independent["success"] and independent["host_reads"] == opening + observed
        assert line["index"] == index and line["frame"] == query["frame"]
        assert all(line[key] == value for key, value in query["region"].items())
        assert all(line[key] == independent[key] for key in ("channels", "values", "valid", "stats"))
        error = check_block(spec, frames, query, line)
        assert len(observed) == line["stats"]["range_reads"]
        assert sum(row["length"] for row in observed) == int(line["stats"]["compressed_bytes"])
        for key in totals:
            totals[key] += int(line["stats"][key])
        reopened_bytes += sum(row["length"] for row in independent["host_reads"])
        reopened_reads += len(independent["host_reads"])
        details.append(dict(**query, payload_ranges=observed, stats=line["stats"],
                            missing_pixels=line["valid"].count(False), maximum_valid_sample_error=error))
        cursor = end
    assert cursor == len(result["host_reads"])
    assert totals == {key: int(value) for key, value in result["stats"].items()}
    assert details[0]["payload_ranges"] == details[1]["payload_ranges"] != []
    assert details[-1]["payload_ranges"] == [] and details[-1]["missing_pixels"] == 4
    reused_bytes = sum(row["length"] for row in result["host_reads"])
    assert reused_bytes == open_bytes + totals["compressed_bytes"]
    assert reopened_bytes - reused_bytes == (len(queries) - 1) * open_bytes
    assert reopened_reads - cursor == (len(queries) - 1) * len(opening)
    # Each first query fits independently. Aggregate budgets must reject
    # before *any* of those individually valid requests reads tile payloads.
    budgets = {
        "max_output_samples": region["width"] * region["height"] * spec["channels"],
        "max_query_tiles": first["stats"]["tiles_selected"],
        "max_query_work_samples": first["stats"]["decoded_samples"],
    }
    for name, limit in budgets.items():
        blocked = invoke("batch", dict(request, limits={name: limit}), directory / name)
        assert not blocked["success"] and "cumulative" in blocked["error"], blocked
        assert blocked["host_reads"] == opening and blocked["lines"] == []
    return dict(result="PASS", queries=details, once_open_bytes=open_bytes,
                single_reader_bytes=reused_bytes, reopened_bytes=reopened_bytes,
                single_reader_ranges=cursor, reopened_ranges=reopened_reads,
                avoided_reopen_bytes=reopened_bytes - reused_bytes, aggregate_limits_tested=list(budgets),
                scope="Same Reader, no tile cache. Counted host byte ranges vs four separately opened queries.")


def run_scenario(label: str, spec: dict, region: dict, frame: int) -> tuple[dict, list[dict]]:
    directory = WORK / label
    directory.mkdir(parents=True, exist_ok=True)
    destination = directory / "stack.mjlsar"
    # This path is a test-owned output, and can be reused only after validating
    # that it resolves inside the fixed scenario workspace.
    if destination.exists():
        assert destination.resolve().is_relative_to(directory.resolve())
        destination.unlink()
    frames = synthetic(spec)
    packed = invoke("pack", dict(spec=spec, frames_data=frames, output=str(destination)), directory)
    assert packed["success"], packed
    size = destination.stat().st_size
    inspection = invoke("inspect", dict(input=str(destination), size=str(size)), directory)
    assert inspection["success"], inspection
    before_ranges = inspection["host_reads"]
    entries = inspection["entries"]
    body_start = 68 + len(bytes.fromhex(spec.get("metadata_hex", "")))
    index_offset = int(entries[-1]["offset"]) + entries[-1]["jls_length"] + entries[-1]["mask_length"]
    # Opening inspects framing and index, never a tile body.
    assert all(int(row["offset"]) + row["length"] <= body_start or int(row["offset"]) >= index_offset for row in before_ranges)
    answer = invoke("crop", dict(input=str(destination), size=str(size), frame=frame, region=region), directory)
    assert answer["success"], answer
    error = check_block(spec, frames, dict(frame=frame, region=region), answer)
    validity = answer["valid"]
    repeated = repeated_queries(directory, spec, frames, destination, frame, region, answer, before_ranges)
    selected = [entry for entry in entries if entry["frame"] == frame and
                entry["x"] < region["x"] + region["width"] and entry["x"] + entry["width"] > region["x"] and
                entry["y"] < region["y"] + region["height"] and entry["y"] + entry["height"] > region["y"]]
    requested_payloads = answer["host_reads"][len(before_ranges):]
    expected_payloads = []
    for entry in selected:
        if entry["mask_kind"] == 3:
            continue
        expected_payloads.append(dict(offset=entry["offset"], length=entry["jls_length"]))
        if entry["mask_length"]:
            expected_payloads.append(dict(offset=str(int(entry["offset"]) + entry["jls_length"]), length=entry["mask_length"]))
    assert requested_payloads == expected_payloads, (requested_payloads, expected_payloads)
    assert answer["stats"]["tiles_selected"] == len(selected)
    assert int(answer["stats"]["decoded_samples"]) < spec["width"] * spec["height"] * spec["channels"]
    # Direct upstream JPEG-LS over the same complete frame is a baseline codec
    # control. It reconstructs the whole scan; it has no archive index to query.
    normalized = [value if frames[frame]["valid"][p // spec["channels"]] else 0
                  for p, value in enumerate(frames[frame]["values"])]
    whole = dict(width=spec["width"], height=spec["height"], channels=spec["channels"],
                 bits=spec["bits"], maximum=spec["maximum"], near=spec["near"], values=normalized)
    encoded = invoke("codec_encode", whole, directory)
    assert encoded["success"], encoded
    decoded = invoke("codec_decode", dict(whole, hex=encoded["hex"]), directory)
    assert decoded["success"] and len(decoded["values"]) == len(normalized)
    assert max(abs(x-y) for x,y in zip(decoded["values"],normalized)) <= spec["near"]
    # The monolithic JLS has no NoData layer: restore it from the *external*
    # source validity, crop the decoded frame, and compare the requested pixels.
    direct_values, direct_mask = expected_region(
        spec, [dict(values=decoded["values"], valid=frames[frame]["valid"])], 0, region)
    direct_error = check_block(spec, frames, dict(frame=frame, region=region),
                               dict(values=direct_values, valid=direct_mask))
    assert direct_mask == validity
    if spec["near"] == 0:
        assert direct_values == answer["values"]
    row = dict(label=label, result="PASS", spec=spec, archive_bytes=size, archive_sha256=sha(destination.read_bytes()),
               repeated_queries=repeated,
               frame=frame, region=region, index_entries=len(entries), open_stats=answer["open_stats"], query_stats=answer["stats"],
               actual_payload_ranges=requested_payloads, missing_pixels_in_region=validity.count(False), maximum_valid_sample_error=error,
               valid_samples_equal_nodata=sum(present and answer["values"][p * spec["channels"]] == spec["nodata"]
                                              for p, present in enumerate(validity)),
               monolithic_upstream=dict(jls_bytes=len(bytes.fromhex(encoded["hex"])), decoded_samples=len(decoded["values"]),
                                        error_bound=spec["near"], samples_compared=len(normalized),
                                        roi_samples_compared=len(direct_values), maximum_valid_roi_error=direct_error,
                                        validity_source="External source mask, not carried by the single JLS",
                                        scope="Same published codec and same source values; complete frame decode, no indexed archive query"))
    return row, entries



def independent_tiles(label: str, spec: dict, entries: list[dict], bridge: Path) -> dict:
    directory = WORK / label
    wire = (directory / "stack.mjlsar").read_bytes()
    frames = synthetic(spec)
    selected = [e for e in entries if e["mask_kind"] != 3][:2]
    sys.path.insert(0, str(ROOT / "scripts"))
    import t87_conformance as conformance
    import t87_interop as reference
    import t87_parameter_matrix as parameters
    results = []
    live = reference.verified_reference()
    for entry in selected:
        start = int(entry["offset"])
        data = wire[start:start + entry["jls_length"]]
        tile = dict(width=entry["width"], height=entry["height"], channels=spec["channels"], bits=spec["bits"],
                    maximum=spec["maximum"], near=spec["near"], hex=data.hex())
        upstream = invoke("codec_decode", tile, directory / ("independent-" + str(start)))
        assert upstream["success"], upstream
        local = conformance.moonbit(bridge, "decode_baseline", dict(hex=data.hex()), directory / ("reference-" + str(start)))
        assert local["frame"]["width"] == entry["width"] and local["frame"]["height"] == entry["height"]
        assert len(local["planes"]) == spec["channels"]
        for scan in local["info"]["scans"]:
            assert scan["near"] == spec["near"] and scan["preset"]["maximum"] == spec["maximum"]
            assert scan["pt"] == 0 and all(v == 0 for v in scan["mapping"])
        flattened = [local["planes"][c]["samples"][i]
                     for i in range(entry["width"] * entry["height"]) for c in range(spec["channels"])]
        assert flattened == upstream["values"]
        original = []
        frame = frames[entry["frame"]]
        for y in range(entry["y"], entry["y"] + entry["height"]):
            for x in range(entry["x"], entry["x"] + entry["width"]):
                p = y * spec["width"] + x
                original.extend(frame["values"][p * spec["channels"] + c] if frame["valid"][p] else 0
                                for c in range(spec["channels"]))
        error = max(abs(a-b) for a,b in zip(original,flattened))
        assert error <= spec["near"]
        item = dict(offset=start, jls_sha256=sha(data), independent_moonjls="PASS", samples=len(flattened), maximum_error=error)
        if live:
            request = dict(width=entry["width"], height=entry["height"], bits=spec["bits"], components=spec["channels"],
                           interleave=0 if spec["channels"] == 1 else 2, near=spec["near"], preset=dict(maximum=spec["maximum"]))
            decoded = parameters.decode_reference(data, request, directory / ("official-" + str(start)))
            assert decoded == flattened
            item["official_reference"] = "PASS"
        else:
            item["official_reference"] = "NOT_RUN_NO_LICENSED_REFERENCE"
        results.append(item)
    return dict(label=label, result="PASS", tiles=results)


def failure_isolation(label: str, spec: dict, entries: list[dict], region: dict, frame: int) -> dict:
    directory = WORK / label
    original = (directory / "stack.mjlsar").read_bytes()
    size = len(original)
    selected = [e for e in entries if e["frame"] == frame and
                e["x"] < region["x"] + region["width"] and e["x"] + e["width"] > region["x"] and
                e["y"] < region["y"] + region["height"] and e["y"] + e["height"] > region["y"] and e["mask_kind"] != 3]
    outside = next(e for e in entries if e["frame"] != frame and e["mask_kind"] != 3)
    results = []
    for kind, entry in (("outside", outside), ("selected", selected[0])):
        damaged = bytearray(original)
        damaged[int(entry["offset"]) + entry["jls_length"] // 2] ^= 1
        source = directory / ("damaged-" + kind + ".mjlsar")
        source.write_bytes(damaged)
        answer = invoke("crop", dict(input=str(source), size=str(size), region=region, frame=frame), directory / kind)
        if kind == "outside":
            assert answer["success"], answer
            # A query validates only the chunks it reads. Full verification must
            # still detect the corruption in the unrelated frame.
            verified = invoke("verify", dict(input=str(source), size=str(size)), directory / kind)
            assert not verified["success"] and "integrity" in verified["error"], verified
            results.append(dict(case="unselected-corruption-isolated-and-full-verify-detects", result="PASS"))
        else:
            assert not answer["success"] and "integrity" in answer["error"], answer
            results.append(dict(case="selected-corruption-rejected-before-output", result="PASS"))
    source = directory / "stack.mjlsar"
    missing = invoke("crop", dict(input=str(source), size=str(size), frame=0,
                                  region=dict(x=1,y=1,width=3,height=2)), directory / "all-missing")
    assert missing["success"] and missing["valid"] == [False] * 6
    assert missing["values"] == [spec["nodata"]] * (6 * spec["channels"])
    assert missing["stats"]["tiles_decoded"] == 0 and int(missing["stats"]["compressed_bytes"]) == 0
    results.append(dict(case="all-missing-tile-restored-without-codec-or-body-read", result="PASS"))
    limited = invoke("crop", dict(input=str(source), size=str(size), frame=frame, region=region,
                                  limits=dict(max_output_samples=1)), directory / "budget")
    assert not limited["success"] and "resource limit" in limited["error"], limited
    assert len(limited["host_reads"]) == len(missing["host_reads"])
    results.append(dict(case="ROI-budget-rejected-before-any-tile-read", result="PASS"))
    metadata = bytearray(original);metadata[64] ^= 1
    source = directory / "damaged-metadata.mjlsar";source.write_bytes(metadata)
    answer = invoke("inspect", dict(input=str(source), size=str(size)), directory / "metadata")
    assert not answer["success"] and "integrity" in answer["error"], answer
    results.append(dict(case="metadata-integrity-protected", result="PASS"))
    return dict(result="PASS", cases=results)


def virtual_large_source() -> dict:
    # Each virtual tile body is a genuine complete upstream JPEG-LS stream.
    # Repeating it builds a valid logical source beyond 4 GiB without writing or
    # allocating 4 GiB. This tests offsets and exact source ranges, not disk speed.
    directory = WORK / "virtual-over-4gib"
    width = height = 256
    values = [((i*331+i*i*7) ^ (i<<5)) & 65535 for i in range(width*height)]
    encoded = invoke("codec_encode", dict(width=width,height=height,channels=1,bits=16,maximum=65535,near=0,values=values), directory)
    assert encoded["success"]
    blob = bytes.fromhex(encoded["hex"])
    count = (1 << 32) // len(blob) + 2
    assert count <= 262144 and count * 56 <= 16777216
    header = bytearray(64);header[:8]=b"MJLSAR01"
    for at,value in ((8,1),(10,0),(28,1),(30,16),(44,0),(46,0)):
        struct.pack_into(">H",header,at,value)
    for at,value in ((12,64),(16,width),(20,height),(24,count),(32,65535),(36,width),(40,height),(48,65535),(52,1),(56,0)):
        struct.pack_into(">I",header,at,value)
    struct.pack_into(">I",header,60,zlib.crc32(header[:60]))
    prefix=bytes(header)+bytes(4)
    index=bytearray();crc=zlib.crc32(blob)
    for frame in range(count):
        index.extend(struct.pack(">Q12I",len(prefix)+frame*len(blob),len(blob),0,width*height,width,height,frame,0,0,0,crc,0,0))
    index_offset=len(prefix)+count*len(blob)
    footer=bytearray(40);footer[:8]=b"MJLSEND1"
    struct.pack_into(">QIIQI",footer,8,index_offset,count,56,len(index),zlib.crc32(index))
    struct.pack_into(">I",footer,36,zlib.crc32(footer[:36]))
    size=index_offset+len(index)+40
    virtual=dict(prefix_hex=prefix.hex(),blob_hex=blob.hex(),tiles=count,suffix_hex=(bytes(index)+bytes(footer)).hex())
    region=dict(x=100,y=120,width=3,height=2)
    answer=invoke("crop",dict(size=str(size),virtual=virtual,frame=count-1,region=region),directory)
    assert answer["success"],answer
    expected=[values[y*width+x] for y in range(120,122) for x in range(100,103)]
    assert answer["values"] == expected and answer["valid"] == [True]*6
    assert answer["stats"]["tiles_decoded"] == 1 and int(answer["stats"]["decoded_samples"]) == width*height
    assert any(int(r["offset"]) > 1<<32 for r in answer["host_reads"])
    assert int(answer["stats"]["compressed_bytes"]) == len(blob)
    return dict(result="PASS",logical_source_bytes=size,materialized_archive_bytes=0,tiles=count,
                actual_ranges=answer["host_reads"],open_stats=answer["open_stats"],query_stats=answer["stats"],
                scope="Valid repeated-JLS virtual range source, not a physical large-file throughput benchmark")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prepare-only", action="store_true")
    parser.add_argument("--native", action="store_true", help="Also run the real adapter on a native build host")
    parser.add_argument("--moon-home", type=Path)
    args = parser.parse_args()
    if args.prepare_only:
        prepare(args.moon_home)
        print("Prepared real published upstream dependency and byte-identical local archive sources")
        return
    cold = cold_consumer(args.moon_home)
    print("PASS: cold consumer installation and all nine source hashes", flush=True)
    receipt = prepare(args.moon_home)
    moon, env = toolchain(args.moon_home)
    subprocess.run([str(moon), "bundle", "--target", "wasm-gc"],
                   cwd=Path(env["MOON_HOME"]) / "lib/core", env=env, check=True)
    backends = []
    dependency_manifest = (CONSUMER / ".mooncakes" / MODULE / "moon.mod").read_text(encoding="utf-8")
    assert 'supported_targets = "+native+wasm-gc+js"' in dependency_manifest
    backends.append(dict(target="wasm", result="NOT_SUPPORTED_BY_DEPENDENCY",
                         reason="Unchanged upstream 0.10.1 declares supported_targets = +native+wasm-gc+js; archive core itself is tested separately on wasm"))
    targets = ["wasm-gc", "js"]
    if args.native:
        subprocess.run([str(moon), "bundle", "--target", "native"],
                       cwd=Path(env["MOON_HOME"]) / "lib/core", env=env, check=True)
        targets.append("native")
    # Exercise the public codec on every backend it declares. The JS-only
    # driver is also built in each profile and called by the boundary checks.
    for mode in ("debug", "release"):
        for backend in targets:
            for command in ("check", "build", "test"):
                packages = ["smoke"] if command == "test" else []
                completed = subprocess.run(
                    [str(moon), command, *packages, "--target", backend, "--" + mode, "--deny-warn"],
                    cwd=CONSUMER, env=env, capture_output=True, encoding="utf-8", errors="replace")
                output = completed.stdout + completed.stderr
                if completed.returncode or re.search(r"(?im)^\s*warning:|:\s+warning [A-Z]+\d+:", output):
                    raise RuntimeError(f"{command} {backend}/{mode}:\n{output}")
            counts = re.search(r"Total tests: (\d+), passed: (\d+), failed: (\d+)", output)
            assert counts and int(counts[1]) >= 8 and counts[1] == counts[2] and counts[3] == "0", output
            backends.append(dict(target=backend, profile=mode, result="PASS", total=int(counts[1]),
                                 passed=int(counts[2]), scope="Unmodified upstream codec with archive adapter"))
            print(f"PASS: real upstream archive {backend}/{mode} {counts[2]}/{counts[1]}", flush=True)
    # Rebuilding the shared root CLI while a separate conformance run imports
    # it can expose a partly written JS file. Build the oracle once, in isolation.
    reference_build = WORK / "reference-build"
    subprocess.run([moon, "build", "cmd/interop", "--target", "js", "--debug", "--deny-warn",
                    "--target-dir", reference_build], cwd=ROOT, env=env, check=True)
    bridge = reference_build / "js/debug/build/cmd/interop/interop.js"
    specs = [
        ("scientific-stack-small-roi", dict(width=256,height=192,frames=4,channels=1,bits=16,maximum=65535,tile_width=32,tile_height=32,near=0,nodata=65535,metadata_hex="736369656e6365"), dict(x=70,y=69,width=11,height=9), 2),
        ("industrial-rgb-nodata-near", dict(width=129,height=97,frames=3,channels=3,bits=12,maximum=4095,tile_width=32,tile_height=24,near=3,nodata=1000,metadata_hex="696e647573747279"), dict(x=27,y=19,width=14,height=16), 1),
        ("range-read-large-stack", dict(width=512,height=384,frames=6,channels=1,bits=16,maximum=1000,tile_width=64,tile_height=48,near=3,nodata=65535,metadata_hex="72616e6765"), dict(x=150,y=210,width=19,height=15), 4),
    ]
    results=[]; independent=[]; isolation=[]
    for label,spec,region,frame in specs:
        result,entries=run_scenario(label,spec,region,frame);results.append(result)
        independent.append(independent_tiles(label,spec,entries,bridge))
        isolation.append(failure_isolation(label,spec,entries,region,frame))
        print("PASS:",label,flush=True)
    for channels in (2,4):
        label=f"channel-profile-{channels}"
        spec=dict(width=33,height=21,frames=2,channels=channels,bits=16,maximum=65535,tile_width=16,tile_height=12,near=1,nodata=65535,metadata_hex="")
        result,entries=run_scenario(label,spec,dict(x=14,y=10,width=7,height=5),1)
        results.append(result);independent.append(independent_tiles(label,spec,entries,bridge))
    virtual=virtual_large_source()
    report=dict(recorded_at=datetime.now(timezone(timedelta(hours=8))).isoformat(),result="PASS",reuse=receipt,
                cold_consumer=cold,backend_tests=backends,scenarios=results,independent_tiles=independent,failure_isolation=isolation,virtual_large_source=virtual,scope="Archive composition with actual published ecosystem codec; no claims of new JPEG-LS algorithm")
    REPORT.write_text(json.dumps(report,indent=2)+"\n",encoding="utf-8")
    print("PASS: real upstream archive scenarios;",REPORT)


if __name__ == "__main__":
    main()
