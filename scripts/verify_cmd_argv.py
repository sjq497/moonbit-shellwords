#!/usr/bin/env python3
"""Check `quote_cmd` against a real cmd.exe and a real argv parser.

`verified_cases_test.mbt` can only assert that `quote_cmd` returns what it
returned last time, so this script supplies the missing oracle: every corpus
value is quoted by the library, pasted after `cmd.exe /c`, and the argument the
target program actually receives is compared byte for byte.

The interpreter/redirect prefix and dump-script token are quoted with the
independent cmd-aware helper below (handling spaces, `&`, `%` and token
delimiters), and the dump script is invoked by relative basename from its own
directory so a TEMP path with metacharacters never reaches cmd.exe raw. The
library under test is never used to validate itself.

Usage (from the repository root, Windows only):

    python scripts/verify_cmd_argv.py

On a non-Windows machine the script reports "skipped" and exits 0, so the
cross-platform CI matrix can call it unconditionally.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from verify_against_shell import CORPUS, quote_cmd_lexical  # noqa: E402

DUMP = """\
import json, sys
print(json.dumps(sys.argv[1:]))
"""

# Direct cmd quoting now caret-escapes `%` (and batch quoting doubles it), so
# percent expansion is no longer a documented loss. Only LF truncation remains
# unrepresentable on a one-line cmd.exe command line.
KNOWN_LIMITATIONS = {
    "line\nbreak": (
        "cmd.exe ends the command line at LF even inside double quotes",
        lambda value, actual: actual == [value.split("\n", 1)[0]],
    ),
}

# Extra percent-focused cases (the shared corpus only has "%PATH%") exercised
# without changing the published 86-value corpus/table count.
PERCENT_CASES = [
    "%PATH%",
    "%",
    "%%",
    "%1",
    "%*",
    "100%",
    "a%PATH%b",
    "a b%PATH%",
    "a&b%PATH%",
    'a"%PATH%',
    "%PATH% tail&echo INJECTED",
    "x%y%z",
]

# Extra arguments used to catch cross-argument quote-state corruption. Both
# contain cmd.exe syntax, so an unbalanced quote in a previous argument turns
# them into real commands instead of argv elements.
SENTINELS = ["tail&echo INJECTED", "head^&|<>()"]


def write_dump_script() -> str:
    handle = tempfile.NamedTemporaryFile(
        "w", suffix=".py", delete=False, encoding="utf-8", newline="\n"
    )
    handle.write(DUMP)
    handle.close()
    return handle.name


def cmd_quote_prefix_token(value: str) -> str:
    """Quote a program/redirect path for cmd.exe without the library under test.

    ``subprocess.list2cmdline`` implements only MSVCRT quoting and leaves cmd
    metacharacters such as ``&`` active, so a valid TEMP/interpreter path like
    ``C:\\Users\\A&B\\Temp`` breaks the oracle before the tested argument is
    even parsed. This independent helper keeps ordinary paths compact and uses
    cmd's caret layer (caret-escaped structural quotes plus caret-escaped syntax
    characters and ``%``) for paths containing cmd syntax, whitespace or token
    delimiters. Windows program paths cannot contain ASCII double quotes.
    """
    if '"' in value:
        raise ValueError("cmd program/redirect paths cannot contain double quotes")
    if value == "":
        return '^"^"'
    syntax = set(' \t&|<>^();,=%')
    if not any(char in syntax for char in value):
        return value
    out = ['^"']
    for char in value:
        if char in syntax:
            out.append("^")
        out.append(char)
    out.append('^"')
    return "".join(out)


def run_cmd(
    quoted_args: list[str],
    dump_script: str,
    redirect: str | None = None,
    cwd: str | None = None,
):
    """Run quoted argument fragments through ``cmd.exe /c``.

    ``dump_script`` should be relative to ``cwd`` (the caller's ``cmd_roundtrip``
    passes its basename) so a TEMP path containing ``&`` never appears raw in
    the command line.
    """
    inner = (
        cmd_quote_prefix_token(sys.executable)
        + " "
        + cmd_quote_prefix_token(dump_script)
        + " "
        + " ".join(quoted_args)
    )
    if redirect is not None:
        inner += " > " + cmd_quote_prefix_token(redirect)
    # `cmd /d /c ""prog" args"` disables AutoRun registry commands (which can
    # otherwise pollute the oracle) and is the documented form that survives a
    # quoted executable path; a bare `cmd /c "..."` would strip the quotes and
    # hand the metacharacters back to cmd's parser.
    command_line = 'cmd.exe /d /c "' + inner + '"'
    try:
        return subprocess.run(
            command_line, cwd=cwd, capture_output=True, timeout=60
        )
    except subprocess.TimeoutExpired:
        sys.stderr.write("cmd.exe timed out after 60s\n")
        return None


def cmd_roundtrip(
    quoted_args: list[str], dump_script: str, redirect: str | None = None
) -> list[str] | None:
    """Return the argv a real cmd.exe handed to the dump script."""
    dump_path = os.path.abspath(dump_script)
    completed = run_cmd(
        quoted_args,
        os.path.basename(dump_path),
        redirect,
        cwd=os.path.dirname(dump_path),
    )
    if completed is None:
        return None
    if completed.returncode != 0:
        sys.stderr.write(completed.stderr.decode("utf-8", "replace"))
        return None
    try:
        return json.loads(completed.stdout.decode("utf-8").strip())
    except ValueError:
        sys.stderr.write(completed.stdout.decode("utf-8", "replace"))
        return None


def redirect_failure_message(
    completed, redirected: list[str] | None, value: str
) -> str | None:
    """Describe a failed redirect roundtrip, tolerating a timeout (None)."""
    if completed is None:
        return (
            f"CMD REDIRECT TIMEOUT/MISSING {value!r}: "
            "cmd.exe timed out or did not return"
        )
    if (
        completed.returncode != 0
        or completed.stdout.strip()
        or redirected != [value]
    ):
        return (
            f"CMD REDIRECT MISMATCH {value!r}: "
            f"stdout={completed.stdout!r} file={redirected!r} "
            f"stderr={completed.stderr[:200]!r}"
        )
    return None


def cleanup_temps(script: str | None, directory: str | None) -> None:
    """Remove verification artifacts without masking an earlier failure."""
    if script is not None:
        try:
            os.unlink(script)
        except OSError:
            pass
    if directory is not None:
        shutil.rmtree(directory, ignore_errors=True)


def main() -> int:
    if os.name != "nt":
        print("skipped: cmd.exe is only available on Windows")
        return 0
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="backslashreplace")
        except (AttributeError, ValueError):
            pass

    cases = list(CORPUS)
    for value in PERCENT_CASES:
        if value not in cases:
            cases.append(value)
    quoted = quote_cmd_lexical(cases)
    sentinel_quoted = quote_cmd_lexical(SENTINELS)
    failures = 0
    skipped = 0
    stale = 0
    dump_script: str | None = None
    redirect_dir: str | None = None
    try:
        # Setup happens inside the try block so a failure while creating the
        # dump script or temp directory still reaches the guarded cleanup.
        dump_script = write_dump_script()
        redirect_dir = tempfile.mkdtemp(prefix="shellwords-cmd-redirect-")
        for index, value in enumerate(cases):
            actual = cmd_roundtrip([quoted[index]], dump_script)
            if value in KNOWN_LIMITATIONS:
                reason, matches_expected_failure = KNOWN_LIMITATIONS[value]
                if actual == [value]:
                    stale += 1
                    print(
                        f"STALE LIMITATION {value!r} roundtrips now; "
                        "drop it from KNOWN_LIMITATIONS"
                    )
                elif matches_expected_failure(value, actual):
                    skipped += 1
                else:
                    failures += 1
                    print(
                        f"CMD LIMITATION MISMATCH {value!r}: quoted "
                        f"{quoted[index]!r} -> {actual!r}; expected the documented "
                        f"lossy result ({reason})"
                    )
                continue
            if actual != [value]:
                failures += 1
                print(
                    f"CMD MISMATCH {value!r}: quoted {quoted[index]!r} -> {actual!r}"
                )
                continue
            # The same value must stay one argument when followed or preceded by
            # an argument full of cmd.exe metacharacters.
            for first, second, expected in [
                (quoted[index], sentinel_quoted[0], [value, SENTINELS[0]]),
                (sentinel_quoted[1], quoted[index], [SENTINELS[1], value]),
            ]:
                context_actual = cmd_roundtrip([first, second], dump_script)
                if context_actual != expected:
                    failures += 1
                    print(
                        f"CMD CONTEXT MISMATCH {value!r}: "
                        f"{expected!r} -> {context_actual!r}"
                    )
            # Redirection must not be swallowed as an argument after a value
            # containing an embedded double quote.
            if '"' in value:
                redirect_path = os.path.join(redirect_dir, f"out-{index}.txt")
                completed = run_cmd([quoted[index]], dump_script, redirect_path)
                redirected = None
                try:
                    with open(redirect_path, encoding="utf-8") as handle:
                        redirected = json.load(handle)
                except (OSError, ValueError):
                    pass
                redirect_error = redirect_failure_message(
                    completed, redirected, value
                )
                if redirect_error is not None:
                    failures += 1
                    print(redirect_error)
    finally:
        cleanup_temps(dump_script, redirect_dir)

    print(
        f"corpus: {len(cases)} values ({len(CORPUS)} shared + "
        f"{len(cases) - len(CORPUS)} percent cases), {failures} mismatch(es), "
        f"{skipped} documented limitation(s), {stale} stale limitation(s)"
    )
    return 1 if failures or stale else 0


if __name__ == "__main__":
    raise SystemExit(main())
