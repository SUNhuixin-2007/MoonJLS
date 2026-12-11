#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Run the same checked, upstream-backed MoonBit example on JS and Wasm-GC."""
import json
from pathlib import Path
import subprocess

import test_archive_upstream as upstream


def main() -> None:
    receipt = upstream.prepare()
    moon, env = upstream.toolchain(None)
    core = Path(env["MOON_HOME"]) / "lib/core"
    subprocess.run([moon, "bundle", "--target", "wasm-gc"], cwd=core, env=env, check=True)
    outputs = {}
    for backend in ("js", "wasm-gc"):
        raw = subprocess.check_output(
            [moon, "run", "cmd/regions", "--target", backend, "--deny-warn"],
            cwd=upstream.CONSUMER, env=env, encoding="utf-8",
        )
        result = json.loads(raw)
        if result["codec"] != f"{upstream.MODULE}@{upstream.VERSION}":
            raise RuntimeError("Example used an unexpected codec")
        outputs[backend] = result
    if outputs["js"] != outputs["wasm-gc"]:
        raise RuntimeError("Backends disagree on the demo workload")
    evidence = {
        "toolchain": receipt["toolchain"], "dependency_sha256": receipt["package_sha256"],
        "logical_read_bytes": "payload excludes the one-time framing and index read",
        "backend_results": outputs, "result": "PASS",
    }
    report = upstream.WORK / "demo_regions.json"
    report.write_text(json.dumps(evidence, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(outputs["js"], indent=2))
    print("PASS: JS and Wasm-GC agree on samples, masks and read accounting")


if __name__ == "__main__":
    main()
