// POSIX shell word splitting (a small, total implementation of the token
// recognition rules from POSIX XCU 2.2, without variable or command
// substitution).

///|
/// Why a command line could not be split.
#derive(Eq, Debug)
pub(all) enum SplitErrorKind {
  /// A `'` was opened but never closed.
  UnterminatedSingleQuote
  /// A `"` was opened but never closed.
  UnterminatedDoubleQuote
  /// The input ends with a lone backslash outside quotes.
  TrailingEscape
  /// An unquoted shell control operator (`;`, `&`, `|`, `<`, `>`, `(`, `)`) or
  /// an unquoted line break separating a second command was found. `split`
  /// only handles one simple command, not pipelines, redirections, command
  /// lists or subshells.
  UnsupportedOperator
  /// A NUL character (U+0000) was found. Operating-system argv strings cannot
  /// contain NUL, so such an input has no valid argv result.
  NulByte
}

///|
/// A splitting failure together with the UTF-16 code-unit offset where the
/// offending construct starts. The offset uses the same unit as
/// `String::length` and `String::substring`, so it can be used directly to
/// slice the original input; non-BMP characters (for example emoji) occupy
/// two code units.
#derive(Eq, Debug)
pub(all) struct SplitError {
  kind : SplitErrorKind
  position : Int32
}

///|
/// Human readable description of a splitting failure.
pub fn SplitError::describe(self : SplitError) -> String {
  let reason = match self.kind {
    UnterminatedSingleQuote => "unterminated single quote"
    UnterminatedDoubleQuote => "unterminated double quote"
    TrailingEscape => "trailing backslash"
    UnsupportedOperator => "unsupported shell operator"
    NulByte => "NUL byte"
  }
  "\{reason} at offset \{self.position}"
}

///|
/// Split one simple POSIX shell command line into lexical words.
///
/// Handles single quotes, double quotes, backslash escapes, `\`-newline line
/// continuations and runs of blanks. `#` is *not* treated as a comment unless
/// `comments` is enabled (and interactive zsh without `INTERACTIVE_COMMENTS`
/// also treats `#` as data).
///
/// The result is the **pre-expansion lexical word list**, not the final argv:
/// variable/command substitution, tilde expansion, zsh `=cmd` expansion and
/// globbing are not performed. Callers that need the final argv must run the
/// command through a real shell.
///
/// Only one simple command is supported: an unquoted shell control operator
/// (`;`, `&`, `|`, `<`, `>`, `(`, `)`) is rejected with `UnsupportedOperator`
/// instead of being glued onto a neighbouring word. An unquoted LF or CRLF
/// that separates another command is rejected the same way at the line-break
/// position; leading/trailing blank lines and comment-only lines do not count
/// as commands. NUL (U+0000) is rejected with `NulByte` because OS argv
/// strings cannot contain it.
///
/// A lone unescaped backslash at EOF (outside quotes) returns `TrailingEscape`.
/// Real shells do not agree on this input (bash/dash keep a literal backslash,
/// while zsh/ksh/mksh drop it as a continuation), so the library fails closed
/// rather than silently choosing one dialect.
///
/// CRLF counts as one line break so Windows command lines work; a lone CR is an
/// ordinary character, exactly as in POSIX. `\` followed by LF or CRLF is a
/// line continuation either way. This CRLF handling is a Windows-compatibility
/// extension: a strict POSIX shell treats CR as an ordinary character, and
/// some Windows shells strip CR from CRLF script text themselves.
///
/// ```mbt check
/// test "split" {
///   assert_eq(@shellwords.split("git commit -m 'hello world'").unwrap(), [
///     "git", "commit", "-m", "hello world",
///   ])
///   assert_eq(@shellwords.split("a\\ b").unwrap(), ["a b"])
/// }
/// ```
pub fn split(input : String) -> Result[Array[String], SplitError] {
  split_with(input, comments=false)
}

///|
/// Split like `split`, optionally honouring `#` comments.
///
/// A `#` starts a comment only when it begins a word, exactly like a shell, so
/// `a#b` stays a single word. Comments and blank lines are skipped for the
/// single-command boundary check: `a\n# note` is accepted with comments
/// enabled, while `a\nb` is rejected as two commands.
pub fn split_with(
  input : String,
  comments? : Bool,
) -> Result[Array[String], SplitError] {
  let allow_comments = match comments {
    Some(value) => value
    None => false
  }
  let chars = input.to_array()
  let len = chars.length()
  // Error positions are UTF-16 code-unit offsets (the unit used by
  // String::length / String::substring), not indices into the decoded Char
  // array: a non-BMP character is one Char but two code units.
  let offsets : Array[Int32] = []
  let mut utf16_offset = 0
  for c in chars {
    offsets.push(utf16_offset)
    utf16_offset = utf16_offset + c.utf16_len()
  }
  let mut nul_check = 0
  while nul_check < len {
    if chars[nul_check].to_int() == 0 {
      return Err({ kind: NulByte, position: offsets[nul_check], })
    }
    nul_check = nul_check + 1
  }
  let words : Array[String] = []
  let current = StringBuilder()
  let mut in_word = false
  let mut seen_command = false
  let mut i = 0
  while i < len {
    let c = chars[i]
    // Only CRLF ends a line; a lone CR is an ordinary character in POSIX, so
    // `a\rb` stays one word.
    let crlf = c == '\r' && i + 1 < len && chars[i + 1] == '\n'
    if c == ' ' || c == '\t' || c == '\n' || crlf {
      if in_word {
        words.push(current.to_string())
        current.reset()
        in_word = false
        seen_command = true
      }
      let step = if crlf { 2 } else { 1 }
      if c == '\n' || crlf {
        if seen_command {
          match
            has_more_command_tokens(chars, i + step, allow_comments, offsets) {
            Ok(true) =>
              // An unquoted line break ends a simple command. Another
              // non-blank, non-comment token after it starts a second command;
              // report the line break rather than silently merging both
              // command lines into one argv.
              return Err({ kind: UnsupportedOperator, position: offsets[i], })
            Err(position) =>
              // The continuation is only blank/comment lines followed by a
              // lone backslash at EOF: that is a trailing escape, not a second
              // command token.
              return Err({ kind: TrailingEscape, position, })
            Ok(false) =>
              // Nothing but blank lines, comments and line continuations
              // remains. Every word has already been pushed, so finish now:
              // rescanning the same tail at each following newline would make
              // `a\n\n\n...` quadratic in the input length.
              return Ok(words)
          }
        }
      }
      i = i + step
    } else if allow_comments && c == '#' && !in_word {
      // Skip to the end of the line, stopping before a CRLF so the line-break
      // position reported to callers is the CR itself.
      while i < len &&
            chars[i] != '\n' &&
            !(chars[i] == '\r' && i + 1 < len && chars[i + 1] == '\n') {
        i = i + 1
      }
    } else if c == '\\' {
      if i + 1 >= len {
        return Err({ kind: TrailingEscape, position: offsets[i], })
      }
      let escaped = chars[i + 1]
      if escaped == '\n' {
        // Line continuation: removed without starting a word.
        i = i + 2
      } else if escaped == '\r' && i + 2 < len && chars[i + 2] == '\n' {
        // CRLF line continuation: the CR belongs to the line break.
        i = i + 3
      } else {
        in_word = true
        current.write_char(escaped)
        i = i + 2
      }
    } else if c == '\'' {
      in_word = true
      let opened_at = i
      i = i + 1
      let mut closed = false
      while i < len {
        if chars[i] == '\'' {
          closed = true
          i = i + 1
          break
        }
        current.write_char(chars[i])
        i = i + 1
      }
      if !closed {
        return Err({
          kind: UnterminatedSingleQuote,
          position: offsets[opened_at],
        })
      }
    } else if c == '"' {
      in_word = true
      let opened_at = i
      i = i + 1
      let mut closed = false
      while i < len {
        let d = chars[i]
        if d == '"' {
          closed = true
          i = i + 1
          break
        } else if d == '\\' {
          if i + 1 >= len {
            return Err({
              kind: UnterminatedDoubleQuote,
              position: offsets[opened_at],
            })
          }
          let escaped = chars[i + 1]
          if escaped == '$' ||
            escaped == '`' ||
            escaped == '"' ||
            escaped == '\\' {
            current.write_char(escaped)
            i = i + 2
          } else if escaped == '\n' {
            // Line continuation inside double quotes.
            i = i + 2
          } else if escaped == '\r' && i + 2 < len && chars[i + 2] == '\n' {
            // CRLF line continuation inside double quotes.
            i = i + 3
          } else {
            // Not a special escape inside double quotes: keep the backslash.
            current.write_char('\\')
            current.write_char(escaped)
            i = i + 2
          }
        } else {
          current.write_char(d)
          i = i + 1
        }
      }
      if !closed {
        return Err({
          kind: UnterminatedDoubleQuote,
          position: offsets[opened_at],
        })
      }
    } else if c == ';' ||
      c == '&' ||
      c == '|' ||
      c == '<' ||
      c == '>' ||
      c == '(' ||
      c == ')' {
      return Err({ kind: UnsupportedOperator, position: offsets[i], })
    } else {
      in_word = true
      current.write_char(c)
      i = i + 1
    }
  }
  if in_word {
    words.push(current.to_string())
  }
  Ok(words)
}

///|
/// Classify what remains after an unquoted line break.
///
/// Returns `Ok(false)` when only blank lines, line continuations and (when
/// enabled) comment lines remain, `Ok(true)` when another command token
/// starts, and `Err(offset)` when the only non-blank construct left is a lone
/// trailing backslash at EOF. Leading/trailing blank lines, CRLF blank lines
/// and comment-only lines are ignored.
fn has_more_command_tokens(
  chars : Array[Char],
  start : Int32,
  allow_comments : Bool,
  offsets : Array[Int32],
) -> Result[Bool, Int32] {
  let len = chars.length()
  let mut i = start
  while i < len {
    let c = chars[i]
    if c == ' ' || c == '\t' || c == '\n' {
      i = i + 1
    } else if c == '\r' && i + 1 < len && chars[i + 1] == '\n' {
      i = i + 2
    } else if c == '\\' {
      if i + 1 >= len {
        return Err(offsets[i])
      }
      if chars[i + 1] == '\n' {
        // A line continuation on an otherwise blank continuation line does
        // not start a second command.
        i = i + 2
      } else if chars[i + 1] == '\r' && i + 2 < len && chars[i + 2] == '\n' {
        i = i + 3
      } else {
        // Escaped non-newline character starts a real second-command token.
        return Ok(true)
      }
    } else if allow_comments && c == '#' {
      // A comment starts at the beginning of a token after the line break.
      while i < len && chars[i] != '\n' {
        i = i + 1
      }
    } else {
      return Ok(true)
    }
  }
  Ok(false)
}

///|
/// Convenience wrapper: split and treat a failure as the empty word list.
pub fn split_or_empty(input : String) -> Array[String] {
  match split(input) {
    Ok(words) => words
    Err(_) => []
  }
}
