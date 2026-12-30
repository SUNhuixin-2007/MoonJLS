#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Offline checks for archive consumer preparation. No compiler or registry required."""

import io
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import test_archive_upstream as upstream


def store(path: Path, data: bytes = b"test") -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return path


class ArchivePreparationTests(unittest.TestCase):
    def setUp(self):
        work = upstream.ROOT / "work"
        work.mkdir(exist_ok=True)
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory(dir=work)))
        self.cache = self.root / "cache/package.zip"
        self.consumer = self.root / "consumer"
        self.templates = self.root / "integrations/zsy_archive"
        self.enterContext(patch.multiple(upstream, ROOT=self.root, WORK=self.root / "work",
                                         CONSUMER=self.consumer, TEMPLATES=self.templates))
        self.fetch = self.enterContext(patch.object(upstream, "read_url", side_effect=AssertionError("offline")))

    def test_optimized_python_refuses_to_skip_assertions(self):
        result = subprocess.run([sys.executable, "-B", "-O", "-c", "import test_archive_upstream"],
                                cwd=Path(__file__).resolve().parent, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("requires assertions", result.stderr)

    def test_bad_cache_refreshes_once_then_works_offline(self):
        store(self.cache, b"truncated")
        fallback = store(self.root / "previous.zip", b"invalid")
        self.fetch.side_effect = [b"correct"]
        for _ in range(2):
            data = upstream.download("url", self.cache, upstream.sha(b"correct"), fallback)
            self.assertEqual(data, b"correct")
            self.assertEqual(self.cache.read_bytes(), data)
        self.fetch.assert_called_once_with("url")
        self.assertEqual(fallback.read_bytes(), b"invalid")

    def test_verified_fallback_repairs_cache_without_fetching(self):
        store(self.cache, b"truncated")
        fallback = store(self.root / "previous.zip", b"correct")
        upstream.download("url", self.cache, upstream.sha(b"correct"), fallback)
        self.assertEqual(self.cache.read_bytes(), b"correct")
        self.fetch.assert_not_called()

    def test_failed_refresh_never_replaces_existing_cache(self):
        store(self.cache, b"original")
        self.fetch.side_effect = [b"invalid", OSError("offline"), b"correct"]
        with patch.object(Path, "replace", side_effect=OSError("locked")) as replace:
            for error, message in [(RuntimeError, "Hash mismatch"), (OSError, "offline"), (OSError, "locked")]:
                with self.subTest(message=message), self.assertRaisesRegex(error, message):
                    upstream.download("url", self.cache, upstream.sha(b"correct"))
                self.assertEqual(self.cache.read_bytes(), b"original")
                self.assertEqual(list(self.cache.parent.iterdir()), [self.cache])
            replace.assert_called_once_with(self.cache)

    def test_bad_first_download_leaves_no_cache_entry(self):
        self.fetch.side_effect = [b"invalid"]
        with self.assertRaisesRegex(RuntimeError, "Hash mismatch"):
            upstream.download("url", self.cache, upstream.sha(b"correct"))
        self.assertFalse(self.cache.exists())

    def make_sources(self):
        store(self.root / "archive/moon.pkg", b"archive manifest")
        store(self.root / "cmd/bridge/moon.pkg")
        store(self.root / "cmd/bridge/json.mbt")
        store(self.root / "archive/example.mbt")
        store(self.root / "archive/example_test.mbt")
        store(self.templates / "moon.mod.template")
        for folder in ["adapter", "smoke", "cmd/driver", "cmd/regions"]:
            store(self.templates / folder / "moon.pkg.template")

    def test_source_receipt_and_independent_packages(self):
        self.make_sources()
        independent = [store(self.consumer / path) for path in
                       ("cmd/main.mbt", "cmd/moon.pkg", "_build/cached.mbt", "archive/other/demo.mbt")]
        receipt = upstream.sync_consumer_sources()
        self.assertEqual(receipt["archive/moon.pkg"], upstream.sha(b"archive manifest"))
        self.assertEqual(receipt["archive/example.mbt"], upstream.sha(b"test"))
        self.assertEqual((self.consumer / "archive/moon.pkg").read_bytes(), b"archive manifest")
        self.assertFalse((self.consumer / "archive/example_test.mbt").exists())
        self.assertEqual(upstream.sync_consumer_sources(), receipt)
        for path in independent:
            self.assertEqual(path.read_bytes(), b"test")

    def test_unexpected_input_blocks_refresh_without_removing_files(self):
        self.make_sources()
        original = store(self.consumer / "archive/example.mbt", b"before")
        for name in ["extra.mbt", "archive/old.mbt", "adapter/old.mbt.md", "smoke/old_test.mbt",
                     "cmd/driver/old.mbt", "cmd/regions/moon.pkg.json"]:
            with self.subTest(name=name):
                stale = store(self.consumer / name, b"inspect")
                with self.assertRaisesRegex(RuntimeError, "Unexpected consumer source"):
                    upstream.sync_consumer_sources()
                self.assertEqual(stale.read_bytes(), b"inspect")
                self.assertEqual(original.read_bytes(), b"before")
                stale.unlink()

    def test_dependency_sources_and_manifests_verified_separately(self):
        installed = self.root / "installed"
        data = io.BytesIO()
        names = [f"core/source_{i}.mbt" for i in range(9)]
        with zipfile.ZipFile(data, "w") as package:
            for name in names + ["moon.mod", "core/moon.pkg", "core/example_test.mbt"]:
                package.writestr(name, b"pinned")
                store(installed / name, b"pinned")
        sources, manifests = upstream.verify_dependency(data.getvalue(), installed)
        self.assertEqual(set(sources), set(names))
        self.assertEqual(manifests, {k: upstream.sha(b"pinned") for k in ("moon.mod", "core/moon.pkg")})
        for name in [names[0], "moon.mod", "core/moon.pkg"]:
            with self.subTest(name=name):
                store(installed / name, b"modified")
                with self.assertRaisesRegex(RuntimeError, "differs from published package"):
                    upstream.verify_dependency(data.getvalue(), installed)
                store(installed / name, b"pinned")
        store(installed / "core/unknown.mbt")
        with self.assertRaisesRegex(RuntimeError, "exactly the nine"):
            upstream.verify_dependency(data.getvalue(), installed)

    def test_incomplete_automatic_toolchain_retries_only_core(self):
        home = upstream.WORK / f"toolchain-{upstream.TOOLCHAIN_VERSION}"
        executable = store(home / "bin" / ("moon.exe" if os.name == "nt" else "moon"))
        store(home / "lib/core/moon.mod")
        package = io.BytesIO()
        with tarfile.open(fileobj=package, mode="w:gz") as archive:
            for name in ["core/moon.mod", "core/builtin/moon.pkg"]:
                item = tarfile.TarInfo(name)
                data = f'version = "{upstream.TOOLCHAIN_VERSION}"\n'.encode() if name.endswith(".mod") else b""
                item.size = len(data)
                archive.addfile(item, io.BytesIO(data))
        with patch.object(upstream, "download", return_value=package.getvalue()) as download, \
                patch.object(upstream.subprocess, "run") as run:
            run.return_value.stdout = "moonc v" + upstream.TOOLCHAIN_VERSION
            with self.assertRaisesRegex(RuntimeError, "Incomplete MoonBit core"):
                upstream.toolchain(home)
            download.assert_not_called()
            for _ in range(2):
                self.assertEqual(upstream.toolchain(None)[0], executable)
            download.assert_called_once()
            self.assertEqual(download.call_args.args[1:], (upstream.WORK / "core.tar.gz", upstream.CORE_SHA))
            self.assertTrue((home / "lib/core/builtin/moon.pkg").is_file())
            run.return_value.stdout = "moonc v" + upstream.TOOLCHAIN_VERSION + "extra"
            with self.assertRaisesRegex(RuntimeError, "Unexpected compiler"):
                upstream.toolchain(home)
            run.return_value.stdout = "moonc v" + upstream.TOOLCHAIN_VERSION
            store(home / "lib/core/moon.mod", b'version = "0.10.22"')
            with self.assertRaisesRegex(RuntimeError, "Core version does not match"):
                upstream.toolchain(home)


if __name__ == "__main__":
    unittest.main()
