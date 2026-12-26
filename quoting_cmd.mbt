// cmd.exe / batch quoting and raw CreateProcess quoting rules (pure String -> String).

///|
/// Characters that tokenize a `cmd.exe` command line like whitespace.
///
/// Besides space and tab, cmd.exe splits unquoted words at `;`, `,` and `=`.
/// `cmd_needs_quotes` and the PowerShell PATHEXT runtime guard share this
/// predicate so the two cmd-safety classifications cannot drift apart.
fn is_cmd_token_delimiter(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == ';' || c == ',' || c == '='
}

///|
/// Characters that `cmd.exe` treats as syntax or token delimiters unless the
/// whole word is quoted.
///
/// `%` is handled separately: direct `quote_cmd` routes it through the caret
/// layer (`^%`) and batch quoting doubles it (`%%`). `!` is not listed because
/// delayed expansion (`cmd /v:on`) still expands it even inside quotes or
/// caret escapes; callers must disable delayed expansion for literal `!`.
fn cmd_needs_quotes(c : Char) -> Bool {
  match c {
    '"' | '&' | '|' | '<' | '>' | '^' | '(' | ')' => true
    _ => is_cmd_token_delimiter(c) || c == '\n' || c == '\r'
  }
}

///|
/// Wrap `value` in double quotes using the MSVCRT/`CommandLineToArgvW`
/// convention, without asking whether quoting is needed.
///
/// When `cmd_caret` is true, the structural quotes and the escaped quote are
/// also caret-escaped for `cmd.exe`, and cmd syntax characters outside cmd's
/// quote state get a caret. When `escape_percent` is also true, `%` is
/// caret-escaped as `^%`: cmd.exe expands `%VAR%` even inside ordinary double
/// quotes, but an escaped percent is passed through literally and the caret is
/// removed before MSVCRT sees the argument. Batch files cannot use that caret
/// form (percent expansion happens before caret removal there), so batch
/// rendering passes `escape_percent=false` and doubles `%` afterwards instead.
fn quote_windows_escaped(
  value : String,
  cmd_caret : Bool,
  escape_percent : Bool,
) -> String {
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
      if cmd_caret && (cmd_needs_caret(c) || (escape_percent && c == '%')) {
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
  quote_windows_escaped(value, false, false)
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
/// Whether `value` contains an ASCII double quote.
fn has_double_quote(value : String) -> Bool {
  for c in value {
    if c == '"' {
      return true
    }
  }
  false
}

///|
/// Whether `value` contains a percent sign.
fn has_percent_sign(value : String) -> Bool {
  for c in value {
    if c == '%' {
      return true
    }
  }
  false
}

///|
/// Quote a value through the `cmd.exe` caret layer.
///
/// `cmd.exe` does not treat backslashes as quote escapes. Every structural
/// quote is emitted as `^"` and all syntax characters are caret-escaped, so
/// `cmd.exe` removes the carets and hands MSVCRT a normal `"..."` argument.
/// This prevents an embedded `"` from ending cmd's quoted region early.
/// Direct cmd rendering also escapes `%` (`escape_percent=true`) so
/// `%VAR%` cannot expand; batch rendering doubles `%` instead.
fn quote_cmd_caret(value : String, escape_percent : Bool) -> String {
  quote_windows_escaped(value, true, escape_percent)
}

///|
/// Quote one argument for a Windows `cmd.exe` command line.
///
/// Values that contain no space, tab, double quote, percent sign,
/// `cmd.exe` metacharacter (`&`, `|`, `<`, `>`, `^`, `(`, `)`) or token
/// delimiter (`;`, `,`, `=`) are returned untouched. Otherwise the value is
/// wrapped in double quotes with the backslash/quote escaping MSVCRT expects.
/// Values containing a double quote or `%` additionally use the `cmd.exe`
/// caret layer: embedded quotes are emitted as `\^"` and `%` as `^%`, so cmd
/// neither ends the quoted region early nor expands `%VAR%` before MSVCRT sees
/// the argument. (`%` expansion inside ordinary double quotes is a cmd.exe
/// behavior; the caret layer is what suppresses it for direct cmd.exe command
/// lines.)
///
/// For a raw `CreateProcess` command line (without `cmd.exe`), use
/// `quote_create_process` instead. For `.bat`/`.cmd` files, use
/// `quote_cmd_batch`, which doubles `%` instead of using `^%` (batch percent
/// expansion happens before caret removal).
///
/// Note that with delayed expansion enabled, `cmd.exe /v:on` still expands
/// `!VAR!` even when quoted or caret-escaped; disable delayed expansion or
/// avoid literal `!` in untrusted values. CR/LF are line breaks to cmd.exe
/// even inside quotes, so callers must reject them before rendering.
pub fn quote_cmd(value : String) -> String {
  let mut needs_quotes = value.length() == 0
  let mut has_quote = false
  let mut has_percent = false
  for c in value {
    if cmd_needs_quotes(c) {
      needs_quotes = true
    }
    if c == '"' {
      has_quote = true
    }
    if c == '%' {
      has_percent = true
    }
  }
  if !needs_quotes && !has_quote && !has_percent {
    return value
  }
  if has_quote || has_percent {
    quote_cmd_caret(value, true)
  } else {
    quote_windows_always(value)
  }
}

///|
/// Always quote a value for `cmd.exe`, including when it would otherwise be a
/// bare word. Used for command positions that must be forced to stay a single
/// token (`if`, `rem`, and program names starting with `@`).
///
/// Values with an embedded ASCII double quote or `%` use the cmd-aware caret
/// layer; plain values use ordinary MSVCRT double quotes (which cmd.exe keeps
/// as one token).
fn quote_cmd_always(value : String) -> String {
  if has_double_quote(value) || has_percent_sign(value) {
    quote_cmd_caret(value, true)
  } else {
    quote_windows_always(value)
  }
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
/// Batch-file lexical quoting for one argument, before percent doubling.
///
/// This mirrors direct `quote_cmd` except that `%` is left for
/// `double_percent_signs` and is never caret-escaped: batch percent expansion
/// happens before caret removal, so `^%` would not survive a `.bat` file.
fn quote_cmd_batch_lexical(value : String) -> String {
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
    quote_cmd_caret(value, false)
  } else {
    quote_windows_always(value)
  }
}

///|
/// Always-quoted batch-file lexical form used for command positions. `%` is
/// doubled afterwards, not caret-escaped.
fn quote_cmd_batch_always(value : String) -> String {
  let cleaned = strip_batch_control_characters(value)
  let quoted = if has_double_quote(cleaned) {
    quote_cmd_caret(cleaned, false)
  } else {
    quote_windows_always(cleaned)
  }
  double_percent_signs(quoted)
}

///|
/// Quote one argument for a Windows `.bat`/`.cmd` batch file.
///
/// Batch files expand `%` (including positional forms such as `%1` and `%*`)
/// before invoking the target program, so this uses batch-specific lexical
/// quoting and doubles every `%` (direct `quote_cmd` uses the cmd caret layer
/// for `%` instead). Run the generated batch fragment with delayed expansion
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
  double_percent_signs(
    quote_cmd_batch_lexical(strip_batch_control_characters(value)),
  )
}
