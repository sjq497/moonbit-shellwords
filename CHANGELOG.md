# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.1] - 2026-12-10

### Fixed

- `quote_cmd` quotes every `cmd.exe` metacharacter (`&`, `|`, `<`, `>`, `^`,
  `(`, `)`) and CR/LF, so `a&b` renders as `"a&b"` instead of executing a
  second command (#1).
- `quote_powershell` quotes values that start with `-`, plus the whole-word `.`
  and `..` forms, which PowerShell would otherwise bind as a parameter name or
  the dot-sourcing operator (#3).
- `Command::arg` / `Command::args` copy the argument array, so commands derived
  from one base no longer share and mutate a single argv (#5).
- `Command::render` emits the PowerShell call operator `&` when the program name
  has to be quoted, e.g. `& 'C:\Program Files\tool.exe' '-x'` (#7).
- `split` treats only CRLF as a line break (a lone CR is an ordinary character)
  and understands `\` + CRLF continuations (#9).
- `cmd/main` understands `--`, rejects unknown options, stops option parsing at
  the first positional argument and refuses to silently re-join several values
  for `split` (#11, #15).
- `cmd/main` honours `--json` for `quote --all` and `join`, emitting
  `{posix, cmd, powershell}` objects (#13).
- `scripts/verify_against_shell.py` checks PowerShell in argument position and
  fails instead of silently skipping unverifiable cases; `--check` compares the
  generated table with the repository and fails when it is stale (#17, #19).
- The verification corpus no longer contains GBK-mangled CJK / emoji entries
  (#21).
- `scripts/verify_cmd_argv.py` verifies `quote_cmd` against a real `cmd.exe`
  argv on Windows CI (#23).

### Changed

- `Shell::Cmd` and `Shell::PowerShell` rendering differs from 0.1.0 for inputs
  with shell metacharacters or leading dashes: the rendered command lines are
  now actually safe to paste, but string assertions in downstream tests may
  need updating.
- `split` no longer drops a bare CR, which changes word boundaries for inputs
  that contain a lone carriage return.

### Documentation

- README test counts, shell versions and the verification section describe the
  new oracles.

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
