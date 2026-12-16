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
/// Extract the validation error for one subcommand, or a marker for success.
fn flag_error(command : String, flags : Flags) -> String {
  match validate_flags(command, flags) {
    Ok(_) => "<ok>"
    Err(message) => message
  }
}

///|
test "cli: options are validated per subcommand" {
  let split_ok : Flags = {
    shell: None,
    comments: true,
    json: true,
    all: false,
  }
  assert_eq(flag_error("split", split_ok), "<ok>")
  let split_shell : Flags = {
    shell: Some(@lib.Shell::Cmd),
    comments: false,
    json: false,
    all: false,
  }
  assert_eq(flag_error("split", split_shell), "--shell is not valid for split")
  let split_all : Flags = {
    shell: None,
    comments: false,
    json: false,
    all: true,
  }
  assert_eq(flag_error("split", split_all), "--all is not valid for split")
  let quote_comments : Flags = {
    shell: None,
    comments: true,
    json: false,
    all: false,
  }
  assert_eq(
    flag_error("quote", quote_comments),
    "--comments is only valid for split",
  )
  assert_eq(
    flag_error("join", quote_comments),
    "--comments is only valid for split",
  )
  let quote_all : Flags = {
    shell: None,
    comments: false,
    json: true,
    all: true,
  }
  assert_eq(flag_error("quote", quote_all), "<ok>")
  let quote_all_shell : Flags = {
    shell: Some(@lib.Shell::Posix),
    comments: false,
    json: false,
    all: true,
  }
  assert_eq(
    flag_error("quote", quote_all_shell),
    "--all and --shell cannot be combined",
  )
  assert_eq(
    flag_error("join", quote_all_shell),
    "--all and --shell cannot be combined",
  )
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
