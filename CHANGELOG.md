# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.2] - 2026-12-17

### Security

- `quote_cmd` now adds a cmd.exe-aware caret layer when a value contains a
  double quote. A `\"` escape only protects the quote for MSVCRT; cmd.exe used
  to end its quoted region at the embedded `"`, allowing following
  `& | < > ^ ( )` characters to execute commands or hijack redirections. The
  new encoding keeps cmd.exe outside its quoted region and hands MSVCRT the
  same `"..."` argument (#1).
- `quote_powershell` now doubles the Unicode smart single quotes U+2018..U+201B
  in addition to ASCII `'`, since PowerShell treats them as string delimiters.
  Values such as `a’ ; command; #` can no longer terminate the literal early.
- `quote_cmd` now also quotes the cmd.exe token delimiters `;`, `,` and `=`,
  so program names containing them are not split before lookup.
- `quote_powershell` now quotes numeric-looking values (`123`, `.5`, `1e3`,
  `0x10`, `1kb`, ...) so untyped PowerShell parameters receive `String`, not
  `Int32`/`Double` values.

### Added

- `quote_create_process` for raw `CreateProcess`/MSVCRT command lines. It has
  no cmd.exe syntax handling; use `quote_cmd` when cmd.exe will interpret the
  command line.

### Fixed

- `Command::render` handles command-position semantics: POSIX reserved words
  and assignment-shaped words (`if`, `for`, `time`, `A=1`, ...), cmd syntax
  words (`if`, `for`, `rem`), and PowerShell keywords/numeric expressions are
  quoted so they cannot take over the program position. PowerShell rendering
  now always emits `& '<program>' ...`.
- `Command::render_redirect` uses `Out-File -LiteralPath` for PowerShell paths
  containing `*`, `?`, `[` or `]`; PowerShell's `>` operator otherwise treats
  those quoted paths as provider wildcards and can overwrite a different file.
- `split` handles `\` + CRLF line continuations inside double quotes, matching
  the documented LF/CRLF behavior.
- `split` rejects unquoted shell control operators (`;`, `&`, `|`, `<`, `>`,
  `(`, `)`) with the new `SplitErrorKind::UnsupportedOperator` instead of
  gluing them onto a neighbouring word. It only parses simple command lines.
- `cmd/main` rejects options that are not valid for the selected subcommand
  (`split --shell`, `split --all`, `quote --comments`, `join --comments`) and
  rejects combining `--all` with `--shell`; usage text now lists all supported
  options.
- `scripts/verify_against_shell.py` now checks POSIX argument count with
  `set --` rather than only concatenated bytes, auto-detects Git Bash/PowerShell
  on Windows and `pwsh` elsewhere, checks PowerShell bound types, escapes
  U+2028/U+2029 in generated literals, and describes the PowerShell check as
  language-level parameter binding (not native `.exe` argv).
- `scripts/verify_cmd_argv.py` tests each value in multi-argument contexts with
  cmd metacharacter sentinels and checks redirection after quoted values;
  stale known-limitation entries now fail the script. Both verification scripts
  avoid console encoding crashes.
- `.githooks/pre-commit` now fails when `moon fmt` leaves formatting changes
  instead of silently committing unformatted staged content.

### Changed

- `quote_cmd` output changes for values containing `"` (caret layer) and for
  values containing `;`, `,` or `=` (now quoted).
- `quote_powershell` output changes for smart single quotes and numeric-looking
  words, which are now single-quoted.
- `Command::render(PowerShell)` output now always starts with `& '<program>'`.
- `Command::render` output changes for POSIX reserved/assignment program names
  and cmd/PowerShell syntax-word program names.

### Documentation

- Clarified the PowerShell 5.1 native executable marshaling limitation, NUL
  (U+0000) input precondition, simple-command scope of `split`, cmd.exe
  `%VAR%`/`!VAR!` expansion boundary, and CI job counts. README install
  snippet now uses 0.1.2.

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
