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
/// Fish keywords, keyword-like builtins and code-executing builtins that Fish
/// still recognises in command position even when the word is quoted. They are
/// routed through the external `env` launcher so an argv program named `if`,
/// `time`, `command`, `.`, `source`, `eval`, etc. resolves to the external
/// executable instead of being parsed as Fish syntax or executing its
/// arguments as Fish code. Ordinary Fish builtins (for example `echo`) keep
/// the documented builtin-precedence behaviour, matching the POSIX renderer.
fn is_fish_external_forced(program : String) -> Bool {
  match program {
    "."
    | "!"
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
    | "for"
    | "function"
    | "if"
    | "not"
    | "or"
    | "return"
    | "source"
    | "switch"
    | "time"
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
/// Whether a program is re-parsed by `cmd.exe` after PowerShell hands it the
/// command line: batch files (`.cmd`/`.bat`) and `cmd.exe` itself. PowerShell's
/// own argument marshaling only protects MSVCRT/PowerShell syntax; cmd.exe
/// then interprets `&`, `|`, `<`, `>`, `^` and `%` again. Such targets need a
/// cmd-safe argument layer and must not use PowerShell's `Standard` argument
/// passer (which strips/escapes the cmd-layer quotes).
fn is_cmd_reparsed_program(program : String) -> Bool {
  let base = shell_basename(program).to_lower()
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
/// below are the ones PowerShell's legacy cmd argument passer does not quote
/// or preserve, plus empty values and trailing backslashes next to whitespace.
/// A runtime `GetCommand` check then selects cmd-safe quoting only when the
/// resolved command actually has a `.cmd`/`.bat` extension.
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
    if c == '^' ||
      c == '&' ||
      c == '|' ||
      c == '<' ||
      c == '>' ||
      c == '%' ||
      c == '"' ||
      c == '\t' {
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
/// PowerShell expression that resolves the command name the way the call
/// operator would (including aliases and PATHEXT, e.g. `marker` -> `marker.cmd`
/// or `marker.exe.cmd`) and tests whether the resolved application is a batch
/// file. The result is stored in `$__sw_c` for the following `if`.
fn powershell_cmd_detection_condition(program : String) -> String {
  let literal = quote_powershell_always(powershell_literal_path(program))
  "$__sw_c = $ExecutionContext.InvokeCommand.GetCommand(" +
  literal +
  ", [System.Management.Automation.CommandTypes]::All); if ($__sw_c -and $__sw_c.CommandType -eq 'Alias' -and $__sw_c.ResolvedCommand) { $__sw_c = $__sw_c.ResolvedCommand }; if ($__sw_c -and $__sw_c.CommandType -eq 'Application' -and ($__sw_c.Path -match '\\.(cmd|bat)$'))"
}

///|
/// Harmless literal used when a cmd-target program path itself contains `%`
/// (cmd.exe would expand it inside quotes; argument `%` is handled by the
/// cmd-safe caret layer).
let powershell_cmd_program_percent_notice : String = "'shellwords: % is not representable in a PowerShell cmd-target program path'"

///|
/// Build the cmd-safe branch of a runtime guard: select the Windows argument
/// passer on PowerShell 7.3+, then run the cmd-quoted invocation and forward
/// pipeline input. A program path containing `%` fails closed with a harmless
/// literal instead of expanding in cmd.exe.
fn powershell_cmd_branch(program : String, invocation : String) -> String {
  if has_percent_sign(program) {
    return powershell_cmd_program_percent_notice
  }
  "if ((($PSVersionTable.PSVersion.Major -gt 7) -or ($PSVersionTable.PSVersion.Major -eq 7 -and $PSVersionTable.PSVersion.Minor -ge 3))) { $PSNativeCommandArgumentPassing = 'Windows'; }; " +
  powershell_forwarding(invocation)
}

///|
/// Wrap normal and cmd-safe branches in a runtime PATHEXT/command-resolution
/// guard. Used only when an argument contains cmd-sensitive characters, so
/// ordinary compact PowerShell output is unchanged.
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
/// Whether the runtime needs the PowerShell 7.3+ branch that selects the
/// Windows-compatible argument passer for cmd-reparsed targets.
fn powershell_preference_wrapper(body : String) -> String {
  "& { if ((($PSVersionTable.PSVersion.Major -gt 7) -or ($PSVersionTable.PSVersion.Major -eq 7 -and $PSVersionTable.PSVersion.Minor -ge 3))) { $PSNativeCommandArgumentPassing = 'Windows'; }; " +
  body +
  " }"
}

///|
/// Harmless literal emitted by unchecked PowerShell cmd-target renderers when
/// a value contains a line break (checked APIs report PowerShellNativeUnsupported
/// or CmdLineBreak before rendering). It cannot invoke a command or expand.
let powershell_cmd_line_break_notice : String = "'shellwords: CR/LF is not representable in a cmd.exe command line'"

///|
/// Whether a PowerShell cmd-target program/argument vector contains a line
/// break that cmd.exe would treat as a command separator. Uses the full
/// PowerShell native line-terminator set (CR/LF, VT, FF, NEL, LS, PS) so
/// language and native modes fail closed consistently.
fn powershell_cmd_target_has_line_break(
  program : String,
  args : Array[String],
) -> Bool {
  if contains_powershell_native_line_break(program) {
    return true
  }
  for arg in args {
    if contains_powershell_native_line_break(arg) {
      return true
    }
  }
  false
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
        "env " + quote_fish_always(program)
      } else if is_fish_assignment_word(program) {
        quote_fish_always(program)
      } else {
        quote_fish(program)
      }
  }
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
  if shell == PowerShell &&
    is_cmd_reparsed_program(program) &&
    has_percent_sign(program) {
    return powershell_cmd_program_percent_notice
  }
  if shell == PowerShell &&
    is_cmd_reparsed_program(program) &&
    args.length() > 0 {
    if powershell_cmd_target_has_line_break(program, args) {
      return powershell_cmd_line_break_notice
    }
    let invocation = powershell_cmd_invocation(program, args)
    return powershell_preference_wrapper(powershell_forwarding(invocation))
  }
  if shell == PowerShell &&
    args.length() > 0 &&
    (has_percent_sign(program) || powershell_args_need_cmd_guard(args)) {
    let normal = powershell_forwarding(
      powershell_normal_invocation(program, args),
    )
    let cmd = powershell_cmd_branch(
      program,
      powershell_cmd_invocation(program, args),
    )
    return powershell_cmd_guard_wrapper(program, normal, cmd)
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
