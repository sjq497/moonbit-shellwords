// Fish quoting and escaping rules (pure String -> String).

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
