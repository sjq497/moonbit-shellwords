// Command rendering: program-position rules, argument joining, redirects,
// cmd/batch rendering, raw Windows argv and the checked rendering API. The
// PowerShell native-argument marshaling helpers live in powershell_native.mbt.

///|
/// How a command line should be encoded for its target shell.
#derive(Eq, Debug)
pub(all) enum RenderMode {
  /// Normal shell-language rendering: quote the program and every argument.
  Language
  /// PowerShell native-executable rendering that compensates for PowerShell
  /// 5.1 and PowerShell 7+ argument marshaling. Requires [`Shell::PowerShell`].
  Native
  /// `.bat`/`.cmd` batch-file rendering with `%` doubling and U+001A checks.
  /// Requires [`Shell::Cmd`].
  Batch
}

///|
/// Canonical lowercase name of a render mode.
pub fn RenderMode::name(self : RenderMode) -> String {
  match self {
    Language => "language"
    Native => "native"
    Batch => "batch"
  }
}

///|
/// Parse a render mode name (`language`, `native`, `batch`).
pub fn RenderMode::parse(text : String) -> RenderMode? {
  match text.trim().to_owned().to_lower() {
    "language" | "default" => Some(Language)
    "native" => Some(Native)
    "batch" => Some(Batch)
    _ => None
  }
}

///|
/// Why a command could not be rendered for an operating-system argv.
#derive(Eq, Debug)
pub(all) enum RenderError {
  /// The program name contains U+0000.
  NulInProgram
  /// Argument `index` (zero-based, excluding the program) contains U+0000.
  NulInArgument(Int32)
  /// The redirection target contains U+0000.
  NulInPath
  /// A batch file cannot represent U+001A (Ctrl-Z) safely.
  BatchControlCharacter
  /// CR or LF cannot appear in a `cmd.exe` command line: cmd.exe treats it as
  /// a command separator even inside double quotes.
  CmdLineBreak
  /// The input belongs to a documented PowerShell native-argument platform
  /// boundary (any `%` character, CR/LF and other PowerShell line terminators,
  /// VT/FF, U+2018..U+201E smart quotes, or a literal `--%`).
  PowerShellNativeUnsupported
  /// The requested [`RenderMode`] does not apply to the selected shell family.
  UnsupportedMode(RenderMode, Shell)
}

///|
/// Human readable description of a rendering failure.
pub fn RenderError::describe(self : RenderError) -> String {
  match self {
    NulInProgram => "NUL in program name"
    NulInArgument(index) => "NUL in argument \{index}"
    NulInPath => "NUL in redirect path"
    BatchControlCharacter => "U+001A is not representable in a batch file"
    CmdLineBreak => "CR/LF is not representable in a cmd.exe command line"
    PowerShellNativeUnsupported =>
      "input is outside the PowerShell native portability boundary; use render_create_process for exact argv"
    UnsupportedMode(mode, shell) =>
      "\{mode.name()} mode is not supported by the \{shell.name()} shell family"
  }
}

///|
fn contains_nul(value : String) -> Bool {
  for c in value {
    if c.to_int() == 0 {
      return true
    }
  }
  false
}

///|
fn contains_batch_control_character(value : String) -> Bool {
  for c in value {
    if c.to_int() == 0x1A {
      return true
    }
  }
  false
}

///|
/// Whether `value` contains a character that ends a cmd.exe command line.
fn contains_cmd_line_break(value : String) -> Bool {
  for c in value {
    if c == '\n' || c == '\r' {
      return true
    }
  }
  false
}

///|
/// Harmless no-op line returned by unchecked Cmd renderers when given CR/LF.
let cmd_line_break_rem : String = "rem shellwords: CR/LF is not valid in a cmd.exe command line"

///|
fn check_program_and_args(
  program : String,
  args : Array[String],
) -> Result[Unit, RenderError] {
  if contains_nul(program) {
    return Err(NulInProgram)
  }
  let mut i = 0
  while i < args.length() {
    if contains_nul(args[i]) {
      return Err(NulInArgument(i))
    }
    i = i + 1
  }
  Ok(())
}

///|
/// Check an argv vector where element zero is the program and the remaining
/// elements are arguments.
fn check_argv(args : Array[String]) -> Result[Unit, RenderError] {
  if args.length() == 0 {
    return Ok(())
  }
  if contains_nul(args[0]) {
    return Err(NulInProgram)
  }
  let mut i = 1
  while i < args.length() {
    if contains_nul(args[i]) {
      return Err(NulInArgument(i - 1))
    }
    i = i + 1
  }
  Ok(())
}

///|
/// POSIX shell reserved words that change the meaning of the first word of a
/// command if left unquoted. The union covers sh/dash, bash, zsh and ksh/mksh
/// keywords supported by this library; shell builtins and aliases are a
/// separate, documented boundary.
fn is_posix_reserved_word(program : String) -> Bool {
  match program {
    "case"
    | "do"
    | "done"
    | "elif"
    | "else"
    | "esac"
    | "fi"
    | "for"
    | "if"
    | "in"
    | "then"
    | "until"
    | "while"
    | "time"
    | "function"
    | "select"
    | "coproc"
    | "repeat"
    | "foreach"
    | "end"
    | "nocorrect"
    | "namespace" => true
    _ => false
  }
}

///|
/// POSIX builtins that either evaluate their arguments as shell code or
/// dispatch another command in the current shell. Quoting alone cannot stop
/// these builtins (`'eval' 'echo PWNED'` still executes `echo PWNED`, and `.`
/// still sources its argument), so program position routes them through the
/// external `env` launcher (`command env 'eval' ...`). That forces an external
/// executable lookup and fails closed when no such executable exists.
///
/// Ordinary state-changing builtins (`echo`, `printf`, `cd`, `export`, ...)
/// remain in the documented builtin-precedence boundary: wrapping every POSIX
/// builtin in `env` would change common command-line semantics and require an
/// external implementation that many builtins do not have.
fn is_posix_external_forced(program : String) -> Bool {
  match program {
    "."
    | "builtin"
    | "command"
    | "eval"
    | "exec"
    | "source"
    | "time"
    | "trap" => true
    _ => false
  }
}

///|
/// Whether `program` starts with `%`, which zsh treats as a job specification
/// and bash >= 5.2 routes to its job-control builtin even when quoted.
fn is_posix_job_spec_program(program : String) -> Bool {
  let chars = program.to_array()
  chars.length() > 0 && chars[0] == '%'
}

///|
/// Whether `program` needs the command-position quoting treatment in a POSIX
/// shell: reserved words and assignment-shaped words (`NAME=value`) are not
/// ordinary command names when unquoted.
fn is_posix_command_word(program : String) -> Bool {
  if is_posix_reserved_word(program) {
    return true
  }
  for c in program {
    if c == '=' {
      return true
    }
  }
  false
}

///|
/// POSIX program names that zsh resolves as precommand modifiers even after
/// ordinary quoting (`'noglob' cmd`, `'-' cmd`). Prefixing them with `command`
/// forces lookup of an external executable named like the modifier. Builtins
/// like `builtin`, `command` and `exec` are intentionally not in this list:
/// `command` cannot bypass them portably, so they stay in the documented
/// builtin-precedence boundary.
fn is_posix_precommand_word(program : String) -> Bool {
  match program {
    "-" | "noglob" => true
    _ => false
  }
}

///|
/// Fish keywords, keyword-like builtins and code-executing builtins/preloaded
/// functions that Fish still recognises in command position even when the word
/// is quoted. They are routed through the external `command env` launcher so
/// an argv program named `if`, `time`, `command`, `.`, `source`, `eval`,
/// `trap`, `alias`, `funced`, or any internal `__fish_*` helper resolves to the
/// external executable instead of being parsed as Fish syntax or executing its
/// arguments as Fish code. `command` bypasses user-defined `env`
/// functions/aliases; `trap`, `alias` and several `__fish_*` helpers are
/// preloaded Fish compatibility/internal functions that execute or source
/// argument-derived code, and `funced` writes and sources an editor buffer.
/// Ordinary Fish builtins (for example `echo`) keep the documented
/// builtin-precedence behaviour, matching the POSIX renderer.
fn is_fish_external_forced(program : String) -> Bool {
  // Fish's internal helper functions (`__fish_*`) run with shell privileges and
  // several execute/echo/eval their arguments; none are intended as external
  // commands, so force the whole private namespace through `command env`.
  if program.has_prefix("__fish_") {
    return true
  }
  match program {
    "."
    | "!"
    | "alias"
    | "and"
    | "begin"
    | "break"
    | "builtin"
    | "case"
    | "command"
    | "continue"
    | "else"
    | "end"
    | "eval"
    | "exec"
    | "exit"
    | "fish_config"
    | "for"
    | "function"
    | "funced"
    | "if"
    | "not"
    | "or"
    | "return"
    | "source"
    | "switch"
    | "time"
    | "trap"
    | "while" => true
    _ => false
  }
}

///|
/// Fish 4 accepts `NAME=value command` assignment prefixes. At program
/// position any word containing `=` must be forced into a single quoted word
/// so it is looked up as an executable instead of being consumed as an
/// assignment (for example `a=b sh -c ...` would otherwise run `sh`).
fn is_fish_assignment_word(program : String) -> Bool {
  for c in program {
    if c == '=' {
      return true
    }
  }
  false
}

///|
/// `cmd.exe` syntax words that swallow the rest of the line or fail to parse
/// when used as a bare command name. A leading `@` is cmd's command-echo
/// suppression prefix, a leading `:` is a batch-file label (the command is
/// silently skipped), and every `rem...` spelling (including `rem.x`, `rem+x`,
/// `rem[x`, `rem]x`) is parsed by cmd.exe as the `rem` comment command. All
/// must be quoted in program position.
fn is_cmd_reserved_word(program : String) -> Bool {
  let chars = program.to_array()
  if chars.length() > 0 && (chars[0] == '@' || chars[0] == ':') {
    return true
  }
  let lower = program.to_lower()
  lower == "if" || lower == "for" || lower.has_prefix("rem")
}

///|
/// Whether a cmd.exe program word must be forced into quotes.
///
/// Besides syntax words, any program containing `/` needs quoting at command
/// position: an unquoted relative forward-slash path such as `sub/tool.exe`
/// is parsed by cmd.exe as program `sub` with switch `/tool.exe` (and can
/// execute a decoy `sub.exe`), while `"sub/tool.exe"` runs the actual path.
/// Windows file names cannot contain `/`, so every occurrence is a path
/// separator (including `./`, `../`, `C:/...` and `//server/share/...`).
fn is_cmd_program_word(program : String) -> Bool {
  is_cmd_reserved_word(program) || program.contains("/")
}

///|
/// Drop trailing whitespace from a program token for cmd-reparse
/// classification. PowerShell's command lookup trims trailing spaces (including
/// non-breaking space in both Windows PowerShell 5.1 and PowerShell 7) before
/// resolving a program, so `cmd.exe ` executes the real `cmd.exe` even though
/// the raw basename is not `cmd.exe`. Trimming the full Unicode White_Space set
/// here is deliberately conservative: classifying a non-resolving name as a
/// cmd target only selects the safer cmd-quoted branch.
fn trim_trailing_command_whitespace(value : String) -> String {
  let chars = value.to_array()
  let mut end = chars.length()
  while end > 0 {
    let code = chars[end - 1].to_int()
    let is_whitespace = code == 0x09 ||
      code == 0x0A ||
      code == 0x0B ||
      code == 0x0C ||
      code == 0x0D ||
      code == 0x20 ||
      code == 0x85 ||
      code == 0xA0 ||
      code == 0x1680 ||
      (code >= 0x2000 && code <= 0x200A) ||
      code == 0x2028 ||
      code == 0x2029 ||
      code == 0x202F ||
      code == 0x205F ||
      code == 0x3000
    if is_whitespace {
      end = end - 1
    } else {
      break
    }
  }
  let out = StringBuilder()
  let mut i = 0
  while i < end {
    out.write_char(chars[i])
    i = i + 1
  }
  out.to_string()
}

///|
/// Whether a trimmed program token is a POSIX-style path (forward slashes,
/// no drive prefix or backslash). On Unix-like hosts such a token names an
/// ordinary executable even when it is called `./cmd` or `./tool.cmd`; Windows
/// PowerShell can resolve it through PATHEXT too, so the runtime guard still
/// handles the cmd-target decision dynamically on Windows. Drive-prefixed
/// (`C:/...`) and backslash paths remain statically classified as Windows cmd
/// targets.
fn is_posix_style_program_path(value : String) -> Bool {
  let chars = value.to_array()
  let mut has_slash = false
  for c in chars {
    if c == '/' {
      has_slash = true
    } else if c == '\\' {
      return false
    }
  }
  if !has_slash {
    return false
  }
  let drive_prefix = chars.length() >= 2 &&
    chars[1] == ':' &&
    (
      (chars[0] >= 'A' && chars[0] <= 'Z') ||
      (chars[0] >= 'a' && chars[0] <= 'z')
    )
  !drive_prefix
}

///|
/// Whether a program is re-parsed by `cmd.exe` after PowerShell hands it the
/// command line: batch files (`.cmd`/`.bat`) and `cmd.exe` itself. Trailing
/// whitespace is stripped the way PowerShell's command lookup does, so
/// `cmd.exe ` is still recognised as cmd.exe. POSIX-style slash paths are not
/// statically classified (the runtime resolver decides on Windows; Unix treats
/// them as ordinary executables).
fn is_cmd_reparsed_program(program : String) -> Bool {
  let normalized = trim_trailing_command_whitespace(program)
  if is_posix_style_program_path(normalized) {
    return false
  }
  let base = shell_basename(normalized).to_lower()
  base == "cmd" ||
  base == "cmd.exe" ||
  base == "cmd.com" ||
  base.has_suffix(".cmd") ||
  base.has_suffix(".bat")
}

///|
/// Quote one argument for a cmd-reparsed target invoked from PowerShell: first
/// apply the direct-cmd lexical/caret layer, then wrap that token as a
/// PowerShell single-quoted literal so PowerShell hands cmd.exe exactly the
/// cmd-safe token. This prevents `&`/`|`/`>`/`%` in an argument from being
/// interpreted as cmd syntax by a `.cmd`/`.bat` or `cmd.exe` target.
fn quote_powershell_cmd_arg(value : String) -> String {
  quote_powershell_always(quote_cmd(value))
}

///|
/// Build the inner PowerShell invocation for a cmd-reparsed program using
/// cmd-safe arguments (without the runtime preference wrapper).
fn powershell_cmd_invocation(program : String, args : Array[String]) -> String {
  let parts : Array[String] = [
    quote_powershell_always(powershell_literal_path(program)),
  ]
  for arg in args {
    parts.push(quote_powershell_cmd_arg(arg))
  }
  "& " + parts.join(" ")
}

///|
/// Build the inner PowerShell invocation for a non-cmd program using normal
/// PowerShell literals (without the cmd-safe layer).
fn powershell_normal_invocation(
  program : String,
  args : Array[String],
) -> String {
  let parts : Array[String] = [
    quote_powershell_always(powershell_literal_path(program)),
  ]
  for arg in args {
    parts.push(quote_powershell(arg))
  }
  "& " + parts.join(" ")
}

///|
/// Forward PowerShell pipeline input (`$input`) to an inner invocation while
/// leaving OS-level stdin untouched when no pipeline input is expected.
fn powershell_forwarding(invocation : String) -> String {
  "if ($MyInvocation.ExpectingInput) { $input | " +
  invocation +
  " } else { " +
  invocation +
  " }"
}

///|
/// Whether an argument needs a runtime cmd-reparse guard before PowerShell
/// invokes a program that may resolve through PATHEXT to `.cmd`/`.bat`.
///
/// Arguments containing only ordinary characters and spaces are safe for both
/// direct `.exe` targets and cmd-reparsed targets (PowerShell quotes spaces
/// itself), so their compact normal rendering is preserved. The characters
/// below are the ones PowerShell's native argument passers do not protect for
/// batch targets: cmd syntax, `%`, embedded/trailing quotes, tabs and all cmd
/// token delimiters other than space/tab (`;`, `,`, `=`). Empty values and
/// trailing backslashes next to whitespace also need the guard. A runtime
/// `GetCommand` check then selects cmd-safe quoting only when the resolved
/// command actually has a `.cmd`/`.bat` extension.
fn powershell_value_needs_cmd_guard(value : String) -> Bool {
  if value == "" || contains_powershell_native_line_break(value) {
    return true
  }
  let chars = value.to_array()
  let mut has_whitespace = false
  for c in chars {
    if c == ' ' || c == '\t' {
      has_whitespace = true
    }
    if c == ' ' || c == '\t' {
      if c == '\t' {
        return true
      }
    } else if is_cmd_token_delimiter(c) ||
      c == '^' ||
      c == '&' ||
      c == '|' ||
      c == '<' ||
      c == '>' ||
      c == '%' ||
      c == '"' {
      return true
    }
  }
  chars.length() > 0 && chars[chars.length() - 1] == '\\' && has_whitespace
}

///|
fn powershell_args_need_cmd_guard(args : Array[String]) -> Bool {
  for arg in args {
    if powershell_value_needs_cmd_guard(arg) {
      return true
    }
  }
  false
}

///|
/// Resolve `$__sw_c` the way PowerShell's call operator would (including
/// aliases and PATHEXT, e.g. `marker` -> `marker.cmd` or `marker.exe.cmd`).
/// This fragment assigns the temporary variable and produces no output.
fn powershell_cmd_resolution_statements(program : String) -> String {
  let literal = quote_powershell_always(powershell_literal_path(program))
  "$__sw_c = $ExecutionContext.InvokeCommand.GetCommand(" +
  literal +
  ", [System.Management.Automation.CommandTypes]::All); if ($__sw_c -and $__sw_c.CommandType -eq 'Alias' -and $__sw_c.ResolvedCommand) { $__sw_c = $__sw_c.ResolvedCommand }; "
}

///|
/// Boolean condition over `$__sw_c`: true on a Windows PowerShell host when the
/// resolved application is a batch file or `cmd.exe`/`cmd.com` itself. The
/// host test keeps PowerShell 7 on Linux/macOS from treating a native
/// `./cmd` or `./tool.cmd` executable as a Windows cmd target. `Path.Trim()`
/// handles command-lookup whitespace normalization on Windows.
fn powershell_cmd_target_test() -> String {
  "(" +
  powershell_windows_host_test +
  ") -and $__sw_c -and $__sw_c.CommandType -eq 'Application' -and (($__sw_c.Path.Trim() -match '\\.(cmd|bat)$') -or ($__sw_c.Path.Trim() -match '(\\\\|^)(cmd|cmd\\.exe|cmd\\.com)$'))"
}

///|
/// Detection statements followed by an `if (<target test>)` header, for
/// wrappers that put the branches directly in the same scriptblock.
fn powershell_cmd_detection_condition(program : String) -> String {
  powershell_cmd_resolution_statements(program) +
  "if (" +
  powershell_cmd_target_test() +
  ")"
}

///|
/// Detection statements ending in a boolean expression. Used by the
/// language-mode guard (`if (& { ...bool... })`) so the temporary `$__sw_c`
/// stays inside the child scope and never leaks into the caller's variables.
fn powershell_cmd_detection_test(program : String) -> String {
  powershell_cmd_resolution_statements(program) +
  "(" +
  powershell_cmd_target_test() +
  ")"
}

///|
/// Harmless literal used when a cmd-target program path itself contains `%`
/// (cmd.exe would expand it inside quotes; argument `%` is handled by the
/// cmd-safe caret layer).
let powershell_cmd_program_percent_notice : String = "'shellwords: % is not representable in a PowerShell cmd-target program path'"

///|
/// Harmless literal emitted by unchecked PowerShell cmd-target renderers when
/// a value contains a line break (checked APIs report PowerShellNativeUnsupported
/// before rendering). It cannot invoke a command, expand, or redirect. Runtime
/// guards return it only from the cmd-target branch; a real `.exe`/function
/// still takes the normal branch.
let powershell_cmd_line_break_notice : String = "'shellwords: CR/LF is not representable in a cmd.exe command line'"

///|
/// Shared PowerShell 7.3+ version test used by every generated preference
/// wrapper (cmd-reparsed targets and native rendering).
let powershell_ps73_test : String = "(($PSVersionTable.PSVersion.Major -gt 7) -or ($PSVersionTable.PSVersion.Major -eq 7 -and $PSVersionTable.PSVersion.Minor -ge 3))"

///|
/// Host test for cmd.exe re-parsing semantics: Windows PowerShell (major < 6)
/// is Windows-only; PowerShell 7+ exposes `$IsWindows`. On Linux/macOS pwsh the
/// runtime guard's normal branch handles `./cmd`-style executables literally.
let powershell_windows_host_test : String = "(($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows)"

///|
/// Prefix `body` with the PS7.3+ branch that temporarily selects the Windows
/// argument passer for cmd-reparsed targets. Callers place this inside a child
/// scope (`& { ... }`) so the caller's preference is restored afterwards.
fn powershell_with_windows_passing(body : String) -> String {
  "if (" +
  powershell_ps73_test +
  ") { $PSNativeCommandArgumentPassing = 'Windows'; }; " +
  body
}

///|
/// Whether a PowerShell invocation of a cmd-reparsed target must fail closed.
/// `%` in the program path and line separators anywhere in the program or an
/// argument cannot be represented safely by cmd.exe, so both static `.cmd`
/// targets and runtime PATHEXT branches share this single classifier.
fn powershell_cmd_target_notice(
  program : String,
  args : Array[String],
) -> String? {
  if has_percent_sign(program) {
    return Some(powershell_cmd_program_percent_notice)
  }
  if contains_powershell_native_line_break(program) {
    return Some(powershell_cmd_line_break_notice)
  }
  for arg in args {
    if contains_powershell_native_line_break(arg) {
      return Some(powershell_cmd_line_break_notice)
    }
  }
  None
}

///|
/// Build the cmd-safe branch of a runtime guard: fail closed for inputs that
/// cmd.exe cannot represent, select the Windows argument passer on PowerShell
/// 7.3+, then run the cmd-quoted invocation (with `invocation_suffix`, such as
/// an output redirection) and forward pipeline input.
fn powershell_cmd_branch(
  program : String,
  args : Array[String],
  invocation_suffix : String,
) -> String {
  match powershell_cmd_target_notice(program, args) {
    Some(notice) => notice
    None =>
      powershell_with_windows_passing(
        powershell_forwarding(
          powershell_cmd_invocation(program, args) + invocation_suffix,
        ),
      )
  }
}

///|
/// Language-mode cmd-safe branch. Like [`powershell_cmd_branch`], it fails
/// closed for cmd-target inputs, but it must fit inside a dot-sourced guard
/// block: pipeline input is forwarded into a child scriptblock that selects
/// Windows argument passing, so the preference change remains scoped while the
/// normal branch stays in the caller's scope.
fn powershell_language_cmd_branch(
  program : String,
  args : Array[String],
  invocation_suffix : String,
) -> String {
  match powershell_cmd_target_notice(program, args) {
    Some(notice) => notice
    None => {
      let invocation = powershell_cmd_invocation(program, args) +
        invocation_suffix
      let inner = powershell_with_windows_passing(
        "if ($MyInvocation.ExpectingInput) { $input | " +
        invocation +
        " } else { " +
        invocation +
        " }",
      )
      powershell_forwarding("& { " + inner + " }")
    }
  }
}

///|
/// Wrap normal and cmd-safe branches in a runtime PATHEXT/command-resolution
/// guard. Used only when an invocation is cmd-sensitive, so ordinary compact
/// PowerShell output is unchanged.
fn powershell_cmd_guard_wrapper(
  program : String,
  normal_branch : String,
  cmd_branch : String,
) -> String {
  "& { " +
  powershell_cmd_detection_condition(program) +
  " { " +
  cmd_branch +
  " } else { " +
  normal_branch +
  " } }"
}

///|
/// Language-mode runtime guard. The outer block is dot-sourced (`. { ... }`)
/// so cmdlets and functions in the normal branch keep executing in the
/// caller's scope (`Set-Variable x a=b` still sets the caller's variable).
/// The resolver runs in its own child scope and the cmd branch hardens its
/// own child scope, so no temporary variable or PowerShell preference leaks.
/// The block remains a single pipeline element, allowing `... | . { ... }`.
fn powershell_language_guard_wrapper(
  program : String,
  normal_branch : String,
  cmd_branch : String,
) -> String {
  ". { if (& { " +
  powershell_cmd_detection_test(program) +
  " }) { " +
  cmd_branch +
  " } else { " +
  normal_branch +
  " } }"
}

///|
/// Wrap a body in an `& { ... }` child scope that selects the Windows argument
/// passer on PowerShell 7.3+ for a statically known cmd-reparsed target.
fn powershell_preference_wrapper(body : String) -> String {
  "& { " + powershell_with_windows_passing(body) + " }"
}

///|
/// Render one `cmd.exe` program word. `batch` selects batch-file percent
/// doubling instead of the direct-cmd caret layer for `%`; all other rules
/// (syntax words, `rem` prefixes, labels, `@`, forward-slash paths and
/// embedded-quote caret escaping) are shared.
fn render_cmd_program(program : String, batch : Bool) -> String {
  if is_cmd_program_word(program) {
    if batch {
      quote_cmd_batch_always(program)
    } else {
      quote_cmd_always(program)
    }
  } else if batch {
    quote_cmd_batch(program)
  } else {
    quote_cmd(program)
  }
}

///|
/// Quote the program word for its command position. Argument quoting alone is
/// not enough: POSIX reserved/assignment words, cmd syntax words, and
/// PowerShell keywords/numeric expressions have special meaning in the first
/// position of a command.
///
/// For POSIX, zsh precommand modifiers that are not portable shell builtins
/// (`noglob`, `-`) are additionally prefixed with `command` because quoting
/// alone does not stop zsh from treating them as modifiers. Code-executing
/// builtins and leading-`%` job-spec names are routed through `command env` so
/// they resolve as external executables (fixing bash >= 5.2 `%` and Debian
/// mksh `time` as well as preventing `eval`/`.`/`source` from running argv as
/// shell code).
fn render_program(shell : Shell, program : String) -> String {
  match shell {
    Posix =>
      if is_posix_precommand_word(program) {
        "command " + quote_posix_always(program)
      } else if is_posix_external_forced(program) ||
        is_posix_job_spec_program(program) {
        "command env " + quote_posix_always(program)
      } else if is_posix_command_word(program) {
        quote_posix_always(program)
      } else {
        quote_posix(program)
      }
    Cmd => render_cmd_program(program, false)
    PowerShell => quote_powershell_always(powershell_literal_path(program))
    Fish =>
      if is_fish_external_forced(program) {
        "command env " + quote_fish_always(program)
      } else if is_fish_assignment_word(program) {
        quote_fish_always(program)
      } else {
        quote_fish(program)
      }
  }
}

///|
/// Render a program plus its arguments for `shell`, optionally with an output
/// redirection. Redirection is placed on the branch that actually executes the
/// command: a PowerShell runtime guard's cmd-safe fail-closed notice never gets
/// a redirect appended, while its normal/exe branch still redirects correctly.
fn render_command_parts(
  shell : Shell,
  program : String,
  args : Array[String],
  redirect? : String,
) -> String {
  if shell == Cmd {
    if contains_cmd_line_break(program) {
      return cmd_line_break_rem
    }
    for arg in args {
      if contains_cmd_line_break(arg) {
        return cmd_line_break_rem
      }
    }
    match redirect {
      Some(path) =>
        if contains_cmd_line_break(path) {
          return cmd_line_break_rem
        }
      None => ()
    }
  }
  if shell == PowerShell {
    let redirect_suffix = match redirect {
      Some(path) => powershell_redirect_suffix(path)
      None => ""
    }
    if is_cmd_reparsed_program(program) {
      match powershell_cmd_target_notice(program, args) {
        Some(notice) => return notice
        None => ()
      }
      if args.length() > 0 {
        let invocation = powershell_cmd_invocation(program, args)
        return powershell_preference_wrapper(
          powershell_forwarding(invocation + redirect_suffix),
        )
      }
    }
    if has_percent_sign(program) ||
      (args.length() > 0 && powershell_args_need_cmd_guard(args)) {
      let normal = powershell_forwarding(
        powershell_normal_invocation(program, args) + redirect_suffix,
      )
      let cmd = powershell_language_cmd_branch(program, args, redirect_suffix)
      return powershell_language_guard_wrapper(program, normal, cmd)
    }
  }
  let parts : Array[String] = [render_program(shell, program)]
  for arg in args {
    parts.push(shell.quote(arg))
  }
  let line = parts.join(" ")
  let command = match shell {
    PowerShell => "& \{line}"
    _ => line
  }
  match redirect {
    Some(path) => append_output_redirect(command, shell, path)
    None => command
  }
}

///|
/// Render an argv vector for `shell`; an empty argv renders as an empty string.
fn render_argv(shell : Shell, args : Array[String]) -> String {
  if args.length() == 0 {
    return ""
  }
  let rest : Array[String] = []
  let mut i = 1
  while i < args.length() {
    rest.push(args[i])
    i = i + 1
  }
  render_command_parts(shell, args[0], rest)
}

///|
/// Render the command line for the given shell.
///
/// The program is quoted for command position, and PowerShell always uses the
/// call operator with a single-quoted program literal so keywords, numeric
/// literals and expressions can never be mistaken for the program name.
///
/// For native `.exe` invocations with PowerShell 5.1/7+ argument-marshaling
/// compensation, use `render_powershell_native` (see its documented platform
/// limits). To reject NUL inputs before rendering, use `try_render`.
///
/// For `Cmd`, CR/LF in the program or an argument returns a harmless `rem`
/// line (fail-closed) because cmd.exe would otherwise start a new command
/// line even inside quotes. `try_render_mode` reports `CmdLineBreak` instead.
pub fn Command::render(self : Command, shell : Shell) -> String {
  render_command_parts(shell, self.program, self.args)
}

///|
/// Render the command for a concrete terminal profile in language mode.
///
/// This is a profile-first shorthand for `render(profile.family())`; it uses
/// the same program-position, quoting and fail-closed cmd CR/LF rules. It is
/// always the language-level renderer: for PowerShell native `.exe` arguments
/// or `.bat`/`.cmd` batch percent escaping, use
/// [`Command::try_render_profile`] with `RenderMode::Native` or
/// `RenderMode::Batch` (or `try_render_mode`). `supports_native()` /
/// `supports_batch()` only report that a mode exists for the profile's family,
/// not that `render_profile` selects it automatically.
pub fn Command::render_profile(
  self : Command,
  profile : ShellProfile,
) -> String {
  self.render(profile.family())
}

///|
/// Render the command and append an output redirection for `path`, quoted for
/// `shell`. Useful when generating shell snippets. For `Cmd`, CR/LF in the
/// program, an argument or `path` returns a harmless `rem` line. For PowerShell
/// cmd-reparsed targets, a fail-closed notice is returned without appending the
/// redirection, so evaluating a placeholder can never create a file.
pub fn Command::render_redirect(
  self : Command,
  shell : Shell,
  path : String,
) -> String {
  render_command_parts(shell, self.program, self.args, redirect=path)
}

///|
/// Render the argument fragment for a raw Windows `CreateProcess` command
/// line using MSVCRT quoting rules (arguments only, no program).
///
/// Useful with APIs that take the executable separately and a raw argument
/// string, such as `Start-Process -ArgumentList` or
/// `ProcessStartInfo.Arguments`.
pub fn Command::render_create_process_args(self : Command) -> String {
  let parts : Array[String] = []
  for arg in self.args {
    parts.push(quote_create_process(arg))
  }
  parts.join(" ")
}

///|
/// Render the complete command line for a raw Windows `CreateProcess` call,
/// using MSVCRT quoting rules for the program and every argument.
///
/// This bypasses both cmd.exe and PowerShell syntax; it is the exact-argv
/// fallback when PowerShell's native command processor refuses a value (for
/// example a literal `--%` argument).
pub fn Command::render_create_process(self : Command) -> String {
  let program = quote_create_process(self.program)
  let args = self.render_create_process_args()
  if args == "" {
    program
  } else {
    program + " " + args
  }
}

///|
/// Checked variant of [`Command::render_create_process`] that rejects NUL in
/// the program or any argument before producing a raw Windows command line.
pub fn Command::try_render_create_process(
  self : Command,
) -> Result[String, RenderError] {
  match check_program_and_args(self.program, self.args) {
    Err(error) => Err(error)
    Ok(_) => Ok(self.render_create_process())
  }
}

///|
/// Checked variant of [`Command::render_create_process_args`] that rejects NUL
/// in any argument before producing a raw Windows argument string.
pub fn Command::try_render_create_process_args(
  self : Command,
) -> Result[String, RenderError] {
  match check_program_and_args("", self.args) {
    Err(error) => Err(error)
    Ok(_) => Ok(self.render_create_process_args())
  }
}

///|
/// Render a command line for a Windows `.bat`/`.cmd` batch file, optionally
/// redirecting output to `redirect`.
///
/// Every `%` in the program, arguments and redirect path is doubled so batch
/// percent expansion yields the original value. Use
/// `setlocal DisableDelayedExpansion` in the batch file if any value contains
/// `!`. U+001A (Ctrl-Z) and CR/LF are line/command separators in batch files
/// and are not representable safely; this unchecked renderer returns a
/// harmless `rem` line when it encounters them. Use
/// `try_render_mode(shell=Cmd, mode=Batch)` to detect the condition as
/// `RenderError::BatchControlCharacter` or `RenderError::CmdLineBreak`.
pub fn Command::render_cmd_batch(self : Command, redirect? : String) -> String {
  if contains_batch_control_character(self.program) {
    return "rem shellwords: U+001A is not valid in a batch file"
  }
  for arg in self.args {
    if contains_batch_control_character(arg) {
      return "rem shellwords: U+001A is not valid in a batch file"
    }
  }
  match redirect {
    Some(path) =>
      if contains_batch_control_character(path) {
        return "rem shellwords: U+001A is not valid in a batch file"
      }
    None => ()
  }
  if contains_cmd_line_break(self.program) {
    return "rem shellwords: CR/LF is not valid in a batch file"
  }
  for arg in self.args {
    if contains_cmd_line_break(arg) {
      return "rem shellwords: CR/LF is not valid in a batch file"
    }
  }
  match redirect {
    Some(path) =>
      if contains_cmd_line_break(path) {
        return "rem shellwords: CR/LF is not valid in a batch file"
      }
    None => ()
  }
  let parts : Array[String] = [render_cmd_program(self.program, true)]
  for arg in self.args {
    parts.push(quote_cmd_batch(arg))
  }
  let command = parts.join(" ")
  match redirect {
    Some(path) => command + " > " + quote_cmd_batch(path)
    None => command
  }
}

///|
/// Strict checked rendering API: choose one explicit [`RenderMode`] and reject
/// values that cannot be represented safely.
///
/// `Language` works for every shell family; `Native` requires
/// `Shell::PowerShell`; `Batch` requires `Shell::Cmd`. Invalid combinations
/// return [`RenderError::UnsupportedMode`] instead of silently falling back to
/// another mode. Mode compatibility is validated first (so `try_render_mode`
/// and `try_render_profile` report the same error for the same unsupported
/// combination), followed by NUL, batch U+001A and PowerShell portability
/// boundary checks before any command line is returned. For `PowerShell`
/// language mode, a statically cmd-reparsed program (a bare name or
/// Windows-style path naming `.cmd`/`.bat`/`cmd.exe`; POSIX-style slash paths
/// such as `./cmd` use the host-aware runtime guard) also rejects `%` in the
/// program path and line separators in the program or arguments with
/// [`RenderError::PowerShellNativeUnsupported`], matching the native checked
/// path instead of returning a fail-closed notice as success.
pub fn Command::try_render_mode(
  self : Command,
  shell : Shell,
  mode : RenderMode,
  redirect? : String,
) -> Result[String, RenderError] {
  match mode {
    Native =>
      if !shell.supports_native() {
        return Err(UnsupportedMode(mode, shell))
      }
    Batch =>
      if !shell.supports_batch() {
        return Err(UnsupportedMode(mode, shell))
      }
    Language => ()
  }
  match check_program_and_args(self.program, self.args) {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  let redirect_value = match redirect {
    Some(path) => {
      if contains_nul(path) {
        return Err(NulInPath)
      }
      Some(path)
    }
    None => None
  }
  if shell == Cmd {
    if contains_cmd_line_break(self.program) {
      return Err(CmdLineBreak)
    }
    for arg in self.args {
      if contains_cmd_line_break(arg) {
        return Err(CmdLineBreak)
      }
    }
    match redirect_value {
      Some(path) =>
        if contains_cmd_line_break(path) {
          return Err(CmdLineBreak)
        }
      None => ()
    }
  }
  match mode {
    Language =>
      if shell == PowerShell {
        match check_powershell_language_cmd_target(self.program, self.args) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
      }
    Native =>
      match check_powershell_native(self.program, self.args) {
        Err(error) => return Err(error)
        Ok(_) => ()
      }
    Batch => {
      if contains_batch_control_character(self.program) {
        return Err(BatchControlCharacter)
      }
      for arg in self.args {
        if contains_batch_control_character(arg) {
          return Err(BatchControlCharacter)
        }
      }
      match redirect_value {
        Some(path) =>
          if contains_batch_control_character(path) {
            return Err(BatchControlCharacter)
          }
        None => ()
      }
    }
  }
  let command = match mode {
    Batch =>
      match redirect_value {
        Some(path) => self.render_cmd_batch(redirect=path)
        None => self.render_cmd_batch()
      }
    Native =>
      match redirect_value {
        Some(path) =>
          render_powershell_native_command(
            self.program,
            self.args,
            redirect=path,
          )
        None => render_powershell_native_command(self.program, self.args)
      }
    Language =>
      match redirect_value {
        Some(path) =>
          render_command_parts(shell, self.program, self.args, redirect=path)
        None => render_command_parts(shell, self.program, self.args)
      }
  }
  Ok(command)
}

///|
/// Strict profile-first rendering: choose a concrete [`ShellProfile`] and an
/// explicit [`RenderMode`], and reject values that cannot be represented
/// safely.
///
/// This is the profile-aware form of [`Command::try_render_mode`]. It shares
/// the same checks and error semantics, so `PowerShell5`/`Pwsh7` with
/// `RenderMode::Native` use the cross-version native renderer and `Cmd` with
/// `RenderMode::Batch` applies batch percent escaping. `render_profile` stays
/// language-only for compatibility.
pub fn Command::try_render_profile(
  self : Command,
  profile : ShellProfile,
  mode : RenderMode,
  redirect? : String,
) -> Result[String, RenderError] {
  // The profile is the source of truth for capability validation; the family
  // still supplies the quoting dialect. This keeps a future profile-specific
  // mode (for example a version-pinned PowerShell renderer) from being
  // silently downgraded to family-only checks.
  match mode {
    Native =>
      if !profile.supports_native() {
        return Err(UnsupportedMode(mode, profile.family()))
      }
    Batch =>
      if !profile.supports_batch() {
        return Err(UnsupportedMode(mode, profile.family()))
      }
    Language => ()
  }
  self.try_render_mode(profile.family(), mode, redirect?)
}

///|
/// Checked rendering API retained for compatibility: rejects U+0000, batch
/// U+001A, and inputs outside the PowerShell native portability contract
/// before producing a command line.
///
/// `native` applies only when `shell` is `Shell::PowerShell`; when true it
/// selects the cross-version native-executable renderer. `batch` applies only
/// when `shell` is `Shell::Cmd`; when true it selects batch-file percent
/// escaping. When both flags are true, Cmd selects batch and PowerShell
/// selects native; other shells use their normal renderer. `redirect` appends
/// an output redirection using the same literal-path rules as
/// `render_redirect`.
///
/// New code with an explicit mode should use [`Command::try_render_mode`] or
/// [`Command::try_render_profile`], which reject mismatched shell/mode pairs
/// instead of falling back; this compatibility entry keeps its historical
/// ignore-irrelevant-flag behavior.
pub fn Command::try_render(
  self : Command,
  shell : Shell,
  redirect? : String,
  native? : Bool,
  batch? : Bool,
) -> Result[String, RenderError] {
  let use_native = match native {
    Some(value) => value
    None => false
  }
  let use_batch = match batch {
    Some(value) => value
    None => false
  }
  let mode = if use_batch && shell == Cmd {
    Batch
  } else if use_native && shell == PowerShell {
    Native
  } else {
    Language
  }
  self.try_render_mode(shell, mode, redirect?)
}
