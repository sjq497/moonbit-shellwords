#!/usr/bin/env python3
"""Round-trip ``quote_posix`` through every available POSIX shell.

The main verification script checks one POSIX shell at a time; this script
runs the same corpus across all shells it can find so an extension such as
zsh's ``EQUALS`` expansion (bare leading ``=cmd``) cannot slip through.

Override discovery with ``SHELLWORDS_POSIX_SHELLS`` (os.pathsep-separated
executable paths). Usage (from the repository root):

    python scripts/verify_posix_shells.py
"""

from __future__ import annotations

import base64
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from verify_against_shell import CORPUS, quote_with_cli  # noqa: E402

SHELL_NAMES = ["bash", "dash", "zsh", "ksh", "mksh", "sh"]


def candidate_shells() -> list[str]:
    override = os.environ.get("SHELLWORDS_POSIX_SHELLS")
    candidates: list[str] = []
    if override:
        candidates.extend(path for path in override.split(os.pathsep) if path)
    else:
        for name in SHELL_NAMES:
            found = shutil.which(name)
            if found:
                candidates.append(found)
        if os.name == "nt":
            program_files = os.environ.get("ProgramFiles", r"C:\Program Files")
            roots = []
            msys_root = os.environ.get("MSYS2_ROOT")
            if msys_root:
                roots.append(os.path.join(msys_root, "usr", "bin"))
            roots += [
                os.path.join(program_files, "Git", "bin"),
                os.path.join(program_files, "Git", "usr", "bin"),
                r"D:\msys2\usr\bin",
                r"C:\msys64\usr\bin",
                r"C:\cygwin64\bin",
            ]
            for root in roots:
                for name in SHELL_NAMES:
                    path = os.path.join(root, name + ".exe")
                    if os.path.exists(path):
                        candidates.append(path)
    unique: list[str] = []
    seen: set[str] = set()
    for path in candidates:
        key = os.path.normcase(os.path.abspath(path))
        if key not in seen:
            seen.add(key)
            unique.append(path)
    return unique


def shell_environment(shell: str, all_shells: list[str]) -> dict[str, str]:
    """Give each shell its own toolchain directory first.

    MSYS2 and Git for Windows ship different ``printf``/``base64``/``tr``
    builds; mixing their PATH entries can shadow a shell's own tools (mksh in
    particular resolves external ``printf``).
    """
    env = os.environ.copy()
    shell_dir = os.path.dirname(os.path.abspath(shell))
    extra: list[str] = [shell_dir] if os.path.isdir(shell_dir) else []
    candidates: list[str] = []
    if os.name == "nt":
        program_files = os.environ.get("ProgramFiles", r"C:\Program Files")
        if os.environ.get("MSYS2_ROOT"):
            candidates.append(
                os.path.join(os.environ["MSYS2_ROOT"], "usr", "bin")
            )
        candidates.extend(
            [
                os.path.join(program_files, "Git", "usr", "bin"),
                r"D:\msys2\usr\bin",
                r"C:\msys64\usr\bin",
                r"C:\cygwin64\bin",
            ]
        )
    for other in all_shells:
        candidates.append(os.path.dirname(os.path.abspath(other)))
    for directory in candidates:
        if os.path.isdir(directory) and directory not in extra:
            extra.append(directory)
    env["PATH"] = os.pathsep.join(extra + [env.get("PATH", "")])
    return env


def roundtrip(shell: str, quoted: str, env: dict[str, str]) -> tuple[int, bytes, str]:
    script = tempfile.NamedTemporaryFile(
        "w", suffix=".sh", delete=False, encoding="utf-8", newline="\n"
    )
    try:
        script.write(
            "#!/bin/sh\n"
            "set -- " + quoted + "\n"
            "if [ \"$#\" -ne 1 ]; then echo \"ARGC=$#\" >&2; exit 3; fi\n"
            "printf %s \"$1\" | base64 | tr -d '\\n'\n"
        )
        script.close()
        completed = subprocess.run(
            [shell, script.name], capture_output=True, env=env, timeout=60
        )
    finally:
        try:
            os.unlink(script.name)
        except OSError:
            pass
    if completed.returncode != 0:
        return completed.returncode, b"", completed.stderr.decode("utf-8", "replace")
    try:
        actual = base64.b64decode(completed.stdout.decode("ascii"))
    except (ValueError, UnicodeDecodeError) as error:
        return 1, b"", f"invalid base64 output: {error}"
    return 0, actual, completed.stderr.decode("utf-8", "replace")


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="backslashreplace")
        except (AttributeError, ValueError):
            pass
    shells = candidate_shells()
    if not shells:
        print(
            "no POSIX shells found (set SHELLWORDS_POSIX_SHELLS to explicit paths)",
            file=sys.stderr,
        )
        return 1
    quoted_values = quote_with_cli("posix", CORPUS)
    total_failures = 0
    for shell in shells:
        env = shell_environment(shell, shells)
        failures: list[tuple[str, str, bytes, str]] = []
        for value, quoted in zip(CORPUS, quoted_values):
            code, actual, stderr = roundtrip(shell, quoted, env)
            if code != 0 or actual != value.encode("utf-8"):
                failures.append((value, quoted, actual, stderr))
        total_failures += len(failures)
        print(f"{shell}: {len(CORPUS)} values, {len(failures)} mismatch(es)")
        for value, quoted, actual, stderr in failures[:10]:
            print(
                f"  MISMATCH value={value!r} quoted={quoted!r} "
                f"actual={actual!r} stderr={stderr[:200]!r}"
            )
        if len(failures) > 10:
            print(f"  ... and {len(failures) - 10} more")
    return 1 if total_failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
