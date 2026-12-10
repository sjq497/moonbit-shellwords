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
  assert_eq(@shellwords.split("a\tb\nc\rd").unwrap(), ["a", "b", "c\rd"])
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
  // CRLF is one line break, so Windows command lines split correctly.
  assert_eq(@shellwords.split("a\r\nb").unwrap(), ["a", "b"])
  assert_eq(
    @shellwords.split_with("echo hi # note\r\nnext", comments=true).unwrap(),
    ["echo", "hi", "next"],
  )
  // A backslash-CRLF is a line continuation.
  assert_eq(@shellwords.split("cmd \\\r\n  next").unwrap(), ["cmd", "next"])
  // A lone CR is an ordinary character, exactly as in POSIX.
  assert_eq(@shellwords.split("a\rb").unwrap(), ["a\rb"])
  assert_eq(@shellwords.split("a\r").unwrap(), ["a\r"])
  assert_eq(@shellwords.split("'a\rb'").unwrap(), ["a\rb"])
}

///|
test "split: error descriptions" {
  assert_eq(
    @shellwords.split("ab'cd").unwrap_err().describe(),
    "unterminated single quote at character 2",
  )
  assert_eq(
    @shellwords.split("abc\\").unwrap_err().describe(),
    "trailing backslash at character 3",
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
    "unterminated double quote at character 2",
  )
  assert_eq(
    @shellwords.split("'ab").unwrap_err().describe(),
    "unterminated single quote at character 0",
  )
}
