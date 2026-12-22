#!/usr/bin/env python3
"""Check that the release version is consistent across the repository.

Checks:
* ``moon.mod`` version
* README installation snippet inside a ``moonbit`` fenced block
  (``import { "sjq497/shellwords@<version>" }``)
* top CHANGELOG entry (``## [<version>] - ...``)
* optional ``--tag`` (must be ``v<version>``)
* optional ``--ref`` (a ``refs/tags/...`` ref must equal ``v<version>``)
* optional ``--require-clean`` (no staged, unstaged or untracked files; run
  before ``moon package`` / ``moon publish`` because MoonBit packages
  untracked, non-ignored files too)

Usage:
    python scripts/check_release.py
    python scripts/check_release.py --tag v0.7.0
    python scripts/check_release.py --ref "$GITHUB_REF"
    python scripts/check_release.py --tag v0.7.0 --require-clean
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INSTALL_BLOCK_RE = re.compile(
    r'```moonbit[^\n]*\n\s*import\s*\{\s*"sjq497/shellwords@([^"]+)"\s*,?\s*\}',
    re.DOTALL,
)


def read_text(name: str) -> str:
    with open(os.path.join(ROOT, name), encoding="utf-8") as handle:
        return handle.read()


def check_clean_worktree(root: str) -> list[str]:
    """Fail when git reports staged, unstaged or untracked non-ignored files."""
    try:
        completed = subprocess.run(
            ["git", "-C", root, "status", "--porcelain", "--untracked-files=all"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
    except OSError as error:
        return [f"cannot run git status for --require-clean: {error}"]
    if completed.returncode != 0:
        detail = (completed.stderr or completed.stdout).strip()
        return [f"git status failed for --require-clean: {detail}"]
    paths = [line for line in completed.stdout.splitlines() if line.strip()]
    if not paths:
        return []
    preview = ", ".join(line.strip() for line in paths[:8])
    if len(paths) > 8:
        preview += f", ... ({len(paths)} total)"
    return [
        "working tree is not clean; commit, stash or remove these paths before "
        f"packaging/publishing: {preview}"
    ]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", default="", help="expected git tag (vX.Y.Z)")
    parser.add_argument("--ref", default="", help="git ref (e.g. GITHUB_REF)")
    parser.add_argument(
        "--require-clean",
        action="store_true",
        help="fail if git status reports staged, unstaged or untracked files",
    )
    args = parser.parse_args(argv)

    failures: list[str] = []
    moon_mod = read_text("moon.mod")
    match = re.search(r'^version\s*=\s*"([^"]+)"', moon_mod, re.MULTILINE)
    if not match:
        print("moon.mod has no version field", file=sys.stderr)
        return 1
    version = match.group(1)
    tag = "v" + version

    readme = read_text("README.md")
    install_versions = INSTALL_BLOCK_RE.findall(readme)
    if not install_versions:
        failures.append(
            "README.md has no moonbit install block importing "
            f'"sjq497/shellwords@{version}"'
        )
    elif any(found != version for found in install_versions):
        failures.append(
            "README.md moonbit install block version(s) "
            f"{install_versions!r} do not match moon.mod {version!r}"
        )

    changelog = read_text("CHANGELOG.md")
    first_entry = re.search(r"^## \[([^\]]+)\]", changelog, re.MULTILINE)
    if not first_entry:
        failures.append("CHANGELOG.md has no '## [version]' entry")
    elif first_entry.group(1) != version:
        failures.append(
            f"CHANGELOG.md top entry is {first_entry.group(1)!r}, expected {version!r}"
        )

    if args.tag and args.tag != tag:
        failures.append(f"--tag {args.tag!r} does not match {tag!r}")
    if args.ref.startswith("refs/tags/"):
        ref_tag = args.ref[len("refs/tags/") :]
        if ref_tag != tag:
            failures.append(f"tag ref {ref_tag!r} does not match {tag!r}")
    if args.require_clean:
        failures.extend(check_clean_worktree(ROOT))

    if failures:
        for failure in failures:
            print(f"RELEASE CHECK FAILED: {failure}", file=sys.stderr)
        return 1
    print(f"release version {version} is consistent ({tag})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
