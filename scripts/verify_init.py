#!/usr/bin/env python3
"""Verify ``shellwords init`` setup lines in real terminal environments.

For every concrete profile (plus the family-only selectors) this script asks
the CLI for its init line, evaluates that line in the matching real shell, and
checks that ``SHELLWORDS_SHELL`` ends up set to the canonical selector that
``--shell auto`` accepts. The matrix covers POSIX shells (sh/bash/dash/zsh/
ksh/mksh), Git Bash, MSYS2, Fish, cmd.exe, Windows PowerShell 5.1 and
PowerShell 7+.

Usage (from the repository root):

    python scripts/verify_init.py
    python scripts/verify_init.py --require all
    python scripts/verify_init.py --require zsh,fish,pwsh7
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shell_oracle_env import clean_powershell_env, shell_family  # noqa: E402
from verify_against_shell import run_cli  # noqa: E402
from verify_fish import find_fish, run_fish_script  # noqa: E402
from verify_posix_shells import (  # noqa: E402
    candidate_shells,
    shell_command,
    shell_environment,
)

SELECTORS = [
    "posix",
    "sh",
    "bash",
    "dash",
    "zsh",
    "ksh",
    "mksh",
    "git-bash",
    "msys2",
    "fish",
    "cmd",
    "powershell5",
    "pwsh7",
    "powershell",
]


def posix_target(selector: str, shells: list[str]) -> tuple[str, str] | None:
    """Choose a discovered POSIX-family executable for one selector."""
    wanted = {
        "posix": "bash",
        "git-bash": "bash",
        "msys2": "bash",
    }.get(selector, selector)

    def matching(family: str) -> list[str]:
        return [shell for shell in shells if shell_family(shell) == family]

    pool = matching(wanted)
    if selector == "git-bash":
        pool = [
            shell
            for shell in pool
            if "/git/" in shell.replace("\\", "/").lower()
        ]
    elif selector == "msys2":
        roots = [os.environ.get("MSYS2_ROOT", "")]
        msystem_prefix = os.environ.get("MSYSTEM_PREFIX", "")
        if msystem_prefix:
            # MSYSTEM_PREFIX points at <root>/ucrt64 (or mingw64/msys). Include
            # it verbatim, and include its parent only when it is a real MSYS2
            # root: the prefix directory exists and `usr/bin/pacman.exe` is
            # present. Git for Windows also ships `etc/msystem` and an `ucrt64`
            # directory but has no pacman, so it must not masquerade as MSYS2.
            roots.append(msystem_prefix)
            parent = os.path.dirname(os.path.normpath(msystem_prefix))
            if os.path.isdir(msystem_prefix) and os.path.isfile(
                os.path.join(parent, "usr", "bin", "pacman.exe")
            ):
                roots.append(parent)
        msys_pool = []
        for shell in pool:
            lower = shell.replace("\\", "/").lower()
            if any(
                token in lower
                for token in ("/msys2/", "/msys64/", "/msys32/")
            ):
                msys_pool.append(shell)
                continue
            shell_abs = os.path.normcase(os.path.abspath(shell))
            for root in roots:
                if not root:
                    continue
                root_abs = os.path.normcase(os.path.abspath(root)).rstrip(os.sep)
                if shell_abs.startswith(root_abs + os.sep):
                    msys_pool.append(shell)
                    break
        pool = msys_pool
    elif selector == "posix" and not pool:
        # Only the family-level `posix` selector may fall back to any POSIX
        # shell. Specific shell names (zsh/dash/ksh/...), Git Bash, and MSYS2
        # must be discovered as themselves so --require cannot false-pass.
        pool = [
            shell
            for shell in shells
            if shell_family(shell) in ("bash", "sh", "dash", "zsh", "ksh", "mksh")
        ]
    if not pool:
        return None

    def score(shell: str) -> tuple[int, int]:
        lower = shell.replace("\\", "/").lower()
        if selector == "git-bash":
            return (0 if "/git/" in lower else 1, len(shell))
        if selector == "msys2":
            return (0 if ("msys2" in lower or "msys64" in lower) else 1, len(shell))
        return (0, len(shell))

    chosen = sorted(pool, key=score)[0]
    return chosen, f"POSIX shell {chosen}"


def powershell_targets() -> dict[str, tuple[str, str]]:
    """Return discovered PowerShell executables keyed by selector."""
    targets: dict[str, tuple[str, str]] = {}
    ps5 = os.path.join(
        os.environ.get("SystemRoot", r"C:\Windows"),
        "System32",
        "WindowsPowerShell",
        "v1.0",
        "powershell.exe",
    )
    if os.path.isfile(ps5):
        targets["powershell5"] = (ps5, "Windows PowerShell 5.1")
    pwsh = shutil.which("pwsh")
    if pwsh:
        targets["pwsh7"] = (pwsh, "pwsh 7+")
    if "powershell5" in targets:
        targets["powershell"] = targets["powershell5"]
    elif "pwsh7" in targets:
        targets["powershell"] = targets["pwsh7"]
    return targets


def evaluate_init(
    selector: str, init_line: str, target: tuple[str, str, list[str]], work: str
) -> tuple[int, str, str]:
    """Execute ``init_line`` and return ``(returncode, env value, stderr)``."""
    family, shell, extra = target
    if family == "posix":
        # Clear any inherited value first so an empty/broken init line cannot
        # pass by inheriting the expected selector from the parent process.
        script = (
            "unset SHELLWORDS_SHELL\n"
            + init_line
            + "\nprintf '%s' \"$SHELLWORDS_SHELL\"\n"
        )
        path = os.path.join(work, f"init-{selector}.sh")
        with open(path, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(script)
        env = shell_environment(shell, extra)
        for key in list(env):
            if key.upper() == "SHELLWORDS_SHELL":
                env.pop(key, None)
        completed = subprocess.run(
            shell_command(shell, path),
            cwd=work,
            env=env,
            capture_output=True,
            timeout=60,
        )
        return (
            completed.returncode,
            completed.stdout.decode("utf-8", "replace").strip(),
            completed.stderr.decode("utf-8", "replace"),
        )
    if family == "fish":
        completed = run_fish_script(
            shell,
            "set -e SHELLWORDS_SHELL\n"
            + init_line
            + "\nprintf '%s' \"$SHELLWORDS_SHELL\"\n",
            work,
        )
        return (
            completed.returncode,
            completed.stdout.decode("utf-8", "replace").strip(),
            completed.stderr.decode("utf-8", "replace"),
        )
    if family == "cmd":
        batch = os.path.join(work, f"init-{selector}.cmd")
        with open(batch, "w", encoding="utf-8", newline="") as handle:
            handle.write(
                "@echo off\r\nsetlocal DisableDelayedExpansion\r\n"
                'set "SHELLWORDS_SHELL="\r\n'
                + init_line
                + "\r\necho %SHELLWORDS_SHELL%\r\n"
            )
        completed = subprocess.run(
            ["cmd.exe", "/d", "/c", os.path.basename(batch)],
            cwd=work,
            capture_output=True,
            timeout=60,
        )
        return (
            completed.returncode,
            completed.stdout.decode("utf-8", "replace").strip(),
            completed.stderr.decode("utf-8", "replace"),
        )
    if family == "powershell":
        script = (
            "Remove-Item Env:SHELLWORDS_SHELL -ErrorAction SilentlyContinue\n"
            + init_line
            + "\n[Console]::Out.Write($env:SHELLWORDS_SHELL)\n"
        )
        path = os.path.join(work, f"init-{selector}.ps1")
        with open(path, "w", encoding="utf-8-sig", newline="\n") as handle:
            handle.write(script)
        command = [shell, "-NoProfile"]
        if os.name == "nt":
            command += ["-ExecutionPolicy", "Bypass"]
        command += ["-File", path]
        env = clean_powershell_env()
        for key in list(env):
            if key.upper() == "SHELLWORDS_SHELL":
                env.pop(key, None)
        completed = subprocess.run(
            command,
            cwd=work,
            env=env,
            capture_output=True,
            timeout=60,
        )
        return (
            completed.returncode,
            completed.stdout.decode("utf-8", "replace").strip(),
            completed.stderr.decode("utf-8", "replace"),
        )
    return 1, "", f"unknown family {family}"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--require",
        default="",
        help="comma-separated selectors to require, or 'all'",
    )
    args = parser.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="backslashreplace")
        except (AttributeError, ValueError):
            pass

    required = {
        item.strip() for item in args.require.split(",") if item.strip()
    }
    if "all" in required:
        required = set(SELECTORS)
    unknown_required = sorted(required - set(SELECTORS))
    if unknown_required:
        print(f"unknown --require selector(s): {', '.join(unknown_required)}", file=sys.stderr)
        return 1

    posix_shells = candidate_shells()
    powershells = powershell_targets()
    fish = find_fish()
    cmd_exe = (
        (shutil.which("cmd.exe") or shutil.which("cmd"))
        if os.name == "nt"
        else None
    )

    targets: dict[str, tuple[str, str, list[str]]] = {}
    for selector in SELECTORS:
        if selector in ("fish", "cmd", "powershell5", "pwsh7", "powershell"):
            continue
        chosen = posix_target(selector, posix_shells)
        if chosen is not None:
            shell, _label = chosen
            targets[selector] = ("posix", shell, posix_shells)
    if fish:
        targets["fish"] = ("fish", fish, [])
    if cmd_exe:
        targets["cmd"] = ("cmd", cmd_exe, [])
    for selector, (exe, _label) in powershells.items():
        targets[selector] = ("powershell", exe, [])

    failures = 0
    work = tempfile.mkdtemp(prefix="shellwords-init-")
    try:
        for selector in SELECTORS:
            if selector not in targets:
                if selector in required:
                    failures += 1
                    print(f"FAIL [init {selector}] required terminal not discovered")
                else:
                    print(f"SKIP [init {selector}] terminal not discovered")
                continue
            family, shell, extra = targets[selector]
            init_line = run_cli("init", "--shell", selector).rstrip("\r\n")
            code, actual, stderr = evaluate_init(
                selector, init_line, (family, shell, extra), work
            )
            if code != 0 or actual != selector:
                failures += 1
                print(
                    f"FAIL [init {selector} via {shell}] rc={code} "
                    f"actual={actual!r} line={init_line!r} stderr={stderr[:200]!r}"
                )
            else:
                print(f"OK   [init {selector} via {shell}]")
    finally:
        shutil.rmtree(work, ignore_errors=True)

    print(f"init verification: {failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
