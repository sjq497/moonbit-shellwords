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
/// Characters that `cmd.exe` treats as syntax unless the whole word is quoted.
///
/// `%` and `!` are deliberately absent: `cmd.exe` expands them even inside
/// double quotes, so quoting cannot neutralise them (see `README.md`).
fn cmd_needs_quotes(c : Char) -> Bool {
  match c {
    ' ' | '\t' | '"' | '&' | '|' | '<' | '>' | '^' | '(' | ')' => true
    _ => c == '\n' || c == '\r'
  }
}

///|
/// Quote one argument for the Windows `cmd.exe` command line / `CreateProcess`
/// argv convention.
///
/// Values that contain no space, tab, double quote or `cmd.exe` metacharacter
/// (`&`, `|`, `<`, `>`, `^`, `(`, `)`) are returned untouched. Otherwise the
/// value is wrapped in double quotes and every backslash run that precedes a
/// quote (or the closing quote) is doubled, which is what the C runtime
/// argument parser expects.
///
/// Note that `cmd.exe` expands `%VAR%` before the program ever sees the
/// argument. That expansion happens inside double quotes too, so it is outside
/// the contract of this function; see `README.md` for details.
pub fn quote_cmd(value : String) -> String {
  let mut needs_quotes = value.length() == 0
  for c in value {
    if cmd_needs_quotes(c) {
      needs_quotes = true
    }
  }
  if !needs_quotes {
    return value
  }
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
/// Whether `value` can be emitted bare in PowerShell argument position.
///
/// A leading `-` would bind as a parameter name and a bare `.` / `..` would be
/// the dot-sourcing operator, so both must be quoted even though every
/// character in them is otherwise safe.
fn is_powershell_safe_word(value : String) -> Bool {
  if value == "" || value == "." || value == ".." {
    return false
  }
  let chars = value.to_array()
  if chars[0] == '-' {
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
/// Quote one argument for PowerShell (5.1 and 7+).
///
/// Uses single quotes and doubles embedded single quotes, which is the only
/// quoting form PowerShell treats as fully literal. Values that start with `-`
/// (parameter binding) or that are exactly `.` / `..` (dot sourcing) are quoted
/// as well, even though all their characters are otherwise safe.
pub fn quote_powershell(value : String) -> String {
  if is_powershell_safe_word(value) {
    return value
  }
  let buf = StringBuilder()
  buf.write_char('\'')
  for c in value {
    if c == '\'' {
      buf.write_string("''")
    } else {
      buf.write_char(c)
    }
  }
  buf.write_char('\'')
  buf.to_string()
}
