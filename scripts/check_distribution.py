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
BSD_CORE_CANONICAL_SHA256 = "a020b397781f1cdcd770021f4aa906f4c2035aed3c29652386ae335ce7a00502"
JPEG_LS_DEPENDENCY_LICENSE_SHA256 = "4fea3147bef6594d8875b6048db79c67e8cede5734707cd585d324536275c90d"
UPSTREAM_REVISION = "62a43f95125f39ed752f205c87a57d213f0d671c"
UPSTREAM_REPOSITORY = "https://github.com/Bzdsrw-05/MoonDLT"
DERIVED_SCRIPTS = {
    "scripts/count_loc.py": "scripts/count_loc.py",
    "scripts/validate.py": "scripts/validate.py",
    "scripts/moonjls.mjs": "scripts/moondlt.mjs",
}
REQUIRED_FILES = (
    "LICENSE",
    "LICENSES/Apache-2.0.txt",
    "LICENSES/moon_jpegls-BSD-3-Clause.txt",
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
    if canonical_sha256(texts["LICENSES/moon_jpegls-BSD-3-Clause.txt"]) != JPEG_LS_DEPENDENCY_LICENSE_SHA256:
        errors.append("The reused moon_jpegls complete BSD license is missing or altered")
    for path in ("NOTICE", "THIRD_PARTY.md", "docs/LICENSING.md"):
        for required in ("ZSY2221/moon_jpegls", "LICENSES/moon_jpegls-BSD-3-Clause.txt"):
            if required not in texts[path]:
                errors.append(f"{path} must disclose the archive codec dependency and license: {required}")

    license_text = texts["LICENSE"]
    core_license = license_text.split("Licensing scope", 1)[0]
    if canonical_sha256(core_license) != BSD_CORE_CANONICAL_SHA256:
        errors.append("LICENSE differs from the complete MoonJLS BSD license")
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
        if UPSTREAM_REVISION not in text:
            errors.append(f"{path} must identify the recorded MoonDLT revision")
        for target, upstream in DERIVED_SCRIPTS.items():
            if target not in text or upstream not in text:
                errors.append(f"{path} must identify {target} and its upstream path {upstream}")

    for path, upstream in DERIVED_SCRIPTS.items():
        header = "\n".join(texts[path].splitlines()[:35])
        for required in ("SPDX-License-Identifier: Apache-2.0", "MoonDLT", upstream):
            if required not in header:
                errors.append(f"{path} header is missing {required!r}")
        source_url = f"{UPSTREAM_REPOSITORY}/blob/{UPSTREAM_REVISION}/{upstream}"
        if source_url not in header:
            errors.append(f"{path} header must retain its recorded upstream source URL")
        if not re.search(r"modified|modifications?|adapted|changes|修改|适配", header, re.IGNORECASE):
            errors.append(f"{path} header must state that the file was changed")
    return errors


def source_texts(root: Path) -> dict[str, str]:
    return {name: (root / name).read_text(encoding="utf-8") for name in REQUIRED_FILES}


def archive_texts(path: Path) -> dict[str, str]:
    with zipfile.ZipFile(path) as archive:
        entries = archive.infolist()
        names = [item.filename for item in entries]
        if len(names) != len(set(names)):
            raise ValueError("Archive contains duplicate paths")
        for item in entries:
            # ZipInfo normalizes backslashes on Windows; validate the stored name first.
            name = item.orig_filename
            parts = PurePosixPath(name).parts
            if (name.startswith(("/", "\\")) or ".." in parts or "\\" in name
                    or "\x00" in name or re.match(r"^[A-Za-z]:", name)):
                raise ValueError(f"Archive contains an invalid path: {name}")
            if DEVELOPMENT_DIRECTORIES.intersection(parts):
                raise ValueError(f"Archive contains development material: {name}")
        files = [item.filename for item in entries if not item.is_dir()]
        prefix = ""
        if "moon.mod" not in files:
            roots = {PurePosixPath(name).parts[0] for name in files}
            if len(roots) != 1 or any(len(PurePosixPath(name).parts) < 2 for name in files):
                raise ValueError("Archive must have files at root or one common top-level directory")
            prefix = next(iter(roots)) + "/"
        return {name: archive.read(prefix + name).decode("utf-8") for name in REQUIRED_FILES}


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
