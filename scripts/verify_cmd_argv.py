#!/usr/bin/env python3
"""Check `quote_cmd` against a real cmd.exe and a real argv parser.

`verified_cases_test.mbt` can only assert that `quote_cmd` returns what it
returned last time, so this script supplies the missing oracle: every corpus
value is quoted by the library, pasted after `cmd.exe /c`, and the argument the
target program actually receives is compared byte for byte.

The prefix (interpreter + dump script) is quoted with `subprocess.list2cmdline`,
which is an independent implementation of the MSVCRT rules, so the library is
never used to validate itself.

Usage (from the repository root, Windows only):

    python scripts/verify_cmd_argv.py

On a non-Windows machine the script reports "skipped" and exits 0, so the
cross-platform CI matrix can call it unconditionally.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from verify_against_shell import CORPUS, quote_with_cli  # noqa: E402

DUMP = """\
import json, sys
print(json.dumps(sys.argv[1:]))
"""

# Documented boundaries of the cmd.exe command line, not bugs in `quote_cmd`.
# Each entry must still be listed here only while it really cannot roundtrip;
# the script complains when a listed case starts passing.
KNOWN_LIMITATIONS = {
    "line\nbreak": "cmd.exe ends the line at CR/LF even inside double quotes",
    "%PATH%": "cmd.exe expands %VAR% even inside double quotes",
}


def write_dump_script() -> str:
    handle = tempfile.NamedTemporaryFile(
        "w", suffix=".py", delete=False, encoding="utf-8", newline="\n"
    )
    handle.write(DUMP)
    handle.close()
    return handle.name


def cmd_roundtrip(quoted: str, dump_script: str) -> list[str] | None:
    """Run ``quoted`` through ``cmd.exe /c`` and return the argv it produced."""
    inner = subprocess.list2cmdline([sys.executable, dump_script]) + " " + quoted
    # `cmd /c ""prog" args"` is the documented form that survives a quoted
    # executable path; a bare `cmd /c "..."` would strip the quotes and hand the
    # metacharacters back to cmd's parser.
    command_line = 'cmd.exe /c "' + inner + '"'
    completed = subprocess.run(command_line, capture_output=True)
    if completed.returncode != 0:
        sys.stderr.write(completed.stderr.decode("utf-8", "replace"))
        return None
    try:
        return json.loads(completed.stdout.decode("utf-8").strip())
    except ValueError:
        sys.stderr.write(completed.stdout.decode("utf-8", "replace"))
        return None


def main() -> int:
    if os.name != "nt":
        print("skipped: cmd.exe is only available on Windows")
        return 0

    quoted = quote_with_cli("cmd", CORPUS)
    dump_script = write_dump_script()
    failures = 0
    skipped = 0
    try:
        for index, value in enumerate(CORPUS):
            actual = cmd_roundtrip(quoted[index], dump_script)
            if value in KNOWN_LIMITATIONS:
                if actual == [value]:
                    print(
                        f"NOTE {value!r} roundtrips now; drop it from KNOWN_LIMITATIONS"
                    )
                else:
                    skipped += 1
                continue
            if actual != [value]:
                failures += 1
                print(f"CMD MISMATCH {value!r}: quoted {quoted[index]!r} -> {actual!r}")
    finally:
        os.unlink(dump_script)

    print(
        f"corpus: {len(CORPUS)} values, {failures} mismatch(es), "
        f"{skipped} documented limitation(s)"
    )
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
