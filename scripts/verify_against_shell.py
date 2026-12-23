#!/usr/bin/env python3
"""Cross-check the quoting rules against real shells.

The script asks the MoonBit CLI for the quoted form of every entry in a
hand-picked corpus, feeds that form to a real shell, and compares the bytes the
shell produced with the original value. On the PowerShell side the quoted form
is bound to a PowerShell function parameter (language-level quoting); native
executable argument marshaling is covered separately by
``scripts/verify_render_argv.py`` on Windows PowerShell 5.1 and pwsh 7+.
Cases that reproduce exactly are written to ``verified_cases_test.mbt`` as a
table driven MoonBit test, together with the tool versions that were used, so
the check stays reproducible.

This file must stay UTF-8: the corpus contains CJK text and an emoji, and
re-encoding it through a GBK console silently mangles those entries.

Usage (from the repository root):

    python scripts/verify_against_shell.py            # verify + regenerate
    python scripts/verify_against_shell.py --check    # verify only, no writes

Environment overrides:

    SHELLWORDS_BASH   path to a POSIX shell   (default: bash / Git Bash)
    SHELLWORDS_PWSH   path to PowerShell      (default: pwsh, or Windows PowerShell on Windows)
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
OUTPUT = os.path.join(ROOT, "verified_cases_test.mbt")

from shell_oracle_env import clean_powershell_env, clean_shell_env, shell_command  # noqa: E402


def is_wsl_launcher(path: str) -> bool:
    """Return True for the Windows WSL ``bash.exe`` shim (not a POSIX runtime).

    ``C:\\Windows\\System32\\bash.exe`` and the Store app execution alias
    ``...\\WindowsApps\\bash.exe`` are launchers for a WSL distribution. They
    cannot open a Windows temporary script path the way Git Bash/MSYS can, so
    callers that need a real POSIX runtime must skip them.
    """
    if not path:
        return False
    normalized = os.path.normcase(os.path.abspath(path))
    return normalized.endswith(os.path.join("system32", "bash.exe")) or normalized.endswith(
        os.path.join("windowsapps", "bash.exe")
    )


def default_bash() -> str:
    override = os.environ.get("SHELLWORDS_BASH")
    if override:
        return override
    if os.name == "nt":
        program_files = os.environ.get("ProgramFiles", r"C:\Program Files")
        candidates = [
            os.path.join(program_files, "Git", "bin", "bash.exe"),
            os.path.join(program_files, "Git", "usr", "bin", "bash.exe"),
            shutil.which("bash") or "",
        ]
        for candidate in candidates:
            if candidate and os.path.exists(candidate) and not is_wsl_launcher(candidate):
                return candidate
        return "bash"
    return shutil.which("bash") or "bash"


def default_pwsh() -> str:
    override = os.environ.get("SHELLWORDS_PWSH")
    if override:
        return override
    if os.name == "nt":
        return os.path.join(
            os.environ.get("SystemRoot", r"C:\Windows"),
            "System32",
            "WindowsPowerShell",
            "v1.0",
            "powershell.exe",
        )
    return shutil.which("pwsh") or "pwsh"


BASH = default_bash()
PWSH = default_pwsh()

# Values chosen to hit every branch of the quoting rules: blanks, quotes,
# backslash runs, shell metacharacters, control characters and non-ASCII text.
CORPUS = [
    "",
    " ",
    "  leading and trailing  ",
    "hello",
    "hello world",
    "build/out.o",
    "a-b_c.d/e:f,g@h%i+j=k",
    "it's",
    "'",
    "''",
    "a'b c'd",
    'say "hi"',
    '"',
    "back\\slash",
    "C:\\Program Files\\tool",
    "trailing\\",
    "a\\\\\"b",
    "double\\\\slash",
    "$HOME",
    "${HOME}",
    "`whoami`",
    "a;b",
    "a|b",
    "a&b",
    "a>b",
    "a<b",
    "a*b",
    "a?b",
    "~/src",
    "#hash",
    "a#b",
    "!bang",
    "tab\there",
    "line\nbreak",
    "equals=sign,comma",
    "--flag=value",
    "-n",
    "%PATH%",
    "中文 参数",
    "空格 分隔",
    "emoji 🍣 roll",
    "quote'and\"mix",
    "semi;colon&amp|pipe",
    "  ",
    # Embedded quotes combined with cmd.exe metacharacters/whitespace.
    'x"y',
    'a"b&echo INJECTED',
    'a"b^c',
    'a"b>out.txt',
    'a"b<c',
    'a"b(1)',
    'x" "y z',
    "a b\\",
    "a b\\\\",
    # PowerShell argument-mode values that could bind as numbers.
    "123",
    ".5",
    "1e3",
    "0x10",
    "1kb",
    # PowerShell also treats smart quotes as string delimiters; cover every
    # code point in the U+2018..U+201E block (single- and double-quote forms).
    "a\u2018b",
    "a\u2019b",
    "a\u2019 ; Write-Output INJECTED; #",
    "a\u201ab",
    "a\u201bb",
    "a\u201cb",
    "a\u201db",
    "a\u201eb",
    # Leading `+` followed by a numeric-looking token stays a string in
    # PowerShell argument mode; quote_powershell must not treat it as numeric.
    "+1",
    "+1e3",
    ".foo",
    # zsh's EQUALS option expands a bare leading `=cmd`; quoting must stop it.
    "=ls",
    "=foo:bar",
    "=./tool",
    # zsh's MAGIC_EQUAL_SUBST expands `=cmd` when the first `=` is directly
    # followed by another `=` (`a==ls`); a later `==` in the assigned value is
    # inert (`a=b==ls`) and should stay bare.
    "a==ls",
    "a:==ls",
    "--x==ls",
    "a==b==ls",
    "a=b==ls",
    "a b==ls",
    "a=b:c:=ls",
    "a:=ls",
    # PowerShell 7 still treats unquoted `&&` as a pipeline chain in the
    # legacy stop-parsing branch; native rendering must quote it.
    "a&&b",
    "x&&Set-Content",
    'a"b&&c',
    "https://example.test/?a=1&&b=2",
    # Trailing Unicode spaces must survive CLI line trimming in the cmd oracle.
    "trailing\u00a0",
    "trailing\u3000",
]


def run_cli(*args: str) -> str:
    """Run the MoonBit CLI and return its stdout."""
    try:
        completed = subprocess.run(
            ["moon", "run", "cmd/main", "--", *args],
            cwd=ROOT,
            capture_output=True,
            timeout=300,
        )
    except subprocess.TimeoutExpired:
        raise SystemExit("moon run cmd/main timed out after 300s")
    except OSError as error:
        raise SystemExit(f"cannot run moon run cmd/main: {error}")
    if completed.returncode != 0:
        sys.stderr.write(completed.stderr.decode("utf-8", "replace"))
        raise SystemExit("moon run cmd/main failed")
    return completed.stdout.decode("utf-8")


def require_same_length(values: list[str], quoted: list[str], label: str) -> None:
    """Fail loudly when a CLI result silently loses or duplicates entries.

    Several verifiers iterate ``zip(CORPUS, quoted)``. Without this guard a
    shorter CLI result would silently shrink the checked matrix while the
    summary still reported the full corpus size.
    """
    if len(quoted) != len(values):
        raise SystemExit(
            f"{label}: CLI returned {len(quoted)} quoted value(s) for "
            f"{len(values)} input value(s)"
        )


def quote_with_cli(shell: str, values: list[str]) -> list[str]:
    """Quote every value in one CLI call; the CLI emits a JSON array."""
    payload = run_cli("quote", "--shell", shell, "--json", "--", *values).strip()
    quoted = json.loads(payload)
    if not isinstance(quoted, list) or not all(isinstance(item, str) for item in quoted):
        raise SystemExit(f"quote --shell {shell} --json returned a non-string array")
    require_same_length(values, quoted, f"quote --shell {shell}")
    return quoted


def quote_cmd_lexical(values: list[str]) -> list[str]:
    """Return the lexical ``quote_cmd`` output for every value.

    ``quote --shell cmd`` is a checked CLI command: it rejects CR/LF and NUL
    (which cannot appear in one-line-per-value output or a live cmd command
    line). The generated table documents the lexical library contract, so for
    every value without CR/LF/NUL use the checked ``render --shell cmd`` path
    with a placeholder program argument and strip the program prefix; values
    containing cmd line breaks use the documented lexical rule (double-quoted
    with MSVCRT backslash/quote escaping) and are covered by the library tests.
    """
    quoted: list[str] = []
    for value in values:
        if "\n" in value or "\r" in value or "\x00" in value:
            quoted.append(quote_cmd_lexical_slow(value))
            continue
        line = run_cli(
            "render", "--shell", "cmd", "--", "__shellwords_probe__", value
        ).rstrip("\r\n")
        prefix = "__shellwords_probe__ "
        if not line.startswith(prefix):
            raise SystemExit(f"unexpected render output for {value!r}: {line!r}")
        quoted.append(line[len(prefix):])
    require_same_length(values, quoted, "cmd lexical quoting")
    return quoted


def quote_cmd_lexical_slow(value: str) -> str:
    """Full lexical ``quote_cmd`` port for values containing CR/LF or NUL.

    Mirrors the library rules: CR/LF always force quoting; values without an
    embedded double quote or percent sign use the MSVCRT/``CommandLineToArgvW``
    quoting layer, while values with a double quote or ``%`` additionally get
    the ``cmd.exe`` caret layer (structural quotes as ``^"``, cmd metacharacters
    caret-escaped, ``%`` as ``^%``, and backslash runs doubled before quote
    characters).
    """
    if '"' in value or "%" in value:
        out = ['^"']
        backslashes = 0
        for ch in value:
            if ch == "\\":
                backslashes += 1
                out.append(ch)
            elif ch == '"':
                out.append("\\" * backslashes)
                backslashes = 0
                out.append('\\^"')
            else:
                backslashes = 0
                if ch in " \t&|<>^();,=" or ch == "%":
                    out.append("^")
                out.append(ch)
        out.append("\\" * backslashes)
        out.append('^"')
        return "".join(out)
    out = ['"']
    backslashes = 0
    for ch in value:
        if ch == "\\":
            backslashes += 1
            out.append(ch)
        else:
            backslashes = 0
            out.append(ch)
    out.append("\\" * backslashes)
    out.append('"')
    return "".join(out)


def _write_script(suffix: str, body: str, encoding: str = "utf-8") -> str:
    handle = tempfile.NamedTemporaryFile(
        "w", suffix=suffix, delete=False, encoding=encoding, newline="\n"
    )
    handle.write(body)
    handle.close()
    return handle.name


def bash_roundtrip(quoted: str, shell_executable: str) -> bytes:
    """Let a POSIX shell expand ``quoted`` as exactly one argument."""
    script = _write_script(
        ".sh",
        "#!/bin/sh\n"
        "set -- " + quoted + "\n"
        "if [ \"$#\" -ne 1 ]; then echo \"ARGC=$#\" >&2; exit 3; fi\n"
        "printf %s \"$1\" | base64 | tr -d '\\n'\n",
    )
    env = clean_shell_env()
    if os.path.isfile(shell_executable):
        shell_dir = os.path.dirname(os.path.abspath(shell_executable))
        env["PATH"] = shell_dir + os.pathsep + env.get("PATH", "")
    try:
        try:
            completed = subprocess.run(
                shell_command(shell_executable, script),
                capture_output=True,
                env=env,
                timeout=60,
            )
        except subprocess.TimeoutExpired:
            sys.stderr.write(
                f"shell timed out after 60s while expanding quoted form: {shell_executable}\n"
            )
            raise SystemExit("shell timed out")
    finally:
        os.unlink(script)
    if completed.returncode != 0:
        sys.stderr.write(completed.stderr.decode("utf-8", "replace"))
        raise SystemExit("shell rejected the quoted form")
    return base64.b64decode(completed.stdout.decode("ascii"))


POWERSHELL_PROBE = """\
# Language-level argument oracle: the quoted form is pasted as the arguments of
# a PowerShell function. It checks PowerShell string literal semantics (single
# argument, string type, no injection), not Windows PowerShell 5.1 native
# executable argument marshaling.
function __shellwords_probe {
  param([Parameter(ValueFromRemainingArguments = $true)][object[]] $rest)
  if ($null -eq $rest) { $rest = @() }
  [Console]::Out.WriteLine("COUNT=" + $rest.Count)
  foreach ($item in $rest) {
    if ($null -eq $item) { $item = "" }
    if (-not ($item -is [string])) {
      [Console]::Out.WriteLine("TYPE=" + $item.GetType().FullName)
      exit 3
    }
    [Console]::Out.WriteLine([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($item)))
  }
}
__shellwords_probe <QUOTED>
"""


def powershell_probe_definition(function_name: str) -> str:
    """Return the shared PowerShell probe function without its final call."""
    text = POWERSHELL_PROBE.replace("__shellwords_probe", function_name)
    marker = function_name + " <QUOTED>"
    return text.rsplit(marker, 1)[0]


def powershell_roundtrip(quoted: str, shell_executable: str) -> list[str] | None:
    """Return the PowerShell parameters bound for ``quoted``.

    The quoted form is placed in PowerShell command argument position, so
    parameter binding and array expansion behave like a real script call. A
    value that binds as a number instead of a string is rejected. Returns
    ``None`` when PowerShell rejects the form outright.
    """
    script = _write_script(
        ".ps1",
        powershell_probe_definition("__shellwords_probe")
        + "__shellwords_probe "
        + quoted
        + "\n",
        # Windows PowerShell 5.1 only reads UTF-8 script files when they start
        # with a byte order mark.
        encoding="utf-8-sig",
    )
    command = [shell_executable, "-NoProfile"]
    if os.name == "nt":
        # `-ExecutionPolicy` only exists on Windows PowerShell / pwsh on Windows.
        command += ["-ExecutionPolicy", "Bypass"]
    command += ["-File", script]
    try:
        try:
            completed = subprocess.run(
                command,
                capture_output=True,
                env=clean_powershell_env(),
                timeout=60,
            )
        except subprocess.TimeoutExpired:
            sys.stderr.write(
                f"PowerShell timed out after 60s while expanding quoted form: {shell_executable}\n"
            )
            return None
    finally:
        os.unlink(script)
    if completed.returncode != 0:
        sys.stderr.write(completed.stderr.decode("utf-8", "replace"))
        return None
    lines = completed.stdout.decode("ascii").splitlines()
    if not lines or not lines[0].startswith("COUNT="):
        return None
    count = int(lines[0].split("=", 1)[1])
    values: list[str] = []
    for line in lines[1:]:
        if line.startswith("TYPE="):
            sys.stderr.write(f"PowerShell bound a non-string value: {line}\n")
            return None
        try:
            values.append(base64.b64decode(line).decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            return None
    if len(values) != count:
        return None
    return values


def tool_version(command: list[str]) -> str:
    try:
        completed = subprocess.run(command, capture_output=True, timeout=20)
    except (OSError, subprocess.TimeoutExpired):
        return "unavailable"
    text = (completed.stdout or completed.stderr).decode("utf-8", "replace")
    return text.strip().splitlines()[0] if text.strip() else "unknown"


def moon_literal(text: str) -> str:
    """Render ``text`` as a MoonBit string literal."""
    out = ['"']
    for ch in text:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        elif ord(ch) < 0x20 or ord(ch) in (0x2028, 0x2029):
            out.append("\\u{%X}" % ord(ch))
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Verify quoting against real POSIX and PowerShell shells."
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="verify only; fail if verified_cases_test.mbt is stale without writing it",
    )
    args = parser.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="backslashreplace")
        except (AttributeError, ValueError):
            pass
    posix_quoted = quote_with_cli("posix", CORPUS)
    powershell_quoted = quote_with_cli("powershell", CORPUS)
    # The checked CLI quote command rejects cmd CR/LF (and NUL) as a checked
    # boundary, while the generated table records the library's lexical
    # quote_cmd contract for every corpus entry. Quote the cmd column through
    # the library-backed render path with each value as its own invocation so
    # the table stays complete; the checked CLI rejection is covered by
    # command/CLI tests and verify_render_argv.py.
    cmd_quoted = quote_cmd_lexical(CORPUS)

    bash_version = tool_version([BASH, "--version"])
    pwsh_version = tool_version([PWSH, "-NoProfile", "-Command", "$PSVersionTable.PSVersion.ToString()"])
    if bash_version == "unavailable":
        raise SystemExit(f"POSIX shell not found: {BASH} (set SHELLWORDS_BASH)")
    if pwsh_version == "unavailable":
        raise SystemExit(f"PowerShell not found: {PWSH} (set SHELLWORDS_PWSH)")

    rows = []
    failures = 0
    for index, value in enumerate(CORPUS):
        expected = value.encode("utf-8")
        posix_actual = bash_roundtrip(posix_quoted[index], BASH)
        if posix_actual != expected:
            failures += 1
            print(f"POSIX MISMATCH {value!r}: {posix_actual!r}")
        powershell_actual = powershell_roundtrip(powershell_quoted[index], PWSH)
        powershell_verified = powershell_actual == [value]
        if not powershell_verified:
            failures += 1
            print(f"POWERSHELL MISMATCH {value!r}: {powershell_actual!r}")
        rows.append(
            (
                value,
                posix_quoted[index],
                powershell_quoted[index],
                cmd_quoted[index],
                powershell_verified,
            )
        )

    print(f"corpus: {len(CORPUS)} values, {failures} mismatch(es)")
    if failures:
        print("refusing to rewrite verified_cases_test.mbt while there are mismatches")
        return 1

    text = render_table(rows, bash_version, pwsh_version)
    if args.check:
        return check_table(text)
    with open(OUTPUT, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)
    print(f"wrote {os.path.relpath(OUTPUT, ROOT)}")
    return 0


def render_table(rows, bash_version: str, pwsh_version: str) -> str:
    """Render the generated MoonBit table for ``rows``."""
    lines = [
        "// AUTO-GENERATED by scripts/verify_against_shell.py -- do not edit by hand.",
        "//",
        "// Every `posix` column below was produced by this library, expanded by a real",
        "// POSIX shell and compared byte for byte with the input value:",
        f"//   {bash_version}",
        "// Every `powershell` column was pasted in PowerShell argument position and",
        "// read back from a PowerShell function parameter (ValueFromRemainingArguments)",
        "// by:",
        f"//   {pwsh_version}",
        "// This checks PowerShell language-level quoting, not Windows PowerShell 5.1",
        "// native executable argument marshaling (see README.md).",
        "// The `cmd` column follows the documented cmd.exe/MSVCRT rules and is covered",
        "// by verify_cmd_argv.py against a real cmd.exe in CI.",
        "",
        "///|",
        "struct VerifiedCase {",
        "  input : String",
        "  posix : String",
        "  powershell : String",
        "  cmd : String",
        "  powershell_checked : Bool",
        "}",
        "",
        "///|",
        "let verified_cases : Array[VerifiedCase] = [",
    ]
    for value, posix, powershell, cmd, powershell_verified in rows:
        # Emit the layout `moon fmt` produces, so `moon fmt` stays a no-op and
        # `--check` can compare the file byte for byte.
        lines += [
            "  {",
            f"    input: {moon_literal(value)},",
            f"    posix: {moon_literal(posix)},",
            f"    powershell: {moon_literal(powershell)},",
            f"    cmd: {moon_literal(cmd)},",
            "    powershell_checked: %s," % ("true" if powershell_verified else "false"),
            "  },",
        ]
    lines += [
        "]",
        "",
        "///|",
        'test "verified: posix quoting roundtrips through a real shell" {',
        "  for case in verified_cases {",
        "    assert_eq(@shellwords.quote_posix(case.input), case.posix)",
        "    assert_eq(@shellwords.split(case.posix).unwrap(), [case.input])",
        "  }",
        "}",
        "",
        "///|",
        'test "verified: powershell quoting roundtrips through PowerShell parameter binding" {',
        "  for case in verified_cases {",
        "    if case.powershell_checked {",
        "      assert_eq(@shellwords.quote_powershell(case.input), case.powershell)",
        "    }",
        "  }",
        "}",
        "",
        "///|",
        'test "verified: cmd quoting is stable" {',
        "  for case in verified_cases {",
        "    assert_eq(@shellwords.quote_cmd(case.input), case.cmd)",
        "  }",
        "}",
        "",
    ]
    return "\n".join(lines)


def check_table(text: str) -> int:
    """Compare freshly rendered text with the checked-in table.

    The leading comment block records the shell versions of the machine that
    generated the table, so only the MoonBit body (from the first ``///|``
    marker onward) is compared: CI runs a different bash and pwsh than a
    developer box, and those version lines must not count as drift.
    """
    try:
        with open(OUTPUT, encoding="utf-8", newline="") as handle:
            current = handle.read()
    except FileNotFoundError:
        print(f"{os.path.relpath(OUTPUT, ROOT)} is missing")
        return 1
    marker = "///|"
    if marker not in current or marker not in text:
        print(f"{os.path.relpath(OUTPUT, ROOT)} has no MoonBit body")
        return 1
    if current[current.index(marker):] != text[text.index(marker):]:
        print(f"{os.path.relpath(OUTPUT, ROOT)} is stale: rerun this script without --check")
        return 1
    print(f"{os.path.relpath(OUTPUT, ROOT)} is up to date")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
