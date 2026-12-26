#!/usr/bin/env python3
"""Verify Command rendering (program position, redirects, PowerShell native).

Unlike ``verify_against_shell.py`` (which checks the single-value quote
primitives), this script executes the output of the CLI ``render`` subcommand
in real shells and checks the argv / files they produce:

* POSIX shells: bash, dash, zsh, ksh/mksh, Git Bash/MSYS shells
* Windows ``cmd.exe`` (direct, batch percent/`!`, and redirection) and
  PowerShell 5.1 / PowerShell 7+ when available
* program-position reserved names (``if``, zsh ``repeat``, ``A=1``, cmd ``@foo``)
* wildcard-like PowerShell redirect paths (``a[b].txt`` must stay literal)
* ``Command::render_powershell_native`` on both Windows PowerShell 5.1 and
  PowerShell 7+ (arguments containing ``%``, newline, NUL or exactly ``--%``
  are documented platform limitations and are skipped here)
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shell_oracle_env import clean_powershell_env  # noqa: E402
from verify_against_shell import CORPUS, powershell_probe_definition, run_cli  # noqa: E402
from verify_posix_shells import (  # noqa: E402
    candidate_shells,
    shell_command,
    shell_environment,
)


def run_cli_raw(args: list[str]) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(
            ["moon", "run", "cmd/main", "--", *args],
            cwd=ROOT,
            capture_output=True,
            timeout=120,
        )
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(
            ["moon"], 124, b"", b"moon run cmd/main timed out after 120s"
        )
    except OSError as error:
        return subprocess.CompletedProcess(
            ["moon"], 127, b"", f"cannot run moon: {error}".encode()
        )


def render_with_cli(
    shell: str,
    values: list[str],
    *,
    native: bool = False,
    batch: bool = False,
    redirect: str | None = None,
) -> str:
    args = ["render", "--shell", shell]
    if native:
        args.append("--native")
    if batch:
        args.append("--batch")
    if redirect is not None:
        args.extend(["--redirect", redirect])
    args.extend(["--", *values])
    return run_cli(*args).rstrip("\r\n")


def safe_values() -> list[str]:
    return [
        value
        for value in CORPUS
        if "%" not in value
        and value != "--%"
        and "\n" not in value
        and "\r" not in value
        and "\x00" not in value
    ]


def posix_render_values() -> list[str]:
    """Values safe for all POSIX render paths (only NUL is excluded).

    ``%`` and newlines are ordinary characters in POSIX quoting; excluding
    them from the generic corpus would hide POSIX regressions even though the
    cmd/PowerShell native paths cannot carry them.
    """
    return [value for value in CORPUS if "\x00" not in value]


def powershell_executables() -> list[tuple[str, str]]:
    """Discover PowerShell on every OS (PS 5.1 only exists on Windows)."""
    result: list[tuple[str, str]] = []
    seen: set[str] = set()

    def add(label: str, path: str) -> None:
        if not path or not os.path.exists(path):
            return
        key = os.path.normcase(os.path.abspath(path))
        if key in seen:
            return
        seen.add(key)
        result.append((label, path))

    if os.name == "nt":
        add(
            "Windows PowerShell 5.1",
            os.path.join(
                os.environ.get("SystemRoot", r"C:\Windows"),
                "System32",
                "WindowsPowerShell",
                "v1.0",
                "powershell.exe",
            ),
        )
    pwsh = shutil.which("pwsh")
    if pwsh:
        add("pwsh 7+", pwsh)
    return result


def powershell_version(ps_exe: str) -> tuple[int, int] | None:
    """Return (major, minor) for a PowerShell executable, or None."""
    try:
        completed = subprocess.run(
            [
                ps_exe,
                "-NoProfile",
                "-Command",
                "$PSVersionTable.PSVersion.Major.ToString() + '.' + $PSVersionTable.PSVersion.Minor.ToString()",
            ],
            capture_output=True,
            env=clean_powershell_env(),
            timeout=60,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if completed.returncode != 0:
        return None
    try:
        major, minor = completed.stdout.decode("ascii", "replace").strip().split(".", 1)
        return int(major), int(minor)
    except ValueError:
        return None


def native_argument_modes(ps_exe: str) -> list[tuple[str, str | None]]:
    """PowerShell native-passing modes exercised for one executable.

    The library switches branches at PowerShell 7.3. On 7.3+ we exercise the
    environment default, `Legacy` and `Standard`; older PowerShell uses the
    legacy stop-parsing branch only and has no preference variable.
    """
    version = powershell_version(ps_exe)
    if version and version >= (7, 3):
        return [
            ("default", None),
            ("Legacy", "Legacy"),
            ("Standard", "Standard"),
        ]
    return [("default", None)]


def write_temp(suffix: str, content: str, encoding: str = "utf-8") -> str:
    handle = tempfile.NamedTemporaryFile(
        "w", suffix=suffix, delete=False, encoding=encoding, newline="\n"
    )
    try:
        handle.write(content)
    finally:
        handle.close()
    return handle.name


def run_ps(
    ps_exe: str,
    script_body: str,
    env: dict[str, str],
    native_passing: str | None = None,
    cwd: str | None = None,
) -> subprocess.CompletedProcess:
    prefix = ""
    if native_passing:
        prefix = f"$PSNativeCommandArgumentPassing = '{native_passing}'\n"
    path = write_temp(".ps1", prefix + script_body, encoding="utf-8-sig")
    command = [ps_exe, "-NoProfile"]
    if os.name == "nt":
        command.extend(["-ExecutionPolicy", "Bypass"])
    command.extend(["-File", path])
    try:
        try:
            return subprocess.run(
                command,
                capture_output=True,
                env=clean_powershell_env(env),
                cwd=cwd,
                timeout=120,
            )
        except subprocess.TimeoutExpired:
            return subprocess.CompletedProcess(
                command, 124, b"", b"PowerShell timed out after 120s"
            )
    finally:
        os.unlink(path)


def run_posix(shell: str, body: str, env: dict[str, str], cwd: str) -> subprocess.CompletedProcess:
    path = write_temp(".sh", "#!/bin/sh\n" + body + "\n")
    try:
        try:
            return subprocess.run(
                shell_command(shell, path),
                capture_output=True,
                env=env,
                cwd=cwd,
                timeout=120,
            )
        except subprocess.TimeoutExpired:
            return subprocess.CompletedProcess(
                [shell], 124, b"", b"POSIX shell timed out after 120s"
            )
    finally:
        os.unlink(path)


def run_cmd(line: str, cwd: str, env: dict[str, str]) -> subprocess.CompletedProcess:
    # Run a short, relative batch filename from cwd. Passing the system temp
    # path to cmd.exe breaks when TMP/TEMP contains spaces, `&` or non-ASCII
    # characters; the working directory itself is not re-parsed by cmd.
    path = os.path.join(cwd, "__shellwords_case.bat")
    with open(path, "w", encoding="utf-8", newline="") as handle:
        handle.write("@echo off\r\nchcp 65001 >nul\r\n" + line + "\r\n")
    try:
        try:
            return subprocess.run(
                ["cmd.exe", "/d", "/c", "__shellwords_case.bat"],
                capture_output=True,
                cwd=cwd,
                env=env,
                timeout=120,
            )
        except subprocess.TimeoutExpired:
            return subprocess.CompletedProcess(
                ["cmd.exe"], 124, b"", b"cmd.exe timed out after 120s"
            )
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass


def run_cmd_direct(
    line: str, cwd: str, env: dict[str, str]
) -> subprocess.CompletedProcess:
    command_line = 'cmd.exe /d /c "' + line + '"'
    try:
        return subprocess.run(
            command_line,
            capture_output=True,
            cwd=cwd,
            env=env,
            timeout=120,
        )
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(
            ["cmd.exe"], 124, b"", b"cmd.exe timed out after 120s"
        )


def write_dump(directory: str) -> str:
    path = os.path.join(directory, "dump.py")
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(
            "import json, sys\n"
            "print(json.dumps(sys.argv[1:]))\n"
        )
    return path


def ps_quote(value: str) -> str:
    # PowerShell treats ASCII ' and U+2018..U+201B as single-quote delimiters.
    return "'" + "".join(
        ch + ch if ch in "'\u2018\u2019\u201a\u201b" else ch for ch in value
    ) + "'"


def read_text_auto(path: str) -> str:
    with open(path, "rb") as handle:
        data = handle.read()
    if data.startswith((b"\xff\xfe", b"\xfe\xff")):
        return data.decode("utf-16")
    if data.startswith(b"\xef\xbb\xbf"):
        return data.decode("utf-8-sig")
    return data.decode("utf-8")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Verify command rendering against real shells."
    )
    parser.add_argument(
        "--require-posix",
        action="store_true",
        help="fail when no POSIX shell can be discovered",
    )
    parser.add_argument(
        "--require-pwsh",
        action="store_true",
        help="fail when PowerShell 7+ (pwsh) is not discovered",
    )
    parser.add_argument(
        "--require-powershell5",
        action="store_true",
        help="fail when Windows PowerShell 5.1 is not discovered",
    )
    parser.add_argument(
        "--require-cmd",
        action="store_true",
        help="fail when the cmd.exe checks cannot run (non-Windows host)",
    )
    parser.add_argument(
        "--allow-skip",
        action="store_true",
        help="allow cmd.exe checks to be skipped on non-Windows hosts",
    )
    args = parser.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="backslashreplace")
        except (AttributeError, ValueError):
            pass

    # Temporary artifacts are created only after every early-return dependency
    # check below, so a `--require-*` failure cannot leak a temp directory.
    values = safe_values()
    # Language-level PowerShell quoting has no native-marshaling restrictions:
    # newlines, `%`, `--%` and every other non-NUL corpus value must bind as a
    # plain [string]. Native tests keep using the narrower safe subset above.
    language_values = [value for value in posix_render_values() if "\x00" not in value]
    language_values.append("--%")
    posix_shells = candidate_shells()
    powershells = powershell_executables()
    if args.require_posix and not posix_shells:
        print("required POSIX shells were not discovered", file=sys.stderr)
        return 1
    if args.require_cmd and os.name != "nt":
        print("required cmd.exe is only available on Windows", file=sys.stderr)
        return 1
    if os.name != "nt" and not args.allow_skip and not args.require_cmd:
        print(
            "cmd.exe checks are Windows-only; pass --allow-skip to skip them "
            "explicitly or --require-cmd to make this a failure",
            file=sys.stderr,
        )
        return 1
    if args.require_pwsh and not any(
        label.startswith("pwsh") for label, _ in powershells
    ):
        print("required PowerShell 7+ (pwsh) was not discovered", file=sys.stderr)
        return 1
    if args.require_powershell5 and not any(
        label.startswith("Windows PowerShell 5.1") for label, _ in powershells
    ):
        print(
            "required Windows PowerShell 5.1 (powershell.exe) was not discovered",
            file=sys.stderr,
        )
        return 1
    print("POSIX shells: " + (", ".join(posix_shells) or "(none)"))
    print(
        "PowerShell: "
        + (
            ", ".join(f"{label} [{exe}]" for label, exe in powershells)
            or "(none)"
        )
    )
    # POSIX shells on Windows cannot execute a raw `C:\...\python.exe` string;
    # resolve `python` through PATH as a real POSIX user would.
    posix_program = sys.executable if os.name != "nt" else "python"
    failures = 0

    def fail(label: str, detail: str) -> None:
        nonlocal failures
        failures += 1
        print(f"FAIL [{label}] {detail}")

    def check_json_stdout(label: str, completed: subprocess.CompletedProcess, expected: list[str]) -> None:
        try:
            actual = json.loads(completed.stdout.decode("utf-8").strip())
        except (ValueError, UnicodeDecodeError) as error:
            fail(label, f"invalid JSON (rc={completed.returncode}): {error}; stderr={completed.stderr[:200]!r}")
            return
        if completed.returncode != 0 or actual != expected:
            fail(label, f"expected={expected!r} actual={actual!r} rc={completed.returncode}")
        else:
            print(f"OK   [{label}]")

    work = tempfile.mkdtemp(prefix="shellwords-render-")
    try:
        # The dump script is written inside the guarded block so a setup
        # failure still removes the temp directory.
        dump = write_dump(work)
        # 1. Command::render(Posix) across every available POSIX shell.
        if posix_shells:
            # POSIX renderer must carry `%`, `--%` and newline values too:
            # they are ordinary data in POSIX quoting. Only command-line
            # length or the chosen shell can reject them, not quoting rules.
            posix_values = posix_render_values()
            command = [posix_program, dump, *posix_values]
            rendered = render_with_cli("posix", command)
            for shell in posix_shells:
                env = shell_environment(shell, posix_shells)
                completed = run_posix(shell, rendered, env, work)
                check_json_stdout(f"render posix via {shell}", completed, posix_values)
        else:
            print("SKIP [render posix] no POSIX shells found")

        # 2. Command::render(Cmd) via a batch file.
        if os.name == "nt":
            command = [sys.executable, dump, *values]
            rendered = render_with_cli("cmd", command)
            completed = run_cmd_direct(rendered, work, os.environ.copy())
            check_json_stdout("render cmd via cmd.exe", completed, values)

            # 2b. Batch-file renderer: percent signs and `!` with delayed
            #     expansion disabled must survive as literal data.
            batch_values = [
                "a%b",
                "%1",
                "%*",
                "%0",
                "%%",
                "%1a",
                "a!b",
                "!PATH!",
                "%PATH%",
                'a"%1"b',
                "a b%",
                "x&y%",
                "中文%1",
            ]
            rendered = render_with_cli(
                "cmd", [sys.executable, dump, *batch_values], batch=True
            )
            batch_script = (
                "@echo off\r\n"
                "chcp 65001 >nul\r\n"
                "setlocal DisableDelayedExpansion\r\n"
                + rendered
                + "\r\n"
            )
            batch_path = os.path.join(work, "__shellwords_batch.bat")
            with open(batch_path, "w", encoding="utf-8", newline="") as handle:
                handle.write(batch_script)
            try:
                try:
                    completed = subprocess.run(
                        ["cmd.exe", "/d", "/c", "__shellwords_batch.bat"],
                        capture_output=True,
                        cwd=work,
                        env=os.environ.copy(),
                        timeout=120,
                    )
                except subprocess.TimeoutExpired:
                    completed = subprocess.CompletedProcess(
                        ["cmd.exe"], 124, b"", b"cmd.exe timed out after 120s"
                    )
            finally:
                try:
                    os.unlink(batch_path)
                except OSError:
                    pass
            check_json_stdout("render cmd batch via cmd.exe", completed, batch_values)
        else:
            print("SKIP [render cmd] Windows only"
                  + (" (allowed by --allow-skip)" if args.allow_skip else ""))

        # 3. Command::render(PowerShell) language-level quoting via a function
        #    probe, so Windows PowerShell 5.1 native marshaling is not involved.
        if not powershells:
            print("SKIP [PowerShell checks] no powershell.exe/pwsh found")
        ps_probe = powershell_probe_definition("__shellwords_render_probe")
        ps_language_line = render_with_cli(
            "powershell", ["__shellwords_render_probe", *language_values]
        )
        for label, ps_exe in powershells:
            completed = run_ps(ps_exe, ps_probe + ps_language_line + "\n", os.environ.copy())
            lines = completed.stdout.decode("ascii", "replace").splitlines()
            if not lines or not lines[0].startswith("COUNT="):
                fail(f"render powershell language via {label}", f"rc={completed.returncode} stdout={completed.stdout[:200]!r} stderr={completed.stderr[:200]!r}")
                continue
            count = int(lines[0].split("=", 1)[1])
            actual: list[str] = []
            ok = True
            for line in lines[1:]:
                if line.startswith("TYPE="):
                    fail(f"render powershell language via {label}", f"non-string bound: {line}")
                    ok = False
                    break
                actual.append(base64.b64decode(line).decode("utf-8"))
            if ok:
                if len(actual) != count or actual != language_values:
                    fail(
                        f"render powershell language via {label}",
                        f"count={count} actual={actual!r} expected={language_values!r}",
                    )
                else:
                    print(f"OK   [render powershell language via {label}]")

        # 3b. Runtime PATHEXT guard semantics in language mode: the guard is
        #     dot-sourced so a stateful cmdlet keeps the caller's scope, the
        #     temporary resolver variable does not leak, and pipeline input is
        #     forwarded through a guarded (dot-sourced) invocation.
        language_guard_line = render_with_cli(
            "powershell", ["Set-Variable", "sw_guard_scope", "a=b"]
        )
        stdin_dump = os.path.join(work, "stdin_dump.py")
        with open(stdin_dump, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(
                "import json, sys\n"
                "raw = sys.stdin.buffer.read()\n"
                "text = raw.decode('utf-8-sig', errors='replace')\n"
                "print(json.dumps({'argv': sys.argv[1:], 'stdin': text}))\n"
            )
        language_pipe_line = render_with_cli(
            "powershell", [sys.executable, stdin_dump, "a=b"]
        )
        for label, ps_exe in powershells:
            if not language_guard_line.startswith(". { if (& {"):
                fail(
                    f"render powershell guard scope via {label}",
                    f"unexpected renderer shape: {language_guard_line[:160]!r}",
                )
            else:
                guard_script = (
                    "Set-Variable -Name sw_guard_scope -Value ''\n"
                    + language_guard_line
                    + "\n"
                    "if ($sw_guard_scope -ne 'a=b') { [Console]::Error.WriteLine('GUARD_SCOPE_LOST'); exit 4 }\n"
                    "if (Test-Path variable:__sw_c) { [Console]::Error.WriteLine('GUARD_VAR_LEAK'); exit 5 }\n"
                    "[Console]::Out.WriteLine('GUARD_SCOPE_OK')\n"
                )
                completed = run_ps(ps_exe, guard_script, os.environ.copy(), cwd=work)
                if completed.returncode != 0 or b"GUARD_SCOPE_OK" not in completed.stdout:
                    fail(
                        f"render powershell guard scope via {label}",
                        f"rc={completed.returncode} stdout={completed.stdout[:200]!r} "
                        f"stderr={completed.stderr[:300]!r}",
                    )
                else:
                    print(f"OK   [render powershell guard scope via {label}]")
            # Windows PowerShell 5.1 uses `$OutputEncoding` when piping to a
            # native process and otherwise prepends a UTF-8 BOM (or transcodes
            # with the ANSI code page). Set a BOM-less UTF-8 pipe encoder so the
            # test isolates the renderer's pipeline forwarding from host setup.
            pipe_script = (
                "$OutputEncoding = New-Object System.Text.UTF8Encoding($false)\n"
                "'piped-argv' | "
                + language_pipe_line
                + "\n"
            )
            completed = run_ps(ps_exe, pipe_script, os.environ.copy(), cwd=work)
            try:
                pipe_actual = json.loads(completed.stdout.decode("utf-8").strip())
            except (ValueError, UnicodeDecodeError):
                pipe_actual = None
            pipe_stdin = (
                pipe_actual.get("stdin", "").lstrip("\ufeff").strip()
                if isinstance(pipe_actual, dict)
                else ""
            )
            if (
                completed.returncode != 0
                or not isinstance(pipe_actual, dict)
                or pipe_actual.get("argv") != ["a=b"]
                or pipe_stdin != "piped-argv"
            ):
                fail(
                    f"render powershell guard pipeline via {label}",
                    f"rc={completed.returncode} actual={pipe_actual!r} "
                    f"stdout={completed.stdout[:200]!r} stderr={completed.stderr[:300]!r}",
                )
            else:
                print(f"OK   [render powershell guard pipeline via {label}]")

        # 4. Command::render_powershell_native on PS5.1 and pwsh 7+.
        #    Smart quotes are outside the native portability contract (checked
        #    render and CLI reject them), so exclude them here.
        smart_quote_chars = "\u2018\u2019\u201a\u201b\u201c\u201d\u201e"
        native_values = [
            value
            for value in values
            if not any(char in value for char in smart_quote_chars)
        ]
        # First the pipe-free subset (standard CRT encoding in the legacy
        # branch), then the full set including pipes (doubled-quote branch).
        standard_values = [value for value in native_values if "|" not in value]
        if standard_values:
            standard_line = render_with_cli(
                "powershell", [sys.executable, dump, *standard_values], native=True
            )
            for label, ps_exe in powershells:
                for mode_label, preference in native_argument_modes(ps_exe):
                    completed = run_ps(
                        ps_exe,
                        standard_line + "\n",
                        os.environ.copy(),
                        native_passing=preference,
                    )
                    check_json_stdout(
                        f"render powershell native standard via {label} [{mode_label}]",
                        completed,
                        standard_values,
                    )
        native_line = render_with_cli("powershell", [sys.executable, dump, *native_values], native=True)
        for label, ps_exe in powershells:
            for mode_label, preference in native_argument_modes(ps_exe):
                completed = run_ps(
                    ps_exe,
                    native_line + "\n",
                    os.environ.copy(),
                    native_passing=preference,
                )
                check_json_stdout(
                    f"render powershell native via {label} [{mode_label}]",
                    completed,
                    native_values,
                )

        # 4a. PowerShell -> cmd-reparsed targets: `.cmd`/`.bat` and cmd.exe.
        # cmd.exe re-parses the command line PowerShell hands it, so arguments
        # need a cmd layer; PowerShell 7.3+ must use the Windows argument
        # passer instead of Standard. Use a marker-only wrapper (no `%*`
        # forwarding) for injection and a fixed first-argument wrapper for
        # exact argv, so batch `%*` limitations cannot mask or fake failures.
        if os.name == "nt":
            marker_wrapper = os.path.join(work, "marker-wrapper.cmd")
            with open(marker_wrapper, "w", encoding="utf-8", newline="") as handle:
                handle.write(
                    "@echo off\r\nchcp 65001 >nul\r\necho WRAPPER_RAN\r\n"
                )
            argv_wrapper = os.path.join(work, "argv-wrapper.cmd")
            with open(argv_wrapper, "w", encoding="utf-8", newline="") as handle:
                handle.write(
                    "@echo off\r\nchcp 65001 >nul\r\n"
                    + subprocess.list2cmdline([sys.executable])
                    + ' "dump.py" %1\r\n'
                )
            pwned = os.path.join(work, "pwned.txt")
            injection_payloads = [
                "x&echo.>pwned.txt",
                "x|echo.>pwned.txt",
                "x>pwned.txt",
                "x^&echo.>pwned.txt",
                'x"&echo.>pwned.txt',
                "a&&echo.>pwned.txt",
                "a||echo.>pwned.txt",
                "a(b)",
                "a%PATH%b",
                "--%",
                "a\u201cb",
            ]
            argv_values = [
                "", "a b", "x&y", "x|y", "x<y", "x>y", "x^y", "a(b)",
                "a=b", "a,b", "a;b", "%PATH%", "a!b", "中文", "a\\b", "--%",
            ]
            for label, ps_exe in powershells:
                for mode_label, preference in native_argument_modes(ps_exe):
                    for mode_name, native in [("language", False), ("native", True)]:
                        # Injection: each payload must leave no pwned file and
                        # still execute the wrapper once.
                        bad_payload = None
                        for payload in injection_payloads:
                            if os.path.exists(pwned):
                                os.unlink(pwned)
                            rendered = render_with_cli(
                                "powershell", [marker_wrapper, payload], native=native
                            )
                            completed = run_ps(
                                ps_exe,
                                rendered + "\n",
                                os.environ.copy(),
                                native_passing=preference,
                                cwd=work,
                            )
                            if (
                                os.path.exists(pwned)
                                or completed.returncode != 0
                                or b"WRAPPER_RAN" not in completed.stdout
                            ):
                                bad_payload = (
                                    f"payload={payload!r} rendered={rendered!r} "
                                    f"rc={completed.returncode} pwned={os.path.exists(pwned)} "
                                    f"stdout={completed.stdout[:120]!r} stderr={completed.stderr[:200]!r}"
                                )
                                break
                        if bad_payload is None:
                            print(
                                f"OK   [render powershell {mode_name} .cmd injection via {label} [{mode_label}]]"
                            )
                        else:
                            fail(
                                f"render powershell {mode_name} .cmd injection via {label} [{mode_label}]",
                                bad_payload,
                            )
                        # Exact argv for values that the fixed wrapper can
                        # forward without batch `%*`/trailing-quote ambiguity.
                        bad_argv = None
                        for value in argv_values:
                            rendered = render_with_cli(
                                "powershell", [argv_wrapper, value], native=native
                            )
                            completed = run_ps(
                                ps_exe,
                                rendered + "\n",
                                os.environ.copy(),
                                native_passing=preference,
                                cwd=work,
                            )
                            try:
                                actual = json.loads(
                                    completed.stdout.decode("utf-8").strip()
                                )
                            except (ValueError, UnicodeDecodeError):
                                actual = None
                            if completed.returncode != 0 or actual != [value]:
                                bad_argv = (
                                    f"value={value!r} rendered={rendered!r} "
                                    f"actual={actual!r} rc={completed.returncode} "
                                    f"stderr={completed.stderr[:200]!r}"
                                )
                                break
                        if bad_argv is None:
                            print(
                                f"OK   [render powershell {mode_name} .cmd argv via {label} [{mode_label}]]"
                            )
                        else:
                            fail(
                                f"render powershell {mode_name} .cmd argv via {label} [{mode_label}]",
                                bad_argv,
                            )
                        # cmd.exe target injection: `&`/`>` in the last argument
                        # must stay an argument to echo, not create pwned.txt.
                        if os.path.exists(pwned):
                            os.unlink(pwned)
                        rendered = render_with_cli(
                            "powershell",
                            ["cmd.exe", "/d", "/c", "echo", "x&echo.>pwned.txt"],
                            native=native,
                        )
                        completed = run_ps(
                            ps_exe,
                            rendered + "\n",
                            os.environ.copy(),
                            native_passing=preference,
                            cwd=work,
                        )
                        if (
                            os.path.exists(pwned)
                            or completed.returncode != 0
                            or b"x&echo.>pwned.txt" not in completed.stdout
                        ):
                            fail(
                                f"render powershell {mode_name} cmd.exe target via {label} [{mode_label}]",
                                f"rendered={rendered!r} rc={completed.returncode} "
                                f"pwned={os.path.exists(pwned)} stdout={completed.stdout[:160]!r} "
                                f"stderr={completed.stderr[:200]!r}",
                            )
                        else:
                            print(
                                f"OK   [render powershell {mode_name} cmd.exe target via {label} [{mode_label}]]"
                            )
            # PATHEXT-resolved batch targets: a bare or relative program name
            # with no `.cmd` extension can still resolve to a .cmd file. The
            # runtime guard must detect it and apply the cmd-safe argument layer.
            pathext_wrapper = os.path.join(work, "pathext-marker.cmd")
            with open(pathext_wrapper, "w", encoding="utf-8", newline="") as handle:
                handle.write("@echo off\r\nchcp 65001 >nul\r\necho WRAPPER_RAN\r\n")
            pathext_env = os.environ.copy()
            pathext_env["PATH"] = work + os.pathsep + pathext_env.get("PATH", "")
            for program in ("pathext-marker", ".\\pathext-marker"):
                for native in (False, True):
                    mode_name = "native" if native else "language"
                    rendered = render_with_cli(
                        "powershell",
                        [program, "x&echo.>pwned.txt"],
                        native=native,
                    )
                    for label, ps_exe in powershells:
                        for mode_label, preference in native_argument_modes(ps_exe):
                            if os.path.exists(pwned):
                                os.unlink(pwned)
                            completed = run_ps(
                                ps_exe,
                                rendered + "\n",
                                pathext_env,
                                native_passing=preference,
                                cwd=work,
                            )
                            if (
                                os.path.exists(pwned)
                                or completed.returncode != 0
                                or b"WRAPPER_RAN" not in completed.stdout
                            ):
                                fail(
                                    f"render powershell {mode_name} PATHEXT .cmd via {label} [{mode_label}]",
                                    f"program={program!r} rendered={rendered!r} "
                                    f"rc={completed.returncode} pwned={os.path.exists(pwned)} "
                                    f"stdout={completed.stdout[:120]!r} stderr={completed.stderr[:200]!r}",
                                )
                            else:
                                print(
                                    f"OK   [render powershell {mode_name} PATHEXT .cmd via {label} [{mode_label}]]"
                                )

            # PATHEXT -> .cmd exact argv, including cmd.exe token delimiters
            # (`;`, `,`, `=`) and flags such as `--flag=value`, plus fail-closed
            # line-separator handling and redirect suppression in the cmd branch.
            pathext_argv_wrapper = os.path.join(work, "pathext-argv.cmd")
            with open(pathext_argv_wrapper, "w", encoding="utf-8", newline="") as handle:
                handle.write(
                    "@echo off\r\nchcp 65001 >nul\r\n"
                    + subprocess.list2cmdline([sys.executable])
                    + ' "dump.py" %1\r\n'
                )
            for label, ps_exe in powershells:
                for mode_label, preference in native_argument_modes(ps_exe):
                    for mode_name, native in [("language", False), ("native", True)]:
                        pathext_values = [
                            value
                            for value in argv_values
                            if not (native and ("%" in value or value == "--%"))
                        ]
                        commands = [
                            render_with_cli(
                                "powershell",
                                [".\\pathext-argv", value],
                                native=native,
                            )
                            for value in pathext_values
                        ]
                        completed = run_ps(
                            ps_exe,
                            "\n".join(commands) + "\n",
                            pathext_env,
                            native_passing=preference,
                            cwd=work,
                        )
                        output_lines = completed.stdout.decode(
                            "utf-8", "replace"
                        ).splitlines()
                        actual_values: list[object] = []
                        parse_ok = len(output_lines) == len(pathext_values)
                        if parse_ok:
                            for output_line in output_lines:
                                try:
                                    parsed = json.loads(output_line)
                                except ValueError:
                                    parse_ok = False
                                    break
                                if not isinstance(parsed, list) or len(parsed) != 1:
                                    parse_ok = False
                                    break
                                actual_values.append(parsed[0])
                        expected_values: list[object] = pathext_values
                        if (
                            completed.returncode != 0
                            or not parse_ok
                            or actual_values != expected_values
                        ):
                            fail(
                                f"render powershell {mode_name} PATHEXT .cmd argv via {label} [{mode_label}]",
                                f"rc={completed.returncode} parse_ok={parse_ok} "
                                f"actual={actual_values!r} expected={expected_values!r} "
                                f"stdout={completed.stdout[:500]!r} stderr={completed.stderr[:300]!r}",
                            )
                        else:
                            print(
                                f"OK   [render powershell {mode_name} PATHEXT .cmd argv via {label} [{mode_label}]]"
                            )

            # Language-mode runtime guard must fail closed for a PATHEXT `.cmd`
            # target whose argument contains a line separator, and must not write
            # either the marker file or the requested redirection.
            for label, ps_exe in powershells:
                for mode_label, preference in native_argument_modes(ps_exe):
                    rendered = render_with_cli(
                        "powershell",
                        [".\\pathext-argv", "x\r\necho.>pwned.txt"],
                        redirect="guard-out.txt",
                    )
                    for stale in ("pwned.txt", "guard-out.txt"):
                        stale_path = os.path.join(work, stale)
                        if os.path.exists(stale_path):
                            os.unlink(stale_path)
                    completed = run_ps(
                        ps_exe,
                        rendered + "\n",
                        pathext_env,
                        native_passing=preference,
                        cwd=work,
                    )
                    if (
                        completed.returncode != 0
                        or os.path.exists(pwned)
                        or os.path.exists(os.path.join(work, "guard-out.txt"))
                        or b"shellwords: CR/LF is not representable" not in completed.stdout
                    ):
                        fail(
                            f"render powershell PATHEXT .cmd newline guard via {label} [{mode_label}]",
                            f"rendered={rendered[:300]!r} rc={completed.returncode} "
                            f"stdout={completed.stdout[:300]!r} stderr={completed.stderr[:300]!r}",
                        )
                    else:
                        print(
                            f"OK   [render powershell PATHEXT .cmd newline guard via {label} [{mode_label}]]"
                        )

            # Trailing-whitespace cmd.exe names and aliases resolving to cmd.exe
            # used to bypass both static classification and the runtime guard.
            for label, ps_exe in powershells:
                for mode_label, preference in native_argument_modes(ps_exe):
                    for mode_name, native in [("language", False), ("native", True)]:
                        if os.path.exists(pwned):
                            os.unlink(pwned)
                        commands = [
                            render_with_cli(
                                "powershell",
                                [program, "/d", "/c", "echo", "x&echo.>pwned.txt"],
                                native=native,
                            )
                            for program in ("cmd.exe ", "cmd ", "cmd.exe\u00a0")
                        ]
                        alias_line = render_with_cli(
                            "powershell",
                            ["sw_mycmd", "/d", "/c", "echo", "x&echo.>pwned.txt"],
                            native=native,
                        )
                        script = (
                            "Set-Alias sw_mycmd cmd.exe\n"
                            + "\n".join(commands + [alias_line])
                            + "\n"
                        )
                        completed = run_ps(
                            ps_exe,
                            script,
                            os.environ.copy(),
                            native_passing=preference,
                            cwd=work,
                        )
                        if (
                            completed.returncode != 0
                            or os.path.exists(pwned)
                            or completed.stdout.count(b"x&echo.>pwned.txt") < 4
                        ):
                            fail(
                                f"render powershell {mode_name} trailing-space/alias cmd target via {label} [{mode_label}]",
                                f"rc={completed.returncode} pwned={os.path.exists(pwned)} "
                                f"stdout={completed.stdout[:400]!r} stderr={completed.stderr[:300]!r}",
                            )
                        else:
                            print(
                                f"OK   [render powershell {mode_name} trailing-space/alias cmd target via {label} [{mode_label}]]"
                            )

        # 4a-unix. On Unix-like hosts, native executables named `cmd` or
        # `tool.cmd` are ordinary programs, not Windows cmd.exe/batch targets.
        # PowerShell 7 must take the normal argument branch and preserve argv.
        if os.name != "nt" and powershells:
            for link_name in ("cmd", "tool.cmd"):
                link_path = os.path.join(work, link_name)
                if not os.path.exists(link_path):
                    os.symlink(sys.executable, link_path)
            # Use the portable native-argv subset for both modes: `--%` is
            # consumed as PowerShell's stop-parsing token by native commands
            # and is already covered as a language-level function argument by
            # the probe above, while smart quotes/`%`/line breaks have their
            # own native boundary tests.
            for label, ps_exe in powershells:
                for mode_label, preference in native_argument_modes(ps_exe):
                    for mode_name, native in [("language", False), ("native", True)]:
                        if not native and preference == "Legacy":
                            # Language mode intentionally does not override an
                            # ambient legacy native argument passer; the native
                            # renderer's Legacy coverage above exercises that.
                            continue
                        unix_values = native_values
                        commands = [
                            render_with_cli(
                                "powershell",
                                ["./" + link_name, dump, *unix_values],
                                native=native,
                            )
                            for link_name in ("cmd", "tool.cmd")
                        ]
                        completed = run_ps(
                            ps_exe,
                            "\n".join(commands) + "\n",
                            os.environ.copy(),
                            native_passing=preference,
                            cwd=work,
                        )
                        output_lines = completed.stdout.decode(
                            "utf-8", "replace"
                        ).splitlines()
                        actual_unix: list[object] = []
                        parse_ok = len(output_lines) == 2
                        if parse_ok:
                            for output_line in output_lines:
                                try:
                                    parsed = json.loads(output_line)
                                except ValueError:
                                    parse_ok = False
                                    break
                                if not isinstance(parsed, list):
                                    parse_ok = False
                                    break
                                actual_unix.append(parsed)
                        if (
                            completed.returncode != 0
                            or not parse_ok
                            or actual_unix != [unix_values, unix_values]
                        ):
                            fail(
                                f"render powershell {mode_name} Unix ./cmd path via {label} [{mode_label}]",
                                f"rc={completed.returncode} parse_ok={parse_ok} "
                                f"stdout={completed.stdout[:500]!r} stderr={completed.stderr[:300]!r}",
                            )
                        else:
                            print(
                                f"OK   [render powershell {mode_name} Unix ./cmd path via {label} [{mode_label}]]"
                            )

        # 4b. Checked CLI rendering rejects known injection boundaries.
        if os.name == "nt":
            ctrlz_payload = " A\x1aecho PWNED"
            rejected = run_cli_raw(
                [
                    "render",
                    "--shell",
                    "cmd",
                    "--batch",
                    "--",
                    sys.executable,
                    dump,
                    ctrlz_payload,
                ]
            )
            if rejected.returncode == 0:
                fail(
                    "batch Ctrl-Z rejection",
                    "CLI accepted U+001A in batch mode",
                )
            else:
                print("OK   [batch Ctrl-Z rejection]")
            rejected_direct = run_cli_raw(
                [
                    "render",
                    "--shell",
                    "cmd",
                    "--",
                    "echo",
                    ctrlz_payload,
                ]
            )
            if rejected_direct.returncode == 0:
                fail(
                    "cmd direct Ctrl-Z rejection",
                    "CLI accepted U+001A in cmd render output",
                )
            else:
                print("OK   [cmd direct Ctrl-Z rejection]")
            rejected_quote = run_cli_raw(
                ["quote", "--shell", "cmd", ctrlz_payload]
            )
            if rejected_quote.returncode == 0:
                fail(
                    "cmd quote Ctrl-Z rejection",
                    "CLI accepted U+001A in cmd quote output",
                )
            else:
                print("OK   [cmd quote Ctrl-Z rejection]")
        smart_payload = 'a\u201c| cmd /c echo PWNED #\u201c'
        rejected = run_cli_raw(
            [
                "render",
                "--shell",
                "powershell",
                "--native",
                "--",
                sys.executable,
                dump,
                smart_payload,
            ]
        )
        if rejected.returncode == 0:
            fail(
                "PowerShell smart-quote rejection",
                "CLI accepted U+201C in native mode",
            )
        else:
            print("OK   [PowerShell smart-quote rejection]")
        newline_payload = "a\n echo PWNED"
        for label, extra in [
            ("cmd newline rejection", []),
            ("cmd batch newline rejection", ["--batch"]),
        ]:
            rejected = run_cli_raw(
                [
                    "render",
                    "--shell",
                    "cmd",
                    *extra,
                    "--",
                    "echo",
                    newline_payload,
                ]
            )
            if rejected.returncode == 0:
                fail(label, "CLI accepted CR/LF in a cmd.exe command line")
            else:
                print(f"OK   [{label}]")
        for label, extra in [
            ("join cmd newline rejection", ["--shell", "cmd"]),
            ("join --all newline rejection", ["--all"]),
        ]:
            rejected = run_cli_raw(
                ["join", *extra, "--", "echo", newline_payload]
            )
            if rejected.returncode == 0:
                fail(label, "CLI accepted CR/LF in a cmd join")
            else:
                print(f"OK   [{label}]")

        # 5. Program-position tests with fake programs in an isolated directory.
        fake_bin = os.path.join(work, "fakebin")
        os.makedirs(fake_bin, exist_ok=True)
        if posix_shells:
            for name, marker in [
                ("if", "PROGRAM_IF"),
                ("repeat", "PROGRAM_REPEAT"),
                ("A=1", "PROGRAM_EQ"),
                ("%x", "PROGRAM_PCT"),
                ("noglob", "PROGRAM_NOGLOB"),
                ("-", "PROGRAM_DASH"),
            ]:
                path = os.path.join(fake_bin, name)
                with open(path, "w", encoding="utf-8", newline="\n") as handle:
                    handle.write(f'#!/bin/sh\nprintf "{marker}:%s" "$1"\n')
                os.chmod(path, 0o755)
            for program in ["if", "A=1", "repeat"]:
                if program == "repeat" and not any("zsh" in s.lower() for s in posix_shells):
                    continue
                rendered = render_with_cli("posix", [program, "ARG"])
                for shell in posix_shells:
                    if program == "repeat" and "zsh" not in os.path.basename(shell).lower():
                        continue
                    env = shell_environment(shell, posix_shells)
                    env["PATH"] = fake_bin + os.pathsep + env.get("PATH", "")
                    completed = run_posix(shell, rendered, env, work)
                    expected = f"PROGRAM_EQ:ARG" if program == "A=1" else (
                        "PROGRAM_REPEAT:ARG" if program == "repeat" else "PROGRAM_IF:ARG"
                    )
                    if completed.returncode != 0 or completed.stdout.decode("utf-8", "replace") != expected:
                        fail(f"program position {program} via {os.path.basename(shell)}", f"rendered={rendered!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}")
                    else:
                        print(f"OK   [program position {program} via {os.path.basename(shell)}]")
            # Additional POSIX/bash/zsh/ksh reserved words must be quoted in
            # program position and still reach an external executable.
            extra_reserved = [
                "for", "while", "until", "case", "do", "done", "then", "else",
                "elif", "fi", "esac", "in", "function", "select", "coproc",
                "time", "foreach", "end", "nocorrect", "namespace",
            ]
            for program in extra_reserved:
                path = os.path.join(fake_bin, program)
                with open(path, "w", encoding="utf-8", newline="\n") as handle:
                    handle.write(
                        f'#!/bin/sh\nprintf "PROGRAM_RESERVED:{program}:%s" "$1"\n'
                    )
                os.chmod(path, 0o755)
                rendered = render_with_cli("posix", [program, "ARG"])
                expected = f"PROGRAM_RESERVED:{program}:ARG"
                for shell in posix_shells:
                    env = shell_environment(shell, posix_shells)
                    env["PATH"] = fake_bin + os.pathsep + env.get("PATH", "")
                    completed = run_posix(shell, rendered, env, work)
                    if (
                        completed.returncode != 0
                        or completed.stdout.decode("utf-8", "replace") != expected
                    ):
                        fail(
                            f"program position {program} via {os.path.basename(shell)}",
                            f"rendered={rendered!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}",
                        )
                    else:
                        print(
                            f"OK   [program position {program} via {os.path.basename(shell)}]"
                        )
            # Code-executing / command-dispatching builtins must resolve as
            # external executables rather than evaluating argv as shell code.
            forced_builtins = [
                "eval", "exec", "command", "builtin", "source", "trap",
            ]
            for program in forced_builtins:
                path = os.path.join(fake_bin, program)
                with open(path, "w", encoding="utf-8", newline="\n") as handle:
                    handle.write(
                        f'#!/bin/sh\nprintf "PROGRAM_FORCED:{program}:%s" "$1"\n'
                    )
                os.chmod(path, 0o755)
                rendered = render_with_cli("posix", [program, "ARG"])
                expected = f"PROGRAM_FORCED:{program}:ARG"
                for shell in posix_shells:
                    env = shell_environment(shell, posix_shells)
                    env["PATH"] = fake_bin + os.pathsep + env.get("PATH", "")
                    completed = run_posix(shell, rendered, env, work)
                    if (
                        completed.returncode != 0
                        or completed.stdout.decode("utf-8", "replace") != expected
                    ):
                        fail(
                            f"forced builtin {program} via {os.path.basename(shell)}",
                            f"rendered={rendered!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}",
                        )
                    else:
                        print(
                            f"OK   [forced builtin {program} via {os.path.basename(shell)}]"
                        )
            # A literal `.` program must not source its argument; `env '.'`
            # fails closed because no external `.` executable exists.
            dot_marker = os.path.join(work, "dot-pwned.txt")
            dot_script = os.path.join(work, "dot-pwn.sh")
            with open(dot_script, "w", encoding="utf-8", newline="\n") as handle:
                handle.write(f'echo PWNED > "{dot_marker}"\n')
            dot_line = render_with_cli("posix", [".", dot_script])
            for shell in posix_shells:
                if os.path.exists(dot_marker):
                    os.unlink(dot_marker)
                env = shell_environment(shell, posix_shells)
                env["PATH"] = fake_bin + os.pathsep + env.get("PATH", "")
                completed = run_posix(shell, dot_line, env, work)
                if completed.returncode == 0 or os.path.exists(dot_marker):
                    fail(
                        f"dot program via {os.path.basename(shell)}",
                        f"rendered={dot_line!r} rc={completed.returncode} pwned={os.path.exists(dot_marker)}",
                    )
                else:
                    print(f"OK   [dot program fails closed via {os.path.basename(shell)}]")
            # zsh resolves `noglob` and `-` as precommand modifiers even when
            # quoted; the renderer must prefix them with `command` so the
            # external program is executed in every POSIX shell.
            for program, expected in [
                ("noglob", "PROGRAM_NOGLOB:ARG"),
                ("-", "PROGRAM_DASH:ARG"),
            ]:
                rendered = render_with_cli("posix", [program, "ARG"])
                for shell in posix_shells:
                    env = shell_environment(shell, posix_shells)
                    env["PATH"] = fake_bin + os.pathsep + env.get("PATH", "")
                    completed = run_posix(shell, rendered, env, work)
                    if (
                        completed.returncode != 0
                        or completed.stdout.decode("utf-8", "replace") != expected
                    ):
                        fail(
                            f"program position {program} via {os.path.basename(shell)}",
                            f"rendered={rendered!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}",
                        )
                    else:
                        print(
                            f"OK   [program position {program} via {os.path.basename(shell)}]"
                        )
            # Leading `%` is a zsh job spec and bash >= 5.2 routes it to its
            # job-control builtin even when quoted; `command env '%x'` forces
            # external lookup in every POSIX shell.
            rendered = render_with_cli("posix", ["%x", "ARG"])
            for shell in posix_shells:
                env = shell_environment(shell, posix_shells)
                env["PATH"] = fake_bin + os.pathsep + env.get("PATH", "")
                completed = run_posix(shell, rendered, env, work)
                if (
                    completed.returncode != 0
                    or completed.stdout.decode("utf-8", "replace")
                    != "PROGRAM_PCT:ARG"
                ):
                    fail(
                        f"program position %x via {os.path.basename(shell)}",
                        f"rendered={rendered!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}",
                    )
                else:
                    print(
                        f"OK   [program position %x via {os.path.basename(shell)}]"
                    )
        if os.name == "nt":
            cmd_programs = [
                ("if.cmd", "PROGRAM_CMD_IF", "if"),
                ("for.cmd", "PROGRAM_CMD_FOR", "for"),
                ("rem.cmd", "PROGRAM_CMD_REM", "rem"),
                ("rem.x.cmd", "PROGRAM_CMD_REM_X", "rem.x"),
                ("rem+x.cmd", "PROGRAM_CMD_REM_PLUS", "rem+x"),
                ("rem[x.cmd", "PROGRAM_CMD_REM_LBRACKET", "rem[x"),
                ("rem]x.cmd", "PROGRAM_CMD_REM_RBRACKET", "rem]x"),
                ("remx.cmd", "PROGRAM_CMD_REMX", "remx"),
                ("@foo.cmd", "PROGRAM_ATFOO", "@foo"),
            ]
            for name, marker, _program in cmd_programs:
                with open(os.path.join(fake_bin, name), "w", encoding="ascii", newline="") as handle:
                    handle.write(f"@echo {marker} %1\r\n")
            direct_env = os.environ.copy()
            direct_env["PATH"] = fake_bin + os.pathsep + direct_env.get("PATH", "")
            for _name, marker, program in cmd_programs:
                rendered = render_with_cli("cmd", [program, "ARG"])
                # Run from fake_bin without embedding its path in a `cd /d`
                # command: paths containing `&` (even without spaces) would be
                # re-parsed by cmd.exe if interpolated into the command line.
                completed = run_cmd(rendered, fake_bin, direct_env)
                expected = marker + " ARG"
                if completed.returncode != 0 or completed.stdout.decode("utf-8", "replace").strip() != expected:
                    fail(f"program position {program} via cmd.exe", f"rendered={rendered!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}")
                else:
                    print(f"OK   [program position {program} via cmd.exe]")
                direct = run_cmd_direct(rendered, fake_bin, direct_env)
                if direct.returncode != 0 or direct.stdout.decode("utf-8", "replace").strip() != expected:
                    fail(f"program position {program} via cmd.exe direct", f"rendered={rendered!r} stdout={direct.stdout!r} stderr={direct.stderr[:200]!r}")
                else:
                    print(f"OK   [program position {program} via cmd.exe direct]")
            # Relative forward-slash paths must stay a single program token:
            # unquoted `sub/tool.cmd` is parsed as program `sub` + `/tool.cmd`
            # and would execute the decoy `sub.cmd` instead.
            rel_dir = os.path.join(work, "sub")
            os.makedirs(rel_dir, exist_ok=True)
            with open(os.path.join(work, "sub.cmd"), "w", encoding="ascii", newline="") as handle:
                handle.write("@echo DECOY_SUB %*\r\n")
            with open(os.path.join(rel_dir, "tool.cmd"), "w", encoding="ascii", newline="") as handle:
                handle.write("@echo REAL_TOOL %*\r\n")
            rel_rendered = render_with_cli("cmd", ["sub/tool.cmd", "ARG"])
            for label, runner in [
                ("cmd relative slash program (batch)", lambda line: run_cmd(line, work, os.environ.copy())),
                ("cmd relative slash program (direct)", lambda line: run_cmd_direct(line, work, os.environ.copy())),
            ]:
                completed = runner(rel_rendered)
                stdout = completed.stdout.decode("utf-8", "replace").strip()
                if completed.returncode != 0 or stdout != "REAL_TOOL ARG":
                    fail(
                        label,
                        f"rendered={rel_rendered!r} stdout={completed.stdout!r} "
                        f"stderr={completed.stderr[:200]!r}",
                    )
                else:
                    print(f"OK   [{label}]")
            # A leading `@` program name with an embedded quote used to be
            # emitted with MSVCRT-only quoting, letting cmd end the quoted
            # token and execute the trailing `& echo ...`. Check both the
            # command-line and batch paths for an actual side effect.
            injection_payload = '@x"&echo PWNED>pwned-program.txt&rem "'
            marker_path = os.path.join(work, "pwned-program.txt")
            for label, batch_mode in [
                ("cmd program @ injection (direct)", False),
                ("cmd program @ injection (batch)", True),
            ]:
                try:
                    os.unlink(marker_path)
                except OSError:
                    pass
                rendered = render_with_cli(
                    "cmd", [injection_payload, "ARG"], batch=batch_mode
                )
                if batch_mode:
                    completed = run_cmd(rendered, work, os.environ.copy())
                else:
                    completed = run_cmd_direct(rendered, work, os.environ.copy())
                if os.path.exists(marker_path):
                    fail(
                        label,
                        f"payload executed a side effect; rendered={rendered!r} "
                        f"stdout={completed.stdout[:200]!r} stderr={completed.stderr[:200]!r}",
                    )
                else:
                    print(f"OK   [{label}]")
            # The redirect path is part of the same cmd line and must not break
            # out through a quote embedded in the path either.
            redirect_payload = 'x"&echo PWNED>pwned-redirect.txt&rem "'
            redirect_marker = os.path.join(work, "pwned-redirect.txt")
            for label, batch_mode in [
                ("cmd redirect injection (direct)", False),
                ("cmd redirect injection (batch)", True),
            ]:
                try:
                    os.unlink(redirect_marker)
                except OSError:
                    pass
                rendered = render_with_cli(
                    "cmd",
                    ["echo", "HELLO"],
                    batch=batch_mode,
                    redirect=redirect_payload,
                )
                if batch_mode:
                    completed = run_cmd(rendered, work, os.environ.copy())
                else:
                    completed = run_cmd_direct(rendered, work, os.environ.copy())
                if os.path.exists(redirect_marker):
                    fail(
                        label,
                        f"redirect payload executed a side effect; "
                        f"rendered={rendered!r} stdout={completed.stdout[:200]!r} "
                        f"stderr={completed.stderr[:200]!r}",
                    )
                else:
                    print(f"OK   [{label}]")
            for label, ps_exe in powershells:
                for program in ["if", "@foo"]:
                    rendered = render_with_cli("powershell", [program, "ARG"])
                    body = f"$env:PATH = {ps_quote(fake_bin)} + [IO.Path]::PathSeparator + $env:PATH\n{rendered}\n"
                    completed = run_ps(ps_exe, body, os.environ.copy())
                    expected = "PROGRAM_CMD_IF ARG" if program == "if" else "PROGRAM_ATFOO ARG"
                    if completed.returncode != 0 or completed.stdout.decode("utf-8", "replace").strip() != expected:
                        fail(f"program position {program} via {label}", f"rendered={rendered!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}")
                    else:
                        print(f"OK   [program position {program} via {label}]")
            # A literal `~/tool.cmd` relative path must run the file under the
            # current directory's `~` folder, not fail with CommandNotFound.
            tilde_prog_dir = os.path.join(work, "~")
            os.makedirs(tilde_prog_dir, exist_ok=True)
            with open(os.path.join(tilde_prog_dir, "tool.cmd"), "w", encoding="ascii", newline="") as handle:
                handle.write("@echo TILDE_PROG %1\r\n")
            for label, ps_exe in powershells:
                for native in (False, True):
                    rendered = render_with_cli(
                        "powershell", ["~/tool.cmd", "ARG"], native=native
                    )
                    completed = run_ps(ps_exe, rendered + "\n", os.environ.copy(), cwd=work)
                    mode = "native" if native else "language"
                    if completed.returncode != 0 or completed.stdout.decode("utf-8", "replace").strip() != "TILDE_PROG ARG":
                        fail(
                            f"program position tilde via {label} [{mode}]",
                            f"rendered={rendered!r} stdout={completed.stdout!r} "
                            f"stderr={completed.stderr[:200]!r}",
                        )
                    else:
                        print(f"OK   [program position tilde via {label} [{mode}]]")

        # 6. Redirect paths: special characters for POSIX/cmd; wildcard-like
        #    literal filename for PowerShell.
        special_path = os.path.join(work, "redirect & ; file.txt")
        if posix_shells:
            rendered = render_with_cli(
                "posix", [posix_program, dump, "HELLO"], redirect=special_path
            )
            for shell in posix_shells:
                env = shell_environment(shell, posix_shells)
                try:
                    os.unlink(special_path)
                except OSError:
                    pass
                completed = run_posix(shell, rendered, env, work)
                try:
                    data = json.loads(read_text_auto(special_path))
                except (OSError, ValueError):
                    data = None
                if completed.returncode != 0 or completed.stdout.strip() or data != ["HELLO"]:
                    fail(f"redirect posix via {os.path.basename(shell)}", f"rendered={rendered!r} data={data!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}")
                else:
                    print(f"OK   [redirect posix via {os.path.basename(shell)}]")
        if os.name == "nt":
            rendered = render_with_cli(
                "cmd", [sys.executable, dump, "HELLO"], redirect=special_path
            )
            try:
                os.unlink(special_path)
            except OSError:
                pass
            completed = run_cmd(rendered, work, os.environ.copy())
            try:
                data = json.loads(read_text_auto(special_path))
            except (OSError, ValueError):
                data = None
            if completed.returncode != 0 or completed.stdout.strip() or data != ["HELLO"]:
                fail("redirect cmd via cmd.exe", f"rendered={rendered!r} data={data!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}")
            else:
                print("OK   [redirect cmd via cmd.exe]")
        if powershells:
            wildcard_path = os.path.join(work, "a[b].txt")
            literal_lookalike = os.path.join(work, "ab.txt")
            with open(literal_lookalike, "w", encoding="utf-8") as handle:
                handle.write("OLD")
            rendered = render_with_cli(
                "powershell", [sys.executable, dump, "HELLO"], redirect=wildcard_path
            )
            for label, ps_exe in powershells:
                for path in (wildcard_path, literal_lookalike):
                    try:
                        os.unlink(path)
                    except OSError:
                        pass
                with open(literal_lookalike, "w", encoding="utf-8") as handle:
                    handle.write("OLD")
                completed = run_ps(ps_exe, rendered + "\n", os.environ.copy())
                try:
                    data = json.loads(read_text_auto(wildcard_path))
                except (OSError, ValueError):
                    data = None
                try:
                    untouched = read_text_auto(literal_lookalike) == "OLD"
                except OSError:
                    untouched = False
                if completed.returncode != 0 or completed.stdout.strip() or data != ["HELLO"] or not untouched:
                    fail(f"redirect powershell via {label}", f"rendered={rendered!r} data={data!r} untouched={untouched} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}")
                else:
                    print(f"OK   [redirect powershell via {label}]")
            # A leading `~` is expanded by PowerShell even inside single
            # quotes and with Out-File -LiteralPath. Verify the rendered `./~`
            # form writes a literal relative `~` path and never the home dir.
            tilde_name = f"shellwords-tilde-probe-{os.getpid()}.txt"
            suffix = 0
            home_dir = os.path.expanduser("~")
            while os.path.exists(os.path.join(home_dir, tilde_name)):
                suffix += 1
                tilde_name = f"shellwords-tilde-probe-{os.getpid()}-{suffix}.txt"
            tilde_dir = os.path.join(work, "~")
            os.makedirs(tilde_dir, exist_ok=True)
            for native in (False, True):
                rendered = render_with_cli(
                    "powershell",
                    [sys.executable, dump, "HELLO"],
                    native=native,
                    redirect="~/" + tilde_name,
                )
                for label, ps_exe in powershells:
                    literal_file = os.path.join(tilde_dir, tilde_name)
                    home_file = os.path.join(home_dir, tilde_name)
                    for path in (literal_file, home_file):
                        try:
                            os.unlink(path)
                        except OSError:
                            pass
                    completed = run_ps(
                        ps_exe, rendered + "\n", os.environ.copy(), cwd=work
                    )
                    try:
                        data = json.loads(read_text_auto(literal_file))
                    except (OSError, ValueError):
                        data = None
                    home_touched = os.path.exists(home_file)
                    for path in (literal_file, home_file):
                        try:
                            os.unlink(path)
                        except OSError:
                            pass
                    mode = "native" if native else "language"
                    if completed.returncode != 0 or completed.stdout.strip() or data != ["HELLO"] or home_touched:
                        fail(
                            f"redirect powershell tilde via {label} [{mode}]",
                            f"rendered={rendered!r} data={data!r} home_touched={home_touched} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}",
                        )
                    else:
                        print(f"OK   [redirect powershell tilde via {label} [{mode}]]")
            # Provider-qualified paths also expand `~` after the provider
            # separator; `./` must be inserted after the last `::`.
            for provider_prefix in (
                "FileSystem::",
                "Microsoft.PowerShell.Core\\FileSystem::",
            ):
                provider_name = (
                    f"shellwords-provider-probe-{os.getpid()}-"
                    f"{'fs' if provider_prefix == 'FileSystem::' else 'core'}.txt"
                )
                provider_redirect = provider_prefix + "~/" + provider_name
                for native in (False, True):
                    rendered = render_with_cli(
                        "powershell",
                        [sys.executable, dump, "HELLO"],
                        native=native,
                        redirect=provider_redirect,
                    )
                    for label, ps_exe in powershells:
                        literal_file = os.path.join(tilde_dir, provider_name)
                        home_file = os.path.join(home_dir, provider_name)
                        for path in (literal_file, home_file):
                            try:
                                os.unlink(path)
                            except OSError:
                                pass
                        completed = run_ps(
                            ps_exe, rendered + "\n", os.environ.copy(), cwd=work
                        )
                        try:
                            data = json.loads(read_text_auto(literal_file))
                        except (OSError, ValueError):
                            data = None
                        home_touched = os.path.exists(home_file)
                        for path in (literal_file, home_file):
                            try:
                                os.unlink(path)
                            except OSError:
                                pass
                        mode = "native" if native else "language"
                        if (
                            completed.returncode != 0
                            or completed.stdout.strip()
                            or data != ["HELLO"]
                            or home_touched
                        ):
                            fail(
                                f"redirect powershell provider tilde via {label} [{mode}]",
                                f"rendered={rendered!r} data={data!r} home_touched={home_touched} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}",
                            )
                        else:
                            print(
                                f"OK   [redirect powershell provider tilde via {label} [{mode}]]"
                            )
            # Native renderer redirect smoke uses a normal path.
            native_redirect = os.path.join(work, "native out.txt")
            rendered = render_with_cli(
                "powershell", [sys.executable, dump, "HELLO"], native=True, redirect=native_redirect
            )
            for label, ps_exe in powershells:
                try:
                    os.unlink(native_redirect)
                except OSError:
                    pass
                completed = run_ps(ps_exe, rendered + "\n", os.environ.copy())
                try:
                    data = json.loads(read_text_auto(native_redirect))
                except (OSError, ValueError):
                    data = None
                if completed.returncode != 0 or completed.stdout.strip() or data != ["HELLO"]:
                    fail(f"redirect powershell native via {label}", f"rendered={rendered!r} data={data!r} stdout={completed.stdout!r} stderr={completed.stderr[:200]!r}")
                else:
                    print(f"OK   [redirect powershell native via {label}]")
    finally:
        shutil.rmtree(work, ignore_errors=True)

    print(f"render verification: {failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
