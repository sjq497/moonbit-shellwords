#!/usr/bin/env python3
"""Check that the release version is consistent across the repository.

Checks:
* ``moon.mod`` version, package name, repository URL, README, license and
  description metadata
* README installation snippet inside a ``moonbit`` fenced block
  (``import { "sjq497/shellwords@<version>" }``)
* top CHANGELOG entry (``## [<version>] - ...``)
* optional ``--tag`` (must be ``v<version>``)
* optional ``--ref`` (tag refs must equal ``v<version>``; branch refs and
  malformed refs are validated)
* optional ``--require-tag-at-head`` (git tag must exist and peel to HEAD)
* optional ``--require-clean`` (no staged, unstaged or untracked files; run
  before ``moon package`` / ``moon publish`` because MoonBit packages
  untracked, non-ignored files too)

Usage:
    python scripts/check_release.py
    python scripts/check_release.py --tag v0.8.0
    python scripts/check_release.py --ref "$GITHUB_REF"
    python scripts/check_release.py --tag v0.8.0 --require-tag-at-head --require-clean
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
            timeout=30,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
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


def git_run(root: str, *args: str) -> subprocess.CompletedProcess[str] | None:
    """Run one git command, returning None when git is unavailable."""
    try:
        return subprocess.run(
            ["git", "-C", root, *args],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None


def check_tag_at_head(root: str, tag: str) -> list[str]:
    """Fail unless ``refs/tags/<tag>`` exists and peels to HEAD."""
    tag_ref = f"refs/tags/{tag}"
    completed = git_run(root, "rev-parse", "--verify", "--quiet", f"{tag_ref}^{{commit}}")
    if completed is None:
        return [f"cannot run git to verify tag {tag!r}"]
    if completed.returncode != 0 or not completed.stdout.strip():
        return [f"tag {tag!r} does not exist in this repository"]
    tag_commit = completed.stdout.strip()
    head = git_run(root, "rev-parse", "--verify", "HEAD")
    if head is None or head.returncode != 0 or not head.stdout.strip():
        return [f"cannot resolve HEAD to verify tag {tag!r}"]
    head_commit = head.stdout.strip()
    if tag_commit != head_commit:
        return [
            f"tag {tag!r} points to {tag_commit[:12]}, not HEAD {head_commit[:12]}"
        ]
    return []


def valid_git_ref(ref: str) -> bool:
    """Validate a full git ref accepted by --ref.

    Accepts non-empty ``refs/tags/...``, ``refs/heads/...`` and
    ``refs/pull/...`` names while rejecting malformed names that would slip
    through a prefix-only check (empty suffixes, ``..`` traversal, control
    characters, forbidden ref characters, dot/lock components).
    """
    if not ref or ref == "@":
        return False
    if not (
        ref.startswith("refs/tags/")
        or ref.startswith("refs/heads/")
        or ref.startswith("refs/pull/")
    ):
        return False
    if ref.endswith("/") or ref.endswith(".") or "//" in ref:
        return False
    if ".." in ref or "@{" in ref:
        return False
    if re.search(r"[\x00-\x20\x7f~^:?*\[\\]", ref):
        return False
    for component in ref.split("/"):
        if (
            not component
            or component.startswith(".")
            or component.endswith(".lock")
        ):
            return False
    return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", default="", help="expected git tag (vX.Y.Z)")
    parser.add_argument("--ref", default="", help="git ref (e.g. GITHUB_REF)")
    parser.add_argument(
        "--require-clean",
        action="store_true",
        help="fail if git status reports staged, unstaged or untracked files",
    )
    parser.add_argument(
        "--require-tag-at-head",
        action="store_true",
        help="fail unless the expected git tag exists and points at HEAD",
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

    expected_metadata = {
        "name": "sjq497/shellwords",
        "repository": "https://github.com/sjq497/moonbit-shellwords",
        "readme": "README.md",
        "license": "Apache-2.0",
    }
    for field, expected in expected_metadata.items():
        found = re.search(rf'^{field}\s*=\s*"([^"]+)"', moon_mod, re.MULTILINE)
        if not found:
            failures.append(f"moon.mod has no {field} field")
        elif found.group(1) != expected:
            failures.append(
                f"moon.mod {field} is {found.group(1)!r}, expected {expected!r}"
            )
    if not re.search(r'^description\s*=\s*"[^"]+"', moon_mod, re.MULTILINE):
        failures.append("moon.mod has no non-empty description field")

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
    if args.ref:
        if not valid_git_ref(args.ref):
            failures.append(f"--ref {args.ref!r} is not a valid full git ref")
        elif args.ref.startswith("refs/tags/"):
            ref_tag = args.ref[len("refs/tags/") :]
            if ref_tag != tag:
                failures.append(f"tag ref {ref_tag!r} does not match {tag!r}")
        else:
            # Branch pushes and pull_request merge refs are not tag gates; the
            # tag-name consistency check above still applies when --tag is set.
            pass
    if args.require_tag_at_head:
        failures.extend(check_tag_at_head(ROOT, tag))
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
