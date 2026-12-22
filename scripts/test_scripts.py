#!/usr/bin/env python3
"""Unit tests for the Python release/verification helpers."""

from __future__ import annotations

import contextlib
import io
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import check_release  # noqa: E402
from shell_oracle_env import clean_shell_env, shell_command  # noqa: E402


class OracleEnvTests(unittest.TestCase):
    def test_clean_shell_env_removes_startup_hooks_and_bash_functions(self) -> None:
        original = {
            "PATH": "/usr/bin",
            "BASH_ENV": "poison.sh",
            "ENV": "poison.sh",
            "ZDOTDIR": "/tmp/poison",
            "SHELLOPTS": "xtrace",
            "BASHOPTS": "expand_aliases",
            "POSIXLY_CORRECT": "1",
            "BASH_FUNC_base64%%": "() { echo POISONED; }",
            "bash_func_printf%%": "() { :; }",
            "KEEP_ME": "value",
        }
        cleaned = clean_shell_env(original)
        self.assertEqual(cleaned, {"PATH": "/usr/bin", "KEEP_ME": "value"})
        # The input mapping is not mutated.
        self.assertIn("BASH_FUNC_base64%%", original)

    def test_shell_command_isolates_bash_and_zsh_startup_files(self) -> None:
        self.assertEqual(
            shell_command("/bin/bash", "/tmp/x.sh"),
            ["/bin/bash", "--noprofile", "--norc", "/tmp/x.sh"],
        )
        self.assertEqual(
            shell_command("/usr/bin/zsh", "/tmp/x.sh"),
            ["/usr/bin/zsh", "-f", "/tmp/x.sh"],
        )
        self.assertEqual(
            shell_command("/bin/dash", "/tmp/x.sh"),
            ["/bin/dash", "/tmp/x.sh"],
        )


class CheckReleaseTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = self.temp.name
        self.old_root = check_release.ROOT
        check_release.ROOT = self.root
        self.write("moon.mod", 'name = "sjq497/shellwords"\nversion = "0.7.0"\n')
        self.write(
            "README.md",
            '# shellwords\n\n```moonbit\nimport {\n  "sjq497/shellwords@0.7.0",\n}\n```\n',
        )
        self.write("CHANGELOG.md", "## [0.7.0] - 2026-12-22\n")

    def tearDown(self) -> None:
        check_release.ROOT = self.old_root
        self.temp.cleanup()

    def write(self, name: str, text: str) -> None:
        with open(os.path.join(self.root, name), "w", encoding="utf-8") as handle:
            handle.write(text)

    def run_main(self, *args: str) -> tuple[int, str]:
        stderr = io.StringIO()
        stdout = io.StringIO()
        with contextlib.redirect_stderr(stderr), contextlib.redirect_stdout(stdout):
            code = check_release.main(list(args))
        return code, stderr.getvalue() + stdout.getvalue()

    def test_consistent_release_passes(self) -> None:
        code, output = self.run_main("--tag", "v0.7.0", "--ref", "refs/tags/v0.7.0")
        self.assertEqual(code, 0, output)

    def test_stray_mention_outside_install_block_does_not_satisfy_check(self) -> None:
        self.write(
            "README.md",
            '# shellwords\n\n```moonbit\nimport {\n  "sjq497/shellwords@0.6.0",\n}\n```\n\n'
            'Mention "sjq497/shellwords@0.7.0" in prose only.\n',
        )
        code, output = self.run_main()
        self.assertEqual(code, 1, output)
        self.assertIn("install block", output)

    def test_mismatched_tag_and_ref_fail(self) -> None:
        code, output = self.run_main("--tag", "v0.6.0")
        self.assertEqual(code, 1, output)
        self.assertIn("--tag", output)
        code, output = self.run_main("--ref", "refs/tags/v0.6.0")
        self.assertEqual(code, 1, output)
        self.assertIn("tag ref", output)

    def test_require_clean_detects_untracked_files(self) -> None:
        # A missing/non-git directory must fail closed rather than pass silently.
        code, output = self.run_main("--require-clean")
        self.assertEqual(code, 1, output)
        self.assertTrue(
            "require-clean" in output or "not clean" in output,
            output,
        )


if __name__ == "__main__":
    unittest.main()
