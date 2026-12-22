// Behaviour tests for POSIX command line splitting.

///|
test "split: empty and blank input" {
  assert_eq(@shellwords.split("").unwrap(), [])
  assert_eq(@shellwords.split("   ").unwrap(), [])
  assert_eq(@shellwords.split(" \t\n ").unwrap(), [])
}

///|
test "split: plain words" {
  assert_eq(@shellwords.split("one").unwrap(), ["one"])
  assert_eq(@shellwords.split("one two three").unwrap(), ["one", "two", "three"])
  assert_eq(@shellwords.split("  one   two  ").unwrap(), ["one", "two"])
  assert_eq(@shellwords.split("a\tb c\rd").unwrap(), ["a", "b", "c\rd"])
  assert_eq(@shellwords.split("\n  a\tb \r\n ").unwrap(), ["a", "b"])
}

///|
test "split: unquoted line breaks cannot merge two commands" {
  for input in ["echo a\necho b", "echo a\r\necho b"] {
    let err = @shellwords.split(input).unwrap_err()
    assert_eq(err.kind, @shellwords.UnsupportedOperator)
    assert_eq(err.position, 6)
    assert_eq(err.describe(), "unsupported shell operator at offset 6")
  }
  // Blank lines, trailing comments and comment-only lines are not commands.
  assert_eq(@shellwords.split("echo a\n\n  \n").unwrap(), ["echo", "a"])
  assert_eq(
    @shellwords.split_with("echo a\n# trailing", comments=true).unwrap(),
    ["echo", "a"],
  )
  assert_eq(
    @shellwords.split_with("# lead\n# more\necho a\n\n   \n", comments=true).unwrap(),
    ["echo", "a"],
  )
  // Pure line-continuation lines after the command do not start a new command.
  assert_eq(@shellwords.split("echo a\n\\\n").unwrap(), ["echo", "a"])
  assert_eq(@shellwords.split("echo a\n\\\r\n \n").unwrap(), ["echo", "a"])
  assert_eq(
    @shellwords.split_with("echo a\n# note\n\\\n", comments=true).unwrap(),
    ["echo", "a"],
  )
  // Without comments, a `#` line after the command is another command token.
  assert_eq(
    @shellwords.split("echo a\n# note").unwrap_err().kind,
    @shellwords.UnsupportedOperator,
  )
  assert_eq(
    @shellwords.split_with("echo a\n# note\nnext", comments=true).unwrap_err().position,
    6,
  )
  // A lone backslash at EOF after a line break is a trailing escape, not a
  // second-command token; escaped non-newline characters still start a command.
  let trailing_after_break = @shellwords.split("echo a\n\\").unwrap_err()
  assert_eq(trailing_after_break.kind, @shellwords.TrailingEscape)
  assert_eq(trailing_after_break.position, 7)
  let trailing_after_comment = @shellwords.split_with(
    "echo a\n# note\n\\",
    comments=true,
  ).unwrap_err()
  assert_eq(trailing_after_comment.kind, @shellwords.TrailingEscape)
  assert_eq(trailing_after_comment.position, 14)
  let trailing_after_continuation = @shellwords.split("echo a\n\\\n\\").unwrap_err()
  assert_eq(trailing_after_continuation.kind, @shellwords.TrailingEscape)
  assert_eq(trailing_after_continuation.position, 9)
  assert_eq(
    @shellwords.split("echo a\n\\x").unwrap_err().kind,
    @shellwords.UnsupportedOperator,
  )
  let trailing_emoji = @shellwords.split("🍣 a\n\\").unwrap_err()
  assert_eq(trailing_emoji.kind, @shellwords.TrailingEscape)
  assert_eq(trailing_emoji.position, 5)
  // A newline inside quotes or after a backslash is data/continuation, not a
  // command boundary.
  assert_eq(@shellwords.split("echo 'a\nb'").unwrap(), ["echo", "a\nb"])
  assert_eq(@shellwords.split("echo a\\\nb").unwrap(), ["echo", "ab"])
}

///|
test "split: single quotes keep blanks" {
  assert_eq(@shellwords.split("'hello world'").unwrap(), ["hello world"])
  assert_eq(@shellwords.split("a'b c'd").unwrap(), ["ab cd"])
  assert_eq(@shellwords.split("'a\"b'").unwrap(), ["a\"b"])
  // A backslash is literal inside single quotes.
  assert_eq(@shellwords.split("'a\\nb'").unwrap(), ["a\\nb"])
  assert_eq(@shellwords.split("'$HOME'").unwrap(), ["$HOME"])
}

///|
test "split: double quotes" {
  assert_eq(@shellwords.split("\"hello world\"").unwrap(), ["hello world"])
  assert_eq(@shellwords.split("\"a\\\"b\"").unwrap(), ["a\"b"])
  assert_eq(@shellwords.split("\"a\\\\b\"").unwrap(), ["a\\b"])
  assert_eq(@shellwords.split("\"a\\$b\"").unwrap(), ["a$b"])
  assert_eq(@shellwords.split("\"a\\`b\"").unwrap(), ["a`b"])
  // Escapes that are not special inside double quotes keep the backslash.
  assert_eq(@shellwords.split("\"a\\qb\"").unwrap(), ["a\\qb"])
  // Single quotes are literal inside double quotes.
  assert_eq(@shellwords.split("\"it's\"").unwrap(), ["it's"])
}

///|
test "split: empty words are preserved" {
  assert_eq(@shellwords.split("''").unwrap(), [""])
  assert_eq(@shellwords.split("\"\"").unwrap(), [""])
  assert_eq(@shellwords.split("a''b").unwrap(), ["ab"])
  assert_eq(@shellwords.split("x '' y").unwrap(), ["x", "", "y"])
}

///|
test "split: backslash escapes" {
  assert_eq(@shellwords.split("a\\ b").unwrap(), ["a b"])
  assert_eq(@shellwords.split("\\'").unwrap(), ["'"])
  assert_eq(@shellwords.split("a\\#b").unwrap(), ["a#b"])
  assert_eq(@shellwords.split("\\\"quoted\\\"").unwrap(), ["\"quoted\""])
}

///|
test "split: line continuation" {
  assert_eq(@shellwords.split("a\\\nb").unwrap(), ["ab"])
  assert_eq(@shellwords.split("\\\n").unwrap(), [])
  assert_eq(@shellwords.split("\"a\\\nb\"").unwrap(), ["ab"])
}

///|
test "split: CRLF continuation inside double quotes" {
  assert_eq(@shellwords.split("\"a\\\r\nb\"").unwrap(), ["ab"])
  assert_eq(@shellwords.split("\"a\\\r\n\"").unwrap(), ["a"])
  assert_eq(@shellwords.split_with("\"a\\\r\nb\" c", comments=true).unwrap(), [
    "ab", "c",
  ])
  let unterminated = @shellwords.split("\"a\\\r\nb").unwrap_err()
  assert_eq(unterminated.kind, @shellwords.UnterminatedDoubleQuote)
  assert_eq(unterminated.position, 0)
}

///|
test "split: unquoted shell operators are rejected" {
  for op in [";", "&", "|", "<", ">", "(", ")"] {
    let err = @shellwords.split("a" + op + "b").unwrap_err()
    assert_eq(err.kind, @shellwords.UnsupportedOperator)
    assert_eq(err.position, 1)
    assert_eq(err.describe(), "unsupported shell operator at offset 1")
  }
  // Quoted or escaped operators remain ordinary word characters.
  assert_eq(@shellwords.split("'a;b' \"c|d\"").unwrap(), ["a;b", "c|d"])
  assert_eq(@shellwords.split("a\\;b").unwrap(), ["a;b"])
  assert_eq(
    @shellwords.split_with("'a;b' # trailing", comments=true).unwrap(),
    ["a;b"],
  )
  let comment_after_operator = @shellwords.split_with(
    "echo hi;#c",
    comments=true,
  ).unwrap_err()
  assert_eq(comment_after_operator.kind, @shellwords.UnsupportedOperator)
  assert_eq(comment_after_operator.position, 7)
}

///|
test "split: unicode" {
  assert_eq(@shellwords.split("中文 '参数 一'").unwrap(), [
    "中文", "参数 一",
  ])
  assert_eq(@shellwords.split("'🍣 x' y").unwrap(), ["🍣 x", "y"])
  assert_eq(@shellwords.split("naïve café").unwrap(), ["naïve", "café"])
}

///|
test "split: errors carry the offending position" {
  let unterminated_single = @shellwords.split("ab'cd").unwrap_err()
  assert_eq(unterminated_single.kind, @shellwords.UnterminatedSingleQuote)
  assert_eq(unterminated_single.position, 2)
  let unterminated_double = @shellwords.split("ab\"cd").unwrap_err()
  assert_eq(unterminated_double.kind, @shellwords.UnterminatedDoubleQuote)
  assert_eq(unterminated_double.position, 2)
  let trailing = @shellwords.split("abc\\").unwrap_err()
  assert_eq(trailing.kind, @shellwords.TrailingEscape)
  assert_eq(trailing.position, 3)
  let dangling_in_quotes = @shellwords.split("\"ab\\").unwrap_err()
  assert_eq(dangling_in_quotes.kind, @shellwords.UnterminatedDoubleQuote)
  assert_eq(dangling_in_quotes.position, 0)
}

///|
test "split: CRLF line endings and lone CR" {
  // CRLF is one line break: trailing CRLF and blank CRLF lines are accepted.
  assert_eq(@shellwords.split("a\r\n").unwrap(), ["a"])
  assert_eq(@shellwords.split("a\r\n\r\n  ").unwrap(), ["a"])
  // CRLF between commands is rejected at the CR position.
  let crlf_command = @shellwords.split("a\r\nb").unwrap_err()
  assert_eq(crlf_command.kind, @shellwords.UnsupportedOperator)
  assert_eq(crlf_command.position, 1)
  let comment_then_command = @shellwords.split_with(
    "echo hi # note\r\nnext",
    comments=true,
  ).unwrap_err()
  assert_eq(comment_then_command.kind, @shellwords.UnsupportedOperator)
  assert_eq(comment_then_command.position, 14)
  assert_eq(
    @shellwords.split_with("echo hi # note\r\n", comments=true).unwrap(),
    ["echo", "hi"],
  )
  // A backslash-CRLF is a line continuation.
  assert_eq(@shellwords.split("cmd \\\r\n  next").unwrap(), ["cmd", "next"])
  // A lone CR is an ordinary character, exactly as in POSIX.
  assert_eq(@shellwords.split("a\rb").unwrap(), ["a\rb"])
  assert_eq(@shellwords.split("a\r").unwrap(), ["a\r"])
  assert_eq(@shellwords.split("'a\rb'").unwrap(), ["a\rb"])
}

///|
test "split: NUL bytes are rejected" {
  let plain = @shellwords.split("a\u{0}b").unwrap_err()
  assert_eq(plain.kind, @shellwords.NulByte)
  assert_eq(plain.position, 1)
  assert_eq(plain.describe(), "NUL byte at offset 1")
  let quoted = @shellwords.split("'a\u{0}b'").unwrap_err()
  assert_eq(quoted.kind, @shellwords.NulByte)
  assert_eq(quoted.position, 2)
  assert_eq(@shellwords.split_or_empty("a\u{0}b"), [])
}

///|
test "split: error positions are UTF-16 code-unit offsets" {
  // A non-BMP character is one MoonBit Char in `to_array()` but two UTF-16
  // code units in `String::length`; positions must match the String API so
  // callers can slice the original input directly.
  let sushi_quote = "🍣'"
  assert_eq(sushi_quote.length(), 3)
  let unterminated = @shellwords.split(sushi_quote).unwrap_err()
  assert_eq(unterminated.kind, @shellwords.UnterminatedSingleQuote)
  assert_eq(unterminated.position, 2)
  assert_eq(unterminated.describe(), "unterminated single quote at offset 2")
  assert_eq(sushi_quote[0:unterminated.position].to_owned(), "🍣")

  let nul = @shellwords.split("🍣\u{0}b").unwrap_err()
  assert_eq(nul.kind, @shellwords.NulByte)
  assert_eq(nul.position, 2)

  let operator = @shellwords.split("🍣 a;b").unwrap_err()
  assert_eq(operator.kind, @shellwords.UnsupportedOperator)
  assert_eq(operator.position, 4)
  assert_eq("🍣 a;b"[0:operator.position].to_owned(), "🍣 a")

  let escape = @shellwords.split("🍣\\").unwrap_err()
  assert_eq(escape.kind, @shellwords.TrailingEscape)
  assert_eq(escape.position, 2)

  let double = @shellwords.split("🍣\"ab").unwrap_err()
  assert_eq(double.kind, @shellwords.UnterminatedDoubleQuote)
  assert_eq(double.position, 2)
}

///|
test "split: error descriptions" {
  assert_eq(
    @shellwords.split("ab'cd").unwrap_err().describe(),
    "unterminated single quote at offset 2",
  )
  assert_eq(
    @shellwords.split("abc\\").unwrap_err().describe(),
    "trailing backslash at offset 3",
  )
}

///|
test "split: comments" {
  assert_eq(
    @shellwords.split_with("echo hi # ignored", comments=true).unwrap(),
    ["echo", "hi"],
  )
  assert_eq(@shellwords.split_with("#only a comment", comments=true).unwrap(), [])
  // `#` only starts a comment at the beginning of a word.
  assert_eq(@shellwords.split_with("a#b", comments=true).unwrap(), ["a#b"])
  assert_eq(@shellwords.split_with("a #b", comments=false).unwrap(), ["a", "#b"])
}

///|
test "split: split_or_empty never fails" {
  assert_eq(@shellwords.split_or_empty("a b"), ["a", "b"])
  assert_eq(@shellwords.split_or_empty("'oops"), [])
}

///|
test "split: split_with without the optional label" {
  // `comments` defaults to false, so `#` is an ordinary character.
  assert_eq(@shellwords.split_with("a #b").unwrap(), ["a", "#b"])
}

///|
test "split: every error kind has a description" {
  assert_eq(
    @shellwords.split("ab\"cd").unwrap_err().describe(),
    "unterminated double quote at offset 2",
  )
  assert_eq(
    @shellwords.split("'ab").unwrap_err().describe(),
    "unterminated single quote at offset 0",
  )
}

///|
test "split: long trailing blank and comment tails are accepted" {
  // Once the tail is known to contain no further command tokens, parsing must
  // finish instead of rescanning the remaining lines at every newline.
  let mut blank_tail = "echo a"
  for i = 0; i < 4000; i = i + 1 {
    blank_tail += "\n"
  }
  assert_eq(@shellwords.split(blank_tail).unwrap(), ["echo", "a"])
  let mut comment_tail = "echo a"
  for i = 0; i < 1000; i = i + 1 {
    comment_tail += "\n# note"
  }
  assert_eq(@shellwords.split_with(comment_tail, comments=true).unwrap(), [
    "echo", "a",
  ])
  // A trailing lone backslash after those blank lines is still an error.
  let trailing = @shellwords.split("echo a\n\\")
  assert_true(trailing is Err(_))
}
