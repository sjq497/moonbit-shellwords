# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.9.0] - 2026-12-27

### Security

- PowerShell's cmd-reparse classification now trims trailing Unicode
  whitespace before inspecting the program basename, and the runtime
  `GetCommand` guard treats resolved `cmd.exe`/`cmd.com` applications (not only
  `.cmd`/`.bat` files) as cmd targets. Previously `cmd.exe `, `cmd `, NBSP/full-
  width-space variants, or an alias resolving to `cmd.exe` fell through to the
  normal PowerShell argument branch, letting `&`/`>` in an argument execute a
  second cmd command. All variants now use the cmd-safe branch in language and
  native mode.
- PowerShell cmd-reparse handling is now host-aware. POSIX-style forward-slash
  paths such as `./cmd` and `./tool.cmd` are no longer statically classified as
  Windows cmd targets; the runtime guard checks `$IsWindows` (or Windows
  PowerShell major < 6), so PowerShell 7 on Linux/macOS runs those native
  executables through the normal literal argument branch while Windows still
  enters the cmd-safe branch when PATHEXT resolves a batch/cmd application.
- The PATHEXT runtime guard now also triggers for cmd token delimiters
  (`;`, `,`, `=`), tab, empty values and no-argument `%` program names. A
  resolved `.cmd` target previously received `a=b`, `a,b` or `a;b` truncated to
  `a` because `%1` batch forwarding tokenizes those characters. Static and
  runtime cmd targets share one `powershell_cmd_target_notice` classifier that
  fails closed on `%` program paths and line separators.
- PowerShell cmd-target redirection is now applied inside the executing
  branch. Fail-closed notices (for example a `.cmd` target with a newline
  argument) are never followed by `>`/`Out-File`, so evaluating an unchecked
  notice can no longer create or truncate a file. Checked `Language` rendering
  and `Shell::try_join` reject those static cmd-target inputs with
  `PowerShellNativeUnsupported`; CLI `render`/`join` now exit 1 instead of
  returning a notice as a successful command.
- The PowerShell language-mode runtime guard is dot-sourced (`. { ... }`) and
  isolates its resolver and cmd preference in child scopes. Stateful cmdlets in
  the normal branch (for example `Set-Variable x a=b`) keep the caller's scope,
  no `$__sw_c` variable leaks, and pipeline input is still forwarded. As
  documented for guarded invocations, `$?` can read true after a wrapper; use
  `$LASTEXITCODE` for native exit status and avoid the wrapper where byte-exact
  PowerShell 7.4+ native pipelines are required.
- Fish program position now emits `command env '<program>' ...` for forced
  external programs, so a user-defined function/alias named `env` cannot
  intercept the launcher. Fish's preloaded `trap`, `alias`, `funced`,
  `fish_config` and internal `__fish_*` helpers (which build/source/eval or
  otherwise execute their argument text, including `fish_config prompt choose`
  sourcing an argument-controlled path) are included in the forced external set
  alongside `eval`, `source`, `.`, `exit`, and keywords; the entire `__fish_`
  namespace is treated as internal and forced external by prefix.

### Fixed

- Checked PowerShell mode validation now agrees between
  `Command::try_render_mode` and `Command::try_render_profile`:
  `UnsupportedMode` is reported before NUL/line-break checks for invalid mode
  and shell/profile combinations, matching the documented shared semantics.
- CLI human diagnostics now use a dedicated `diagnostic_escape`: C0/C1
  controls (including NEL and CSI), Unicode line/paragraph separators
  (U+2028/U+2029) are escaped so hostile selectors/options cannot break the
  one-line diagnostic, while ordinary Windows backslashes stay readable.
  `join`'s U+001A diagnostic now includes the `(target: ...)` suffix used by
  `quote`, `render`, and `join --all`.
- `scripts/check_release.py` strips inherited `GIT_*` overrides before every
  git command, so `GIT_DIR`/`GIT_WORK_TREE`/`GIT_INDEX_FILE` cannot redirect
  `--require-clean`/`--require-tag-at-head` to a clean decoy repository. It also
  validates README `check_release.py --tag vX.Y.Z` examples against `moon.mod`.
- `scripts/verify_cmd_argv.py` quotes the interpreter/redirect prefix with an
  independent cmd-aware helper and invokes the dump script by relative basename
  from its directory, so valid TEMP/interpreter paths containing `&` work; a
  timeout (`None`) no longer crashes the redirect-failure reporting path.
- `scripts/shell_oracle_env.py` now normalizes version-suffixed shell names
  (`zsh-5.9`, `bash-5.3`, `ksh93`) through `shell_family`, so shells accepted by
  `--require` receive the same `-f`/`--noprofile --norc` startup isolation and
  zsh `MAGIC_EQUAL_SUBST` coverage. Batch fixtures in
  `scripts/verify_render_argv.py` now write single CRLF line endings instead of
  CRCRLF.

### Added

- `ShellProfile::init_shellwords_env()` and `Shell::init_shellwords_env()`
  generate the terminal-specific `SHELLWORDS_SHELL` setup line from the same
  profile registry as names and capabilities. CLI `init` delegates to these
  library methods, covering sh/bash/dash/zsh/ksh/mksh, Git Bash, MSYS2, Fish,
  cmd.exe, Windows PowerShell 5.1, PowerShell 7+, and family selectors.
- `scripts/verify_init.py` evaluates CLI-generated init lines in real terminals
  and verifies `SHELLWORDS_SHELL` (sh/bash/dash/zsh/ksh/mksh/Git Bash/MSYS2/
  Fish/cmd/PowerShell 5.1/pwsh 7+). CI runs it on Linux and Windows.
- CLI whitebox tests cover Unicode diagnostic escaping, readable path
  backslashes, join target suffixes, checked PowerShell rejections, guarded
  PATHEXT language output and every `init` selector round-tripping through
  `--shell auto`. `render_wbtest.mbt` locks fail-closed redirection behavior.

### Changed

- Version bumped to 0.9.0. Module tests are now 118 (92 library + 26 CLI);
  core library line coverage remains 100%. Fish forced-program output changes
  from `env '<program>'` to `command env '<program>'`; users asserting the old
  literal output should update. CI `check` runs Python helper tests on all
  three OS matrix jobs, and Linux/Windows real-shell jobs run `verify_init.py`.
  `verify_render_argv.py` also gains PATHEXT exact-argv/newline/trailing-space
  coverage, dot-sourced guard scope/pipeline checks, and a Unix-host `./cmd` /
  `./tool.cmd` symlink check for PowerShell 7.
- README/API/CI/verification documentation updated for 0.9.0, including the
  expanded PowerShell runtime-guard character set and its scope/pipeline
  behavior, Fish preloaded shim handling, checked language rejection, and
  platform note that PowerShell cmd-reparse detection is Windows-oriented.

## [0.8.1] - 2026-12-24

### Fixed

- CLI `--shell` selector values are now validated during target resolution,
  after flag validation. `split --shell nu` reports `--shell is not valid for
  split` instead of an unactionable `unknown shell` diagnostic, and selectors
  supplied through `--shell` share the registry-listing
  `unknown shell: <value> (expected ...)` message used for `SHELLWORDS_SHELL`.
- `--shell` missing-value diagnostics now include the `--shell=NAME` hint when
  the next token looks like an option, matching `--redirect`.
- `quote`, `quote --all` and cmd `render` diagnostics now append the same
  `(target: ...)` suffix as `join`/`render`; `quote --all` validates every
  family column with its own rules, so CR/LF and U+001A name `cmd` while NUL
  names the first column.
- `EnvSnapshot::from_map` now detects the standard Windows environment marker
  keys (`SystemRoot`, `windir`, `ComSpec`, `PATHEXT`) case-insensitively,
  matching the live `windows_environment_hint` probe. The live marker fallback
  is now compiled only for wasm/wasm-gc/js targets, so a native POSIX host with
  lowercase `systemroot`-like variables keeps case-sensitive environment
  lookups.
- Checked PowerShell native rendering of cmd-reparsed targets (`.cmd`/`.bat`/
  `cmd.exe`) now accepts smart quotes in the program path, which
  `quote_powershell_always` doubles like ASCII `'`; only `%` in the program
  path and line breaks remain `PowerShellNativeUnsupported`, matching the
  documented contract and language mode.
- `pwsh-preview` / `pwsh-preview.exe` (PowerShell 7 preview installs) now
  resolve to the `pwsh7` profile.
- The defensive unknown-subcommand error in CLI target resolution now escapes
  control characters in the subcommand name.
- `scripts/verify_split.py` now exposes `oracle_case_selection` (unit-tested)
  and prints how many oracle-unsafe split cases are skipped per shell instead
  of filtering them silently; `scripts/verify_cmd_argv.py` creates and removes
  its dump script and redirect directory inside guarded `try`/`finally`
  cleanup, covered by `scripts/test_scripts.py`. `scripts/verify_render_argv.py`
  creates its temporary work directory only after dependency checks and writes
  the dump script inside the guarded block, so `--require-*` early failures no
  longer leak temp directories. The CI coverage gate now matches the exact
  `All source files are fully covered` line.

### Changed

- Version bumped to 0.8.1. Module test count is now 111 (85 library + 26 CLI),
  adding CLI coverage for `--comments` splitting, `quote --all`/`join --all`
  text and JSON output, family-target `--batch`, defensive dispatch branches,
  selector resolution, JSON control-character escaping and Windows marker case
  folding.

## [0.8.0] - 2026-12-23

### Security

- PowerShell language and native rendering now treat `.cmd`/`.bat` and
  `cmd.exe` as cmd-reparsed targets: every argument is first quoted through
  the direct-cmd caret layer and then wrapped as a PowerShell single-quoted
  literal, while PowerShell 7.3+ temporarily selects
  `$PSNativeCommandArgumentPassing = 'Windows'` instead of `Standard`.
  Previously `& 'wrapper.cmd' 'x&echo.>pwned.txt'` let cmd.exe execute a second
  command in PowerShell 5.1 and pwsh 7; the Standard argument passer also
  strips cmd-layer quotes for these targets. Because PATHEXT can resolve an
  extensionless program name (or even `marker.exe` when only `marker.exe.cmd`
  exists) to a batch file, arguments containing cmd-sensitive characters now
  wrap the invocation in a runtime `GetCommand` guard: the cmd-safe layer is
  selected only when the resolved Application path ends in `.cmd`/`.bat`,
  while real `.exe`/cmdlet/function targets keep normal PowerShell argument
  passing. Safe arguments keep compact output unchanged. Checked native
  rendering accepts `%`, smart quotes and a literal `--%` in **arguments** for
  cmd targets; a `%` in the cmd-target program path is rejected/fails closed
  (only line separators remain `PowerShellNativeUnsupported` in native mode),
  and unchecked cmd-target rendering fails closed with a harmless literal when
  a line break is present.
- Direct `quote_cmd` now caret-escapes `%` (`^%`) and routes any value
  containing `%` or `"` through the cmd caret layer, so `%VAR%`/`%PATH%` are no
  longer expanded by direct `cmd.exe` command lines. `quote_cmd_batch` keeps a
  separate batch lexical layer that doubles `%` instead of emitting `^%`
  (single `^%` does not survive batch percent expansion). CLI `quote`/`join`
  direct cmd output is direct-cmd-safe; `--batch` produces `.bat`/`.cmd`-safe
  output.
- POSIX program position now routes `eval`, `exec`, `command`, `builtin`,
  `.`, `source`, `trap`, `time` and leading-`%` job-spec names through
  `command env '<program>'`. This fixes bash >= 5.2 routing quoted `%x` to its
  job-control builtin, fixes Debian/Ubuntu mksh keeping quoted `time` as a
  reserved word, and prevents `eval`/`.`/`source` from evaluating or sourcing
  argv instead of running an external executable.
- Fish program position now also forces `exit` through `env 'exit'`, so
  rendering `["exit", "0"]` cannot terminate the current shell.
- CLI diagnostics escape control characters in user-supplied selectors,
  options and subcommands (`bad\nINJECT` is printed as `bad\\nINJECT`), are
  single-line, and validate positional arity before target resolution so
  missing `SHELLWORDS_SHELL` cannot hide `quote needs at least one value` or
  `init takes no positional arguments`.

### Added

- `Command::try_render_create_process()` and
  `Command::try_render_create_process_args()` provide checked raw
  CreateProcess rendering that rejects NUL with `NulInProgram` /
  `NulInArgument(index)`.
- CLI `quote --batch` / `join --batch` for cmd targets (`--batch` requires
  `--shell cmd`, cannot be combined with `--all`, and rejects U+001A/CR/LF).
- `ShellProfile` now uses a single internal `ProfileSpec` table for canonical
  name, family and native/batch capabilities; `Command::try_render_profile`
  and CLI `Target` validate modes against the concrete profile first.
- `scripts/check_release.py` validates `moon.mod` metadata (`name`,
  `repository`, `readme`, `license`, `description`), rejects malformed
  `--ref` values (complete `refs/tags|heads|pull/...` format, no empty
  suffixes, `..` traversal or control characters), and adds
  `--require-tag-at-head` (tag must exist and peel to HEAD). CI package checks
  use it on tag refs.
- `scripts/shell_oracle_env.py` adds `clean_powershell_env()` to remove
  `PSModulePath` overrides; the PowerShell probe uses
  `[Console]::Out.WriteLine` instead of a shadowable cmdlet.
- Real-shell verification now covers PowerShell cmd-target injection and argv
  (marker wrapper without `%*` + fixed first-argument wrapper + PATHEXT
  extensionless `pathext-marker` via PATH and `.\`) across PS5.1, pwsh
  default/Legacy/Standard; direct cmd percent cases; forced POSIX
  builtins/dot fail-closed; Fish `exit`; provider-qualified `~` redirects.
- `scripts/test_scripts.py` now builds real temporary git repositories to
  test clean/untracked/ignored paths, tag-at-head and malformed refs.

### Fixed

- PowerShell provider-qualified redirect paths (`FileSystem::~/...`,
  `Microsoft.PowerShell.Core\FileSystem::~/...`) now insert `./` after the
  first `::` of a recognized FileSystem provider prefix
  (`FileSystem::./~/...`), preventing PowerShell from writing into the user's
  home directory; later `::` sequences remain filename data and unknown
  prefixes are untouched.
- `ShellProfile::parse` no longer accepts multi-word aliases in path/`.exe`
  form (`/usr/bin/git bash`, `powershell 5.exe`) or `.exe` names with leading
  whitespace (`bash .exe`); bare multi-word aliases remain supported.
- `EnvSnapshot::from_process` determines Windows environment-name folding from
  the compile-time host platform on native targets and standard Windows
  environment markers (`SystemRoot`/`windir`/`ComSpec`/`PATHEXT`) on wasm/js
  targets, instead of the user-mutable `OS` environment variable.
- CLI `--help` now states the correct PowerShell selector semantics: bare
  `powershell`/`ps`/`ps1` is the family alias, while
  `powershell.exe`/`powershell5` select the Windows PowerShell 5.1 profile and
  `pwsh`/`pwsh7` select PowerShell 7+.
- CI macOS gates use the arm64 `macos-15` image instead of the capacity-constrained
  `macos-latest` (macOS 26 arm64); MoonBit only ships darwin arm64, not darwin
  x64. The format/interface diff check now uses
  `git diff --ignore-matching-lines='Generated .*EDIT IT'` so the `.mbti` header
  change in MoonBit 0.1.20261218 (`// Generated using moon info` ->
  `// Generated file`) is tolerated while real API/format changes still fail;
  the pre-commit hook uses the same rule. macOS real-shell verification runs
  inside the same single macOS check job (avoiding a second arm64 job competing
  for the constrained runner pool). All jobs have `timeout-minutes`. Untracked
  `.mbti` detection uses `git ls-files --others` so paths with spaces/non-ASCII
  characters are not missed.
- Verification scripts now use timeouts for external shell calls, pass
  `MSYS2_ARG_CONV_EXCL=*` to MSYS shells, clean `PSModulePath` for PowerShell,
  honor an invalid `SHELLWORDS_FISH` override as a hard failure, and run
  temporary batch files from the working directory with relative names so
  `TMP`/`TEMP` containing spaces, Unicode or `&` works.
- README clarifies that `split` returns lexical words (not expanded argv,
  including `~` and zsh `=cmd`), that interactive zsh comments differ, that
  a trailing EOF backslash is a fail-closed `TrailingEscape`, and that CRLF
  stripping depends on the host shell/input channel.

### Changed

- Version bumped to 0.8.0; `moon.mod` description/keywords now list sh, dash,
  ksh, mksh and MSYS2. Module test count is now 108 (85 library + 23 CLI);
  core library coverage remains 100%. README API table, CLI examples,
  verification notes and release flow are updated.
- Split `quoting.mbt` into dialect files (`quoting_posix.mbt`,
  `quoting_fish.mbt`, `quoting_cmd.mbt`, `quoting_powershell.mbt`) and moved
  shared/PowerShell redirect path rules into `redirect.mbt`; public API is
  unchanged.

## [0.7.0] - 2026-12-22

### Security

- `--shell auto` no longer infers a target from inherited environment
  variables. It only resolves an explicitly configured `SHELLWORDS_SHELL`
  (and fails closed when it is unset, blank or `auto`). The previous
  `PSModulePath` heuristic misidentified MSYS2 Fish, dash, ksh and mksh launched
  from PowerShell 7 as `pwsh7`, and cmd with `PROMPT` cleared as PowerShell;
  in Fish/cmd the resulting PowerShell-style single quotes could break out and
  execute injected commands. Explicit `--shell`, `SHELLWORDS_SHELL` and the new
  `init --shell <target>` setup line are the supported paths.
- `scripts/shell_oracle_env.py` now removes exported Bash functions
  (`BASH_FUNC_*` environment entries) in addition to the existing startup
  hooks, so a poisoned `base64`/`printf` function cannot corrupt POSIX oracles.

### Added

- `shellwords init --shell <target>` prints the setup line for the target
  terminal: POSIX `export SHELLWORDS_SHELL='…'`, Fish `set -gx`, cmd `set`, or
  PowerShell `$env:SHELLWORDS_SHELL = '…'`. It accepts the same target registry
  as the other subcommands (including profile paths) and rejects positional
  arguments or unrelated flags.
- `Command::try_render_profile(profile, mode, redirect?)` is the strict
  profile-first renderer, sharing all checks and errors with
  `try_render_mode`. `Command::render_profile` remains language-only; its
  documentation and `supports_native`/`supports_batch` now state that a
  capability check does not select a mode automatically.
- `scripts/test_scripts.py` unit tests cover oracle environment isolation and
  release-check negative cases; CI runs them in the example job.

### Fixed

- `split`/`split_with` no longer rescan the remaining input at every trailing
  newline: after `has_more_command_tokens` confirms only blank/comment/
  continuation lines remain, parsing returns immediately. Inputs such as
  `"a" + "\n".repeat(128000)` are now linear instead of quadratic.
- cmd program position now quotes every `rem...` name (cmd treats `rem.x`,
  `rem+x`, `rem[x`, `rem]x` etc. as `rem` comments) and leading `:` names
  (batch-file labels), preventing commands from being silently swallowed.
  Real `cmd.exe` direct and batch regressions cover `rem.x`/`rem+x`/`rem[x`/
  `rem]x`/`remx` in `scripts/verify_render_argv.py`.
- cmd program position now quotes every program containing `/`
  (`sub/tool.exe`, `./tool.exe`, `C:/tools/tool.exe`, `//server/share/...`).
  Unquoted `sub/tool.exe` was parsed by cmd.exe as program `sub` plus switch
  `/tool.exe`, and could execute a decoy `sub.exe`; quoted paths run the
  intended program. Real direct and batch regressions place both
  `sub/tool.cmd` and a decoy `sub.cmd`.
- PowerShell program position now neutralises literal relative paths starting
  with `~` (`~/tool.exe`, `~user/tool.exe`) by prefixing `./` before quoting,
  in both language and native rendering. PowerShell does not resolve `~` in
  command position, so `& '~/tool.exe'` previously failed with
  `CommandNotFoundException`; `& './~/tool.exe'` runs the literal file on
  PS5.1 and pwsh 7 (real-shell tests added).
- Bare `--shell powershell` now resolves to the family-only PowerShell target
  (`target.name() == "powershell"`) instead of silently binding the
  `PowerShell5` profile. `powershell.exe`, `/path/to/powershell` and
  `powershell5` still select the Windows PowerShell 5.1 profile.
- `scripts/verify_cmd_argv.py` invokes `cmd.exe /d /c` so AutoRun registry
  commands cannot pollute the oracle.
- `scripts/check_release.py` now requires the versioned import to appear inside
  a `moonbit` install block (a stray mention elsewhere no longer passes), adds
  `--require-clean` to reject staged/unstaged/untracked files before
  packaging/publishing, and updates its tag example. The CI package job uses
  `--require-clean`.
- CI and `.githooks/pre-commit` now detect untracked `.mbti` files generated by
  `moon info`; CI also runs the Python helper unit tests.
- `scripts/verify_posix_shells.py` reports `KSH_VERSION`/`.sh.version` without
  a parse error in mksh; README no longer promises a version string for shells
  that do not expose one.
- README documents cmd label/rem-prefix and relative-slash quoting,
  PowerShell literal `~` program paths, PowerShell redirect byte semantics
  (PS5.1 `>` and wildcard-path `Out-File` re-encode binary output), Git Bash CR
  stripping vs other MSYS shells, `Msys2` vs `Fish`, and the strict-vs-compat
  `try_render` distinction.

### Changed

- Test count is now 103 (83 library + 20 CLI). Version bumped to 0.7.0;
  README install snippet, CLI help, generated interface and verification docs
  updated.

## [0.6.1] - 2026-12-21

### Fixed

- `scripts/verify_against_shell.py`'s main POSIX oracle now uses the shared
  `scripts/shell_oracle_env.py` isolation helpers, clearing `BASH_ENV`, `ENV`,
  `ZDOTDIR`, `SHELLOPTS`, `BASHOPTS` and `POSIXLY_CORRECT` and invoking bash
  with `--noprofile --norc` (zsh with `-f`). This prevents developer startup
  hooks from corrupting the verification oracle; `verify_posix_shells.py`,
  `verify_split.py` and `verify_render_argv.py` reuse the same helpers.
- README quick-start and CLI `join --all` examples now include the Fish output
  lines added in 0.6.0.
- `scripts/verify_fish.py`'s docstring now documents all four checks,
  including the literal `~` redirect test.

## [0.6.0] - 2026-12-21

### Added

- Added a fourth quoting family, `Shell::Fish`, and concrete `ShellProfile::Fish`
  support for Fish on Linux, macOS, WSL and MSYS2. Fish values use conservative
  single-quoting with `\'`/`\\` escaping; `quote_fish`, `quote_fish_always`,
  `Command::render(Fish)`, `Command::render_profile(Fish)`, redirects,
  `try_join`, `Shell::parse("fish")`, `/usr/bin/fish`, `fish.exe`, CLI
  `--shell fish` and `--all` / `--all --json` output are supported.
- Fish program-position hardening: keywords and keyword-like/code-executing
  builtins (`!`, `if`, `time`, `command`, `builtin`, `exec`, `.`, `source`,
  `eval`, ...) are routed through `env 'name'` so an argv program resolves as an
  external executable instead of Fish syntax or evaluated code; assignment-shaped
  program words (Fish 4 `NAME=value command`) are single-quoted so they cannot
  turn into assignment prefixes.
- Added `scripts/verify_fish.py` (real Fish 4.0.2 oracle covering the 86-value
  corpus, `render` argv, hostile program names, keyword programs and literal
  `~` redirects) and wired it into the Linux CI job after installing `fish`.
- Added trailing NBSP (`U+00A0`) and ideographic space (`U+3000`) to the shared
  quoting corpus and regenerated `verified_cases_test.mbt` (86 values).

### Fixed

- PowerShell redirect targets beginning with `~` previously expanded to the
  user's home directory even when single-quoted and even with
  `Out-File -LiteralPath`. `powershell_redirect_suffix` now prefixes plain
  relative `~` paths with `./` (`'./~/out.txt'`) so `>` and `-LiteralPath`
  write the literal relative path; provider-qualified paths retain provider
  semantics and are documented as such.
- `split("echo a\n\\")` (a lone backslash at EOF after blank/comment/continuation
  lines) now reports `TrailingEscape` at the backslash instead of
  `UnsupportedOperator` at the earlier line break. Escaped non-newline tokens
  after a break still report `UnsupportedOperator`.
- `Shell::parse` no longer accepts path-style family-only aliases such as
  `/bin/posix` or `posix.exe`; only bare `posix`/`shell` remain family aliases,
  matching `ShellProfile::parse` and the documented path/`.exe` contract.
- `quote_cmd_lexical` in `verify_against_shell.py` now strips only CR/LF from
  rendered CLI lines instead of Python `.strip()`, preserving trailing Unicode
  spaces in cmd values.
- POSIX shell verification now isolates the oracle from developer startup files
  and exported shell options (`BASH_ENV`, `ENV`, `ZDOTDIR`, `SHELLOPTS`,
  `BASHOPTS`, `POSIXLY_CORRECT`, bash `--noprofile --norc`, zsh `-f`), and
  `verify_render_argv.py` shares the PowerShell probe definition with
  `verify_against_shell.py`.
- Consolidated the CLI's cmd CR/LF and U+001A diagnostics into shared helpers so
  `quote`, `join` and `render` cannot drift.

### Changed

- Split the PowerShell native-argument marshaling and literal redirect helpers
  out of `render.mbt` into `powershell_native.mbt`; `render.mbt` now owns the
  generic program-position, cmd/batch, raw CreateProcess and checked rendering
  layers.
- CLI `Target` capability checks delegate to the resolved shell family, removing
  duplicated profile/family branches.
- Module total is now 96 tests (78 library + 18 CLI); library line coverage
  remains 100%. Version bumped to 0.6.0; README, CLI help, generated interface
  and CI updated for four quoting families.

## [0.5.1] - 2026-12-20

### Fixed

- Restored the documented `mksh` `time` exception in
  `scripts/verify_render_argv.py`: Debian/Ubuntu mksh keeps `time` as a
  reserved keyword even when the program word is quoted (the MSYS2 mksh build
  resolves an external executable instead), so the Linux real-shell CI job
  must skip that one builtin-precedence case. README now states the
  platform-dependent behavior explicitly.

## [0.5.0] - 2026-12-20

### Security

- Fixed PowerShell 7.3+ native rendering when
  `$PSNativeCommandArgumentPassing` is `Windows` (the default on Windows) or
  `Legacy`. `Windows` mode still routes `cmd.exe`, `cscript.exe`, `find.exe`,
  `sqlcmd.exe`, `wscript.exe` and `.bat`/`.cmd`/`.js`/`.wsf`/`.vbs` targets
  through PowerShell's historical lossy argument passer, so single-quoted
  literals corrupted empty/quoted arguments. The renderer now runs the
  PS7.3+ branch inside its existing child scope with
  `$PSNativeCommandArgumentPassing = 'Standard'`, restoring the caller's
  preference automatically when the block exits. PowerShell 5.1 and
  PowerShell 7.0-7.2 keep the stop-parsing legacy branch. Real PowerShell
  7.7 tests now cover `cmd.exe`, `.cmd` wrappers and the default, `Legacy` and
  `Standard` preferences.
- `--shell auto` is now deliberately fail-closed: it only recognizes a clean
  PowerShell environment whose `PSModulePath` positively names PowerShell and
  which carries no inherited `PROMPT`, `MSYSTEM`, `SHLVL` or conflicting
  `SHELL` marker. Clearing `PSModulePath` inside PowerShell previously made
  auto emit cmd.exe double quotes (or POSIX quotes under Git Bash), allowing
  PowerShell to evaluate `$()` or close the string and execute injected
  commands. Auto no longer guesses cmd.exe, Git Bash, MSYS2 or POSIX shells
  from inherited variables; pass `--shell` or set `SHELLWORDS_SHELL` there.
- Environment handling is now platform-aware through `EnvSnapshot`: POSIX
  variable names are case-sensitive (`shellwords_shell`/`shell` are ignored),
  Windows names remain case-insensitive, and `PROMPT` presence is checked
  before trimming, so a whitespace-only prompt cannot bypass the nested-shell
  conflict checks.

### Fixed

- `split` / `split_with` error positions are now UTF-16 code-unit offsets
  matching `String::length` and `String::substring` instead of decoded
  `Char`-array indices, and `SplitError::describe()` reports `at offset N`.
  Previously a non-BMP prefix such as an emoji made the reported position
  unusable for slicing the original input (for example `"🍣'"` reported 1 while
  the quote starts at code unit 2).
- `escape_posix_double_quoted` now quote-splices `!` as `"'!'"` so values
  containing `!` survive interactive bash/zsh history expansion (BANG_HIST)
  inside the caller's surrounding double quotes; bash/dash/zsh/mksh roundtrips
  were verified. README now covers interactive zsh as well as bash.
- CLI `quote`/`join` U+001A diagnostics no longer suggest `render --batch`,
  which rejects the same input through the checked batch path.
- CLI `--shell ""`, `--shell "   "`, `--shell=   ` and `--shell " fish "`
  now share the same trimmed diagnostics (`--shell needs a value` /
  `unknown shell: fish`).
- Unchecked `render_powershell_native` now keeps the PS7.3+ branch exact for
  smart quotes and line separators instead of falling back to language-level
  literals for every PowerShell version; PS5.1/7.0-7.2 still fall back safely.
- PowerShell native rendering fixes found in the follow-up Windows audit:
  - PS5.1/7.0-7.2 stop-parsing now double-quotes arguments containing
    non-ASCII Unicode spaces (U+00A0, U+1680, U+2000-U+200A, U+202F, U+205F,
    U+3000), so a leading U+3000 is no longer trimmed from the first argument.
  - The generated `& { ... }` wrapper forwards PowerShell pipeline input via
    `$input` when `$MyInvocation.ExpectingInput` is true while preserving
    OS-level stdin when no pipeline input is present. On PS5.1/7.0-7.2 the
    pipeline-input case necessarily uses language-level invocation (so empty
    args/embedded quotes fall under legacy marshaling limits); PS7.3+ stays
    exact. Any native-to-native raw byte pipeline involving a wrapped
    invocation (args > 0), in either direction, crosses PowerShell's object
    pipeline and is decoded/re-encoded on PowerShell 7.4+; README and public
    API docs explain using the language renderer or raw process API for
    byte-exact native-to-native pipelines (no-argument invocations stay
    direct).
  - Native output redirection is emitted on the inner native invocation, so
    PowerShell 7.4+ raw byte redirection is no longer normalized by the outer
    scriptblock (wildcard paths still use `Out-File -LiteralPath`).
  - Documented that invoking the wrapper resets `$?`; callers should inspect
    `$LASTEXITCODE` for native exit status.
- Property tests now model the documented zsh precommand `command` prefix for
  program names `-`/`noglob` instead of asserting a false join/split identity;
  explicit fixed cases cover program vs. argument position.
- README boundary wording was corrected: `command` does not bypass
  bash/dash/mksh builtins, and interactive zsh history expansion is covered
  by `escape_posix_double_quoted`.
- Verification tooling:
  - `verify_cmd_argv.py` validates the exact lossy result for whitelisted
    cmd.exe boundaries (`%PATH%` expansion, LF truncation) instead of treating
    any mismatch as a documented limitation.
  - CLI result array lengths are checked before zipping so a short result
    cannot silently shrink a shell matrix.
  - `verify_posix_shells.py` auto-discovers MSYS2 roots from the running
    Python/MSYS environment (in addition to `MSYS2_ROOT`) and reports
    ksh/mksh versions.
  - `verify_against_shell.py` rejects WSL `bash.exe` launchers consistently.
  - Added `scripts/verify_split.py` (real-shell splitter oracle) and
    `scripts/check_release.py` (moon.mod/README/CHANGELOG/tag consistency).
  - CI macOS render job requires pwsh, Linux shell jobs require `sh`, and all
    real-shell jobs run the new split oracle.
- README installation now includes the required `moon.pkg` import snippet,
  fixes the stale PowerShell render example, and documents the stricter
  `--shell auto` contract and PowerShell native preference scoping.

### Added

- Real-shell regression coverage for PowerShell 7 Windows-mode `cmd.exe` and
  `.cmd` targets, plus a real-shell splitter verification script.
- Library test for non-BMP split error offsets plus CLI `EnvSnapshot` raw
  presence/platform case rules; module total is now 93 tests (75 library + 18
  CLI), library coverage remains 100%.

## [0.4.0] - 2026-12-19

### Added

- Profile-first API: `ShellProfile::quote`, `ShellProfile::join`,
  `ShellProfile::join_args`, `ShellProfile::try_join` and
  `Command::render_profile(profile)` delegate to the same quoting and rendering
  pipeline as `Shell`. Callers can pass a concrete terminal profile directly for
  PowerShell 5.1, pwsh 7, Git Bash, MSYS2, zsh/ksh/mksh or cmd without manually
  unwrapping `family()`.
- Expanded real-shell verification: the PowerShell language-level oracle now
  covers newlines, `%` and a literal `--%`; the shell corpus grows from 72 to
  84 values (zsh `MAGIC_EQUAL_SUBST` patterns and PowerShell `&&` payloads);
  zsh is re-run with `setopt MAGIC_EQUAL_SUBST`; POSIX program-position tests
  cover the full reserved-word set across bash/dash/zsh/ksh/mksh/sh/Git
  Bash/MSYS2; cmd program-position tests cover `if`, `for`, `rem` and `@foo`.
- Library test suite is 72 tests, CLI 17, 89 total; library package coverage
  remains 100%.

### Security

- Fixed PowerShell native rendering on Windows PowerShell 5.1 and pwsh 7
  `Legacy`: an argument containing an unquoted `&&` (for example
  `x&&Set-Content`) was treated as a PowerShell pipeline chain in the
  stop-parsing branch, truncating argv and allowing the remainder to run as a
  command. Legacy encoding now quotes the whole argument vector with the
  PowerShell-aware double-quote encoding whenever any argument contains `|`
  or `&&`. Covered by real PS5.1 / pwsh `Legacy` / `Standard` roundtrips.
- CLI `join --shell cmd`, `join --all` and `join --json` now reject U+001A
  (Ctrl-Z) like `quote` and `render --shell cmd`. The output is a command
  fragment that may be saved as `.bat`/`.cmd`, where U+001A starts another
  line; previously `join` returned exit 0 and the value could inject a second
  command when written to a batch file.
- `split` / `split_with` now reject an unquoted LF or CRLF that separates a
  second command with `UnsupportedOperator` at the line break, instead of
  silently merging both command lines into one argv (`echo a\necho b` used to
  return `["echo", "a", "echo", "b"]`). Leading/trailing blank lines,
  comment-only lines, pure line-continuation tail lines and quoted/continued
  line breaks remain valid.
- `quote_posix` and `quote_posix_mixed` now quote the whole value when a `=`
  is immediately followed by `=` or by a preceding `:` (`a==ls`, `a:==ls`,
  `--x==ls`, `a=b:c:=ls`). This prevents zsh `MAGIC_EQUAL_SUBST` from rewriting
  the `=cmd` component into a command path, including when mixed quoting leaves
  the component bare after a quoted segment. Verified against real zsh with the
  option set.
- Added `namespace` to the POSIX/ksh93 reserved-word set so it is quoted in
  program position.

### Fixed

- `--shell auto` now fails closed whenever `MSYSTEM` is combined with any
  non-empty `PSModulePath` (WindowsPowerShell, pwsh 7 or a custom module
  directory). Previously a Windows PowerShell 5.1 launched from Git Bash kept
  `MSYSTEM`/`SHELL` plus the machine-wide WindowsPowerShell `PSModulePath` and
  was misdetected as Git Bash, producing POSIX quoting for a PowerShell
  process; custom paths without the word `powershell` were also missed.
- Documented that standard Windows machines set a machine-wide
  WindowsPowerShell `PSModulePath`: clean `cmd.exe`/Git Bash sessions can then
  have the same environment signals as a PowerShell child launched from them,
  so `--shell auto` fails closed and those sessions require an explicit
  `--shell cmd` / `--shell git-bash` / `--shell powershell5` or
  `SHELLWORDS_SHELL`. The `--help` text and README previously overpromised
  automatic detection for those environments.
- CLI help target list and unknown-shell diagnostics are now generated from the
  library profile registry instead of hand-maintained strings that could drift.
- README's Linux/macOS render-verification command now includes `--allow-skip`
  and accurately states that cmd checks fail by default on non-Windows hosts.
- The CI format/interface step runs under bash with `set -euo pipefail` on all
  runners, so a failed `moon fmt` or `moon info` cannot be masked by a clean
  `git diff`.
- Corrected a stale 0.3.0 changelog count (69 library tests, 85 total at that
  time) and the README example test comment that implied it reads README.md.

### Changed

- Refactored CLI target resolution and environment-based auto detection into
  `cmd/main/target.mbt`; `Target` retains the concrete `ShellProfile` (not just
  family/name) for capability checks and diagnostics.
- Unified the bare and path profile alias tables into one
  `profile_alias(token, path_style)` registry so `Shell::parse` and
  `ShellProfile::parse` cannot disagree. Ambiguous aliases such as `ps5.exe`,
  `cmdline.exe` and `/usr/bin/git_bash` remain rejected in path/`.exe` form.

## [0.3.2] - 2026-12-18

### Security

- Fixed PowerShell 5.1 / 7 `Legacy` native rendering for line separators:
  CR/LF, VT (U+000B), FF (U+000C), NEL (U+0085), LS (U+2028) and PS (U+2029)
  used to be embedded in the stop-parsing `Invoke-Expression` branch, where
  PowerShell parses them as command/token breaks and can execute injected
  commands (`x\nSet-Content ...` wrote files on both PS 5.1 and pwsh `Legacy`).
  Unchecked `render_powershell_native` now falls back to the safe
  language-level single-quoted invocation for line-separator or smart-quote
  values in either the program or argument position; the checked API
  (`try_render_mode`/`try_render`/CLI `render --native`) reports
  `RenderError::PowerShellNativeUnsupported` for them.
- CLI `quote` now rejects NUL for every target and cmd's CR/LF or U+001A
  (including the cmd column of `quote --all` and `--json` output) with exit
  code 1, instead of emitting a quoted value containing raw newlines that split
  into a second command when pasted into a `.cmd` file or broke the
  one-line-per-value format. `render --shell cmd` / `quote --shell cmd` also
  reject U+001A for the same reason (the output is a command fragment that may
  be written into a `.bat`/`.cmd` file; direct CreateProcess cmd lines carry
  U+001A literally, so the library `Command::render(Cmd)` remains usable for
  that narrower case).
- CLI `--shell auto` no longer guesses a wrong quoting dialect when nested
  shells leave contradictory environment signals: `cmd.exe` launched from
  PowerShell/PowerShell 5.1 inherits `PSModulePath` while exporting `PROMPT`,
  `cmd.exe` launched from Git Bash keeps `MSYSTEM`/`SHELL` plus `PROMPT`,
  Git Bash launched from pwsh keeps `PSModulePath`, and POSIX shells launched
  from pwsh keep `SHELL` plus `PSModulePath`. Any such conflict now fails
  closed with `cannot detect the current shell ...`; unambiguous environments
  still detect to the same profiles (cmd via `PROMPT` with no PowerShell
  module path, PowerShell 5.1 via a WindowsPowerShell-only module path without
  `PROMPT`, pwsh 7 via its module path with no conflicting `SHELL`/`MSYSTEM`).
  `--shell auto` is best-effort; use an explicit `--shell` or
  `SHELLWORDS_SHELL` in nested shells.

### Fixed

- `ShellProfile::parse` now follows the same path/`.exe` rule as `Shell::parse`:
  bare aliases such as `git_bash`/`ps5`/`winps`/`cmdline` still resolve, but
  path-style or `.exe` forms of those ambiguous names (for example
  `/usr/bin/ps5`, `/usr/bin/git_bash`, `ps5.exe`) are rejected instead of
  being accepted by the CLI through `ShellProfile::parse`. Both parsers share
  the same alias table source, so they cannot disagree on a selector.
- README/CHANGELOG test counts now match the toolchain output: the module has
  **85 tests** (69 library + 16 CLI; the root `moon test` count of 85 already
  includes the CLI package), not 101; the old count double-counted the CLI
  package.
- README Windows native note now states the actual prerequisite (MoonBit's
  Windows native runtime requires MSVC; a GCC-only MSYS2 toolchain cannot
  build it even from an ASCII path) instead of attributing all failures to a
  non-ASCII repository path.
- `.gitignore` now excludes the local `_audit_tmp/` scratch directory so local
  audits cannot end up in `moon package` archives.

### Changed

- CLI `quote` now goes through the same checked boundary as `join`/`render`;
  its help text documents the stricter behavior.
- `Shell::parse`/`ShellProfile::parse` documentation clarifies which aliases
  are bare-only and which are accepted in path/`.exe` form.

## [0.3.1] - 2026-12-17

### Fixed

- `Shell::parse` now treats any selector with an `.exe` suffix as a path-style
  input, not only selectors containing `/` or `\`. This closes the remaining
  ambiguity where `ps.exe`, `win.exe`, `ps1.exe`, `shell.exe` or `ps7.exe`
  matched short family aliases after `.exe` normalization; `ps.exe` is a real
  process-viewer executable in Git/MSYS. Unambiguous names such as
  `powershell.exe`, `pwsh.exe`, `cmd.exe`, `bash.exe` and `pwsh7.exe` remain
  accepted. `/usr/bin/ps` and the `.exe` edge cases are covered by library and
  CLI regression tests.

## [0.3.0] - 2026-12-17

### Security

- Fixed command injection at the `cmd.exe` program position: program names
  starting with `@` (and `if`/`for`/`rem`) used MSVCRT-only quoting, so an
  embedded ASCII `"` could end cmd's quoted region and expose a trailing `&`
  command (for example `@x"&echo PWNED&rem "`). Program-position quoting now
  uses the cmd-aware caret layer, covering both direct `cmd.exe /c` and
  `.bat`/`.cmd` batch rendering, with real `cmd.exe` injection regressions.
- Removed the implicit POSIX default from the CLI. `quote`, `join` and
  `render` now fail closed unless `--shell`, `SHELLWORDS_SHELL`, or an explicit
  `--shell auto` selects a target, so POSIX-quoted output is never silently
  pasted into cmd.exe or PowerShell.
- Fixed `cmd.exe` CR/LF command injection in checked rendering: a newline in a
  program, argument or redirect path could start a new command line even inside
  double quotes. `Command::try_render_mode`/`try_render` and
  `Shell::try_join` now return `RenderError::CmdLineBreak` for Cmd targets;
  unchecked `Command::render`/`render_redirect`, `Shell::join`/`join_args` and
  `render_cmd_batch` return a harmless `rem` line, and `quote_cmd_batch`
  strips CR/LF. CLI `render --shell cmd`, `join --shell cmd` and `join --all`
  reject these inputs with exit code 1.

### Added

- `ShellProfile` (`Sh`, `Bash`, `Dash`, `Zsh`, `Ksh`, `Mksh`, `GitBash`,
  `Msys2`, `Cmd`, `PowerShell5`, `Pwsh7`) with `family`, `name`, `parse`,
  `supports_native`, `supports_batch` and `all_profiles`.
- `Shell::{supports_native, supports_batch}`; `Shell::parse` now accepts
  concrete profile aliases and executable paths (`/bin/zsh`, `pwsh.exe`,
  `C:\Windows\System32\cmd.exe`).
- `RenderMode::{Language, Native, Batch}` and strict
  `Command::try_render_mode`; mismatched shell/mode pairs return
  `RenderError::UnsupportedMode`. The CLI uses this API directly, while the
  legacy `Command::try_render` keeps its documented precedence behavior.
- CLI `--shell auto` with best-effort environment detection (`SHELL`,
  `MSYSTEM`, `PSModulePath`, `PROMPT`, `ComSpec`), `SHELLWORDS_SHELL` override,
  `--shell=NAME`, `--redirect=PATH`, and `--help` / `-h` before positionals.
- CLI is split into `main.mbt` (pure `run_text -> CliResult` pipeline),
  `options.mbt` (parsing, target resolution and auto detection) and `json.mbt`.
  All output/exit-code paths are covered by in-process tests.
- CI adds a macOS real-shell job, Linux PowerShell 7 render/native checks,
  strict `--require*` flags, and a package archive smoke-test job. Real-shell
  verifiers now print shell versions and accept `--require` lists.

### Fixed

- zsh program-position modifiers `noglob` and `-`: quoting alone still made
  zsh treat them as precommand modifiers, so the renderer now emits
  `command 'noglob' …` / `command '-' …` to force external executable lookup.
  Other shell builtins (`builtin`, `command`, `exec`, bash `%`) remain in the
  documented builtin-precedence boundary.
- `scripts/verify_render_argv.py` now discovers PowerShell 7+ (`pwsh`) on
  Linux/macOS instead of silently skipping all PowerShell render/native tests;
  it also exercises pwsh 7.3+ default, `Legacy` and `Standard` native argument
  passing modes, and asserts CLI rejection of cmd CR/LF injection payloads.
- `scripts/verify_posix_shells.py` prefers real Git/MSYS/Cygwin runtimes on
  Windows and filters the WSL `bash.exe` launcher, prints each shell version,
  supports `--require`, and no longer hard-codes a developer-specific
  `D:\msys2` path.
- Unknown subcommands are reported before option errors; `--shell`/`--redirect`
  missing-value diagnostics no longer swallow a following option.
- CLI `split "''"` again prints one blank line (one empty word) while blank
  input produces no output; `CliResult` carries an explicit `has_stdout` flag
  instead of inferring "no output" from an empty string.
- `Shell::parse` no longer applies ambiguous short aliases to full paths:
  `/usr/bin/ps` and `/usr/bin/win` are rejected, while unambiguous names such
  as `/usr/bin/pwsh` and `C:\...\powershell.exe` still resolve. Added
  `"Windows PowerShell 5.1"` profile/family aliases.
- CI check jobs now run the 16 `cmd/main` in-process tests on all targets
  (debug and release) in addition to the 69 library tests (85 module tests in
  total); README counts and the `--help` usage line are synchronized.
- README anchor/link fixes, refreshed API tables, 72-value verification corpus
  (all U+2018–U+201E smart quotes and `+`-prefixed numeric-looking values),
  and updated test/CI counts.

### Changed

- **Breaking (CLI):** `quote`/`join`/`render` require an explicit target shell
  (or `SHELLWORDS_SHELL` / `--shell auto`); the old implicit POSIX fallback is
  gone.
- **Breaking (library):** `RenderError` has new `UnsupportedMode` and
  `CmdLineBreak` variants, and `RenderMode` is now public API. Code that
  matches `RenderError` exhaustively needs new arms.

## [0.2.2] - 2026-12-17

### Security

- Fixed command injection in the PowerShell 5.1 / Legacy native renderer:
  U+2018..U+201E are quote delimiters to PowerShell, so arguments containing
  them now use the safe language-level single-quoted renderer instead of the
  `--%` stop-parsing branch. The checked API reports them as
  `RenderError::PowerShellNativeUnsupported`; no raw stop-parsing command is
  emitted for these inputs.
- Fixed command injection in batch rendering: U+001A (Ctrl-Z) is a line and
  command separator in `.bat`/`.cmd` files even inside quotes or caret
  escapes. `Command::try_render(Cmd, batch=true)` now returns
  `RenderError::BatchControlCharacter` for U+001A in the program, arguments or
  redirect path; unchecked `quote_cmd_batch` strips U+001A and
  `render_cmd_batch` returns a harmless `rem` line.

### Fixed

- PowerShell legacy native rendering now uses standard MSVCRT argument
  encoding (`quote_create_process`) when no argument contains `|`, which
  round-trips both CRT and `CommandLineToArgvW` targets; arguments with
  U+2018..U+201E fall back to language-level single-quoted literals (safe in
  every version, exact on PowerShell 7.3+, subject to legacy marshaling limits
  on PS5.1). Pipe-containing commands keep the doubled-quote encoder (CRT/UCRT
  safe; `CommandLineToArgvW` may merge arguments when ASCII quotes are also
  present; documented, use raw CreateProcess for exact argv).
- POSIX program position now quotes a leading `%`, preventing zsh job
  specification expansion. bash >= 5.2's own `%` builtin remains a documented
  builtin boundary.
- CLI argv extraction now skips Node's runtime and script path on the JS
  target; `moon run --target js cmd/main -- ...` works like wasm/native.
  CLI `render` uses checked rendering and reports unsupported batch Ctrl-Z or
  PowerShell native boundary inputs on stderr with a non-zero exit code.

### Verification

- `verify_render_argv.py` now tests pipe-free legacy PowerShell encoding
  separately from the pipe-containing path, exercises `cmd.exe /c` directly
  (not through a `.bat`), checks CLI rejection of batch U+001A and PowerShell
  smart quotes, and tests a leading-`%` fake program on dash/zsh/ksh/mksh.
- CI example job adds a JS-target CLI smoke test.

## [0.2.1] - 2026-12-17

### Fixed

- `render_powershell_native` now selects the PowerShell 7.3+ argument-passing
  branch only when the runtime is PowerShell 7.3+ and
  `$PSNativeCommandArgumentPassing` is not `Legacy`. PowerShell 7.0–7.2 and
  Windows PowerShell 5.1 use the stop-parsing branch; the condition
  short-circuits before reading the preference variable on older runtimes.
- `scripts/verify_render_argv.py` writes batch files with `chcp 65001 >nul`
  before commands carrying CJK/Unicode arguments, so Windows runners using a
  non-UTF-8 console code page decode the generated `.bat` correctly.
- The shell-verification CI job installs and asserts `ksh` (and the other
  expected shells) instead of silently testing whichever subset exists;
  `verify_render_argv.py` prints an explicit SKIP line when no PowerShell
  executable is found.
- `.githooks/pre-commit` distinguishes a pre-existing dirty working tree from
  formatting/interface changes made by the hook.
- `verify_posix_shells.py` accepts `MSYS2_ROOT` when locating Windows shell
  toolchains.

### Documentation

- Clarified `Command::try_render` native/batch precedence and added tests for
  all shell/flag combinations. The CLI continues to reject invalid
  combinations.
- Added migration notes for private `Command` fields: use
  `Command::argv()[1:]` for the old `.args` contents; listed `all_shells()` in
  the README API table.
- Noted the output changes for `quote_posix("=...")`, zsh reserved program
  names and cmd `@` program names, and documented that PowerShell 7.0–7.2 use
  the legacy native-argument branch.

## [0.2.0] - 2026-12-17

### Added

- `render.mbt`: one internal rendering pipeline shared by `Shell::join` and
  `Command::render`, covering command-position rules, redirection, batch mode,
  PowerShell native argv and raw `CreateProcess` lines.
- `Shell::join_args` for argument-only joining; `Shell::join` is now a complete
  argv-to-command-line renderer (program first) and `Shell::try_join` is its
  checked counterpart.
- `Command::try_render(shell, redirect?, native?, batch?)` and
  `RenderError::{NulInProgram, NulInArgument, NulInPath}` for checked rendering
  that rejects U+0000 before producing an unexecutable command line.
- `Command::render_cmd_batch` and `quote_cmd_batch`: batch-file percent
  doubling for `%1`, `%*`, `%0`, `%VAR%` and `%%` (use
  `setlocal DisableDelayedExpansion` for literal `!`).
- `Command::render_powershell_native`: version-aware PowerShell native
  executable rendering for Windows PowerShell 5.1 and PowerShell 7+
  (single-quoted PS7 branch, stop-parsing + doubled-quote MSVCRT PS5.1/Legacy
  branch; handles pipes, embedded quotes and backslashes).
- `Command::render_create_process` and `render_create_process_args` for exact
  raw MSVCRT Windows command lines, usable with `Start-Process -ArgumentList`
  or `ProcessStartInfo.Arguments` when PowerShell native limits apply.
- `split` now rejects U+0000 with `SplitErrorKind::NulByte`.
- `scripts/verify_posix_shells.py` (bash/dash/zsh/ksh/mksh/Git Bash matrix)
  and `scripts/verify_render_argv.py` (real program-position, redirect, batch
  and PowerShell native-vs-language oracles).

### Fixed

- zsh `EQUALS` expansion: `quote_posix` and `quote_posix_mixed` now quote a
  leading `=`, so `=cmd` stays literal in zsh.
- zsh reserved program names (`repeat`, `foreach`, `end`, `nocorrect`) are
  quoted in the POSIX program position, along with existing POSIX/bash/ksh
  reserved words and assignment-shaped words.
- `cmd.exe` program position: a leading `@` is now quoted so `@foo` executes
  `@foo` instead of `foo`.
- Batch files no longer silently drop or rewrite single `%` forms; `%` is
  doubled by the batch renderer.
- PowerShell native arguments: empty strings, embedded quotes, trailing
  backslashes, pipes, metacharacters and Unicode round-trip on PS5.1 and
  pwsh 7.7.1 (documented platform limits remain for `%VAR%` on PS5.1, a literal
  `--%` argument on pwsh 7, and CR/LF on PS5.1).
- `Command` fields are private; `program()` and a copied `argv()` replace
  direct field access, restoring the immutable-builder contract.
- CLI errors go to stderr; subcommand flags are validated and `render` supports
  `--native`, `--batch`, and `--redirect`.
- `.githooks/pre-commit` and CI check `moon info` interface drift; CI is also
  triggered by `v*` tags and runs zsh/ksh/mksh, cmd batch and PowerShell
  native tests.

### Changed

- **Breaking:** `Shell::join(argv)` now renders the first element as a program
  word and adds the PowerShell call operator; use `Shell::join_args(args)` for
  the old argument-only concatenation. CLI `join` follows the new semantics.
- **Breaking:** `Command { program, args }` fields are private; migrate to
  `Command::new/arg/args`, `program()`, `argv()`, and `arg_count()`. The old
  `.args` array corresponds to `cmd.argv()[1:]`.
- **Output changes:** `quote_posix`/`quote_posix_mixed` now quote a leading
  `=`; POSIX program names `repeat`/`foreach`/`end`/`nocorrect` are quoted;
  cmd program names starting with `@` are quoted; `Shell::join` is argv-aware
  and PowerShell join output includes `& '<program>'`.
- `split` now returns `NulByte` for NUL input (previously accepted); callers
  matching `SplitErrorKind` exhaustively need the new arm.
- PowerShell native invocation remains separate from the language-level
  `Command::render(PowerShell)`; use `render_powershell_native` for native
  executables and the raw CreateProcess helpers for the documented platform
  edge cases.
- Documentation now records batch `%*`/`%1` forwarding as a second-parse
  boundary, Windows `*`/`?` PowerShell redirect as fail-closed runtime errors,
  and the CRLF split extension difference from strict POSIX shells.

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
