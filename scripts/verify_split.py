#!/usr/bin/env python3
"""Cross-check ``split`` / ``split_with`` against real POSIX shells.

The library test suite checks its splitter with unit tests and property tests,
but those only compare the implementation with itself. This script feeds a
static corpus of simple command lines to the CLI, then asks real bash / dash /
zsh / ksh / mksh / sh processes to perform the same word splitting and compares
the argv byte for byte.

Cases that exercise the library's documented Windows extension (CRLF line
breaks/continuations) or features a POSIX shell cannot mirror (literal leading
``#`` with comments disabled, NUL bytes, multi-command rejection) stay in the
CLI-only checks; every other case runs through the shell oracle.

Usage (from the repository root):

    python scripts/verify_split.py
    python scripts/verify_split.py --require bash,dash,zsh,ksh,mksh,sh
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from verify_against_shell import ROOT  # noqa: E402
from verify_posix_shells import (  # noqa: E402
    candidate_shells,
    missing_required_shells,
    shell_command,
    shell_environment,
)

# (input, expected argv, comments_enabled, shell_oracle_safe)
SPLIT_CASES: list[tuple[str, list[str], bool, bool]] = [
    ("", [], False, True),
    ("   ", [], False, True),
    ("\t\n  \n", [], False, True),
    ("one", ["one"], False, True),
    ("one two three", ["one", "two", "three"], False, True),
    ("  one   two  ", ["one", "two"], False, True),
    ("a\tb c", ["a", "b", "c"], False, True),
    ("'hello world'", ["hello world"], False, True),
    ('"hello world"', ["hello world"], False, True),
    ("a'b c'd", ["ab cd"], False, True),
    ("'a\"b'", ['a"b'], False, True),
    ('"it\'s"', ["it's"], False, True),
    ("''", [""], False, True),
    ('""', [""], False, True),
    ("a''b", ["ab"], False, True),
    ("x '' y", ["x", "", "y"], False, True),
    ("a\\ b", ["a b"], False, True),
    ("\\'", ["'"], False, True),
    ("a\\#b", ["a#b"], False, True),
    ("\\\"quoted\\\"", ['"quoted"'], False, True),
    ('"a\\"b"', ['a"b'], False, True),
    ('"a\\\\b"', ["a\\b"], False, True),
    ('"a\\$b"', ["a$b"], False, True),
    ('"a\\`b"', ["a`b"], False, True),
    ('"a\\qb"', ["a\\qb"], False, True),
    ("a\\\nb", ["ab"], False, True),
    ("a\\\n  b", ["a", "b"], False, True),
    ('"a\\\nb"', ["ab"], False, True),
    ("'a\nb'", ["a\nb"], False, True),
    ("echo hi # ignored", ["echo", "hi"], True, True),
    ("a#b", ["a#b"], True, True),
    ("# only a comment", [], True, True),
    ("# lead\n# more\necho a\n\n   \n", ["echo", "a"], True, False),
    ("echo a\n# trailing", ["echo", "a"], True, True),
    ("echo a\n\\\n", ["echo", "a"], True, True),
    ("中文 '参数 一'", ["中文", "参数 一"], False, True),
    ("emoji 🍣 roll", ["emoji", "🍣", "roll"], False, True),
    ("naïve café", ["naïve", "café"], False, True),
    # CLI-only cases: literal leading `#` with comments disabled, and CRLF
    # handling (the library's documented Windows extension).
    ("#hash", ["#hash"], False, False),
    ("a #b", ["a", "#b"], False, False),
    ("a\r\n", ["a"], False, False),
]

# (input, expected stderr substring) -- all must exit with code 2.
ERROR_CASES: list[tuple[str, str]] = [
    ("ab'cd", "unterminated single quote at offset 2"),
    ('ab"cd', "unterminated double quote at offset 2"),
    ("abc\\", "trailing backslash at offset 3"),
    ('"ab\\', "unterminated double quote at offset 0"),
    ("a;b", "unsupported shell operator at offset 1"),
    ("a&b", "unsupported shell operator at offset 1"),
    ("a|b", "unsupported shell operator at offset 1"),
    ("a>b", "unsupported shell operator at offset 1"),
    ("a(b)", "unsupported shell operator at offset 1"),
    ("echo a\necho b", "unsupported shell operator at offset 6"),
    ("echo a\r\necho b", "unsupported shell operator at offset 6"),
    ("echo a\n# note", "unsupported shell operator at offset 6"),
    # Positions are UTF-16 code-unit offsets: a non-BMP emoji is two units.
    ("🍣'", "unterminated single quote at offset 2"),
    ("🍣 a;b", "unsupported shell operator at offset 4"),
]


def cli_split(input_text: str, comments: bool) -> list[str]:
    args = ["split", "--json"]
    if comments:
        args.append("--comments")
    args.extend(["--", input_text])
    completed = subprocess.run(
        ["moon", "run", "cmd/main", "--", *args],
        cwd=ROOT,
        capture_output=True,
        timeout=120,
    )
    if completed.returncode != 0:
        raise RuntimeError(
            f"split CLI failed for {input_text!r}: rc={completed.returncode} "
            f"stderr={completed.stderr.decode('utf-8', 'replace')[:300]!r}"
        )
    try:
        parsed = json.loads(completed.stdout.decode("utf-8"))
    except (ValueError, UnicodeDecodeError) as error:
        raise RuntimeError(f"invalid split JSON for {input_text!r}: {error}") from error
    if not isinstance(parsed, list) or not all(isinstance(item, str) for item in parsed):
        raise RuntimeError(f"split JSON is not a string array for {input_text!r}: {parsed!r}")
    return parsed


def run_shell_oracle(shell: str, shells: list[str], cases: list[tuple[int, str]]) -> list[str]:
    """Return one error string per failing case (empty list means all passed)."""
    env = shell_environment(shell, shells)
    lines = [
        "#!/bin/sh",
        "__sw_probe() {",
        "  printf 'COUNT=%s\\n' \"$#\"",
        "  for __sw_arg in \"$@\"; do",
        "    printf '%s' \"$__sw_arg\" | base64 | tr -d '\\n'",
        "    printf '\\n'",
        "  done",
        "}",
    ]
    for index, input_text in cases:
        lines.append(f"printf '__SW_CASE_{index}__\\n'")
        lines.append("__sw_probe " + input_text)
    handle = tempfile.NamedTemporaryFile(
        "w", suffix=".sh", delete=False, encoding="utf-8", newline="\n"
    )
    try:
        handle.write("\n".join(lines) + "\n")
        handle.close()
        completed = subprocess.run(
            shell_command(shell, handle.name),
            capture_output=True,
            env=env,
            timeout=180,
        )
    finally:
        try:
            os.unlink(handle.name)
        except OSError:
            pass
    if completed.returncode != 0:
        return [
            f"shell exited {completed.returncode}: "
            f"{completed.stderr.decode('utf-8', 'replace')[:300]}"
        ]
    output = completed.stdout.decode("ascii", "replace").splitlines()
    actual: dict[int, list[str]] = {}
    current: int | None = None
    expected_count: int | None = None
    for line in output:
        if line.startswith("__SW_CASE_") and line.endswith("__"):
            current = int(line[len("__SW_CASE_") : -2])
            expected_count = None
            actual[current] = []
        elif current is None:
            continue
        elif expected_count is None and line.startswith("COUNT="):
            expected_count = int(line.split("=", 1)[1])
        elif expected_count is not None:
            try:
                actual[current].append(base64.b64decode(line).decode("utf-8"))
            except (ValueError, UnicodeDecodeError) as error:
                return [f"case {current}: invalid base64 output: {error}"]
    errors: list[str] = []
    for index, input_text in cases:
        if index not in actual:
            errors.append(f"case {index} ({input_text!r}): shell produced no result")
            continue
        expected = SPLIT_CASES[index][1]
        if actual[index] != expected:
            errors.append(
                f"case {index} ({input_text!r}): expected {expected!r}, got {actual[index]!r}"
            )
    return errors


def oracle_case_selection(
    cases: list[tuple[str, list[str], bool, bool]],
) -> tuple[list[tuple[int, str]], int]:
    """Return the runnable shell-oracle cases and the count left CLI-only."""
    selected = [
        (index, input_text)
        for index, (input_text, _expected, _comments, oracle_safe) in enumerate(cases)
        if oracle_safe
    ]
    return selected, len(cases) - len(selected)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify POSIX splitting against real shells.")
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

    failures = 0
    for index, (input_text, expected, comments, _) in enumerate(SPLIT_CASES):
        try:
            actual = cli_split(input_text, comments)
        except RuntimeError as error:
            failures += 1
            print(f"FAIL [cli split case {index}] {error}")
            continue
        if actual != expected:
            failures += 1
            print(
                f"FAIL [cli split case {index}] input={input_text!r} comments={comments} "
                f"expected={expected!r} actual={actual!r}"
            )
    print(f"CLI split corpus: {len(SPLIT_CASES)} cases, {failures} failure(s)")

    error_failures = 0
    for input_text, expected_substring in ERROR_CASES:
        completed = subprocess.run(
            ["moon", "run", "cmd/main", "--", "split", "--json", "--", input_text],
            cwd=ROOT,
            capture_output=True,
            timeout=120,
        )
        stderr = completed.stderr.decode("utf-8", "replace")
        if completed.returncode != 2 or expected_substring not in stderr:
            error_failures += 1
            print(
                f"FAIL [cli split error] input={input_text!r} rc={completed.returncode} "
                f"expected stderr containing {expected_substring!r}, got {stderr[:200]!r}"
            )
    print(f"CLI split error corpus: {len(ERROR_CASES)} cases, {error_failures} failure(s)")
    failures += error_failures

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
        print("SKIP [shell split oracle] no POSIX shells found")
        return 1 if failures else 0

    oracle_cases, oracle_skipped = oracle_case_selection(SPLIT_CASES)
    if oracle_skipped:
        print(
            f"split oracle: {len(oracle_cases)} of {len(SPLIT_CASES)} cases run in shells; "
            f"{oracle_skipped} oracle-unsafe case(s) stay CLI-only (see docstring)"
        )
    for shell in shells:
        errors = run_shell_oracle(shell, shells, oracle_cases)
        if errors:
            failures += len(errors)
            print(f"FAIL [shell split oracle via {shell}] {len(errors)} case(s)")
            for error in errors[:10]:
                print(f"  {error}")
            if len(errors) > 10:
                print(f"  ... and {len(errors) - 10} more")
        else:
            skipped_note = f" ({oracle_skipped} skipped)" if oracle_skipped else ""
            print(
                f"OK   [shell split oracle via {shell}] "
                f"{len(oracle_cases)} cases{skipped_note}"
            )

    print(f"split verification: {failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
