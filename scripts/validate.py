#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Portions derived from MoonDLT, distributed under Apache-2.0.
# Source: https://github.com/Bzdsrw-05/MoonDLT/blob/62a43f95125f39ed752f205c87a57d213f0d671c/scripts/validate.py
# Modifications for MoonJLS: adapted targets, checks, fingerprints and evidence for MoonJLS.
# License: ../LICENSES/Apache-2.0.txt; attribution: ../NOTICE.
"""Reproduce local checks and save evidence, without publishing or network writes."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone, timedelta
import json
import hashlib
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
LOGS = ROOT / "work" / "validation"


def run(name: str, command: list[str]) -> dict:
    try:
        result = subprocess.run(command, cwd=ROOT, capture_output=True, encoding="utf-8",
                                errors="replace")
    except OSError as error:
        result = subprocess.CompletedProcess(command, 127, "", str(error))
    LOGS.mkdir(parents=True, exist_ok=True)
    (LOGS / f"{name}.log").write_text(result.stdout + result.stderr, encoding="utf-8")
    display = ["python" if x == sys.executable else x for x in command]
    check = {"name": name, "command": display, "exit_code": result.returncode,
             "status": "PASS" if result.returncode == 0 else "FAIL"}
    match = re.search(r"Total tests: (\d+), passed: (\d+), failed: (\d+)", result.stdout)
    if match:
        check["tests"] = dict(zip(("total", "passed", "failed"), map(int, match.groups())))
    print(f"{check['status']}: {name}", flush=True)
    if result.returncode:
        print((result.stdout + result.stderr)[-6000:], flush=True)
    return check


def fingerprint() -> dict:
    # Source archives contain no .git directory and must remain reproducible.
    skip = {".git", ".mooncakes", "_build", "target", "work", "out", "node_modules", "__pycache__", "docs"}
    names = []
    for directory, folders, files in os.walk(ROOT):
        folders[:] = [name for name in folders if name not in skip]
        names.extend((Path(directory) / name).relative_to(ROOT).as_posix() for name in files)
    hashes = {}
    for name in sorted(names):
        path = ROOT / name
        if path.is_file() and (name.endswith(".mbt") or path.name in {"moon.mod", "moon.pkg", "package.json", "LICENSE", "NOTICE", "THIRD_PARTY.md"}
                               or name.startswith(("scripts/", "examples/", "fixtures/", ".github/", "integrations/", "LICENSES/"))):
            # Normalize Git-managed text line endings, leaving binary fixtures exact.
            data = path.read_bytes()
            if path.suffix in {".mbt", ".py", ".mjs", ".json", ".mod", ".pkg", ".yml", ".yaml", ".md", ".txt", ".template"}:
                data = data.replace(b"\r\n", b"\n")
            hashes[name] = hashlib.sha256(data).hexdigest()
    digest = hashlib.sha256()
    for name, checksum in hashes.items():
        digest.update(name.encode("utf-8") + b"\0" + checksum.encode("ascii") + b"\n")
    return {"sha256": digest.hexdigest(), "files": hashes,
            "scope": "Core/tests, compiler configuration, integration templates, notices/licenses, scripts and fixtures; excludes report docs, generated interfaces and build output"}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", action="store_true", help="Require a native runtime test")
    arguments = parser.parse_args()
    target = ROOT / "docs" / "LOCAL_VALIDATION.json"
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps({"result": "RUNNING", "started_at": datetime.now(timezone(timedelta(hours=8))).isoformat()}, indent=2) + "\n", encoding="utf-8")
    before = fingerprint()
    checks = []
    for name in ("interop.json", "file_cli.json", "t87-maxval.json"):
        (LOGS / name).unlink(missing_ok=True)
    commands = [
        ("format", ["moon", "fmt", "--check"]),
        ("compile_all", ["moon", "check", "--target", "all", "--deny-warn"]),
        ("build_portable", ["moon", "build", "--target", "js,wasm,wasm-gc", "--deny-warn"]),
        ("test_wasm", ["moon", "test", "--target", "wasm", "--deny-warn"]),
        ("test_wasm_gc", ["moon", "test", "--target", "wasm-gc", "--deny-warn"]),
        ("test_js", ["moon", "test", "--target", "js", "--deny-warn"]),
        ("demo", ["moon", "run", "cmd/demo", "--target", "js", "--deny-warn"]),
        ("interfaces", ["moon", "info"]),
        ("source_scale", [sys.executable, "scripts/count_loc.py", "--minimum", "4000"]),
        ("archive_contribution_scale", [sys.executable, "scripts/archive_scope.py"]),
        ("distribution_license", [sys.executable, "scripts/check_distribution.py"]),
        ("distribution_regressions", [sys.executable, "scripts/test_distribution.py"]),
        ("independent_interop", [sys.executable, "scripts/interop.py"]),
        ("t87_maxval", [sys.executable, "scripts/t87_interop.py"]),
        ("t87_syntax", [sys.executable, "scripts/t87_syntax_vectors.py", "--check"]),
        ("t87_parameters", [sys.executable, "scripts/t87_parameter_matrix.py"] if platform.system() == "Windows" and (ROOT / "work/standards/jlsrefV100/locod.exe").is_file() else [sys.executable, "scripts/t87_parameter_matrix.py", "--golden-only"]),
        ("t87_partial_defaults", [sys.executable, "scripts/t87_partial_defaults.py"] if platform.system() == "Windows" and (ROOT / "work/standards/jlsrefV100/locod.exe").is_file() else [sys.executable, "scripts/t87_partial_defaults.py", "--golden-only"]),
        ("file_cli", [sys.executable, "scripts/test_file_cli.py"]),
        ("baseline_file_cli", [sys.executable, "scripts/test_baseline_cli.py"]),
        ("archive_upstream_reuse", [sys.executable, "scripts/test_archive_upstream.py"]),
        ("archive_overlap_demo", [sys.executable, "scripts/demo_regions.py"]),
        ("archive_stream_preview", [sys.executable, "examples/archive/preview.py"]),
        ("archive_file_cli", [sys.executable, "scripts/test_archive_file_cli.py"]),
        ("archive_http", [sys.executable, "scripts/test_archive_http.py"]),
        ("archive_queries_preview", [sys.executable, "examples/archive/queries.py"]),
    ]
    if platform.system() == "Windows" and (ROOT / "work/standards/jlsimgV100/T8SSE0.JLS").is_file():
        commands.append(("t87_conformance", [sys.executable, "scripts/t87_conformance.py"]))
    for name, command in commands:
        checks.append(run(name, command))
    if arguments.native or platform.system() != "Windows" or shutil.which("cl") or shutil.which("clang-cl"):
        checks.append(run("test_native", ["moon", "test", "--target", "native", "--deny-warn"]))
    else:
        checks.append({"name": "test_native", "status": "NOT_RUN",
                       "reason": "Windows MSVC C++ compiler/linker and SDK are unavailable in this environment"})
    scale = subprocess.run([sys.executable, "scripts/count_loc.py", "--json"],
                           cwd=ROOT, capture_output=True, encoding="utf-8", check=True)
    toolchain = subprocess.run(["moon", "version", "--all"], cwd=ROOT,
                              capture_output=True, encoding="utf-8", check=True)
    node = subprocess.run(["node", "--version"], cwd=ROOT,
                         capture_output=True, encoding="utf-8", check=True)
    after = fingerprint()
    checks.append({"name": "source_unchanged_during_validation",
                   "status": "PASS" if before == after else "FAIL"})
    report = {
        "recorded_at": datetime.now(timezone(timedelta(hours=8))).isoformat(),
        "scope": "Local validation only; remote CI, registry publication and contest status are recorded separately",
        "project_scope": "Indexed multi-frame archive extension using the actual published ZSY2221/moon_jpegls dependency; root codec retained as compatibility and independent reference",
        "platform": platform.system(), "node": node.stdout.strip(),
        "toolchain": toolchain.stdout.strip().replace(str(Path.home()), "~"), "checks": checks,
        "source_scale": json.loads(scale.stdout),
        "source_fingerprint": after,
        "limitations": [
            "Native execution is not validated on this Windows host without MSVC C++ compiler and SDK",
            "The imagecodecs/CharLS wrapper rejects two-component interleave and cannot verify sample interleave with custom RESET; separate official-reference evidence is recorded in T87_PARAMETER_VALIDATION.json",
            "Arbitrary MAXVAL live independent evidence is stratified grayscale; MAXVAL 1/2 use standard-derived vectors because the official reference rejects them",
            "The full baseline API uses component planes, mapped bytes and inverse point outputs; legacy Image/row and PNM/PAM conveniences retain their documented representation limits",
            "Annex E is a minimum conformance image set, not exhaustive parameter verification or third-party certification; syntax/parameter/negative tests supplement it",
            "The old official decoder does not implement nonzero Pt or the standard mapping example; outgoing coded-domain checks do not imply that it verified removed headers or output transforms",
            "Restart/custom-threshold/push encoder cases use independent CharLS decoding; the wrapper cannot generate those exact combinations",
            "Synthetic vectors are not a complete conformance certification or a real clinical/production corpus",
            "Remote CI execution status is recorded separately in docs/SUBMISSION_STATUS.md",
            "Archive framing is a documented project format; it does not add random access inside a JPEG-LS tile or constitute an international archive standard",
            "First ROI reads include header/metadata/footer/index bytes; per-query tile metrics alone are not the whole-file I/O cost",
            "The actual unchanged upstream 0.10.1 adapter runs on wasm-gc and js; its dependency manifest excludes classic wasm. Archive-only wasm core tests use controlled codecs and are reported separately.",
        ],
        "interop": json.loads((LOGS / "interop.json").read_text(encoding="utf-8")) if (LOGS / "interop.json").exists() else None,
        "t87_maxval": json.loads((LOGS / "t87-maxval.json").read_text(encoding="utf-8")) if (LOGS / "t87-maxval.json").exists() else None,
        "file_cli": json.loads((LOGS / "file_cli.json").read_text(encoding="utf-8")) if (LOGS / "file_cli.json").exists() else None,
        "baseline_evidence": {
            name: json.loads((ROOT / "docs" / name).read_text(encoding="utf-8"))
            for name in ("T87_BASELINE_CONFORMANCE.json", "T87_SYNTAX_VALIDATION.json", "T87_PARAMETER_VALIDATION.json", "T87_PARTIAL_DEFAULTS_VALIDATION.json", "BASELINE_FILE_VALIDATION.json")
            if (ROOT / "docs" / name).is_file()
        },
        "archive_overlap_demo": json.loads((ROOT / "work/archive-upstream/demo_regions.json").read_text(encoding="utf-8"))
        if any(c["name"] == "archive_overlap_demo" and c["status"] == "PASS" for c in checks) else None,
        "archive_evidence": {
            name: json.loads((ROOT / "docs" / name).read_text(encoding="utf-8"))
            for name in ("ARCHIVE_UPSTREAM_VALIDATION.json", "ARCHIVE_FILE_VALIDATION.json", "ARCHIVE_HTTP.json")
            if (ROOT / "docs" / name).is_file()
        },
    }
    report["result"] = "FAIL" if any(check["status"] == "FAIL" for check in checks) else "PASS_WITH_LIMITATIONS"
    target.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{report['result']}: evidence saved to docs/LOCAL_VALIDATION.json")
    if report["result"] == "FAIL":
        raise SystemExit(1)


if __name__ == "__main__":
    main()
