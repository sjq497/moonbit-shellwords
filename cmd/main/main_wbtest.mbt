// Whitebox tests for the CLI option parser.

///|
/// Extract the error message of a failed parse, or a marker for "no error".
fn parse_error(tokens : Array[String]) -> String {
  match parse_flags(tokens) {
    Ok(_) => "<no error>"
    Err(message) => message
  }
}

///|
test "cli: -- ends option parsing" {
  let parsed = parse_flags(["--", "-c", "--json"]).unwrap()
  assert_eq(parsed.positional, ["-c", "--json"])
  assert_eq(parsed.flags.comments, false)
  assert_eq(parsed.flags.json, false)
}

///|
test "cli: a lone dash is data and ends option parsing" {
  let parsed = parse_flags(["-", "--", "-"]).unwrap()
  // After the first positional, `--` is ordinary data as well.
  assert_eq(parsed.positional, ["-", "--", "-"])
  let leading = parse_flags(["--", "-c"]).unwrap()
  assert_eq(leading.positional, ["-c"])
  assert_eq(leading.flags.comments, false)
}

///|
test "cli: unknown options are rejected" {
  assert_eq(
    parse_error(["--nope"]),
    "unknown option: --nope (put data that starts with `-` after `--`)",
  )
  assert_eq(
    parse_error(["-z"]),
    "unknown option: -z (put data that starts with `-` after `--`)",
  )
}

///|
test "cli: options before positionals" {
  let parsed = parse_flags(["--shell", "cmd", "-c", "a b"]).unwrap()
  assert_eq(parsed.flags.shell, Some(@lib.Shell::Cmd))
  assert_eq(parsed.flags.comments, true)
  assert_eq(parsed.positional, ["a b"])
}

///|
test "cli: options stop at the first positional" {
  let parsed = parse_flags(["rm", "-rf", "my dir"]).unwrap()
  assert_eq(parsed.positional, ["rm", "-rf", "my dir"])
  assert_eq(parsed.flags.comments, false)
  assert_eq(parsed.flags.json, false)
}

///|
test "cli: --shell needs a known value" {
  assert_eq(parse_error(["--shell"]), "--shell needs a value")
  assert_eq(parse_error(["--shell", "fish"]), "unknown shell: fish")
}

///|
test "cli: json helpers quote, escape and nest" {
  assert_eq(json_string("a b"), "\"a b\"")
  assert_eq(json_string("a \"b\""), "\"a \\\"b\\\"\"")
  assert_eq(json_escape("a\tb"), "a\\tb")
  assert_eq(json_array(["a", "b"]), "[\"a\", \"b\"]")
  assert_eq(
    json_object([("posix", json_string("x")), ("cmd", json_string("y"))]),
    "{\"posix\": \"x\", \"cmd\": \"y\"}",
  )
}
