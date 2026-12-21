// Quoting and escaping rules for the four shell families supported by this
// library: POSIX, cmd.exe, PowerShell and Fish.
//
// Every function in this file is a pure `String -> String` transformation, so
// the behaviour is easy to pin down with golden tests and property tests.

///|
/// Characters that a POSIX shell passes through untouched, i.e. a word made
/// only of them does not have to be quoted.
///
/// This is the same safe set used by Python's `shlex.quote`.
fn is_posix_safe(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '@' ||
  c == '%' ||
  c == '+' ||
  c == '=' ||
  c == ':' ||
  c == ',' ||
  c == '.' ||
  c == '/' ||
  c == '-' ||
  c == '_'
}

///|
/// Characters that PowerShell can use bare inside a simple command argument.
///
/// Deliberately conservative: anything exotic falls back to single quotes.
fn is_powershell_safe(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '.' ||
  c == '_' ||
  c == '-' ||
  c == '/' ||
  c == ':' ||
  c == '\\' ||
  c == '+'
}

///|
/// Whether `value` needs whole-word quoting to stop zsh's equals expansions.
///
/// Patterns that are unsafe even though `=` is otherwise a POSIX-safe character:
/// * a leading `=` is expanded as a command path by zsh's default `EQUALS`
///   option (`=ls` -> `/bin/ls`);
/// * with `MAGIC_EQUAL_SUBST`, a `=` immediately followed by another `=`
///   (`a==ls`, `--x==ls`) or immediately preceded by `:` (`a=b:c:=ls`,
///   `a:=ls`) can start an `=cmd` expansion inside an assignment-style word.
///
/// Whole-word quoting is deliberately conservative for the last pattern:
/// quoting `a:=ls` even though a standalone `a:=ls` does not expand is harmless
/// and also covers mixed-quoted words such as `a=b' 'c:=ls`.
fn needs_equals_quoting(value : String) -> Bool {
  let chars = value.to_array()
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '=' &&
      (
        i == 0 ||
        (i + 1 < chars.length() && chars[i + 1] == '=') ||
        (i > 0 && chars[i - 1] == ':')
      ) {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Quote `value` as a single argument for a POSIX shell (`sh`, `bash`, `dash`,
/// `zsh`, `ksh`, Git Bash).
///
/// The result is either the value itself (when no quoting is needed) or a
/// single-quoted word, where an embedded `'` becomes `'\''`. The safe set is
/// the one used by Python's `shlex.quote`, except that a leading `=` is always
/// quoted (zsh `EQUALS`), and a `=` immediately followed by `=` or preceded
/// by `:` is also quoted (zsh `MAGIC_EQUAL_SUBST`, for example `a==ls` or
/// `a=b:c:=ls`).
///
/// This function quotes argument position only. For the program word use
/// `Shell::join` or `Command::render`, which also handle shell reserved words
/// and assignment-shaped words.
///
/// NUL (U+0000) is not checked here because no shell or OS argv can carry it;
/// callers must reject NUL before rendering.
///
/// ```mbt check
/// test "quote_posix" {
///   assert_eq(@shellwords.quote_posix("hello"), "hello")
///   assert_eq(@shellwords.quote_posix("hello world"), "'hello world'")
/// }
/// ```
pub fn quote_posix(value : String) -> String {
  let mut safe = value.length() > 0
  for c in value {
    if !is_posix_safe(c) {
      safe = false
    }
  }
  if safe && !needs_equals_quoting(value) {
    return value
  }
  quote_posix_always(value)
}

///|
/// Always produce the single-quoted form, even when the value would not need
/// quotes.
pub fn quote_posix_always(value : String) -> String {
  let buf = StringBuilder()
  buf.write_char('\'')
  for c in value {
    if c == '\'' {
      // Close the quote, emit an escaped quote, reopen the quote.
      buf.write_string("'\\''")
    } else {
      buf.write_char(c)
    }
  }
  buf.write_char('\'')
  buf.to_string()
}

///|
/// Escape `value` so that it can be embedded between double quotes in a POSIX
/// shell line, e.g. `echo "..."`.
///
/// `\`, `"`, `$` and `` ` `` are backslash-escaped. `!` is emitted as a
/// quote-spliced single-quoted literal (`"'!'"`) because interactive bash and
/// zsh perform history expansion on `!` inside double quotes and backslashes
/// do not reliably suppress it across both shells. The returned fragment
/// therefore assumes the caller keeps the surrounding double quotes, which is
/// the documented contract of this helper.
pub fn escape_posix_double_quoted(value : String) -> String {
  let buf = StringBuilder()
  for c in value {
    match c {
      '\\' | '"' | '$' | '`' => {
        buf.write_char('\\')
        buf.write_char(c)
      }
      '!' => buf.write_string("\"'!'\"")
      _ => buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// Quote `value` as a readable POSIX argument: single-quote only the runs that
/// need it and leave the safe parts bare.
///
/// Values starting with `=` or containing a `=` immediately followed by `=`
/// or preceded by `:` are quoted as a whole to avoid zsh's `EQUALS` and
/// `MAGIC_EQUAL_SUBST` expansions. This function quotes argument position only;
/// use `Shell::join` or `Command::render` for the program word.
///
/// ```mbt check
/// test "quote_posix_mixed" {
///   assert_eq(@shellwords.quote_posix_mixed("a b'c"), "a' 'b\\'c")
/// }
/// ```
pub fn quote_posix_mixed(value : String) -> String {
  if value.length() == 0 {
    return "''"
  }
  if needs_equals_quoting(value) {
    return quote_posix_always(value)
  }
  let buf = StringBuilder()
  let mut in_quote = false
  for c in value {
    if is_posix_safe(c) {
      if in_quote {
        buf.write_char('\'')
        in_quote = false
      }
      buf.write_char(c)
    } else if c == '\'' {
      if in_quote {
        buf.write_char('\'')
        in_quote = false
      }
      // Outside quotes a quote can be escaped with a backslash.
      buf.write_string("\\'")
    } else {
      if !in_quote {
        buf.write_char('\'')
        in_quote = true
      }
      buf.write_char(c)
    }
  }
  if in_quote {
    buf.write_char('\'')
  }
  buf.to_string()
}

///|
/// Characters that Fish can use bare inside a simple command argument.
///
/// Fish performs tilde, variable, command, job, brace and glob expansion and
/// treats several punctuation characters as syntax, so the safe set is
/// deliberately conservative. In particular `%` is excluded because Fish
/// expands job expressions such as `%self` and `%1`.
fn is_fish_safe(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_' ||
  c == '-' ||
  c == '.' ||
  c == '/' ||
  c == ':' ||
  c == '@' ||
  c == '+' ||
  c == ',' ||
  c == '='
}

///|
/// Always emit a Fish single-quoted literal.
///
/// Fish single quotes are literal except for two escapes: `\'` produces a
/// single quote and `\\` produces a backslash. Every other backslash is kept
/// verbatim, so both characters must be escaped to make the value lossless.
pub fn quote_fish_always(value : String) -> String {
  let buf = StringBuilder()
  buf.write_char('\'')
  for c in value {
    if c == '\\' || c == '\'' {
      buf.write_char('\\')
    }
    buf.write_char(c)
  }
  buf.write_char('\'')
  buf.to_string()
}

///|
/// Quote one argument for Fish (Linux, macOS, WSL and MSYS2).
///
/// Values made only of the conservative safe set stay bare; everything else
/// is wrapped in a Fish single-quoted literal where `\` and `'` are escaped
/// with a backslash. Empty values become `''`. This quotes argument position
/// only; use `Shell::join`, `Command::render` or `Command::render_profile`
/// for the program word. NUL (U+0000) is not checked here because no OS argv
/// can carry it; callers must reject NUL before rendering.
///
/// ```mbt check
/// test "quote_fish" {
///   assert_eq(@shellwords.quote_fish("hello"), "hello")
///   assert_eq(@shellwords.quote_fish("it's"), "'it\\'s'")
/// }
/// ```
pub fn quote_fish(value : String) -> String {
  let mut safe = value.length() > 0
  for c in value {
    if !is_fish_safe(c) {
      safe = false
    }
  }
  if safe {
    value
  } else {
    quote_fish_always(value)
  }
}

///|
/// Characters that `cmd.exe` treats as syntax or token delimiters unless the
/// whole word is quoted.
///
/// `%` and `!` are deliberately absent: `cmd.exe` expands them even inside
/// double quotes, so quoting cannot neutralise them (see `README.md`).
fn cmd_needs_quotes(c : Char) -> Bool {
  match c {
    ' '
    | '\t'
    | '"'
    | '&'
    | '|'
    | '<'
    | '>'
    | '^'
    | '('
    | ')'
    | ';'
    | ','
    | '=' => true
    _ => c == '\n' || c == '\r'
  }
}

///|
/// Wrap `value` in double quotes using the MSVCRT/`CommandLineToArgvW`
/// convention, without asking whether quoting is needed.
///
/// When `cmd_caret` is true, the structural quotes and the escaped quote are
/// also caret-escaped for `cmd.exe`, and cmd syntax characters outside cmd's
/// quote state get a caret. When false, this is the pure `CreateProcess` layer
/// and knows nothing about cmd.exe syntax.
fn quote_windows_escaped(value : String, cmd_caret : Bool) -> String {
  let buf = StringBuilder()
  if cmd_caret {
    buf.write_string("^\"")
  } else {
    buf.write_char('"')
  }
  let mut backslashes = 0
  for c in value {
    if c == '\\' {
      backslashes = backslashes + 1
      buf.write_char(c)
    } else if c == '"' {
      // Double the backslash run so it survives, then escape the quote. The
      // cmd.exe layer must not let this quote toggle cmd's own quote state.
      for i = 0; i < backslashes; i = i + 1 {
        buf.write_char('\\')
      }
      backslashes = 0
      if cmd_caret {
        buf.write_string("\\^\"")
      } else {
        buf.write_string("\\\"")
      }
    } else {
      backslashes = 0
      if cmd_caret && cmd_needs_caret(c) {
        buf.write_char('^')
      }
      buf.write_char(c)
    }
  }
  // A trailing backslash would otherwise escape the closing quote.
  for i = 0; i < backslashes; i = i + 1 {
    buf.write_char('\\')
  }
  if cmd_caret {
    buf.write_string("^\"")
  } else {
    buf.write_char('"')
  }
  buf.to_string()
}

///|
fn quote_windows_always(value : String) -> String {
  quote_windows_escaped(value, false)
}

///|
/// Quote one argv element for a raw Windows `CreateProcess` command line, as
/// parsed by the MSVCRT/`CommandLineToArgvW` rules.
///
/// This layer does not know about `cmd.exe`; if the resulting command line
/// will be interpreted by `cmd.exe`, use `quote_cmd` instead. It quotes
/// argument position only; use `Shell::join` or `Command::render` for the
/// program word.
///
/// NUL (U+0000) is not checked here because no Windows command line can carry
/// it; callers must reject NUL before rendering.
pub fn quote_create_process(value : String) -> String {
  let mut needs_quotes = value.length() == 0
  for c in value {
    if c == ' ' || c == '\t' || c == '"' || c == '\n' || c == '\r' {
      needs_quotes = true
    }
  }
  if needs_quotes {
    quote_windows_always(value)
  } else {
    value
  }
}

///|
/// Whether a character needs a caret escape while `cmd.exe` is outside double
/// quotes.
///
/// The quote character itself is emitted as `\^"` so MSVCRT sees `\"` while
/// `cmd.exe` sees a literal quote that does not toggle its quote state.
fn cmd_needs_caret(c : Char) -> Bool {
  match c {
    ' ' | '\t' | '&' | '|' | '<' | '>' | '^' | '(' | ')' | ';' | ',' | '=' =>
      true
    _ => false
  }
}

///|
/// Quote a value that contains a double quote for `cmd.exe`.
///
/// `cmd.exe` does not treat backslashes as quote escapes. Every structural
/// quote is emitted as `^"` and all syntax characters are caret-escaped, so
/// `cmd.exe` removes the carets and hands MSVCRT a normal `"..."` argument.
/// This prevents an embedded `"` from ending cmd's quoted region early.
fn quote_cmd_caret(value : String) -> String {
  quote_windows_escaped(value, true)
}

///|
/// Quote one argument for a Windows `cmd.exe` command line.
///
/// Values that contain no space, tab, double quote, `cmd.exe` metacharacter
/// (`&`, `|`, `<`, `>`, `^`, `(`, `)`) or token delimiter (`;`, `,`, `=`) are
/// returned untouched. Otherwise the value is wrapped in double quotes with the
/// backslash/quote escaping MSVCRT expects; when the value itself contains a
/// double quote, a `cmd.exe` caret layer is applied as well so that cmd's own
/// quote state cannot be broken out of.
///
/// For a raw `CreateProcess` command line (without `cmd.exe`), use
/// `quote_create_process` instead.
///
/// Note that `cmd.exe` expands `%VAR%` and, with delayed expansion, `!VAR!`,
/// before the program sees the argument. Those expansions happen inside
/// double quotes too, so they remain outside the contract of this function;
/// see `README.md` for details. CR/LF are likewise line breaks to cmd.exe.
pub fn quote_cmd(value : String) -> String {
  let mut needs_quotes = value.length() == 0
  let mut has_quote = false
  for c in value {
    if cmd_needs_quotes(c) {
      needs_quotes = true
    }
    if c == '"' {
      has_quote = true
    }
  }
  if !needs_quotes {
    return value
  }
  if has_quote {
    quote_cmd_caret(value)
  } else {
    quote_windows_always(value)
  }
}

///|
/// Always quote a value for `cmd.exe`, including when it would otherwise be a
/// bare word. Used for command positions that must be forced to stay a single
/// token (`if`, `rem`, and program names starting with `@`).
///
/// Values with an embedded ASCII double quote use the cmd-aware caret layer;
/// plain values use ordinary MSVCRT double quotes (which cmd.exe keeps as one
/// token).
fn quote_cmd_always(value : String) -> String {
  for c in value {
    if c == '"' {
      return quote_cmd_caret(value)
    }
  }
  quote_windows_always(value)
}

///|
/// Double every `%` in already-quoted text so batch-file percent expansion
/// yields a literal percent sign.
fn double_percent_signs(value : String) -> String {
  let buf = StringBuilder()
  for c in value {
    if c == '%' {
      buf.write_string("%%")
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// Drop U+001A (Ctrl-Z), which is a line/command separator in batch files and
/// cannot be represented safely even inside quotes or caret escapes.
fn strip_batch_control_characters(value : String) -> String {
  let buf = StringBuilder()
  for c in value {
    if c.to_int() != 0x1A && c != '\n' && c != '\r' {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// Quote one argument for a Windows `.bat`/`.cmd` batch file.
///
/// Batch files expand `%` (including positional forms such as `%1` and `%*`)
/// before invoking the target program, so this applies `quote_cmd` and then
/// doubles every `%`. Run the generated batch fragment with delayed expansion
/// disabled (`setlocal DisableDelayedExpansion`) when values may contain `!`.
///
/// U+001A (Ctrl-Z), CR and LF are stripped by this unchecked helper because a
/// batch file cannot carry them safely; use
/// `Command::try_render(shell=Cmd, batch=true)` or `try_render_mode` to detect
/// them as `BatchControlCharacter` / `CmdLineBreak`.
///
/// This is argument-position quoting; use `Command::render_cmd_batch` for a
/// whole batch command line.
pub fn quote_cmd_batch(value : String) -> String {
  double_percent_signs(quote_cmd(strip_batch_control_characters(value)))
}

///|
/// Whether `value` can be emitted bare in PowerShell argument position.
///
/// A leading `-` would bind as a parameter name and a bare `.` / `..` would be
/// the dot-sourcing operator, so both must be quoted even though every
/// character in them is otherwise safe. Numeric literals (`123`, `.5`, `1e3`,
/// `0x10`, `1kb`, ...) are also quoted so that an untyped parameter receives a
/// string instead of an Int32/Double/Decimal.
fn is_powershell_safe_word(value : String) -> Bool {
  if value == "" || value == "." || value == ".." {
    return false
  }
  let chars = value.to_array()
  let first = chars[0]
  if first == '-' {
    return false
  }
  if first >= '0' && first <= '9' {
    return false
  }
  if first == '.' && chars.length() > 1 && chars[1] >= '0' && chars[1] <= '9' {
    return false
  }
  for c in chars {
    if !is_powershell_safe(c) {
      return false
    }
  }
  true
}

///|
/// Whether PowerShell treats `c` as a single-quote delimiter.
///
/// PowerShell accepts the four Unicode smart single quotes in addition to
/// ASCII `'`; inside a single-quoted string each must be doubled or it can
/// terminate the string early.
fn is_powershell_single_quote(c : Char) -> Bool {
  c == '\'' || (c.to_int() >= 0x2018 && c.to_int() <= 0x201B)
}

///|
/// Escape `value` for the inside of a PowerShell single-quoted string,
/// doubling every character PowerShell recognises as a single-quote delimiter.
fn escape_powershell_single_quoted(value : String) -> String {
  let buf = StringBuilder()
  for c in value {
    if is_powershell_single_quote(c) {
      buf.write_char(c)
    }
    buf.write_char(c)
  }
  buf.to_string()
}

///|
/// Always emit a PowerShell single-quoted literal.
fn quote_powershell_always(value : String) -> String {
  "'" + escape_powershell_single_quoted(value) + "'"
}

///|
/// Quote one value as a PowerShell single-quoted string literal for argument
/// position.
///
/// Uses single quotes and doubles embedded quote characters (`'` and the
/// Unicode smart single quotes U+2018..U+201B), which is the quoting form
/// PowerShell treats as fully literal. Values that start with `-` (parameter
/// binding), that are exactly `.` / `..` (dot sourcing), or that look like
/// numeric literals are quoted as well, so an untyped parameter receives a
/// string.
///
/// This is PowerShell language-level quoting (expressions, functions,
/// cmdlets and scripts) and works in Windows PowerShell 5.1 and PowerShell 7+.
/// For invoking a native `.exe` with exact argv, use
/// `Command::render_powershell_native`, which compensates for the different
/// native argument marshaling layers; for the program word use `Shell::join`
/// or `Command::render`.
///
/// NUL (U+0000) is not checked here because no OS argv can carry it; callers
/// must reject NUL before rendering.
pub fn quote_powershell(value : String) -> String {
  if is_powershell_safe_word(value) {
    return value
  }
  quote_powershell_always(value)
}
