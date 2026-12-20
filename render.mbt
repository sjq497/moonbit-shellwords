// Command rendering: program-position rules, argument joining, redirects and
// the Windows/PowerShell native argument-marshaling boundary.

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
fn contains_powershell_smart_quote(value : String) -> Bool {
  for c in value {
    let code = c.to_int()
    if code >= 0x2018 && code <= 0x201E {
      return true
    }
  }
  false
}

///|
/// Whether an argument contains an operator that PowerShell's stop-parsing
/// legacy branch still recognizes unless the argument is double-quoted: `|`
/// and the PowerShell 7 pipeline-chain operator `&&`.
fn contains_powershell_legacy_operator(value : String) -> Bool {
  let chars = value.to_array()
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '|' {
      return true
    }
    if chars[i] == '&' && i + 1 < chars.length() && chars[i + 1] == '&' {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn is_powershell_native_unsupported_arg(value : String) -> Bool {
  if value == "--%" {
    return true
  }
  for c in value {
    let code = c.to_int()
    if c == '%' || c == '\n' || c == '\r' || (code >= 0x2018 && code <= 0x201E) {
      return true
    }
  }
  false
}

///|
/// Whether `value` contains a line break that cannot be represented in the
/// PowerShell 5.1/Legacy stop-parsing branch. CR/LF, LF, VT, FF, NEL, LS and PS
/// are all line terminators to the legacy native command-line path.
fn contains_powershell_native_line_break(value : String) -> Bool {
  for c in value {
    let code = c.to_int()
    if c == '\n' ||
      c == '\r' ||
      c == '\u{0B}' ||
      c == '\u{0C}' ||
      code == 0x85 ||
      code == 0x2028 ||
      code == 0x2029 {
      return true
    }
  }
  false
}

///|
/// Whether `c` is a non-ASCII Unicode space separator that PowerShell's
/// legacy stop-parsing tokenizer treats as whitespace (and trims/splits)
/// even though MSVCRT/`quote_create_process` does not need to quote it.
fn is_powershell_unicode_space(c : Char) -> Bool {
  let code = c.to_int()
  code == 0x00A0 ||
  code == 0x1680 ||
  (code >= 0x2000 && code <= 0x200A) ||
  code == 0x202F ||
  code == 0x205F ||
  code == 0x3000
}

///|
/// Whether `value` contains a non-ASCII Unicode space separator. In the
/// legacy stop-parsing branch such an argument must be double-quoted so the
/// PowerShell tokenizer does not trim/split it before the native program sees
/// the command line.
fn contains_powershell_unicode_space(value : String) -> Bool {
  for c in value {
    if is_powershell_unicode_space(c) {
      return true
    }
  }
  false
}

///|
/// Check whether a program or argument can cross the PowerShell native
/// portability boundary. `%` expands in the stop-parsing branch; a literal
/// `--%` is consumed by the native command processor; CR/LF, VT/FF and the
/// Unicode line separators NEL/LS/PS are not representable in the legacy
/// branch; smart quotes are delimiters to PowerShell's parser. The checked API
/// rejects those inputs instead of emitting a command with different argv
/// semantics.
fn is_powershell_native_unsupported(value : String) -> Bool {
  is_powershell_native_unsupported_arg(value) ||
  contains_powershell_native_line_break(value)
}

///|
fn check_powershell_native(
  program : String,
  args : Array[String],
) -> Result[Unit, RenderError] {
  if is_powershell_native_unsupported(program) {
    return Err(PowerShellNativeUnsupported)
  }
  for arg in args {
    if is_powershell_native_unsupported(arg) {
      return Err(PowerShellNativeUnsupported)
    }
  }
  Ok(())
}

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
/// Whether `program` needs the command-position quoting treatment in a POSIX
/// shell: reserved words and assignment-shaped words (`NAME=value`) are not
/// ordinary command names when unquoted.
fn is_posix_command_word(program : String) -> Bool {
  if is_posix_reserved_word(program) {
    return true
  }
  let chars = program.to_array()
  if chars.length() > 0 && chars[0] == '%' {
    // zsh resolves a leading `%x` as a job specification at command position.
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
/// `cmd.exe` syntax words that swallow the rest of the line or fail to parse
/// when used as a bare command name. A leading `@` is cmd's command-echo
/// suppression prefix and must also be quoted in the program position.
fn is_cmd_reserved_word(program : String) -> Bool {
  let chars = program.to_array()
  if chars.length() > 0 && chars[0] == '@' {
    return true
  }
  match program.to_lower() {
    "if" | "for" | "rem" => true
    _ => false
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
/// alone does not stop zsh from treating them as modifiers.
fn render_program(shell : Shell, program : String) -> String {
  match shell {
    Posix =>
      if is_posix_precommand_word(program) {
        "command " + quote_posix_always(program)
      } else if is_posix_command_word(program) {
        quote_posix_always(program)
      } else {
        quote_posix(program)
      }
    Cmd =>
      if is_cmd_reserved_word(program) {
        // Must use the cmd-aware caret layer: MSVCRT-only quotes let an
        // embedded `"` end cmd's quoted region and expose `&` as a separator.
        quote_cmd_always(program)
      } else {
        quote_cmd(program)
      }
    PowerShell => quote_powershell_always(program)
  }
}

///|
/// Whether a PowerShell redirection target contains provider wildcard
/// characters and therefore must go through `Out-File -LiteralPath`.
fn has_powershell_wildcard(value : String) -> Bool {
  for c in value {
    if c == '*' || c == '?' || c == '[' || c == ']' {
      return true
    }
  }
  false
}

///|
/// Render a program plus its arguments for `shell`.
fn render_command_parts(
  shell : Shell,
  program : String,
  args : Array[String],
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
  }
  let parts : Array[String] = [render_program(shell, program)]
  for arg in args {
    parts.push(shell.quote(arg))
  }
  let line = parts.join(" ")
  match shell {
    PowerShell => "& \{line}"
    _ => line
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
/// PowerShell redirection suffix for `path`: `>` normally, or `Out-File
/// -LiteralPath` when the path contains provider wildcard characters.
fn powershell_redirect_suffix(path : String) -> String {
  let quoted_path = quote_powershell(path)
  if has_powershell_wildcard(path) {
    " | Out-File -LiteralPath " + quoted_path
  } else {
    " > " + quoted_path
  }
}

///|
/// Append an output redirection for `path`.
///
/// PowerShell resolves `>` targets as provider wildcard patterns even when the
/// path is quoted, so paths containing `*`, `?`, `[` or `]` use
/// `Out-File -LiteralPath` instead.
fn append_output_redirect(
  command : String,
  shell : Shell,
  path : String,
) -> String {
  if shell == Cmd &&
    (contains_cmd_line_break(path) || command == cmd_line_break_rem) {
    return cmd_line_break_rem
  }
  match shell {
    PowerShell => command + powershell_redirect_suffix(path)
    _ => "\{command} > \{shell.quote(path)}"
  }
}

///|
/// Encode one argument for a Windows PowerShell 5.1 / Legacy stop-parsing
/// command that contains `|` or `&&`.
///
/// Every argument is wrapped in double quotes and ASCII literal quotes are
/// encoded as two adjacent quotes, with backslash runs doubled before a quote
/// or the closing quote. This is safe for CRT/UCRT parsers and keeps `|` and
/// PowerShell 7 pipeline-chain `&&` inside PowerShell's naive quote state, but
/// CommandLineToArgvW parses adjacent quotes differently across arguments; use
/// `render_create_process` for CommandLineToArgvW targets that need exact argv
/// with these operators and quotes.
fn quote_powershell_legacy_operator_arg(value : String) -> String {
  let buf = StringBuilder()
  buf.write_char('"')
  let mut backslashes = 0
  for c in value {
    if c == '\\' {
      backslashes = backslashes + 1
      buf.write_char(c)
    } else if c == '"' {
      for i = 0; i < backslashes; i = i + 1 {
        buf.write_char('\\')
      }
      backslashes = 0
      buf.write_string("\"\"")
    } else {
      backslashes = 0
      buf.write_char(c)
    }
  }
  for i = 0; i < backslashes; i = i + 1 {
    buf.write_char('\\')
  }
  buf.write_char('"')
  buf.to_string()
}

///|
/// Render a native-executable invocation for PowerShell, compensating for
/// the native argument-marshaling layers across Windows PowerShell 5.1,
/// PowerShell 7.0-7.2 and PowerShell 7.3+.
///
/// PowerShell 7.3+ is handled by single-quoted literals inside a child scope
/// that locally selects `$PSNativeCommandArgumentPassing = 'Standard'`. This
/// is required even when the ambient preference is `Windows` (the default on
/// Windows) or `Legacy`: `Windows` mode still uses the historical lossy
/// argument passer for `cmd.exe`, `cscript.exe`, `find.exe`, `sqlcmd.exe`,
/// `wscript.exe` and `.bat`/`.cmd`/`.js`/`.wsf`/`.vbs` targets, while
/// `Legacy` drops empty arguments and mishandles quotes everywhere. The
/// assignment is scoped to the generated `& { ... }` block, so the caller's
/// preference is restored when the command finishes.
///
/// Windows PowerShell 5.1 and PowerShell 7.0-7.2 use stop-parsing mode with
/// CRT-encoded arguments. Arguments containing `|` or the PowerShell 7
/// pipeline-chain operator `&&` use a PowerShell-aware double-quoted legacy
/// encoding so they stay literal; arguments containing non-ASCII Unicode space
/// separators are double-quoted so the legacy tokenizer cannot trim/split
/// them. Platform limits that no single command line can remove: in the legacy
/// stop-parsing branch `%VAR%` expands, and in PowerShell 7 a literal argument
/// equal to `--%` is consumed by the native command processor. For smart
/// quotes or line separators (CR/LF, VT/FF, NEL/LS/PS), the legacy branch
/// falls back to safe language-level single-quoted literals (exact on
/// PowerShell 7.3+, subject to legacy marshaling limits on PS5.1/7.0-7.2); the
/// checked API rejects those inputs as outside the cross-version native
/// portability boundary. For exact raw Windows command lines use
/// `render_create_process` with a raw process API such as
/// `Start-Process -ArgumentList` or `ProcessStartInfo.Arguments`.
///
/// PowerShell pipeline input is forwarded through `$input` when
/// `$MyInvocation.ExpectingInput` is true, while OS-level stdin (no pipeline
/// input) is left untouched. Because that forwarding crosses PowerShell's
/// object pipeline, PowerShell 7.4+ native-to-native raw byte piping is
/// decoded/re-encoded (CRLF and invalid UTF-8 normalization) in either
/// direction when a wrapped invocation (args > 0) is involved; use
/// `render(Shell::PowerShell)` or `render_create_process` for byte-exact
/// native-to-native pipelines. PowerShell resets `$?` when a scriptblock is
/// invoked with `&`, so callers should check `$LASTEXITCODE` for native exit
/// status. Output redirection is placed on the inner native invocation so
/// PowerShell 7.4+ raw byte redirection is not normalized by the outer
/// scriptblock.
fn render_powershell_native_command(
  program : String,
  args : Array[String],
  redirect? : String,
) -> String {
  let program_literal = quote_powershell_always(program)
  if args.length() == 0 {
    let base = "& \{program_literal}"
    return match redirect {
      Some(path) => append_output_redirect(base, PowerShell, path)
      None => base
    }
  }
  let redirect_suffix = match redirect {
    Some(path) => powershell_redirect_suffix(path)
    None => ""
  }
  let mut has_legacy_operator = false
  let mut legacy_needs_language_fallback = contains_powershell_smart_quote(
      program,
    ) ||
    contains_powershell_native_line_break(program)
  for arg in args {
    if contains_powershell_legacy_operator(arg) {
      has_legacy_operator = true
    }
    if contains_powershell_smart_quote(arg) ||
      contains_powershell_native_line_break(arg) {
      // The legacy stop-parsing branch is a PowerShell command line; line
      // terminators and smart quotes are delimiters there. Fall back to safe
      // language-level single-quoted literals for PS5.1/7.0-7.2. PowerShell
      // 7.3+ still takes its exact Standard-mode branch above.
      legacy_needs_language_fallback = true
    }
  }
  let ps7_args : Array[String] = []
  let raw_args : Array[String] = []
  for arg in args {
    ps7_args.push(quote_powershell(arg))
    if has_legacy_operator {
      raw_args.push(quote_powershell_legacy_operator_arg(arg))
    } else if contains_powershell_unicode_space(arg) {
      // MSVCRT does not split on Unicode spaces, but PowerShell's legacy
      // stop-parsing tokenizer trims/splits them. Quoting keeps the value
      // intact for CRT/CommandLineToArgvW targets.
      raw_args.push(quote_windows_always(arg))
    } else {
      // No PowerShell pipeline/chain operator in the command: standard MSVCRT
      // quoting works for both CRT and CommandLineToArgvW targets.
      raw_args.push(quote_create_process(arg))
    }
  }
  let ps7_cmd = "& " + program_literal + " " + ps7_args.join(" ")
  let raw_cmd = "& " + program_literal + " --% " + raw_args.join(" ")
  let ps7_cmd_with_redirect = ps7_cmd + redirect_suffix
  let ps7_branch = "if ($MyInvocation.ExpectingInput) { $input | " +
    ps7_cmd_with_redirect +
    " } else { " +
    ps7_cmd_with_redirect +
    " }"
  let legacy_branch = if legacy_needs_language_fallback {
    // Keep the language-level single-quoted invocation (safe on every
    // version) instead of embedding smart quotes or line breaks in
    // Invoke-Expression.
    ps7_branch
  } else {
    // Invoke-Expression does not accept pipeline input, so the pipeline case
    // uses the language-level invocation to forward `$input`; the normal case
    // keeps the exact stop-parsing branch.
    "if ($MyInvocation.ExpectingInput) { $input | " +
    ps7_cmd_with_redirect +
    " } else { Invoke-Expression '" +
    escape_powershell_single_quoted(raw_cmd) +
    "'" +
    redirect_suffix +
    " }"
  }
  let buf = StringBuilder()
  buf.write_string(
    "& { if ((($PSVersionTable.PSVersion.Major -gt 7) -or ($PSVersionTable.PSVersion.Major -eq 7 -and $PSVersionTable.PSVersion.Minor -ge 3))) { $PSNativeCommandArgumentPassing = 'Standard'; ",
  )
  buf.write_string(ps7_branch)
  buf.write_string(" } else { ")
  buf.write_string(legacy_branch)
  buf.write_string(" } }")
  return buf.to_string()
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
/// Render the command for a concrete terminal profile.
///
/// This is a profile-first shorthand for `render(profile.family())`; it uses
/// the same program-position, quoting and fail-closed cmd CR/LF rules.
pub fn Command::render_profile(
  self : Command,
  profile : ShellProfile,
) -> String {
  self.render(profile.family())
}

///|
/// Render the command and append an output redirection for `path`, quoted for
/// `shell`. Useful when generating shell snippets. For `Cmd`, CR/LF in the
/// program, an argument or `path` returns a harmless `rem` line.
pub fn Command::render_redirect(
  self : Command,
  shell : Shell,
  path : String,
) -> String {
  append_output_redirect(self.render(shell), shell, path)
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
  let parts : Array[String] = [
    double_percent_signs(render_program(Cmd, self.program)),
  ]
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
/// Render one PowerShell native-executable invocation, optionally redirecting
/// output to `redirect`.
///
/// Use this for native `.exe` programs across Windows PowerShell 5.1 and
/// PowerShell 7+. PowerShell 7.3+ runs single-quoted literals in a child scope
/// that locally selects Standard argument passing; PowerShell 5.1 and 7.0-7.2
/// use stop-parsing (arguments with `|`/`&&` use the PowerShell-aware legacy
/// double-quote encoding, and non-ASCII Unicode spaces are double-quoted).
/// Smart quotes, line separators and other characters outside the legacy
/// portability boundary fall back to safe language-level literals on older
/// PowerShell versions while staying exact on 7.3+. See
/// `render_powershell_native_command` for the platform limits and use
/// `try_render(..., native=true)` to detect the non-portable boundary, or
/// `render_create_process` for exact raw argv. For cmdlets, functions and
/// scripts use `render(Shell::PowerShell)` instead.
///
/// Commands with arguments are wrapped in `& { ... }` for runtime version and
/// preference selection. The wrapper forwards PowerShell pipeline input via
/// `$input`; on PS5.1/7.0-7.2 that pipeline-input case uses language-level
/// invocation (empty arguments/embedded quotes fall under legacy marshaling
/// limits), and on PowerShell 7.4+ native-to-native raw byte pipelines are
/// text-decoded in either direction when a wrapped invocation is involved.
/// It also resets `$?` after invocation, so check `$LASTEXITCODE` for native
/// exit status. No-argument invocations stay direct and avoid these wrapper
/// effects.
pub fn Command::render_powershell_native(
  self : Command,
  redirect? : String,
) -> String {
  match redirect {
    Some(path) =>
      render_powershell_native_command(self.program, self.args, redirect=path)
    None => render_powershell_native_command(self.program, self.args)
  }
}

///|
/// Strict checked rendering API: choose one explicit [`RenderMode`] and reject
/// values that cannot be represented safely.
///
/// `Language` works for every shell family; `Native` requires
/// `Shell::PowerShell`; `Batch` requires `Shell::Cmd`. Invalid combinations
/// return [`RenderError::UnsupportedMode`] instead of silently falling back to
/// another mode. NUL, batch U+001A and PowerShell native boundary checks are
/// applied before any command line is returned.
pub fn Command::try_render_mode(
  self : Command,
  shell : Shell,
  mode : RenderMode,
  redirect? : String,
) -> Result[String, RenderError] {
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
    Language => ()
    Native => {
      if !shell.supports_native() {
        return Err(UnsupportedMode(mode, shell))
      }
      match check_powershell_native(self.program, self.args) {
        Err(error) => return Err(error)
        Ok(_) => ()
      }
    }
    Batch => {
      if !shell.supports_batch() {
        return Err(UnsupportedMode(mode, shell))
      }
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
    Language => render_command_parts(shell, self.program, self.args)
  }
  match mode {
    Batch | Native => Ok(command)
    Language =>
      match redirect_value {
        Some(path) => Ok(append_output_redirect(command, shell, path))
        None => Ok(command)
      }
  }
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
/// New code with an explicit mode should use [`Command::try_render_mode`],
/// which rejects mismatched shell/mode pairs instead of falling back.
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
