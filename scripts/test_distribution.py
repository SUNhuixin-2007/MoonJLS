#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Regression checks for incomplete notices and unsafe distribution archives."""
from __future__ import annotations

from pathlib import Path
import re
import tempfile
import unittest
import warnings
import zipfile

import check_distribution as distribution


UPSTREAM_REVISION = "62a43f95125f39ed752f205c87a57d213f0d671c"
UPSTREAM_URL = "https://github.com/Bzdsrw-05/MoonDLT"


class DistributionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.valid_texts = distribution.source_texts(distribution.ROOT)

    def setUp(self) -> None:
        cache = distribution.ROOT / "work" / "distribution-tests"
        cache.mkdir(parents=True, exist_ok=True)
        temporary = tempfile.TemporaryDirectory(prefix="case-", dir=cache)
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)

    def archive(
        self,
        texts: dict[str, str] | None = None,
        prefix: str = "",
        extra: tuple[tuple[str, str], ...] = (),
    ) -> Path:
        path = self.directory / "distribution.zip"
        contents = self.valid_texts if texts is None else texts
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
                if prefix:
                    archive.writestr(prefix, "")
                for name, text in contents.items():
                    archive.writestr(prefix + name, text)
                for name, text in extra:
                    entry = zipfile.ZipInfo("placeholder.txt")
                    entry.filename = name
                    entry.orig_filename = name
                    entry.compress_type = zipfile.ZIP_DEFLATED
                    archive.writestr(entry, text)
        return path

    def test_complete_source_notices_pass(self) -> None:
        self.assertEqual(distribution.check_notices(self.valid_texts), [])

    def test_flat_distribution_zip_passes(self) -> None:
        texts = distribution.archive_texts(self.archive())
        self.assertEqual(texts, self.valid_texts)
        self.assertEqual(distribution.check_notices(texts), [])

    def test_github_archive_with_one_root_directory_passes(self) -> None:
        texts = distribution.archive_texts(self.archive(prefix="MoonJLS-main/"))
        self.assertEqual(texts, self.valid_texts)
        self.assertEqual(distribution.check_notices(texts), [])

    def test_archive_without_apache_copy_is_rejected(self) -> None:
        texts = dict(self.valid_texts)
        del texts["LICENSES/Apache-2.0.txt"]
        with self.assertRaises((KeyError, ValueError)):
            distribution.archive_texts(self.archive(texts))

    def test_truncated_apache_license_is_rejected(self) -> None:
        texts = dict(self.valid_texts)
        license_text = texts["LICENSES/Apache-2.0.txt"]
        texts["LICENSES/Apache-2.0.txt"] = license_text[:len(license_text) // 2]
        self.assertTrue(distribution.check_notices(texts))

    def test_archive_without_reused_codec_license_is_rejected(self) -> None:
        texts = dict(self.valid_texts)
        del texts["LICENSES/moon_jpegls-BSD-3-Clause.txt"]
        with self.assertRaises((KeyError, ValueError)):
            distribution.archive_texts(self.archive(texts))

    def test_truncated_reused_codec_license_is_rejected(self) -> None:
        texts = dict(self.valid_texts)
        key = "LICENSES/moon_jpegls-BSD-3-Clause.txt"
        texts[key] = texts[key][:len(texts[key]) // 2]
        self.assertTrue(distribution.check_notices(texts))

    def test_deleted_bsd_redistribution_condition_is_rejected(self) -> None:
        texts = dict(self.valid_texts)
        original = texts["LICENSE"]
        texts["LICENSE"] = re.sub(
            r"2\. Redistributions in binary form.*?(?=3\. Neither)",
            "",
            original,
            count=1,
            flags=re.DOTALL,
        )
        self.assertNotEqual(texts["LICENSE"], original)
        self.assertTrue(distribution.check_notices(texts))

    def test_incorrect_upstream_revision_is_rejected(self) -> None:
        for name in ("NOTICE", "docs/LICENSING.md", *distribution.DERIVED_SCRIPTS):
            with self.subTest(file=name):
                texts = dict(self.valid_texts)
                self.assertIn(UPSTREAM_REVISION, texts[name])
                texts[name] = texts[name].replace(UPSTREAM_REVISION, "0" * 40)
                self.assertTrue(distribution.check_notices(texts))

    def test_incorrect_upstream_repository_is_rejected(self) -> None:
        for name in distribution.DERIVED_SCRIPTS:
            with self.subTest(file=name):
                texts = dict(self.valid_texts)
                self.assertIn(UPSTREAM_URL, texts[name])
                texts[name] = texts[name].replace(
                    UPSTREAM_URL, "https://github.com/example/MoonDLT"
                )
                self.assertTrue(distribution.check_notices(texts))

    def test_removed_modification_notice_is_rejected(self) -> None:
        for name in distribution.DERIVED_SCRIPTS:
            with self.subTest(file=name):
                texts = dict(self.valid_texts)
                original = texts[name]
                texts[name] = "\n".join(
                    line for line in original.splitlines()
                    if "Modifications for MoonJLS:" not in line
                )
                self.assertNotEqual(texts[name], original)
                self.assertTrue(distribution.check_notices(texts))

    def test_license_metadata_must_include_both_components(self) -> None:
        texts = dict(self.valid_texts)
        texts["moon.mod"] = texts["moon.mod"].replace(
            "BSD-3-Clause AND Apache-2.0", "BSD-3-Clause"
        )
        self.assertTrue(distribution.check_notices(texts))

    def test_parent_and_absolute_archive_paths_are_rejected(self) -> None:
        paths = (
            "../outside.txt",
            "/outside.txt",
            "MoonJLS-main/../outside.txt",
            "dir\\outside.txt",
            "C:/drive.txt",
        )
        for name in paths:
            with self.subTest(path=name):
                path = self.archive(extra=((name, "data"),))
                with zipfile.ZipFile(path) as archive:
                    raw_names = [item.orig_filename for item in archive.infolist()]
                    self.assertIn(name, raw_names)
                with self.assertRaises(ValueError):
                    distribution.archive_texts(path)

    def test_duplicate_archive_file_is_rejected(self) -> None:
        with self.assertRaises(ValueError):
            distribution.archive_texts(self.archive(extra=(("LICENSE", "duplicate"),)))

    def test_development_material_is_rejected_in_both_archive_layouts(self) -> None:
        for prefix in ("", "MoonJLS-main/"):
            with self.subTest(prefix=prefix):
                archive = self.archive(
                    prefix=prefix,
                    extra=((prefix + "work/credentials.json", "private"),),
                )
                with self.assertRaises(ValueError):
                    distribution.archive_texts(archive)


if __name__ == "__main__":
    unittest.main()
