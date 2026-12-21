#!/usr/bin/env python3
"""Shared startup-file isolation helpers for POSIX-shell verification oracles.

Bash reads ``BASH_ENV`` for non-interactive scripts, and zsh reads ``.zshenv``
unless ``-f`` is passed. The verifiers must not inherit shell functions,
aliases or option changes from the developer's environment.
"""

from __future__ import annotations

import os

#: Environment variables that can inject startup code or alter shell options.
ISOLATED_ENV_KEYS = (
    "BASH_ENV",
    "ENV",
    "ZDOTDIR",
    "SHELLOPTS",
    "BASHOPTS",
    "POSIXLY_CORRECT",
)


def clean_shell_env(env: dict[str, str] | None = None) -> dict[str, str]:
    """Return a copy of ``env`` (default: process env) without startup hooks."""
    cleaned = dict(os.environ if env is None else env)
    for key in ISOLATED_ENV_KEYS:
        cleaned.pop(key, None)
    return cleaned


def shell_command(shell: str, script: str) -> list[str]:
    """Build a startup-file-isolated command line for one POSIX shell."""
    base = os.path.splitext(os.path.basename(shell))[0].lower()
    if base == "bash":
        return [shell, "--noprofile", "--norc", script]
    if base == "zsh":
        return [shell, "-f", script]
    return [shell, script]
