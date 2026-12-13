#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Offline checks of validation report selection, without running any toolchain."""
from __future__ import annotations

import contextlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import validate


class EvidenceTests(unittest.TestCase):
    def setUp(self):
        cache = validate.ROOT / "work"
        cache.mkdir(exist_ok=True)
        temp = tempfile.TemporaryDirectory(prefix="evidence-", dir=cache)
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.logs = self.root / "work/validation"
        self.enterContext(patch.multiple(validate, ROOT=self.root, LOGS=self.logs))
        self.enterContext(contextlib.redirect_stdout(io.StringIO()))
        self.evidence = {}

    def write(self, relative, data):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(data), encoding="utf-8")
        return path

    def step(self, name, produce=lambda: None, code=0, args=()):
        def fake(command, **kwargs):
            produce()
            return subprocess.CompletedProcess(command, code, "", "")

        with patch.object(validate.subprocess, "run", side_effect=fake):
            return validate.run(name, ["python", "check.py", *args], self.evidence)

    def test_nonzero_exit_ignores_even_a_new_pass(self):
        check = self.step("archive_http", lambda: self.write(
            "docs/ARCHIVE_HTTP.json", {"result": "PASS"}), code=1)
        self.assertEqual(check["status"], "FAIL")
        self.assertEqual(validate.report_fields(self.evidence)["archive_evidence"], {})

    def test_success_without_rewriting_previous_report_is_rejected(self):
        previous = self.write("docs/ARCHIVE_FILE_VALIDATION.json", {"result": "PASS"})
        check = self.step("archive_file_cli")
        self.assertEqual(check["status"], "FAIL")
        self.assertIn("unchanged", check["evidence_error"])
        self.assertTrue(previous.is_file())
        self.assertFalse(self.evidence)

    def test_missing_malformed_and_unsuccessful_reports_are_rejected(self):
        path = self.logs / "interop.json"
        for content in (None, "{", "[]", "{}", '{"result":"FAIL"}'):
            with self.subTest(content=content):
                path.unlink(missing_ok=True)
                check = self.step("independent_interop", lambda: (
                    path.write_text(content, encoding="utf-8") if content is not None else None))
                self.assertEqual(check["status"], "FAIL")
                self.assertIsNone(validate.report_fields(self.evidence)["interop"])

    def test_live_results_are_snapshotted_at_command_completion(self):
        path = "docs/T87_PARAMETER_VALIDATION.json"
        row = {"result": "PASS_LIVE_BIDIRECTIONAL", "incoming_pass": 10}
        check = self.step("t87_parameters", lambda: self.write(path, row))
        self.assertEqual(check["status"], "PASS")
        self.write(path, {"result": "FAIL"})
        self.assertEqual(validate.report_fields(self.evidence)["baseline_evidence"],
                         {"T87_PARAMETER_VALIDATION.json": row})

    def test_maxval_can_never_substitute_a_different_mode(self):
        for mode, wrong in [("--require-reference", "PASS_GOLDEN_INPUT_ONLY"),
                            ("--golden-only", "PASS")]:
            with self.subTest(mode=mode):
                check = self.step("t87_maxval", lambda: self.write(
                    "work/validation/t87-maxval.json", {"result": wrong}), args=[mode])
                self.assertEqual(check["status"], "FAIL")
                self.assertFalse(self.evidence)

    def test_wrong_golden_mode_is_rejected(self):
        check = self.step("t87_parameters", lambda: self.write(
            "work/validation/t87-parameters-golden.json", {"result": "PASS_LIVE_BIDIRECTIONAL"}),
            args=["--golden-only"])
        self.assertEqual(check["status"], "FAIL")
        self.assertFalse(self.evidence)

    def test_linux_omits_skipped_annex_e_and_uses_new_golden_reports(self):
        # Simulate the whole command schedule, including a tracked older
        # Windows report in docs/ and no licensed software on this host.
        old = {"result": "PASS_LIVE_BIDIRECTIONAL", "recorded_at": "old"}
        self.write("docs/T87_BASELINE_CONFORMANCE.json", {"result": "PASS_ALL_12"})
        for key in ("t87_parameters", "t87_partial_defaults"):
            self.write("docs/" + validate.BASELINE_REPORTS[key], old)

        def fake(command, **kwargs):
            self.assertNotIn("scripts/t87_conformance.py", command)
            if "scripts/t87_interop.py" in command:
                self.assertIn("--golden-only", command)
                self.write("work/validation/t87-maxval.json", {"result": "PASS_GOLDEN_INPUT_ONLY"})
            if "scripts/t87_parameter_matrix.py" in command:
                self.assertIn("--golden-only", command)
                self.write("work/validation/t87-parameters-golden.json",
                           {"result": "PASS_GOLDEN_INCOMING_ONLY"})
            if "scripts/t87_partial_defaults.py" in command:
                self.assertIn("--golden-only", command)
                self.write(command[command.index("--report") + 1],
                           {"result": "PASS_GOLDEN_INPUT_AND_ENTROPY"})
            return subprocess.CompletedProcess(command, 0, "{}", "")

        with patch.object(validate.platform, "system", return_value="Linux"), \
                patch.object(validate.subprocess, "run", side_effect=fake), \
                patch.object(sys, "argv", ["validate.py"]), self.assertRaises(SystemExit):
            # Other reporting commands deliberately emit nothing. The
            # overall run must fail, while keeping the valid golden results.
            validate.main()
        report = json.loads((self.root / "docs/LOCAL_VALIDATION.json").read_bytes())
        self.assertEqual(report["result"], "FAIL")
        states = {row["name"]: row for row in report["checks"]}
        self.assertEqual(states["t87_conformance"]["status"], "NOT_RUN")
        self.assertEqual(report["t87_maxval"], {"result": "PASS_GOLDEN_INPUT_ONLY"})
        self.assertEqual(states["t87_parameters"]["evidence_path"],
                         "work/validation/t87-parameters-golden.json")
        self.assertEqual(report["baseline_evidence"], {
            "T87_PARAMETER_VALIDATION.json": {"result": "PASS_GOLDEN_INCOMING_ONLY"},
            "T87_PARTIAL_DEFAULTS_VALIDATION.json": {"result": "PASS_GOLDEN_INPUT_AND_ENTROPY"},
        })
        self.assertEqual(json.loads((self.root / "docs/T87_PARTIAL_DEFAULTS_VALIDATION.json").read_bytes()), old)


if __name__ == "__main__":
    unittest.main()
