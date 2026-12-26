#!/usr/bin/env python3
"""Unit tests for the Python release/verification helpers."""

from __future__ import annotations

import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import check_release  # noqa: E402
import verify_cmd_argv  # noqa: E402
from shell_oracle_env import (  # noqa: E402
    clean_powershell_env,
    clean_shell_env,
    shell_command,
    shell_family,
)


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
        # Version-suffixed executable names accepted by --require must get the
        # same startup isolation as their canonical family names.
        self.assertEqual(shell_family("/usr/bin/zsh-5.9"), "zsh")
        self.assertEqual(shell_family("/bin/bash-5.3"), "bash")
        self.assertEqual(shell_family("/bin/ksh93"), "ksh")
        self.assertEqual(
            shell_command("/usr/bin/zsh-5.9", "/tmp/x.sh"),
            ["/usr/bin/zsh-5.9", "-f", "/tmp/x.sh"],
        )
        self.assertEqual(
            shell_command("/bin/bash-5.3", "/tmp/x.sh"),
            ["/bin/bash-5.3", "--noprofile", "--norc", "/tmp/x.sh"],
        )
        self.assertEqual(
            shell_command("/bin/ksh93", "/tmp/x.sh"),
            ["/bin/ksh93", "/tmp/x.sh"],
        )

    def test_clean_powershell_env_removes_module_path_case_insensitively(self) -> None:
        original = {
            "PATH": "/usr/bin",
            "PSModulePath": "/tmp/poison",
            "psmodulepath": "/tmp/also-poison",
            "KEEP_ME": "value",
        }
        cleaned = clean_powershell_env(original)
        self.assertEqual(cleaned, {"PATH": "/usr/bin", "KEEP_ME": "value"})
        self.assertIn("PSModulePath", original)


class VerifyInitTests(unittest.TestCase):
    def test_specific_shells_do_not_fall_back_to_a_generic_bash(self) -> None:
        import verify_init

        bash = "/usr/bin/bash"
        git_bash = "/usr/local/git/bin/bash"
        msys_bash = "/opt/msys2/usr/bin/bash"
        self.assertIsNone(verify_init.posix_target("zsh", [bash]))
        self.assertIsNone(verify_init.posix_target("dash", [git_bash]))
        self.assertIsNone(verify_init.posix_target("git-bash", [bash]))
        self.assertIsNone(verify_init.posix_target("msys2", [git_bash]))
        self.assertIsNotNone(verify_init.posix_target("posix", [bash]))
        self.assertIsNotNone(verify_init.posix_target("git-bash", [git_bash]))
        self.assertIsNotNone(verify_init.posix_target("msys2", [msys_bash]))

    def test_msystem_prefix_parent_root_is_accepted_for_msys2(self) -> None:
        import verify_init

        with tempfile.TemporaryDirectory() as temp:
            root = os.path.join(temp, "custom-shell-root")
            shell = os.path.join(root, "usr", "bin", "bash.exe")
            prefix = os.path.join(root, "ucrt64")
            os.makedirs(os.path.join(root, "etc"))
            os.makedirs(prefix)
            os.makedirs(os.path.join(root, "usr", "bin"))
            with open(os.path.join(root, "etc", "msystem"), "w", encoding="utf-8") as h:
                h.write("MSYSTEM=UCRT64\n")
            with open(os.path.join(root, "usr", "bin", "pacman.exe"), "w", encoding="utf-8") as h:
                h.write("")
            with mock.patch.dict(
                os.environ,
                {"MSYSTEM_PREFIX": prefix, "MSYS2_ROOT": ""},
            ):
                self.assertIsNotNone(verify_init.posix_target("msys2", [shell]))

            # Git for Windows also ships etc/msystem and an ucrt64 directory,
            # but it has no pacman; its MSYSTEM_PREFIX parent must not satisfy
            # the msys2 selector.
            git_root = os.path.join(temp, "Git")
            git_shell = os.path.join(git_root, "usr", "bin", "bash.exe")
            git_prefix = os.path.join(git_root, "ucrt64")
            os.makedirs(os.path.join(git_root, "etc"))
            os.makedirs(git_prefix)
            os.makedirs(os.path.join(git_root, "cmd"))
            os.makedirs(os.path.join(git_root, "mingw64", "bin"))
            with open(os.path.join(git_root, "etc", "msystem"), "w", encoding="utf-8") as h:
                h.write("MSYSTEM=MINGW64\n")
            with open(os.path.join(git_root, "cmd", "git.exe"), "w", encoding="utf-8") as h:
                h.write("")
            with open(
                os.path.join(git_root, "mingw64", "bin", "git.exe"),
                "w",
                encoding="utf-8",
            ) as h:
                h.write("")
            with mock.patch.dict(
                os.environ,
                {"MSYSTEM_PREFIX": git_prefix, "MSYS2_ROOT": ""},
            ):
                self.assertIsNone(verify_init.posix_target("msys2", [git_shell]))


class CleanupTempsTests(unittest.TestCase):
    def test_cleanup_temps_removes_script_and_redirect_dir(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            script = os.path.join(temp, "dump.py")
            redirect = os.path.join(temp, "redirects")
            os.makedirs(redirect)
            with open(script, "w", encoding="utf-8") as handle:
                handle.write("print('x')\n")
            verify_cmd_argv.cleanup_temps(script, redirect)
            self.assertFalse(os.path.exists(script))
            self.assertFalse(os.path.exists(redirect))

    def test_cleanup_temps_tolerates_missing_paths(self) -> None:
        verify_cmd_argv.cleanup_temps(None, None)
        with tempfile.TemporaryDirectory() as temp:
            missing = os.path.join(temp, "does-not-exist")
            verify_cmd_argv.cleanup_temps(missing, missing)
            self.assertTrue(os.path.isdir(temp))


class VerifyCmdArgvTests(unittest.TestCase):
    def test_cmd_quote_prefix_token_handles_cmd_syntax(self) -> None:
        self.assertEqual(verify_cmd_argv.cmd_quote_prefix_token("python"), "python")
        self.assertEqual(
            verify_cmd_argv.cmd_quote_prefix_token(r"C:\A&B\python.exe"),
            '^"C:\\A^&B\\python.exe^"',
        )
        self.assertEqual(
            verify_cmd_argv.cmd_quote_prefix_token(r"C:\100%\python.exe"),
            '^"C:\\100^%\\python.exe^"',
        )

    def test_redirect_failure_message_handles_timeout(self) -> None:
        timeout = verify_cmd_argv.redirect_failure_message(None, None, "x")
        self.assertIsNotNone(timeout)
        self.assertIn("TIMEOUT/MISSING", timeout)
        failed = subprocess.CompletedProcess(["cmd"], 1, b"", b"boom")
        mismatch = verify_cmd_argv.redirect_failure_message(failed, None, "x")
        self.assertIsNotNone(mismatch)
        self.assertIn("MISMATCH", mismatch)

    @unittest.skipUnless(os.name == "nt", "cmd.exe is Windows-only")
    def test_temp_and_redirect_paths_with_ampersand_roundtrip(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sw&audit-") as temp:
            dump = os.path.join(temp, "dump.py")
            with open(dump, "w", encoding="utf-8", newline="\n") as handle:
                handle.write(verify_cmd_argv.DUMP)
            self.assertEqual(verify_cmd_argv.cmd_roundtrip(['"a b"'], dump), ["a b"])
            redirect = os.path.join(temp, "out&x.txt")
            completed = verify_cmd_argv.run_cmd(
                ['"a b"'], "dump.py", redirect, cwd=temp
            )
            self.assertIsNotNone(completed)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            self.assertEqual(completed.stdout.strip(), b"")
            with open(redirect, encoding="utf-8") as handle:
                self.assertEqual(json.load(handle), ["a b"])

    @unittest.skipUnless(os.name == "nt", "cmd.exe is Windows-only")
    def test_dump_script_name_with_ampersand_roundtrips(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sw&dump-") as temp:
            dump = os.path.join(temp, "du&mp.py")
            with open(dump, "w", encoding="utf-8", newline="\n") as handle:
                handle.write(verify_cmd_argv.DUMP)
            self.assertEqual(verify_cmd_argv.cmd_roundtrip(['"a b"'], dump), ["a b"])


class OracleSelectionTests(unittest.TestCase):
    def test_oracle_case_selection_reports_skipped_cases(self) -> None:
        import verify_split

        cases = [
            ("a", ["a"], False, True),
            ("# note", [], False, False),
            ("b", ["b"], True, True),
        ]
        selected, skipped = verify_split.oracle_case_selection(cases)
        self.assertEqual(selected, [(0, "a"), (2, "b")])
        self.assertEqual(skipped, 1)
        real_selected, real_skipped = verify_split.oracle_case_selection(
            verify_split.SPLIT_CASES
        )
        self.assertEqual(
            real_skipped, len(verify_split.SPLIT_CASES) - len(real_selected)
        )
        self.assertGreater(real_skipped, 0)


class VerifyRenderEarlyReturnTests(unittest.TestCase):
    def test_require_posix_failure_happens_before_temp_setup(self) -> None:
        import verify_render_argv as render

        original_shells = render.candidate_shells
        original_powershells = render.powershell_executables
        original_mkdtemp = render.tempfile.mkdtemp
        created: list[str] = []

        def no_shells():
            return []

        def no_powershells():
            return []

        def record_mkdtemp(*args, **kwargs):
            created.append("mkdtemp")
            return original_mkdtemp(*args, **kwargs)

        render.candidate_shells = no_shells
        render.powershell_executables = no_powershells
        render.tempfile.mkdtemp = record_mkdtemp
        try:
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(
                io.StringIO()
            ):
                code = render.main(["--require-posix"])
        finally:
            render.candidate_shells = original_shells
            render.powershell_executables = original_powershells
            render.tempfile.mkdtemp = original_mkdtemp
        self.assertEqual(code, 1)
        self.assertEqual(created, [])


class CheckReleaseTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = self.temp.name
        self.old_root = check_release.ROOT
        check_release.ROOT = self.root
        self.write("moon.mod", release_manifest("0.8.0"))
        self.write(
            "README.md",
            '# shellwords\n\n```moonbit\nimport {\n  "sjq497/shellwords@0.8.0",\n}\n```\n',
        )
        self.write("CHANGELOG.md", "## [0.8.0] - 2026-12-23\n")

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
        code, output = self.run_main("--tag", "v0.8.0", "--ref", "refs/tags/v0.8.0")
        self.assertEqual(code, 0, output)

    def test_stray_mention_outside_install_block_does_not_satisfy_check(self) -> None:
        self.write(
            "README.md",
            '# shellwords\n\n```moonbit\nimport {\n  "sjq497/shellwords@0.7.0",\n}\n```\n\n'
            'Mention "sjq497/shellwords@0.8.0" in prose only.\n',
        )
        code, output = self.run_main()
        self.assertEqual(code, 1, output)
        self.assertIn("install block", output)

    def test_stale_check_release_tag_example_fails(self) -> None:
        self.write(
            "README.md",
            '# shellwords\n\n```moonbit\nimport {\n  "sjq497/shellwords@0.8.0",\n}\n```\n\n'
            "```bash\npython3 scripts/check_release.py --tag v0.7.0 --require-clean\n```\n",
        )
        code, output = self.run_main()
        self.assertEqual(code, 1, output)
        self.assertIn("check_release.py --tag example", output)

    def test_mismatched_tag_and_ref_fail(self) -> None:
        code, output = self.run_main("--tag", "v0.7.0")
        self.assertEqual(code, 1, output)
        self.assertIn("--tag", output)
        code, output = self.run_main("--ref", "refs/tags/v0.7.0")
        self.assertEqual(code, 1, output)
        self.assertIn("tag ref", output)
        code, output = self.run_main("--ref", "garbage")
        self.assertEqual(code, 1, output)
        self.assertIn("not a valid full git ref", output)

    def test_metadata_mismatch_fails(self) -> None:
        self.write(
            "moon.mod",
            release_manifest("0.8.0").replace(
                "https://github.com/sjq497/moonbit-shellwords",
                "https://example.invalid/wrong",
            ),
        )
        code, output = self.run_main()
        self.assertEqual(code, 1, output)
        self.assertIn("repository", output)

    def test_require_clean_detects_untracked_files(self) -> None:
        # A missing/non-git directory must fail closed rather than pass silently.
        code, output = self.run_main("--require-clean")
        self.assertEqual(code, 1, output)
        self.assertTrue(
            "require-clean" in output or "not clean" in output,
            output,
        )


def release_manifest(version: str) -> str:
    return (
        'name = "sjq497/shellwords"\n'
        f'version = "{version}"\n'
        'readme = "README.md"\n'
        'repository = "https://github.com/sjq497/moonbit-shellwords"\n'
        'license = "Apache-2.0"\n'
        'description = "Shell quoting library"\n'
    )


@unittest.skipUnless(shutil.which("git"), "git is required for release git tests")
class ReleaseGitTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = self.temp.name
        self.old_root = check_release.ROOT
        check_release.ROOT = self.root
        self.git("init")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "user.name", "Shellwords Test")
        self.write("moon.mod", release_manifest("0.8.0"))
        self.write(
            "README.md",
            '# shellwords\n\n```moonbit\nimport {\n  "sjq497/shellwords@0.8.0",\n}\n```\n',
        )
        self.write("CHANGELOG.md", "## [0.8.0] - 2026-12-23\n")
        self.write(".gitignore", "ignored.txt\n")
        self.git("add", ".")
        self.git("commit", "-m", "release tree")

    def tearDown(self) -> None:
        check_release.ROOT = self.old_root
        self.temp.cleanup()

    def write(self, name: str, text: str) -> None:
        path = os.path.join(self.root, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text)

    def git(self, *args: str) -> str:
        completed = subprocess.run(
            ["git", "-C", self.root, *args],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
        if completed.returncode != 0:
            raise AssertionError(
                f"git {' '.join(args)} failed: {completed.stderr or completed.stdout}"
            )
        return completed.stdout.strip()

    def run_main(self, *args: str) -> tuple[int, str]:
        stderr = io.StringIO()
        stdout = io.StringIO()
        with contextlib.redirect_stderr(stderr), contextlib.redirect_stdout(stdout):
            code = check_release.main(list(args))
        return code, stderr.getvalue() + stdout.getvalue()

    def test_clean_tree_and_tag_at_head_pass(self) -> None:
        self.git("tag", "-a", "v0.8.0", "-m", "shellwords 0.8.0")
        code, output = self.run_main(
            "--tag", "v0.8.0", "--require-tag-at-head", "--require-clean"
        )
        self.assertEqual(code, 0, output)

    def test_missing_tag_and_tag_at_wrong_commit_fail(self) -> None:
        code, output = self.run_main("--require-tag-at-head")
        self.assertEqual(code, 1, output)
        self.assertIn("does not exist", output)
        self.git("tag", "-a", "v0.8.0", "-m", "wrong commit")
        self.write("extra.txt", "next commit\n")
        self.git("add", "extra.txt")
        self.git("commit", "-m", "next commit")
        code, output = self.run_main("--require-tag-at-head")
        self.assertEqual(code, 1, output)
        self.assertIn("points to", output)
        self.assertIn("HEAD", output)

    def test_require_clean_detects_untracked_and_ignores_ignored(self) -> None:
        self.write("scratch.txt", "scratch\n")
        code, output = self.run_main("--require-clean")
        self.assertEqual(code, 1, output)
        self.assertIn("scratch.txt", output)
        os.unlink(os.path.join(self.root, "scratch.txt"))
        self.write("ignored.txt", "ignored\n")
        self.write("with space 中文.txt", "unicode\n")
        code, output = self.run_main("--require-clean")
        self.assertEqual(code, 1, output)
        self.assertIn("with space", output)
        os.unlink(os.path.join(self.root, "with space 中文.txt"))
        code, output = self.run_main("--require-clean")
        self.assertEqual(code, 0, output)

    def test_require_clean_detects_staged_and_unstaged_changes(self) -> None:
        self.write("staged.txt", "staged\n")
        self.git("add", "staged.txt")
        code, output = self.run_main("--require-clean")
        self.assertEqual(code, 1, output)
        self.assertIn("staged.txt", output)
        self.git("reset", "HEAD", "staged.txt")
        os.unlink(os.path.join(self.root, "staged.txt"))
        with open(os.path.join(self.root, "README.md"), "a", encoding="utf-8") as h:
            h.write("\nunstaged edit\n")
        code, output = self.run_main("--require-clean")
        self.assertEqual(code, 1, output)
        self.assertIn("README.md", output)

    def test_git_env_overrides_do_not_redirect_clean_and_tag_checks(self) -> None:
        # Decoy: our real root is clean and tagged. Point GIT_DIR/GIT_WORK_TREE
        # at it while check_release.ROOT is a different dirty non-git tree.
        self.git("tag", "-a", "v0.8.0", "-m", "decoy tag")
        with tempfile.TemporaryDirectory() as other:
            for name, text in {
                "moon.mod": release_manifest("0.8.0"),
                "README.md": '# shellwords\n\n```moonbit\nimport {\n  "sjq497/shellwords@0.8.0",\n}\n```\n',
                "CHANGELOG.md": "## [0.8.0] - 2026-12-23\n",
                "dirty-untracked.txt": "dirty\n",
            }.items():
                with open(os.path.join(other, name), "w", encoding="utf-8") as h:
                    h.write(text)
            check_release.ROOT = other
            with mock.patch.dict(
                os.environ,
                {
                    "GIT_DIR": os.path.join(self.root, ".git"),
                    "GIT_WORK_TREE": self.root,
                    "GIT_INDEX_FILE": os.path.join(self.root, ".git", "index"),
                },
            ):
                code, output = self.run_main(
                    "--require-clean", "--require-tag-at-head"
                )
        self.assertEqual(code, 1, output)
        self.assertIn("tag 'v0.8.0' does not exist", output)
        self.assertIn("git status failed", output)

    def test_branch_ref_passes_and_malformed_ref_fails(self) -> None:
        branch = self.git("rev-parse", "--abbrev-ref", "HEAD")
        code, output = self.run_main("--ref", f"refs/heads/{branch}")
        self.assertEqual(code, 0, output)
        code, output = self.run_main("--ref", "not-a-ref")
        self.assertEqual(code, 1, output)
        code, output = self.run_main("--ref", "refs/pull/42/merge")
        self.assertEqual(code, 0, output)
        for malformed in [
            "refs/heads/",
            "refs/pull/",
            "refs/tags/",
            "refs/heads/main/../tag",
            "refs/heads/main\n",
            "refs/heads/.hidden",
            "refs/heads/main.lock",
            "refs/heads/foo//bar",
            "refs/heads/foo~bar",
        ]:
            code, output = self.run_main("--ref", malformed)
            self.assertEqual(code, 1, (malformed, output))


if __name__ == "__main__":
    unittest.main()
