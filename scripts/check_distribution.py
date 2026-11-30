#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Check the presence and integrity of the project's distribution notices."""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path, PurePosixPath
import re
import sys
import zipfile


ROOT = Path(__file__).resolve().parents[1]
APACHE_CANONICAL_SHA256 = "0ffddef9e48f8a09aed5caf2d44f7ba1c1be2d9b8e0a6f693b1635b2d5566645"
CHARLS_CANONICAL_SHA256 = "74969eb04359a8116dfe23772fdb4bbbd4f0f55d037a0c01590f25dbeaf3350f"
DERIVED_SCRIPTS = {
    "scripts/count_loc.py": "scripts/count_loc.py",
    "scripts/validate.py": "scripts/validate.py",
    "scripts/moonjls.mjs": "scripts/moondlt.mjs",
}
REQUIRED_FILES = (
    "LICENSE",
    "LICENSES/Apache-2.0.txt",
    "NOTICE",
    "THIRD_PARTY.md",
    "docs/LICENSING.md",
    "docs/CHARLS-LICENSE.md",
    "moon.mod",
    *DERIVED_SCRIPTS,
)
DEVELOPMENT_DIRECTORIES = {
    "work", "_build", ".git", ".mooncakes", "node_modules", "out", "__pycache__",
}


def canonical_sha256(text: str) -> str:
    """Permit line-ending/indentation differences while retaining every word."""
    return hashlib.sha256(" ".join(text.split()).encode("utf-8")).hexdigest()


def check_notices(texts: dict[str, str]) -> list[str]:
    errors = []
    if canonical_sha256(texts["LICENSES/Apache-2.0.txt"]) != APACHE_CANONICAL_SHA256:
        errors.append("LICENSES/Apache-2.0.txt differs from the complete upstream Apache license")
    if canonical_sha256(texts["docs/CHARLS-LICENSE.md"]) != CHARLS_CANONICAL_SHA256:
        errors.append("docs/CHARLS-LICENSE.md differs from the retained CharLS license")

    license_text = texts["LICENSE"]
    for required in (
        "BSD 3-Clause License", "Jan de Vaan and Victor Derks",
        "Redistribution and use in source and binary forms",
        "SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.",
        "Apache-2.0",
    ):
        if required not in license_text:
            errors.append(f"LICENSE is missing {required!r}")
    if not re.search(r'license\s*=\s*"BSD-3-Clause AND Apache-2\.0"', texts["moon.mod"]):
        errors.append("moon.mod must disclose BSD-3-Clause AND Apache-2.0")

    for path in ("NOTICE", "docs/LICENSING.md", "THIRD_PARTY.md"):
        text = texts[path]
        for required in ("MoonDLT", "Apache-2.0", "LICENSES/Apache-2.0.txt"):
            if required not in text:
                errors.append(f"{path} is missing {required!r}")
    for path in ("NOTICE", "docs/LICENSING.md"):
        text = texts[path]
        if not re.search(r"\b[0-9a-f]{40}\b", text):
            errors.append(f"{path} must identify a fixed upstream revision")
        for target, upstream in DERIVED_SCRIPTS.items():
            if target not in text or upstream not in text:
                errors.append(f"{path} must identify {target} and its upstream path {upstream}")

    for path, upstream in DERIVED_SCRIPTS.items():
        header = "\n".join(texts[path].splitlines()[:35])
        for required in ("SPDX-License-Identifier: Apache-2.0", "MoonDLT", upstream):
            if required not in header:
                errors.append(f"{path} header is missing {required!r}")
        if not re.search(r"modified|modifications?|adapted|changes|修改|适配", header, re.IGNORECASE):
            errors.append(f"{path} header must state that the file was changed")
    return errors


def source_texts(root: Path) -> dict[str, str]:
    return {name: (root / name).read_text(encoding="utf-8") for name in REQUIRED_FILES}


def archive_texts(path: Path) -> dict[str, str]:
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        if len(names) != len(set(names)):
            raise ValueError("Archive contains duplicate paths")
        for name in names:
            parts = PurePosixPath(name).parts
            if name.startswith(("/", "\\")) or ".." in parts or "\\" in name:
                raise ValueError(f"Archive contains an invalid path: {name}")
            if DEVELOPMENT_DIRECTORIES.intersection(parts):
                raise ValueError(f"Archive contains development material: {name}")
        return {name: archive.read(name).decode("utf-8") for name in REQUIRED_FILES}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Check an existing source/package ZIP")
    parser.add_argument("--root", type=Path, default=ROOT, help="Checkout root (default: this project)")
    args = parser.parse_args()
    try:
        texts = archive_texts(args.archive) if args.archive else source_texts(args.root)
        errors = check_notices(texts)
    except (OSError, KeyError, UnicodeError, ValueError, zipfile.BadZipFile) as error:
        print(f"FAIL: cannot inspect distribution: {error}", file=sys.stderr)
        return 1
    if errors:
        for error in errors:
            print(f"FAIL: {error}", file=sys.stderr)
        return 1
    location = args.archive if args.archive else args.root
    print(f"PASS: distribution notices checked in {location}")
    print("Checked license copies, component scope, source attribution and modification notices.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
