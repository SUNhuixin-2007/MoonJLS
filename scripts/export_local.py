#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Export a verified local source bundle and submission files; never publish."""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import zipfile

from check_distribution import archive_texts, check_notices
from validate import fingerprint

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "out"
ORIGINAL = "MoonJLS-项目申报书-复审提交版.md"
ORIGINAL_SHA = "d8b9e5d5f77f948f76d8e5f9dd3f7eba78312e8bab7943733c28b37485bcc29b"


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def standalone(path: Path) -> str:
    text = path.read_text(encoding="utf-8")

    def link(match: re.Match) -> str:
        target = match[2]
        if re.match(r"[a-z]+:|#|/", target):
            return match[0]
        resolved = (path.parent / target).resolve()
        relative = resolved.relative_to(ROOT).as_posix()
        return f"[{match[1]}](https://github.com/SUNhuixin-2007/MoonJLS/blob/main/{relative})"

    return re.sub(r"\[([^\]]+)\]\(([^)]+)\)", link, text)


def main() -> None:
    validation = json.loads((ROOT / "docs/LOCAL_VALIDATION.json").read_text(encoding="utf-8"))
    if validation.get("result") not in ("PASS", "PASS_WITH_LIMITATIONS"):
        raise SystemExit("A completed passing local validation is required")
    if validation["source_fingerprint"] != fingerprint():
        raise SystemExit("Source changed since validation; run scripts/validate.py first")
    original = OUT / ORIGINAL
    if original.is_file() and sha(original) != ORIGINAL_SHA:
        raise SystemExit("The previously submitted proposal changed; preserve the original")
    OUT.mkdir(parents=True, exist_ok=True)
    artifacts = []
    for source, name in (
        ("PROPOSAL.md", "MoonJLS-项目申报书-归档扩展整改版.md"),
        ("docs/PROPOSAL_DETAILED.md", "MoonJLS-项目申报书-归档扩展详细版.md"),
        ("docs/LOCAL_ACCEPTANCE.md", "MoonJLS-邮件整改逐项验收.md"),
    ):
        target = OUT / name
        target.write_text(standalone(ROOT / source), encoding="utf-8")
        artifacts.append(target)
    names = subprocess.check_output(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"], cwd=ROOT
    ).decode("utf-8").split("\0")
    paths = []
    forbidden = {".git", ".mooncakes", "work", "out", "node_modules", "__pycache__", "_build", "target"}
    for name in sorted(set(filter(None, names))):
        path = ROOT / name
        if not path.is_file():
            continue
        if forbidden.intersection(path.relative_to(ROOT).parts) or path.name.startswith(".env"):
            raise SystemExit("Unexpected development/private path in export selection: " + name)
        paths.append((name, path))
    bundle = OUT / "MoonJLS-Archive-本地完整源码.zip"
    temporary = bundle.with_suffix(".zip.tmp")
    with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for name, path in paths:
            archive.write(path, "MoonJLS/" + name)
    errors = check_notices(archive_texts(temporary))
    if errors:
        temporary.unlink()
        raise SystemExit("Distribution check failed: " + "; ".join(errors))
    temporary.replace(bundle)
    artifacts.append(bundle)
    manifest = {
        "result": "PASS", "scope": "Local export only; no push or publication",
        "validation_recorded_at": validation["recorded_at"],
        "source_fingerprint": validation["source_fingerprint"]["sha256"],
        "files_in_source_zip": len(paths),
        "original_submitted_proposal_sha256": ORIGINAL_SHA if original.is_file() else None,
        "artifacts": [{"file": path.name, "bytes": path.stat().st_size, "sha256": sha(path)} for path in artifacts],
    }
    (OUT / "MoonJLS-本地交付校验.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("PASS: verified local files exported; no network writes")
    for path in artifacts:
        print(path)


if __name__ == "__main__":
    main()
