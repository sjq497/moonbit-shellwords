#!/usr/bin/env python3
"""Shared startup-file isolation helpers for POSIX-shell verification oracles.

Bash reads ``BASH_ENV`` for non-interactive scripts, imports exported shell
functions from ``BASH_FUNC_*`` environment entries, and zsh reads ``.zshenv``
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

#: Prefix of Bash's exported-function environment entries (``BASH_FUNC_x%%``).
ISOLATED_ENV_PREFIXES = ("BASH_FUNC_",)

#: PowerShell module-search overrides. ``-NoProfile`` does not stop Windows
#: PowerShell 5.1 from auto-loading a module from ``PSModulePath`` that can
#: shadow probe commands such as ``Write-Output``.
POWERSHELL_ISOLATED_KEYS = ("PSMODULEPATH",)


def clean_shell_env(env: dict[str, str] | None = None) -> dict[str, str]:
    """Return a copy of ``env`` (default: process env) without startup hooks.

    Exporting a Bash function (``export -f name``) creates an environment entry
    named ``BASH_FUNC_name%%``; Bash imports it even with ``--noprofile
    --norc``, so such entries can shadow commands used by the oracle (for
    example ``base64`` or ``printf``). Drop every one of them, regardless of
    key case (Windows environments fold case; Bash's prefix is uppercase).
    """
    cleaned = dict(os.environ if env is None else env)
    for key in ISOLATED_ENV_KEYS:
        cleaned.pop(key, None)
    for key in list(cleaned):
        upper = key.upper()
        if any(upper.startswith(prefix) for prefix in ISOLATED_ENV_PREFIXES):
            cleaned.pop(key, None)
    return cleaned


def clean_powershell_env(env: dict[str, str] | None = None) -> dict[str, str]:
    """Return a copy of ``env`` without user PowerShell module-path overrides.

    Windows PowerShell 5.1 auto-loads modules from ``PSModulePath`` even with
    ``-NoProfile``; a malicious or broken user module can define a function
    named ``Write-Output`` and corrupt every probe result. Removing the
    override lets PowerShell compute its built-in default module path.
    """
    cleaned = dict(os.environ if env is None else env)
    for key in list(cleaned):
        if key.upper() in POWERSHELL_ISOLATED_KEYS:
            cleaned.pop(key, None)
    return cleaned


def shell_family(shell: str) -> str:
    """Return the POSIX-shell family for an executable path.

    Shell discovery accepts version-suffixed executable names such as
    ``zsh-5.9`` or ``bash-5.3`` as satisfying ``--require zsh``/``bash``.
    Startup isolation and option setup must use the same normalization, or a
    versioned zsh would run without ``-f`` and read the user's ``.zshenv``.
    """
    base = os.path.splitext(os.path.basename(shell))[0].lower()
    # Longest/most specific names first: mksh must win over ksh, and both dash
    # and zsh must win over the final "sh" check (matching is exact or
    # ``name-`` prefixed, so the latter is mostly defensive).
    for name in ("mksh", "bash", "dash", "zsh", "ksh", "sh", "fish"):
        if base == name or base.startswith(name + "-"):
            return name
        if name == "ksh" and base == "ksh93":
            return "ksh"
    return base


def shell_command(shell: str, script: str) -> list[str]:
    """Build a startup-file-isolated command line for one POSIX shell."""
    family = shell_family(shell)
    if family == "bash":
        return [shell, "--noprofile", "--norc", script]
    if family == "zsh":
        return [shell, "-f", script]
    return [shell, script]
