// PowerShell quoting and escaping rules (pure String -> String).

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
