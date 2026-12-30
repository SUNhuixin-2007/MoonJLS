#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Install the pinned SDK in work/, then verify release and debug using that SDK."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess

from test_archive_upstream import ROOT, TOOLCHAIN_VERSION, toolchain


BACKENDS = {"js", "wasm", "wasm-gc", "native"}


def interfaces() -> dict[str, str]:
    files = [ROOT / "pkg.generated.mbti", *ROOT.glob("archive/*.mbti"), *ROOT.glob("cmd/*/*.mbti")]
    return {p.relative_to(ROOT).as_posix(): sha256(p.read_bytes()).hexdigest() for p in files}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--github", action="store_true", help="Expose this SDK to subsequent GitHub Actions steps")
    parser.add_argument("--moon-home", type=Path, help="Use a preinstalled SDK at the same pinned version")
    args = parser.parse_args()
    moon, env = toolchain(args.moon_home)
    home = Path(env["MOON_HOME"])
    report = ROOT / "work/validation/rc3.json"
    report.parent.mkdir(parents=True, exist_ok=True)
    report.write_text('{"result":"RUNNING"}\n', encoding="utf-8")

    def run(*command: str, cwd: Path = ROOT) -> str:
        print("+ moon", *command, flush=True)
        done = subprocess.run([moon, *command], cwd=cwd, env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, encoding="utf-8", errors="replace")
        print(done.stdout, flush=True)
        done.check_returncode()
        if re.search(r"(?im)^\s*warning:|:\s+warning [A-Z]+\d+:|[1-9]\d* warnings?\b", done.stdout):
            raise RuntimeError(f"Warning during {command}")
        return done.stdout

    before = interfaces()
    run("version", "--all")
    run("bundle", "--target", "all", cwd=home / "lib/core")
    run("fmt", "--check")
    results = {}
    for mode in ("debug", "release"):
        for step in ("check", "build", "test"):
            log = run(step, "--target", "all", "--" + mode, "--deny-warn")
        rows = re.findall(r"Total tests: (\d+), passed: (\d+), failed: (\d+)\. \[([\w-]+)\]", log)
        if len(rows) != len(BACKENDS) or {row[3] for row in rows} != BACKENDS:
            raise RuntimeError(f"Missing or duplicate backend totals in {mode}")
        results[mode] = {}
        for total, passed, failed, target in rows:
            if int(total) < 156 or total != passed or failed != "0":
                raise RuntimeError(f"Incomplete {mode} {target} tests")
            results[mode][target] = int(passed)
    run("info")
    if before != interfaces():
        raise RuntimeError("Generated interfaces changed. Review and commit the RC3 moon info output.")
    if args.github:
        with open(os.environ["GITHUB_PATH"], "a", encoding="utf-8") as path:
            print(moon.parent, file=path)
        with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as variables:
            print(f"MOON_HOME={home}", file=variables)
    result = dict(result="PASS", compiler=TOOLCHAIN_VERSION, profiles=results,
                  interfaces=before, deny_warnings=True, format_checked=True)
    if os.environ.get("GITHUB_SHA"):
        result["commit"] = os.environ["GITHUB_SHA"]
    report.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
