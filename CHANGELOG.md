# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-10

### Added

- `split` / `split_with` / `split_or_empty`: POSIX XCU 2.2 word recognition
  (single quotes, double quotes, backslash escapes, line continuations,
  optional `#` comments, preserved empty words) with a structured `SplitError`
  that reports the offending character position.
- `quote_posix`, `quote_posix_always`, `quote_posix_mixed` and
  `escape_posix_double_quoted` for POSIX shells.
- `quote_cmd` implementing the `CreateProcess` / MSVCRT argument rules,
  including the backslash runs before quotes.
- `quote_powershell` using single quotes with `''` doubling.
- `Shell` (`Posix`, `Cmd`, `PowerShell`) with `quote`, `join`, `name` and
  `parse`, plus `all_shells`.
- `Command`, an argv-preserving builder with `render`, `render_redirect`,
  `argv` and `arg_count`.
- `cmd/main`: a runnable `shellwords` CLI (`split`, `quote`, `join`, `help`).
- `examples/basic.mbt`: a minimal runnable example.
- Tests: behaviour tables per dialect, QuickCheck properties
  (`split(join(argv)) == argv`, `split(quote(x)) == [x]`) and a generated
  table of 44 values verified byte for byte against bash 5.2 and
  Windows PowerShell 5.1.
- `scripts/verify_against_shell.py` and `.github/workflows/ci.yml`
  (three-OS check/fmt/test matrix, example smoke run, 100% line coverage gate,
  shell verification job).
