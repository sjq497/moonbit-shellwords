// POSIX quoting and escaping rules (sh, dash, bash, zsh, ksh, mksh, Git Bash,
// MSYS2). This file is pure `String -> String` transformations; fish, cmd.exe
// and PowerShell rules live in quoting_fish.mbt, quoting_cmd.mbt and
// quoting_powershell.mbt.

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
