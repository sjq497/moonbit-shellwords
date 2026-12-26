// PowerShell native-argument marshaling and literal redirection helpers.
//
// Kept separate from render.mbt: this file owns the Windows PowerShell 5.1 /
// PowerShell 7.0-7.2 stop-parsing boundary, the PowerShell 7.3+ Standard-mode
// branch, and the provider-path rules for redirection targets. The generic
// program-position, cmd.exe, batch and checked-rendering logic stays in
// render.mbt.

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
  if is_cmd_reparsed_program(program) {
    // The cmd-target branch quotes the program with `quote_powershell_always`
    // (smart single quotes are doubled like ASCII `'`) and arguments through
    // the direct-cmd caret layer before wrapping them as PowerShell literals.
    // `%` in the program path and line breaks are still outside the contract.
    if has_percent_sign(program) ||
      contains_powershell_native_line_break(program) {
      return Err(PowerShellNativeUnsupported)
    }
    for arg in args {
      if contains_powershell_native_line_break(arg) {
        return Err(PowerShellNativeUnsupported)
      }
    }
    return Ok(())
  }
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
/// Check the language-mode boundary for a statically cmd-reparsed target: a
/// bare name or Windows-style path (drive prefix/backslash), not a POSIX-style
/// slash path such as `./cmd` (which relies on the host-aware runtime guard).
///
/// Ordinary PowerShell functions, cmdlets, scripts and `.exe` targets can carry
/// line breaks safely inside single-quoted literals, so they are not restricted
/// here. `.cmd`/`.bat`/`cmd.exe` targets are re-parsed by cmd.exe after
/// PowerShell, where a program path containing `%` or any line separator in the
/// program/arguments is not representable; those inputs fail like the native
/// checked path (arguments may still contain `%`, smart quotes and `--%`, since
/// the cmd-safe layer handles them).
fn check_powershell_language_cmd_target(
  program : String,
  args : Array[String],
) -> Result[Unit, RenderError] {
  if is_cmd_reparsed_program(program) {
    check_powershell_native(program, args)
  } else {
    Ok(())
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
  // PowerShell does not expand `~` in command position: `& '~/tool.exe'`
  // fails with CommandNotFoundException even when a literal `~` directory
  // exists. Prefix `./` (as for redirect paths) so the program is a literal
  // relative path and works consistently on PS5.1 and pwsh 7.
  let program_literal = quote_powershell_always(
    powershell_literal_path(program),
  )
  // cmd.exe and batch files re-parse the command line after PowerShell hands
  // it over. PowerShell's Standard argument passer only protects MSVCRT
  // syntax, so `&`/`|`/`>` in an argument can still execute a second cmd
  // command (or corrupt argv). Use cmd-layer quoting and select the Windows
  // argument passer on PowerShell 7.3+; PS5.1/7.0-7.2 already use the legacy
  // cmd-compatible passer.
  if is_cmd_reparsed_program(program) && has_percent_sign(program) {
    return powershell_cmd_program_percent_notice
  }
  if is_cmd_reparsed_program(program) && args.length() > 0 {
    match powershell_cmd_target_notice(program, args) {
      Some(notice) => return notice
      None => ()
    }
    let invocation = powershell_cmd_invocation(program, args)
    let redirect_suffix = match redirect {
      Some(path) => powershell_redirect_suffix(path)
      None => ""
    }
    let body = powershell_forwarding(invocation + redirect_suffix)
    return powershell_preference_wrapper(body)
  }
  if args.length() == 0 {
    let base = "& \{program_literal}"
    if has_percent_sign(program) {
      let with_redirect = match redirect {
        Some(path) => append_output_redirect(base, PowerShell, path)
        None => base
      }
      return powershell_cmd_guard_wrapper(
        program, with_redirect, powershell_cmd_program_percent_notice,
      )
    }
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
  let normal_branch = "if (" +
    powershell_ps73_test +
    ") { $PSNativeCommandArgumentPassing = 'Standard'; " +
    ps7_branch +
    " } else { " +
    legacy_branch +
    " }"
  if has_percent_sign(program) || powershell_args_need_cmd_guard(args) {
    let cmd_branch = powershell_cmd_branch(program, args, redirect_suffix)
    return powershell_cmd_guard_wrapper(program, normal_branch, cmd_branch)
  }
  "& { " + normal_branch + " }"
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
