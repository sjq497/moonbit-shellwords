#!/usr/bin/env python3
"""Check that the release version is consistent across the repository.

Checks:
* ``moon.mod`` version
* README installation snippet (``sjq497/shellwords@<version>``)
* top CHANGELOG entry (``## [<version>] - ...``)
* optional ``--tag`` (must be ``v<version>``)
* optional ``--ref`` (a ``refs/tags/...`` ref must equal ``v<version>``)

Usage:
    python scripts/check_release.py
    python scripts/check_release.py --tag v0.5.0
    python scripts/check_release.py --ref "$GITHUB_REF"
"""

from __future__ import annotations

import argparse
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read_text(name: str) -> str:
    with open(os.path.join(ROOT, name), encoding="utf-8") as handle:
        return handle.read()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", default="", help="expected git tag (vX.Y.Z)")
    parser.add_argument("--ref", default="", help="git ref (e.g. GITHUB_REF)")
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
    if f'"sjq497/shellwords@{version}"' not in readme:
        failures.append(
            f'README.md does not contain the install snippet "sjq497/shellwords@{version}"'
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

    if failures:
        for failure in failures:
            print(f"RELEASE CHECK FAILED: {failure}", file=sys.stderr)
        return 1
    print(f"release version {version} is consistent ({tag})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
