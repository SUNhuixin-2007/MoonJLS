#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Exercise a published MoonJLS package in an empty consumer, or rehearse a local ZIP.

Examples:
  python scripts/check_archive_consumer.py --version 0.3.0
  python scripts/check_archive_consumer.py --version 0.7.1 --local-zip work/candidate.zip
  python scripts/check_archive_consumer.py --version 0.7.1

The consumer has no pre-existing .mooncakes or build tree. The pinned toolchain's
registry index and package cache may be warm. Independent downloads are compared
to the installed source files before execution. The adapter and original smoke
tests come from the requested distribution, never from the current checkout.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

from check_distribution import archive_texts, check_notices
from test_archive_upstream import (
    MODULE as CODEC, PACKAGE_SHA, ROOT, TOOLCHAIN_VERSION, VERSION as CODEC_VERSION,
    read_url, sha, toolchain,
)

MODULE = "SHX-ai-nb/moonjls"
CONSUMER = "SHX-ai-nb/moonjls_archive_consumer"
REPOSITORY = "https://github.com/SUNhuixin-2007/MoonJLS"
MANIFEST = f"https://mooncakes.io/api/v0/manifest/{MODULE}"
BASELINE_SHA = "5e9fe8b1fa1f0cb35e33bfaf62a653c657ce6905f82ad279cc0930a8bbd4796a"
WORK = ROOT / "work/archive-consumer"

BATCH_TEST = """// SPDX-License-Identifier: BSD-3-Clause
///|
test "installed package shares tiles across requests and keeps frame identity" {
  let spec : @store.Spec = {
    width: 8, height: 4, frames: 2, channels: 1, bits: 10,
    maximum: 1000, tile_width: 4, tile_height: 4, near: 0,
    nodata: 65535, metadata: b"published consumer",
  }
  let codec = @adapter.codec()
  let bytes = @store.pack(spec, codec, info => {
    let values = Array::makei(info.pixel_count(), i => {
      info.frame * 100 + (info.y + i / info.width) * 8 + info.x + i % info.width
    })
    (values, Array::make(info.pixel_count(), info.frame != 1 || info.x != 4))
  })
  let reader = @store.Reader::from_bytes(bytes)
  let first : @store.RegionRequest = {
    frame: 1, region: { x: 3, y: 0, width: 2, height: 1 },
  }
  let other : @store.RegionRequest = {
    frame: 0, region: { x: 3, y: 0, width: 2, height: 1 },
  }
  let requests = [first, other, first]
  assert_eq(reader.plan_regions(requests).length(), 4)
  let result = reader.read_regions(requests, codec)
  assert_eq(result.blocks.length(), 3)
  assert_eq(result.blocks[0].values, [103, 65535])
  assert_eq(result.blocks[0].valid, [true, false])
  assert_eq(result.blocks[1].values, [3, 4])
  assert_eq(result.blocks[1].valid, [true, true])
  assert_eq(result.blocks[2].values, [103, 65535])
  assert_eq(result.blocks[2].valid, [true, false])
  assert_eq(result.stats.tiles_selected, 4)
  assert_eq(result.stats.tiles_decoded, 3)
  assert_eq(result.stats.decoded_samples, 48UL)
}
"""


def require(condition: bool, reason: str) -> None:
    if not condition:
        raise ValueError(reason)


def package_url(name: str, version: str) -> str:
    return f"https://download.mooncakes.io/user/{name}/{version}.zip"


def inspect_release(version: str, local: Path | None, directory: Path) -> tuple[Path, dict]:
    path = directory / "moonjls.zip"
    if local:
        data = local.read_bytes()
        source = {"kind": "local_zip_rehearsal", "registry_install": False}
    else:
        manifest = json.loads(read_url(MANIFEST))
        versions = [item for item in manifest["versions"] if item["version"] == version]
        require(manifest["module"] == MODULE and len(versions) == 1 and versions[0]["yanked"] is False,
                f"{MODULE}@{version} is not an active registry release")
        url = package_url(MODULE, version)
        data = read_url(url)
        source = {"kind": "registry", "registry_install": True, "manifest": MANIFEST,
                  "url": url, "latest_version": manifest["latest_version"], "yanked": False}
        if manifest["version"] == version:
            require(manifest["build_status"] == "success", "Registry build has not succeeded")
            require(sha(data) == manifest["metadata"]["checksum"], "Registry checksum mismatch")
            source["registry_build"] = "success"
        if version == "0.3.0":
            require(sha(data) == BASELINE_SHA, "Historical release checksum mismatch")
    path.write_bytes(data)
    notices = archive_texts(path)
    errors = check_notices(notices)
    require(not errors, "Invalid distribution: " + ", ".join(errors))
    for key, value in (("name", MODULE), ("version", version), ("repository", REPOSITORY)):
        require(bool(re.search(rf'(?m)^\s*{key}\s*=\s*"{re.escape(value)}"\s*$', notices["moon.mod"])),
                f"Incorrect {key} in the distributed moon.mod")
    source.update(module=MODULE, version=version, bytes=len(data), sha256=sha(data),
                  distribution_notices="PASS")
    return path, source


def materialize(project: Path, package: Path, version: str, local: bool) -> dict:
    project.mkdir()
    if local:
        # moon.work resolves the dependency to the candidate ZIP instead of
        # consulting the registry for the unpublished module.
        subject = project.parent / "candidate"
        with zipfile.ZipFile(package) as files:
            files.extractall(subject)
        (project.parent / "moon.work").write_text(
            'members = ["candidate", "consumer"]\n', encoding="utf-8")
    (project / "moon.mod").write_text(
        f'name = "{CONSUMER}"\nversion = "0.0.0"\nimport {{\n'
        f'  "{MODULE}@{version}",\n  "{CODEC}@{CODEC_VERSION}",\n}}\n', encoding="utf-8")
    (project / "moon.pkg").touch()
    hashes = {}
    with zipfile.ZipFile(package) as files:
        for name in ("adapter/codec.mbt", "adapter/moon.pkg", "smoke/smoke_test.mbt", "smoke/moon.pkg"):
            content = files.read("integrations/zsy_archive/" + name + ".template")
            hashes[name] = sha(content)
            if name.endswith("moon.pkg"):
                original = f'"{CONSUMER}/archive"'.encode()
                require(content.count(original) == 1, "Unexpected adapter import in " + name)
                content = content.replace(original, f'"{MODULE}/archive"'.encode())
            target = project / name
            target.parent.mkdir(exist_ok=True)
            target.write_bytes(content)
    if version != "0.3.0":
        (project / "smoke/installed_batch_test.mbt").write_text(BATCH_TEST, encoding="utf-8")
    return hashes


def compare_sources(archive: Path, installed: Path, subpackage: str) -> int:
    with zipfile.ZipFile(archive) as files:
        names = {n for n in files.namelist() if n.startswith(subpackage + "/") and not n.endswith("/")}
        present = {p.relative_to(installed).as_posix() for p in (installed / subpackage).rglob("*") if p.is_file()}
        require(bool(names) and names == present, f"Installed {subpackage} file list differs from distribution")
        for name in sorted(names | {"moon.mod", "LICENSE"}):
            require((installed / name).read_bytes() == files.read(name), f"Installed file differs: {name}")
    return len(names)


def verify(args: argparse.Namespace, directory: Path) -> dict:
    package, source = inspect_release(args.version, args.local_zip, directory)
    codec_url = package_url(CODEC, CODEC_VERSION)
    codec_data = read_url(codec_url)
    require(sha(codec_data) == PACKAGE_SHA, "Upstream JPEG-LS package has unexpected checksum")
    codec_zip = directory / "codec.zip"
    codec_zip.write_bytes(codec_data)
    with zipfile.ZipFile(codec_zip) as upstream, zipfile.ZipFile(package) as release:
        require(upstream.read("LICENSE") == release.read("LICENSES/moon_jpegls-BSD-3-Clause.txt"),
                "Bundled upstream license differs from the codec release")
    project = directory / "consumer"
    hashes = materialize(project, package, args.version, args.local_zip is not None)
    moon, env = toolchain(args.moon_home)

    def run(*command: str, cwd: Path = project) -> str:
        result = subprocess.run([str(moon), *command], cwd=cwd, env=env, capture_output=True,
                                encoding="utf-8", errors="replace", timeout=240)
        output = result.stdout + result.stderr
        if result.returncode or re.search(r"(?im)^\s*warning:|:\s+warning [A-Z]+\d+:", output):
            raise RuntimeError(f"moon {' '.join(command)} failed:\n{output[-3500:]}")
        return output

    targets = ["wasm-gc", "js"] + (["native"] if args.native else [])
    for target in targets:
        run("bundle", "--target", target, cwd=Path(env["MOON_HOME"]) / "lib/core")
    installed = (directory if args.local_zip else project) / ".mooncakes"
    require(not installed.exists(), "Consumer dependencies were not empty")
    run("update")
    run("check", "smoke", "--target", "js", "--deny-warn")
    subject = directory / "candidate" if args.local_zip else installed / MODULE
    archive_files = compare_sources(package, subject, "archive")
    codec_files = compare_sources(codec_zip, installed / CODEC, "core")
    original_tests = (project / "smoke/smoke_test.mbt").read_text(encoding="utf-8")
    expected = len(re.findall(r'^test\s+"', original_tests, re.MULTILINE))
    require(expected >= 2, "The two published smoke cases must be included")
    version = tuple(map(int, args.version.split(".")))
    supports_streams = version >= (0, 5, 0)
    supports_ranges = version >= (0, 6, 0)
    supports_batches = version >= (0, 7, 0)
    if supports_streams:
        require("reader.stream_region(" in original_tests and "reader.summarize_region(" in original_tests,
                "Missing streaming tests in the consumer")
    if supports_ranges:
        for method in ("plan_ranges", "read_regions_coalesced", "temporal_region",
                       "stream_temporal_region", "copy_subset"):
            require(f"reader.{method}(" in original_tests, f"Missing installed {method} test")
    if supports_batches:
        for method in ("verify_tiles", "verify_next", "verify_batched"):
            require(f"reader.{method}(" in original_tests, f"Missing installed {method} test")
        require(expected >= 8, "Missing 0.7.0 verification cases")
    if args.version != "0.3.0":
        expected += 1
    results = {}
    for target in targets:
        profiles = {}
        for mode in ("debug", "release"):
            for command in ("check", "build", "test"):
                output = run(command, "smoke", "--target", target, "--" + mode, "--deny-warn")
            counts = re.search(r"Total tests: (\d+), passed: (\d+), failed: (\d+)", output)
            if not counts or int(counts[1]) != expected or counts[1] != counts[2] or counts[3] != "0":
                raise RuntimeError(f"Unexpected {target}/{mode} consumer test result:\n{output[-1500:]}")
            profiles[mode] = {"passed": int(counts[2]), "total": int(counts[1])}
            print(f"PASS: {target}/{mode} consumer {counts[2]}/{counts[1]}", flush=True)
        results[target] = {**profiles["debug"], "profiles": profiles}
    return {"result": "PASS", "verified_at": datetime.now(timezone.utc).isoformat(),
            "package": source, "upstream": {"module": CODEC, "version": CODEC_VERSION,
            "url": codec_url, "sha256": PACKAGE_SHA, "license_identical": True},
            "toolchain": TOOLCHAIN_VERSION, "fresh_consumer": True,
            "scope": "Empty project and dependency directory. Shared toolchain caches may be warm.",
            "verified_archive_files": archive_files, "verified_upstream_core_files": codec_files,
            "distributed_templates_sha256": hashes, "read_regions_tested": args.version != "0.3.0",
            "stream_and_summary_tested": supports_streams,
            "ranges_temporal_subset_tested": supports_ranges,
            "bounded_verification_tested": supports_batches, "backends": results}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True, choices=["0.3.0", "0.4.0", "0.5.0", "0.6.0", "0.7.0", "0.7.1"])
    parser.add_argument("--native", action="store_true", help="Also require Native in both profiles")
    parser.add_argument("--local-zip", type=Path, help="Rehearse an unpublished Mooncakes package")
    parser.add_argument("--moon-home", type=Path, help="Use an existing pinned toolchain")
    args = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)
    mode = "local" if args.local_zip else "registry"
    with tempfile.TemporaryDirectory(prefix=mode + "-", dir=WORK) as tmp:
        receipt = verify(args, Path(tmp))
    output = WORK / f"{mode}-{args.version}.json"
    output.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
    print("PASS:", output)


if __name__ == "__main__":
    main()
