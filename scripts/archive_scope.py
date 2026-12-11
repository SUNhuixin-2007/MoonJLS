#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Separate new archive code from the retained JPEG-LS reference and dependencies."""
from __future__ import annotations

import json
from pathlib import Path

from count_loc import measure

ROOT = Path(__file__).resolve().parents[1]


def group(paths: list[Path]) -> dict:
    files = [measure(path) for path in sorted(paths)]
    return {"files": files, "totals": {
        metric: sum(file[metric] for file in files)
        for metric in ("physical", "code_nonblank", "effective_strict")}}


def main() -> None:
    archive = [p for p in (ROOT / "archive").glob("*.mbt")
               if not p.name.endswith(("_test.mbt", "_wbtest.mbt", "_bench.mbt"))]
    adapter = list((ROOT / "integrations/zsy_archive/adapter").glob("*.mbt.template"))
    driver = list((ROOT / "integrations/zsy_archive/cmd/driver").rglob("*.mbt.template"))
    retained = [p for p in ROOT.glob("*.mbt")
                if not p.name.endswith(("_test.mbt", "_wbtest.mbt", "_bench.mbt"))]
    report = {
        "method": "Same lexical/comment and punctuation-only exclusion as scripts/count_loc.py; source files counted once",
        "archive_core": group(archive),
        "upstream_codec_adapter": group(adapter),
        "moonbit_host_bridge": group(driver),
        "retained_codec_reference": group(retained),
        "excluded": ["Tests", "Examples", "External dependencies", "Generated or copied consumer source",
                     "Build output", "Python/JavaScript host and verification scripts", "Documentation"],
        "interpretation": "Retained codec source contributes to total project scale, not archive net contribution. Template counts are separate from the .mbt-only project metric.",
    }
    report["new_archive_moonbit_effective_strict"] = sum(
        report[name]["totals"]["effective_strict"]
        for name in ("archive_core", "upstream_codec_adapter", "moonbit_host_bridge"))
    output = ROOT / "docs/ARCHIVE_SCOPE.json"
    output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({name: report[name]["totals"] for name in
                      ("archive_core", "upstream_codec_adapter", "moonbit_host_bridge", "retained_codec_reference")}, indent=2))
    print("New archive MoonBit strict effective lines:", report["new_archive_moonbit_effective_strict"])


if __name__ == "__main__":
    main()
