#!/usr/bin/env python3
"""Cross-check the quoting rules against real shells.

The script asks the MoonBit CLI for the quoted form of every entry in a
hand-picked corpus, feeds that form to a real shell, and compares the bytes the
shell produced with the original value. Cases that the shell reproduces exactly
are written to ``verified_cases.mbt`` as a table driven MoonBit test, together
with the tool versions that were used, so the check stays reproducible.

This file must stay UTF-8: the corpus contains CJK text and an emoji, and
re-encoding it through a GBK console silently mangles those entries.

Usage (from the repository root):

    python scripts/verify_against_shell.py            # verify + regenerate
    python scripts/verify_against_shell.py --check    # verify only, no writes

Environment overrides:

    SHELLWORDS_BASH   path to a POSIX shell   (default: bash)
    SHELLWORDS_PWSH   path to PowerShell      (default: powershell on Windows)
"""

from __future__ import annotations

import base64
import json
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT = os.path.join(ROOT, "verified_cases_test.mbt")

BASH = os.environ.get("SHELLWORDS_BASH", "bash")
PWSH = os.environ.get(
    "SHELLWORDS_PWSH",
    os.path.join(
        os.environ.get("SystemRoot", r"C:\Windows"),
        "System32",
        "WindowsPowerShell",
        "v1.0",
        "powershell.exe",
    ),
)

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
]


def run_cli(*args: str) -> str:
    """Run the MoonBit CLI and return its stdout."""
    completed = subprocess.run(
        ["moon", "run", "cmd/main", "--", *args],
        cwd=ROOT,
        capture_output=True,
    )
    if completed.returncode != 0:
        sys.stderr.write(completed.stderr.decode("utf-8", "replace"))
        raise SystemExit("moon run cmd/main failed")
    return completed.stdout.decode("utf-8")


def quote_with_cli(shell: str, values: list[str]) -> list[str]:
    """Quote every value in one CLI call; the CLI emits a JSON array."""
    payload = run_cli("quote", "--shell", shell, "--json", *values).strip()
    return json.loads(payload)


def _write_script(suffix: str, body: str, encoding: str = "utf-8") -> str:
    handle = tempfile.NamedTemporaryFile(
        "w", suffix=suffix, delete=False, encoding=encoding, newline="\n"
    )
    handle.write(body)
    handle.close()
    return handle.name


def bash_roundtrip(quoted: str, shell_executable: str) -> bytes:
    """Let a POSIX shell expand ``quoted`` and return the resulting bytes."""
    script = _write_script(
        ".sh",
        "#!/bin/sh\nprintf %s " + quoted + " | base64 | tr -d '\\n'\n",
    )
    try:
        completed = subprocess.run([shell_executable, script], capture_output=True)
    finally:
        os.unlink(script)
    if completed.returncode != 0:
        sys.stderr.write(completed.stderr.decode("utf-8", "replace"))
        raise SystemExit("shell rejected the quoted form")
    return base64.b64decode(completed.stdout.decode("ascii"))


POWERSHELL_PROBE = """\
# Argument-position oracle: the quoted form is pasted as the arguments of a
# function, exactly where a real command line would put it. A value such as -n
# must arrive as one string argument, not bind to a parameter.
function __shellwords_probe {
  param([Parameter(ValueFromRemainingArguments = $true)][string[]] $rest)
  if ($null -eq $rest) { $rest = @() }
  Write-Output ("COUNT=" + $rest.Count)
  foreach ($item in $rest) {
    if ($null -eq $item) { $item = "" }
    Write-Output ([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($item)))
  }
}
__shellwords_probe <QUOTED>
"""


def powershell_roundtrip(quoted: str, shell_executable: str) -> list[str] | None:
    """Return the argv PowerShell hands to a command for ``quoted``.

    The quoted form is placed in *argument position* (not in an expression), so
    parameter binding and array expansion behave like a real command line.
    Returns ``None`` when PowerShell rejects the form outright.
    """
    script = _write_script(
        ".ps1",
        POWERSHELL_PROBE.replace("<QUOTED>", quoted),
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
        completed = subprocess.run(command, capture_output=True)
    finally:
        os.unlink(script)
    if completed.returncode != 0:
        sys.stderr.write(completed.stderr.decode("utf-8", "replace"))
        return None
    lines = completed.stdout.decode("ascii").splitlines()
    if not lines or not lines[0].startswith("COUNT="):
        return None
    count = int(lines[0].split("=", 1)[1])
    values = [base64.b64decode(line).decode("utf-8") for line in lines[1:]]
    if len(values) != count:
        return None
    return values


def tool_version(command: list[str]) -> str:
    try:
        completed = subprocess.run(command, capture_output=True)
    except OSError:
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
        elif ord(ch) < 0x20:
            out.append("\\u{%X}" % ord(ch))
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def main() -> int:
    posix_quoted = quote_with_cli("posix", CORPUS)
    powershell_quoted = quote_with_cli("powershell", CORPUS)
    cmd_quoted = quote_with_cli("cmd", CORPUS)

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
    if "--check" in sys.argv:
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
        "// Every `powershell` column was pasted in argument position and read back",
        "// from the receiving command's argv by:",
        f"//   {pwsh_version}",
        "// The `cmd` column follows the documented CreateProcess/MSVCRT argument",
        "// parsing rules and is covered by the golden tests instead.",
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
        'test "verified: powershell quoting roundtrips through a real shell" {',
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
    generated the table, so only the body is compared: CI runs a different bash
    and pwsh than a developer box, and those differences must not count as
    drift.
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
