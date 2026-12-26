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

import argparse
import base64
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shell_oracle_env import clean_shell_env, shell_command, shell_family  # noqa: E402
from verify_against_shell import CORPUS, is_wsl_launcher, quote_with_cli  # noqa: E402

SHELL_NAMES = ["bash", "dash", "zsh", "ksh", "mksh", "sh"]


def msys2_roots() -> list[str]:
    """Discover MSYS2 roots beyond ``MSYS2_ROOT``.

    The verifier is often started with the MSYS2 Python
    (``D:\\msys2\\ucrt64\\bin\\python.exe``) or from a shell that exports
    ``MSYSTEM_PREFIX``. Inferring the root from those locations keeps zsh,
    ksh and mksh in the matrix without requiring manual environment setup.
    """
    roots: list[str] = []

    def add(path: str) -> None:
        if not path:
            return
        root = os.path.normpath(path)
        if os.path.isdir(os.path.join(root, "usr", "bin")) and root not in roots:
            roots.append(root)

    override = os.environ.get("MSYS2_ROOT")
    if override:
        add(override)
    for candidate in (sys.base_prefix, sys.prefix):
        # ...\ucrt64 (or mingw64/clang64/msys) -> parent is the MSYS2 root.
        add(os.path.dirname(os.path.normpath(candidate)))
        add(candidate)
    msystem_prefix = os.environ.get("MSYSTEM_PREFIX")
    if msystem_prefix:
        add(os.path.dirname(os.path.normpath(msystem_prefix)))
    program_files = os.environ.get("ProgramFiles", r"C:\Program Files")
    for candidate in (
        r"C:\msys64",
        r"C:\msys2",
        r"D:\msys64",
        r"D:\msys2",
        os.path.join(program_files, "Git"),
    ):
        add(candidate)
    return roots


def candidate_shells() -> list[str]:
    override = os.environ.get("SHELLWORDS_POSIX_SHELLS")
    candidates: list[str] = []
    if override:
        candidates.extend(path for path in override.split(os.pathsep) if path)
    elif os.name == "nt":
        # Prefer real MSYS/Git/Cygwin runtimes before PATH lookup: `bash` on
        # PATH can be the WSL launcher, which cannot open a Windows temp path.
        program_files = os.environ.get("ProgramFiles", r"C:\Program Files")
        roots: list[str] = []
        for root in msys2_roots():
            roots.append(os.path.join(root, "usr", "bin"))
            roots.append(os.path.join(root, "bin"))
        roots += [
            os.path.join(program_files, "Git", "bin"),
            os.path.join(program_files, "Git", "usr", "bin"),
            r"C:\cygwin64\bin",
        ]
        for root in roots:
            for name in SHELL_NAMES:
                path = os.path.join(root, name + ".exe")
                if os.path.exists(path):
                    candidates.append(path)
        for name in SHELL_NAMES:
            found = shutil.which(name)
            if found and not is_wsl_launcher(found):
                candidates.append(found)
    else:
        for name in SHELL_NAMES:
            found = shutil.which(name)
            if found:
                candidates.append(found)
    unique: list[str] = []
    seen: set[str] = set()
    for path in candidates:
        key = os.path.normcase(os.path.abspath(path))
        if key not in seen:
            seen.add(key)
            unique.append(path)
    return unique


def shell_version(shell: str) -> str:
    """Best-effort first line of ``<shell> --version`` for the report.

    ``dash`` rejects ``--version`` and prints a usage error to stderr, so for
    shells whose name is ``dash`` fall back to an explicit version command and
    report "version unknown" instead of the error text.
    """
    base = os.path.splitext(os.path.basename(shell))[0].lower()
    if shell_family(shell) == "dash":
        try:
            completed = subprocess.run(
                [shell, "-c", "printf '%s' \"${DASH_VERSION:-unknown}\""],
                capture_output=True,
                timeout=20,
            )
        except (OSError, subprocess.TimeoutExpired):
            return "dash (version unknown)"
        text = completed.stdout.decode("utf-8", "replace").strip()
        return "dash " + text if text and text != "unknown" else "dash (version unknown)"
    try:
        completed = subprocess.run(
            [shell, "--version"], capture_output=True, timeout=20
        )
    except (OSError, subprocess.TimeoutExpired):
        return "unknown"
    if completed.returncode != 0:
        # ksh/mksh do not implement `--version`; ask the shell for its own
        # version variable. Query each variable in a separate invocation:
        # mksh rejects `${.sh.version}` at parse time even when KSH_VERSION is
        # set, while ksh93 exposes `.sh.version` instead of KSH_VERSION.
        for expression in ("${KSH_VERSION:-}", "${.sh.version:-}"):
            try:
                # `echo` is a builtin in ksh/mksh; `printf` can be external
                # when the caller's PATH has not been extended yet.
                fallback = subprocess.run(
                    [shell, "-c", 'echo "' + expression + '"'],
                    capture_output=True,
                    timeout=20,
                )
            except (OSError, subprocess.TimeoutExpired):
                continue
            fallback_text = fallback.stdout.decode("utf-8", "replace").strip()
            if (
                fallback.returncode == 0
                and fallback_text
                and fallback_text != "unknown"
            ):
                return f"{base}: {fallback_text.splitlines()[0]}"
        return f"{base} (version unknown)"
    text = (completed.stdout or completed.stderr).decode("utf-8", "replace")
    return text.strip().splitlines()[0] if text.strip() else "unknown"


def missing_required_shells(
    shells: list[str], required: list[str]
) -> list[str]:
    """Names in ``required`` that no discovered shell executable satisfies."""
    missing: list[str] = []
    for name in required:
        wanted = name.lower()
        found = False
        for shell in shells:
            base = os.path.splitext(os.path.basename(shell))[0].lower()
            if (
                shell_family(shell) == wanted
                or base == wanted
                or base.startswith(wanted + "-")
            ):
                found = True
                break
        if not found:
            missing.append(name)
    return missing


def shell_environment(shell: str, all_shells: list[str]) -> dict[str, str]:
    """Give each shell its own toolchain directory first.

    MSYS2 and Git for Windows ship different ``printf``/``base64``/``tr``
    builds; mixing their PATH entries can shadow a shell's own tools (mksh in
    particular resolves external ``printf``).
    """
    # Do not let the developer's startup files or exported shell options alter
    # the oracle. Bash reads BASH_ENV for non-interactive scripts, and zsh
    # reads .zshenv unless -f is passed; shell_command() also passes the
    # appropriate no-profile flags.
    env = clean_shell_env()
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
    # MSYS shells rewrite POSIX-looking arguments when launching native
    # Windows programs (for example /tmp/foo -> C:/Users/.../Temp/foo). The
    # oracle compares literal argv, so disable conversion for every MSYS-based
    # shell and clear the opposite override.
    env["MSYS2_ARG_CONV_EXCL"] = "*"
    env.pop("MSYS_NO_PATHCONV", None)
    return env


def roundtrip(
    shell: str, quoted: str, env: dict[str, str], setup: str = ""
) -> tuple[int, bytes, str]:
    script = tempfile.NamedTemporaryFile(
        "w", suffix=".sh", delete=False, encoding="utf-8", newline="\n"
    )
    try:
        script.write(
            "#!/bin/sh\n"
            + setup
            + "set -- " + quoted + "\n"
            "if [ \"$#\" -ne 1 ]; then echo \"ARGC=$#\" >&2; exit 3; fi\n"
            "printf %s \"$1\" | base64 | tr -d '\\n'\n"
        )
        script.close()
        try:
            completed = subprocess.run(
                shell_command(shell, script.name),
                capture_output=True,
                env=env,
                timeout=60,
            )
        except subprocess.TimeoutExpired:
            return 1, b"", "shell timed out after 60s"
        except OSError as error:
            return 1, b"", f"cannot run shell: {error}"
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


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Verify POSIX quoting across installed shells."
    )
    parser.add_argument(
        "--require",
        default="",
        help="comma-separated shell names that must be discovered (e.g. bash,zsh)",
    )
    args = parser.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="backslashreplace")
        except (AttributeError, ValueError):
            pass
    shells = candidate_shells()
    required = [name.strip().lower() for name in args.require.split(",") if name.strip()]
    missing = missing_required_shells(shells, required)
    if missing:
        print(
            f"required POSIX shell(s) not found: {', '.join(missing)} "
            "(set SHELLWORDS_POSIX_SHELLS or MSYS2_ROOT)",
            file=sys.stderr,
        )
        return 1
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
        base = os.path.splitext(os.path.basename(shell))[0].lower()
        family = shell_family(shell)
        modes = [("", "")]
        if family == "zsh":
            # MAGIC_EQUAL_SUBST is commonly enabled by user zsh configuration;
            # a==ls must still arrive as one unchanged argument.
            modes.append((" [MAGIC_EQUAL_SUBST]", "setopt MAGIC_EQUAL_SUBST\n"))
        for suffix, setup in modes:
            failures: list[tuple[str, str, bytes, str]] = []
            for value, quoted in zip(CORPUS, quoted_values):
                code, actual, stderr = roundtrip(shell, quoted, env, setup)
                if code != 0 or actual != value.encode("utf-8"):
                    failures.append((value, quoted, actual, stderr))
            total_failures += len(failures)
            print(
                f"{shell} [{shell_version(shell)}]{suffix}: "
                f"{len(CORPUS)} values, {len(failures)} mismatch(es)"
            )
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
