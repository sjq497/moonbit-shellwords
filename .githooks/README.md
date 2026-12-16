# Git Hooks

## Pre-commit hook

The hook formats the tree, refreshes generated interfaces, fails if `moon fmt`
or `moon info` produced unstaged changes, denies warnings and runs the wasm
test suite, so a commit never lands with unformatted code, stale `.mbti`
interfaces, or a broken build.

Enable it once per clone:

```bash
chmod +x .githooks/pre-commit      # macOS / Linux / Git Bash
git config core.hooksPath .githooks
```

On Windows PowerShell the equivalent is:

```powershell
git config core.hooksPath .githooks
```
