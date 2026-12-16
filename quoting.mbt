// Quoting and escaping rules for the three shell families supported by this
// library.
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
/// Quote `value` for a POSIX shell (`sh`, `bash`, `zsh`, `dash`).
///
/// The result is safe to paste into a shell command line: it is either the
/// value itself (when no quoting is needed) or a single-quoted word, where an
/// embedded `'` becomes `'\''`.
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
  if safe {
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
/// Only `\`, `"`, `$` and `` ` `` are special inside double quotes, everything
/// else is preserved verbatim.
pub fn escape_posix_double_quoted(value : String) -> String {
  let buf = StringBuilder()
  for c in value {
    match c {
      '\\' | '"' | '$' | '`' => {
        buf.write_char('\\')
        buf.write_char(c)
      }
      _ => buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// Quote `value` for a POSIX shell and keep it readable: single-quote only the
/// runs that need it and leave the safe parts bare.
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
/// This is the pure `CreateProcess` layer: it knows about backslash runs
/// before quotes, not about `cmd.exe` syntax.
fn quote_windows_always(value : String) -> String {
  let buf = StringBuilder()
  buf.write_char('"')
  let mut backslashes = 0
  for c in value {
    if c == '\\' {
      backslashes = backslashes + 1
      buf.write_char(c)
    } else if c == '"' {
      // Double the backslash run so it survives, then escape the quote.
      for i = 0; i < backslashes; i = i + 1 {
        buf.write_char('\\')
      }
      backslashes = 0
      buf.write_string("\\\"")
    } else {
      backslashes = 0
      buf.write_char(c)
    }
  }
  // A trailing backslash would otherwise escape the closing quote.
  for i = 0; i < backslashes; i = i + 1 {
    buf.write_char('\\')
  }
  buf.write_char('"')
  buf.to_string()
}

///|
/// Quote one argv element for a raw Windows `CreateProcess` command line, as
/// parsed by the MSVCRT/`CommandLineToArgvW` rules.
///
/// This layer does not know about `cmd.exe`; if the resulting command line
/// will be interpreted by `cmd.exe`, use `quote_cmd` instead.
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
  let buf = StringBuilder()
  buf.write_string("^\"")
  let mut backslashes = 0
  for c in value {
    if c == '\\' {
      backslashes = backslashes + 1
      buf.write_char(c)
    } else if c == '"' {
      // Double the backslash run, then emit a CRT-escaped quote whose quote
      // character is caret-escaped for cmd.exe.
      for i = 0; i < backslashes; i = i + 1 {
        buf.write_char('\\')
      }
      backslashes = 0
      buf.write_string("\\^\"")
    } else {
      backslashes = 0
      if cmd_needs_caret(c) {
        buf.write_char('^')
      }
      buf.write_char(c)
    }
  }
  // A trailing backslash would otherwise escape the closing quote.
  for i = 0; i < backslashes; i = i + 1 {
    buf.write_char('\\')
  }
  buf.write_string("^\"")
  buf.to_string()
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
/// Always emit a PowerShell single-quoted literal, doubling every character
/// that PowerShell recognises as a single-quote delimiter.
fn quote_powershell_always(value : String) -> String {
  let buf = StringBuilder()
  buf.write_char('\'')
  for c in value {
    if is_powershell_single_quote(c) {
      buf.write_char(c)
    }
    buf.write_char(c)
  }
  buf.write_char('\'')
  buf.to_string()
}

///|
/// Quote one value as a PowerShell single-quoted string literal.
///
/// Uses single quotes and doubles embedded quote characters (`'` and the
/// Unicode smart single quotes U+2018..U+201B), which is the quoting form
/// PowerShell treats as fully literal. Values that start with `-` (parameter
/// binding), that are exactly `.` / `..` (dot sourcing), or that look like
/// numeric literals are quoted as well, so an untyped parameter receives a
/// string.
///
/// This is PowerShell language-level quoting (expressions, functions,
/// cmdlets and scripts). Windows PowerShell 5.1 has a separate legacy
/// marshaling layer when passing arguments to a native `.exe`; see `README.md`
/// for that platform limitation.
pub fn quote_powershell(value : String) -> String {
  if is_powershell_safe_word(value) {
    return value
  }
  quote_powershell_always(value)
}
