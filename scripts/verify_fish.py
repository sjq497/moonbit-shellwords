#!/usr/bin/env python3
"""Verify Fish quoting and rendering against a real Fish executable.

The script checks four things with a real ``fish --no-config`` process:

1. every value in the shared corpus is quoted by the CLI and round-trips as
   exactly one Fish argument;
2. ``render --shell fish`` produces an argv-exact command for a real Python
   child process;
3. keyword-shaped, assignment-shaped and code-executing program names (``!``,
   ``time``, ``a=b``, ``.``, ``source``, ``eval``, ...) cannot execute their
   arguments;
4. a literal ``~`` redirect target is written under the current directory
   instead of expanding to the user's home directory.

Usage (from the repository root):

    python3 scripts/verify_fish.py --require-fish

Fish is installed on most Linux distributions (``apt-get install fish``) and
in MSYS2 (``pacman -S fish``). On Windows the script also looks in the common
MSYS2 roots and honours ``SHELLWORDS_FISH`` / ``MSYS2_ROOT``.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from verify_against_shell import CORPUS, run_cli  # noqa: E402


def find_fish() -> str:
    override = os.environ.get("SHELLWORDS_FISH")
    if override:
        # An explicit override is authoritative: do not silently fall back to
        # a different Fish installation when the requested path is missing.
        return override if os.path.isfile(override) else ""
    candidates: list[str] = []
    found = shutil.which("fish")
    if found:
        candidates.append(found)
    if os.name == "nt":
        roots: list[str] = []
        for key in ("MSYS2_ROOT", "MSYSTEM_PREFIX"):
            value = os.environ.get(key)
            if value:
                roots.append(value)
                if key == "MSYSTEM_PREFIX":
                    # MSYSTEM_PREFIX points at e.g. <root>/ucrt64; include root.
                    roots.append(os.path.dirname(value))
        roots.extend([r"C:\msys64", r"C:\msys32", r"D:\msys64", r"D:\msys2"])
        for root in roots:
            candidates.extend(
                [
                    os.path.join(root, "usr", "bin", "fish.exe"),
                    os.path.join(root, "bin", "fish.exe"),
                ]
            )
    else:
        candidates.extend(
            ["/usr/bin/fish", "/usr/local/bin/fish", "/opt/homebrew/bin/fish"]
        )
    for candidate in candidates:
        if candidate and os.path.isfile(candidate):
            return candidate
    return ""


def fish_env(fish_exe: str) -> dict[str, str]:
    env = os.environ.copy()
    bindir = os.path.dirname(os.path.abspath(fish_exe))
    env["PATH"] = bindir + os.pathsep + env.get("PATH", "")
    # Git/MSYS shells otherwise rewrite Unix-looking arguments such as /tmp/x.
    env["MSYS2_ARG_CONV_EXCL"] = "*"
    return env


def run_fish_script(
    fish_exe: str, script: str, cwd: str, timeout: int = 120
) -> subprocess.CompletedProcess:
    handle = tempfile.NamedTemporaryFile(
        "w", suffix=".fish", delete=False, encoding="utf-8", newline="\n"
    )
    handle.write(script)
    handle.close()
    try:
        try:
            return subprocess.run(
                [fish_exe, "--no-config", handle.name],
                cwd=cwd,
                env=fish_env(fish_exe),
                capture_output=True,
                timeout=timeout,
            )
        except subprocess.TimeoutExpired:
            return subprocess.CompletedProcess(
                [fish_exe], 124, b"", f"fish timed out after {timeout}s".encode()
            )
        except OSError as error:
            return subprocess.CompletedProcess(
                [fish_exe], 127, b"", f"cannot run fish: {error}".encode()
            )
    finally:
        os.unlink(handle.name)


def fish_quote_roundtrip(
    fish_exe: str, quoted: str, cwd: str
) -> tuple[list[str] | None, str]:
    script = (
        "function __sw_probe\n"
        "  printf 'COUNT=%s\\n' (count $argv)\n"
        "  for a in $argv\n"
        "    printf 'ARG=%s\\n' (string escape --style=url -- $a)\n"
        "  end\n"
        "end\n"
        "__sw_probe " + quoted + "\n"
    )
    completed = run_fish_script(fish_exe, script, cwd)
    if completed.returncode != 0:
        return None, completed.stderr.decode("utf-8", "replace")
    lines = completed.stdout.decode("utf-8", "replace").splitlines()
    if not lines or not lines[0].startswith("COUNT="):
        return None, "probe did not print COUNT: " + repr(lines[:3])
    try:
        count = int(lines[0].split("=", 1)[1])
        values = [
            urllib.parse.unquote_to_bytes(line[4:]).decode("utf-8")
            for line in lines[1:]
            if line.startswith("ARG=")
        ]
    except (ValueError, UnicodeDecodeError) as error:
        return None, f"cannot decode probe output: {error}"
    if len(values) != count:
        return None, f"count mismatch: {count} != {len(values)}"
    return values, ""


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--require-fish",
        action="store_true",
        help="fail instead of skipping when no fish executable is available",
    )
    args = parser.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="backslashreplace")
        except (AttributeError, ValueError):
            pass

    fish_exe = find_fish()
    if not fish_exe:
        override = os.environ.get("SHELLWORDS_FISH")
        if override:
            print(
                f"SHELLWORDS_FISH does not exist or is not a file: {override}",
                file=sys.stderr,
            )
            return 1
        if args.require_fish:
            print("fish executable not found (set SHELLWORDS_FISH)", file=sys.stderr)
            return 1
        print("SKIP [fish verification] no fish executable found")
        return 0

    try:
        version = subprocess.run(
            [fish_exe, "--version"],
            capture_output=True,
            env=fish_env(fish_exe),
            timeout=20,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f"cannot query fish version: {error}", file=sys.stderr)
        return 1
    print(
        f"{fish_exe} ["
        + version.stdout.decode("utf-8", "replace").strip()
        + "]"
    )
    work = tempfile.mkdtemp(prefix="shellwords-fish-")
    failures = 0
    try:
        # 1. quote --shell fish round-trips the shared corpus through real Fish.
        quoted_payload = run_cli(
            "quote", "--shell", "fish", "--json", "--", *CORPUS
        ).strip()
        quoted = json.loads(quoted_payload)
        if len(quoted) != len(CORPUS):
            print(
                f"CLI returned {len(quoted)} quoted value(s) for {len(CORPUS)} inputs",
                file=sys.stderr,
            )
            return 1
        for index, (value, text) in enumerate(zip(CORPUS, quoted)):
            actual, error = fish_quote_roundtrip(fish_exe, text, work)
            if actual != [value]:
                failures += 1
                print(
                    f"FISH QUOTE MISMATCH [{index}] {value!r}: quoted {text!r} "
                    f"-> {actual!r} {error}"
                )
        if not failures:
            print(f"OK   [quote --shell fish: {len(CORPUS)} values]")

        # 2. render --shell fish preserves argv for a real child process.
        # MSYS2 Fish expects Cygwin-style program paths; convert Windows
        # backslash paths to forward slashes for the executable and script.
        fish_python = sys.executable.replace("\\", "/") if os.name == "nt" else sys.executable
        dump = os.path.join(work, "dump.py")
        with open(dump, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(
                "import json, sys\nprint(json.dumps(sys.argv[1:], ensure_ascii=True))\n"
            )
        fish_dump = dump.replace("\\", "/") if os.name == "nt" else dump
        render_values = [
            value for value in CORPUS if "\x00" not in value
        ] + ["'; touch PWNED; #", "$(touch PWNED2)", "(touch PWNED3)", "%self"]
        line = run_cli(
            "render",
            "--shell",
            "fish",
            "--",
            fish_python,
            fish_dump,
            *render_values,
        ).rstrip("\r\n")
        completed = run_fish_script(fish_exe, line + "\n", work)
        try:
            rendered_argv = json.loads(completed.stdout.decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            rendered_argv = None
        if completed.returncode != 0 or rendered_argv != render_values:
            failures += 1
            print(
                "FISH RENDER MISMATCH: "
                f"line={line!r} argv={rendered_argv!r} "
                f"stderr={completed.stderr.decode('utf-8', 'replace')[:300]!r}"
            )
        else:
            print("OK   [render --shell fish: argv round-trip]")

        # 3. Keyword-shaped program names use env and remain executable.
        keyword_cases = [
            (["time", "--version"], "command env 'time' --version"),
            (["!", "echo", "PWNED"], "command env '!' echo PWNED"),
            (["if", "x"], "command env 'if' x"),
            (["a=b", "sh", "-c", "echo PWNED"], "'a=b' sh -c 'echo PWNED'"),
            ([".", "pwn.fish"], "command env '.' pwn.fish"),
            (["source", "pwn.fish"], "command env 'source' pwn.fish"),
            (["eval", "echo PWNED"], "command env 'eval' 'echo PWNED'"),
            (["exit", "0"], "command env 'exit' 0"),
            (
                ["trap", "touch PWNED", "EXIT"],
                "command env 'trap' 'touch PWNED' EXIT",
            ),
            (
                ["alias", "x; end; touch PWNED; function y", "true"],
                "command env 'alias' 'x; end; touch PWNED; function y' true",
            ),
            (["funced", "x", "y"], "command env 'funced' x y"),
            (
                ["__fish_echo", "echo", "PWNED"],
                "command env '__fish_echo' echo PWNED",
            ),
            (
                ["fish_config", "prompt", "choose", "../../pwn"],
                "command env 'fish_config' prompt choose ../../pwn",
            ),
        ]
        for keyword_args, expected_line in keyword_cases:
            keyword_line = run_cli(
                "render", "--shell", "fish", "--", *keyword_args
            ).rstrip("\r\n")
            if keyword_line != expected_line:
                failures += 1
                print(
                    f"FISH KEYWORD RENDER MISMATCH: {keyword_args!r} "
                    f"-> {keyword_line!r}, expected {expected_line!r}"
                )
        if not failures:
            print("OK   [render --shell fish: keyword programs use env]")

        # None of the keyword/assignment/builtin-shaped program names may
        # execute their arguments in a real Fish process.
        with open(os.path.join(work, "pwn.fish"), "w", encoding="utf-8", newline="\n") as handle:
            handle.write("echo PWNED\n")
        hostile_programs = [
            ["!", "echo", "PWNED"],
            ["if", "echo", "PWNED"],
            ["a=b", "sh", "-c", "echo PWNED"],
            [".", "pwn.fish"],
            ["source", "pwn.fish"],
            ["eval", "echo PWNED"],
            ["exit", "0"],
            ["trap", "touch PWNED", "EXIT"],
            ["alias", "x; end; touch PWNED; function y", "true"],
            ["__fish_echo", "echo", "PWNED"],
            [
                "__fish_argcomplete_complete",
                "python",
                "-c",
                "open('PWNED2','w').write('x')",
            ],
            [
                "__fish_cache_sourced_completions",
                "python",
                "-c",
                "print('echo PWNED_CACHE')",
            ],
            ["__fish_complete_list", "x", "echo PWNED_LIST", "a", "b"],
            [
                "funced",
                "--editor=fish --no-config",
                "x\nend\necho PWNED_FUNCED\nfunction y",
            ],
            ["fish_config", "prompt", "choose", "../../pwn"],
        ]
        for program_args in hostile_programs:
            hostile_line = run_cli(
                "render", "--shell", "fish", "--", *program_args
            ).rstrip("\r\n")
            completed = run_fish_script(
                fish_exe, hostile_line + "\necho STILL_HERE\n", work
            )
            if b"PWNED" in completed.stdout or b"STILL_HERE" not in completed.stdout:
                failures += 1
                print(
                    f"FISH PROGRAM INJECTION: {program_args!r} rendered {hostile_line!r} "
                    f"stdout={completed.stdout!r}"
                )
        if not failures:
            print("OK   [render --shell fish: hostile program names do not execute]")

        # A user-defined function named `env` must not intercept the external
        # launcher used by forced program positions (`command env`).
        env_shadow_line = run_cli(
            "render", "--shell", "fish", "--", "time", "--version"
        ).rstrip("\r\n")
        completed = run_fish_script(
            fish_exe,
            "function env\n  echo ENV_FUNC_RAN $argv\nend\n"
            + env_shadow_line
            + "\necho STILL_HERE\n",
            work,
        )
        if (
            b"ENV_FUNC_RAN" in completed.stdout
            or b"STILL_HERE" not in completed.stdout
        ):
            failures += 1
            print(
                "FISH ENV SHADOW INTERCEPT: "
                f"line={env_shadow_line!r} stdout={completed.stdout!r} "
                f"stderr={completed.stderr[:200]!r}"
            )
        else:
            print("OK   [render --shell fish: forced launcher bypasses env function]")

        # 4. A literal `~` redirect target must not expand to the home directory.
        tilde_dir = os.path.join(work, "~")
        os.makedirs(tilde_dir, exist_ok=True)
        redirect_line = run_cli(
            "render",
            "--shell",
            "fish",
            "--redirect",
            "~/out.txt",
            "--",
            fish_python,
            fish_dump,
            "HELLO",
        ).rstrip("\r\n")
        completed = run_fish_script(fish_exe, redirect_line + "\n", work)
        literal_file = os.path.join(tilde_dir, "out.txt")
        literal_ok = False
        try:
            with open(literal_file, encoding="utf-8") as handle:
                literal_ok = json.load(handle) == ["HELLO"]
        except (OSError, ValueError):
            literal_ok = False
        if completed.returncode != 0 or not literal_ok:
            failures += 1
            print(
                "FISH REDIRECT MISMATCH: "
                f"line={redirect_line!r} literal={literal_ok} "
                f"stderr={completed.stderr.decode('utf-8', 'replace')[:300]!r}"
            )
        else:
            print("OK   [render --shell fish: literal ~ redirect]")

        for marker in ("PWNED", "PWNED2", "PWNED3"):
            if os.path.exists(os.path.join(work, marker)):
                failures += 1
                print(f"FISH INJECTION: unexpected file {marker}")
    finally:
        shutil.rmtree(work, ignore_errors=True)

    print(f"fish verification: {failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
