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
  /// An unquoted shell control operator (`;`, `&`, `|`, `<`, `>`, `(`, `)`)
  /// was found. `split` only handles simple command lines, not pipelines,
  /// redirections, command lists or subshells.
  UnsupportedOperator
  /// A NUL character (U+0000) was found. Operating-system argv strings cannot
  /// contain NUL, so such an input has no valid argv result.
  NulByte
}

///|
/// A splitting failure together with the character offset where the offending
/// construct starts.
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
  "\{reason} at character \{self.position}"
}

///|
/// Split a simple POSIX shell command line into words.
///
/// Handles single quotes, double quotes, backslash escapes, `\`-newline line
/// continuations and runs of blanks. `#` is *not* treated as a comment unless
/// `comments` is enabled.
///
/// Only simple commands are supported: an unquoted shell control operator
/// (`;`, `&`, `|`, `<`, `>`, `(`, `)`) is rejected with `UnsupportedOperator`
/// instead of being glued onto a neighbouring word. NUL (U+0000) is rejected
/// with `NulByte` because OS argv strings cannot contain it.
///
/// CRLF counts as one line break so Windows command lines work; a lone CR is an
/// ordinary character, exactly as in POSIX. `\` followed by LF or CRLF is a
/// line continuation either way. This CRLF handling is a Windows-compatibility
/// extension: a strict POSIX shell treats CR as an ordinary character.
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
/// `a#b` stays a single word.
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
  let mut nul_check = 0
  while nul_check < len {
    if chars[nul_check].to_int() == 0 {
      return Err({ kind: NulByte, position: nul_check, })
    }
    nul_check = nul_check + 1
  }
  let words : Array[String] = []
  let current = StringBuilder()
  let mut in_word = false
  let mut i = 0
  while i < len {
    let c = chars[i]
    // Only CRLF ends a line; a lone CR is an ordinary character in POSIX, so
    // `a\rb` stays one word and `a\r\nb` becomes two.
    let crlf = c == '\r' && i + 1 < len && chars[i + 1] == '\n'
    if c == ' ' || c == '\t' || c == '\n' || crlf {
      if in_word {
        words.push(current.to_string())
        current.reset()
        in_word = false
      }
      i = i + 1
    } else if allow_comments && c == '#' && !in_word {
      // Skip to the end of the line; the newline is handled as a blank.
      while i < len && chars[i] != '\n' {
        i = i + 1
      }
    } else if c == '\\' {
      if i + 1 >= len {
        return Err({ kind: TrailingEscape, position: i, })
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
        return Err({ kind: UnterminatedSingleQuote, position: opened_at, })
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
            return Err({ kind: UnterminatedDoubleQuote, position: opened_at, })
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
        return Err({ kind: UnterminatedDoubleQuote, position: opened_at, })
      }
    } else if c == ';' ||
      c == '&' ||
      c == '|' ||
      c == '<' ||
      c == '>' ||
      c == '(' ||
      c == ')' {
      return Err({ kind: UnsupportedOperator, position: i, })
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
/// Convenience wrapper: split and treat a failure as the empty word list.
pub fn split_or_empty(input : String) -> Array[String] {
  match split(input) {
    Ok(words) => words
    Err(_) => []
  }
}
