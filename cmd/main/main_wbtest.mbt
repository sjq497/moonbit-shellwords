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
  assert_eq(parsed.flags.shell, Some("cmd"))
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
test "cli: --shell needs a value and defers selector validation" {
  assert_eq(parse_error(["--shell"]), "--shell needs a value")
  // `parse_flags` only checks that a non-empty selector was supplied; whether
  // the selector names a shell is decided by target resolution after
  // `validate_flags`, so `split --shell nu` can report the flag error.
  let parsed = parse_flags(["--shell", "nu"]).unwrap()
  assert_eq(parsed.flags.shell, Some("nu"))
}

///|
test "cli: render flags are parsed before positionals" {
  let parsed = parse_flags([
    "--shell", "powershell", "--native", "--redirect", "out.txt", "--", "-prog",
    "a b",
  ]).unwrap()
  assert_eq(parsed.flags.shell, Some("powershell"))
  assert_eq(parsed.flags.native, true)
  assert_eq(parsed.flags.redirect, Some("out.txt"))
  assert_eq(parsed.positional, ["-prog", "a b"])
  assert_eq(parse_error(["--redirect"]), "--redirect needs a path")
  let batch = parse_flags(["--shell", "cmd", "--batch", "prog"]).unwrap()
  assert_eq(batch.flags.batch, true)
  assert_eq(batch.flags.shell, Some("cmd"))
  assert_eq(batch.positional, ["prog"])
  let short = parse_flags(["-r", "log.txt", "prog"]).unwrap()
  assert_eq(short.flags.redirect, Some("log.txt"))
  assert_eq(short.positional, ["prog"])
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
    native: false,
    batch: false,
    redirect: None,
  }
  assert_eq(flag_error("split", split_ok), "<ok>")
  let split_shell : Flags = {
    shell: Some("cmd"),
    comments: false,
    json: false,
    all: false,
    native: false,
    batch: false,
    redirect: None,
  }
  assert_eq(flag_error("split", split_shell), "--shell is not valid for split")
  let split_all : Flags = {
    shell: None,
    comments: false,
    json: false,
    all: true,
    native: false,
    batch: false,
    redirect: None,
  }
  assert_eq(flag_error("split", split_all), "--all is not valid for split")
  let quote_comments : Flags = {
    shell: None,
    comments: true,
    json: false,
    all: false,
    native: false,
    batch: false,
    redirect: None,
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
    native: false,
    batch: false,
    redirect: None,
  }
  assert_eq(flag_error("quote", quote_all), "<ok>")
  let quote_all_shell : Flags = {
    shell: Some("posix"),
    comments: false,
    json: false,
    all: true,
    native: false,
    batch: false,
    redirect: None,
  }
  assert_eq(
    flag_error("quote", quote_all_shell),
    "--all and --shell cannot be combined",
  )
  assert_eq(
    flag_error("join", quote_all_shell),
    "--all and --shell cannot be combined",
  )
  let split_native : Flags = {
    shell: None,
    comments: false,
    json: false,
    all: false,
    native: true,
    batch: false,
    redirect: None,
  }
  assert_eq(
    flag_error("split", split_native),
    "--native is only valid for render",
  )
  assert_eq(
    flag_error("quote", split_native),
    "--native is only valid for render",
  )
  assert_eq(
    flag_error("join", split_native),
    "--native is only valid for render",
  )
  let split_redirect : Flags = {
    shell: None,
    comments: false,
    json: false,
    all: false,
    native: false,
    batch: false,
    redirect: Some("out.txt"),
  }
  assert_eq(
    flag_error("split", split_redirect),
    "--redirect is only valid for render",
  )
  assert_eq(
    flag_error("quote", split_redirect),
    "--redirect is only valid for render",
  )
  assert_eq(
    flag_error("join", split_redirect),
    "--redirect is only valid for render",
  )
  let render_native_ok : Flags = {
    shell: Some("powershell"),
    comments: false,
    json: false,
    all: false,
    native: true,
    batch: false,
    redirect: Some("out.txt"),
  }
  assert_eq(flag_error("render", render_native_ok), "<ok>")
  let render_native_no_shell : Flags = {
    shell: None,
    comments: false,
    json: false,
    all: false,
    native: true,
    batch: false,
    redirect: None,
  }
  // Target compatibility is checked after shell resolution.
  assert_eq(flag_error("render", render_native_no_shell), "<ok>")
  let render_native_posix : Flags = {
    shell: Some("posix"),
    comments: false,
    json: false,
    all: false,
    native: true,
    batch: false,
    redirect: None,
  }
  assert_eq(flag_error("render", render_native_posix), "<ok>")
  let render_comments : Flags = {
    shell: Some("powershell"),
    comments: true,
    json: false,
    all: false,
    native: false,
    batch: false,
    redirect: None,
  }
  assert_eq(
    flag_error("render", render_comments),
    "--comments is only valid for split",
  )
  let render_all : Flags = {
    shell: Some("powershell"),
    comments: false,
    json: false,
    all: true,
    native: false,
    batch: false,
    redirect: None,
  }
  assert_eq(flag_error("render", render_all), "--all is not valid for render")
  let render_json : Flags = {
    shell: Some("powershell"),
    comments: false,
    json: true,
    all: false,
    native: false,
    batch: false,
    redirect: None,
  }
  assert_eq(flag_error("render", render_json), "--json is not valid for render")
  let render_batch_ok : Flags = {
    shell: Some("cmd"),
    comments: false,
    json: false,
    all: false,
    native: false,
    batch: true,
    redirect: Some("out%1.txt"),
  }
  assert_eq(flag_error("render", render_batch_ok), "<ok>")
  let render_batch_posix : Flags = {
    shell: Some("posix"),
    comments: false,
    json: false,
    all: false,
    native: false,
    batch: true,
    redirect: None,
  }
  assert_eq(flag_error("render", render_batch_posix), "<ok>")
  let render_batch_no_shell : Flags = {
    shell: None,
    comments: false,
    json: false,
    all: false,
    native: false,
    batch: true,
    redirect: None,
  }
  assert_eq(flag_error("render", render_batch_no_shell), "<ok>")
  let render_batch_native : Flags = {
    shell: Some("powershell"),
    comments: false,
    json: false,
    all: false,
    native: true,
    batch: true,
    redirect: None,
  }
  assert_eq(
    flag_error("render", render_batch_native),
    "--batch and --native cannot be combined",
  )
  let split_batch : Flags = {
    shell: None,
    comments: false,
    json: false,
    all: false,
    native: false,
    batch: true,
    redirect: None,
  }
  assert_eq(
    flag_error("split", split_batch),
    "--batch is only valid for quote, join and render",
  )
  // `--batch` is valid for quote/join (target compatibility is checked after
  // shell resolution), but cannot be combined with `--all`.
  assert_eq(flag_error("quote", split_batch), "<ok>")
  assert_eq(flag_error("join", split_batch), "<ok>")
  let quote_batch_all : Flags = {
    shell: None,
    comments: false,
    json: false,
    all: true,
    native: false,
    batch: true,
    redirect: None,
  }
  assert_eq(
    flag_error("quote", quote_batch_all),
    "--batch and --all cannot be combined",
  )
  assert_eq(
    flag_error("join", quote_batch_all),
    "--batch and --all cannot be combined",
  )
  // Unknown subcommands are rejected by `run_text` before flag validation.
  assert_eq(flag_error("nonsense", default_flags()), "<ok>")
}

///|
test "cli: positional arity is reported before target resolution" {
  let env = test_env([])
  let cases : Array[(Array[String], String)] = [
    (["quote"], "shellwords: quote needs at least one value"),
    (["join"], "shellwords: join needs at least one argument"),
    (["render"], "shellwords: render needs a program"),
    (["split"], "shellwords: split needs a command line"),
    (
      ["split", "a", "b"],
      "shellwords: split takes a single command line; quote it so it stays one argument",
    ),
    (
      ["init", "extra"],
      "shellwords: init takes no positional arguments; pass --shell <target>",
    ),
  ]
  for entry in cases {
    let (args, expected) = entry
    let result = run_text(args, env)
    assert_eq(result.exit_code, 1)
    assert_eq(result.stderr, expected)
  }
  // Errors are single-line diagnostics; full help stays behind --help.
  let missing = run_text(["quote", "a b"], env)
  assert_eq(missing.stderr.contains("Usage:"), false)
  assert_eq(missing.stderr.contains("\n"), false)
  let no_subcommand = run_text([], env)
  assert_eq(no_subcommand.exit_code, 1)
  assert_eq(no_subcommand.stderr, "shellwords: missing subcommand")
  let help = run_text(["help"], env)
  assert_eq(help.exit_code, 0)
  assert_eq(help.stdout, usage)
  assert_true(usage.contains("powershell.exe"))
  assert_true(usage.contains("powershell5"))
  assert_true(usage.contains("Windows PowerShell 5.1"))
  assert_eq(
    usage.contains(
      "`powershell`/`powershell.exe` name the Windows PowerShell 5.1",
    ),
    false,
  )
}

///|
test "cli: diagnostics escape control characters from user input" {
  let env = test_env([])
  let bad_shell = run_text(["quote", "--shell", "bad\nINJECT", "x"], env)
  assert_eq(bad_shell.exit_code, 1)
  assert_true(bad_shell.stderr.contains("unknown shell: bad\\nINJECT"))
  assert_eq(bad_shell.stderr.contains("\n"), false)
  let bad_option = run_text(["quote", "--bad\nINJECT", "x"], env)
  assert_eq(bad_option.exit_code, 1)
  assert_true(bad_option.stderr.contains("unknown option: --bad\\nINJECT"))
  assert_eq(bad_option.stderr.contains("\n"), false)
  let bad_subcommand = run_text(["bad\nINJECT"], env)
  assert_eq(bad_subcommand.exit_code, 1)
  assert_eq(
    bad_subcommand.stderr,
    "shellwords: unknown subcommand: bad\\nINJECT",
  )
  // Unicode line/paragraph separators and C1 controls must not break the
  // one-line diagnostic or inject terminal control sequences.
  let unicode_bad = run_text(
    ["quote", "--shell", "bad\u{85}x\u{2028}y\u{2029}z", "a"],
    env,
  )
  assert_eq(unicode_bad.exit_code, 1)
  assert_true(
    unicode_bad.stderr.contains("unknown shell: bad\\u0085x\\u2028y\\u2029z"),
  )
  assert_eq(unicode_bad.stderr.contains("\u{85}"), false)
  assert_eq(unicode_bad.stderr.contains("\u{2028}"), false)
  assert_eq(unicode_bad.stderr.contains("\u{2029}"), false)
  // Human diagnostics keep ordinary Windows path backslashes single instead
  // of JSON-doubling them.
  let path_bad = run_text(["quote", "--shell", "C:\\bad\\nu.exe", "a"], env)
  assert_eq(path_bad.exit_code, 1)
  assert_true(path_bad.stderr.contains("unknown shell: C:\\bad\\nu.exe"))
  assert_eq(path_bad.stderr.contains("C:\\\\bad"), false)
  assert_eq(diagnostic_escape("a\tb\u{1b}c\u{9b}"), "a\\tb\\u001bc\\u009b")
  assert_eq(diagnostic_escape("q\"b\\c"), "q\"b\\c")
}

///|
test "cli: cmd quote and join batch modes" {
  let env = test_env([])
  // Direct cmd output caret-escapes `%`; `--batch` doubles it for .bat files.
  let direct = run_text(["quote", "--shell", "cmd", "%PATH%"], env)
  assert_eq(direct.exit_code, 0)
  assert_eq(direct.stdout, "^\"^%PATH^%^\"")
  let batch = run_text(["quote", "--shell", "cmd", "--batch", "%PATH%"], env)
  assert_eq(batch.exit_code, 0)
  assert_eq(batch.stdout, "%%PATH%%")
  let batch_json = run_text(
    ["quote", "--shell", "cmd", "--batch", "--json", "a\"%PATH%"],
    env,
  )
  assert_eq(batch_json.exit_code, 0)
  assert_eq(batch_json.stdout, "[\"^\\\"a\\\\^\\\"%%PATH%%^\\\"\"]")
  let join_batch = run_text(
    ["join", "--shell", "cmd", "--batch", "--", "echo", "%PATH%"],
    env,
  )
  assert_eq(join_batch.exit_code, 0)
  assert_eq(join_batch.stdout, "echo %%PATH%%")
  let join_batch_json = run_text(
    ["join", "--shell", "cmd", "--batch", "--json", "--", "echo", "%PATH%"],
    env,
  )
  assert_eq(join_batch_json.exit_code, 0)
  assert_eq(join_batch_json.stdout, "\"echo %%PATH%%\"")
  let non_cmd = run_text(["quote", "--shell", "zsh", "--batch", "%PATH%"], env)
  assert_eq(non_cmd.exit_code, 1)
  assert_true(
    non_cmd.stderr.has_prefix("shellwords: --batch requires --shell cmd"),
  )
  let all_batch = run_text(["quote", "--all", "--batch", "x"], env)
  assert_eq(all_batch.exit_code, 1)
  assert_true(
    all_batch.stderr.has_prefix(
      "shellwords: --batch and --all cannot be combined",
    ),
  )
  let ctrlz = run_text(["quote", "--shell", "cmd", "--batch", "a\u{1a}b"], env)
  assert_eq(ctrlz.exit_code, 1)
  assert_true(ctrlz.stderr.has_prefix("shellwords: U+001A"))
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
  // Control characters outside the short escapes are emitted as \u00XX.
  assert_eq(json_escape("a\rb"), "a\\rb")
  assert_eq(json_escape("a\u{1}b\u{1f}c"), "a\\u0001b\\u001fc")
  assert_eq(json_escape("q\"b\\c"), "q\\\"b\\\\c")
  assert_eq(hex_pair(0), "00")
  assert_eq(hex_pair(0x1f), "1f")
  assert_eq(hex_pair(0x20), "20")
  assert_eq(hex_pair(0xff), "ff")
}

///|
fn test_env(entries : Array[(String, String)]) -> EnvSnapshot {
  let env : Map[String, String] = Map([])
  for entry in entries {
    let (key, value) = entry
    env[key] = value
  }
  EnvSnapshot::from_map(env)
}

///|
/// Build a snapshot without folding key case, for POSIX case-sensitivity
/// regression tests.
fn test_raw_env(entries : Array[(String, String)]) -> EnvSnapshot {
  test_env(entries)
}

///|
test "cli: --shell=NAME and --redirect=PATH forms" {
  let parsed = parse_flags([
    "--shell=zsh", "--redirect=out file.txt", "--", "prog", "-x",
  ]).unwrap()
  assert_eq(parsed.flags.shell, Some("zsh"))
  assert_eq(parsed.flags.redirect, Some("out file.txt"))
  assert_eq(parsed.positional, ["prog", "-x"])
  let dashed = parse_flags(["--redirect=-out.txt", "prog"]).unwrap()
  assert_eq(dashed.flags.redirect, Some("-out.txt"))
  assert_eq(parse_error(["--shell="]), "--shell needs a value")
  assert_eq(parse_error(["--shell", ""]), "--shell needs a value")
  assert_eq(parse_error(["--shell", "   "]), "--shell needs a value")
  assert_eq(parse_error(["--shell=   "]), "--shell needs a value")
  assert_eq(parse_flags(["--shell", " nu "]).unwrap().flags.shell, Some("nu"))
  assert_eq(parse_flags(["--shell= nu "]).unwrap().flags.shell, Some("nu"))
  assert_eq(parse_error(["--redirect="]), "--redirect needs a non-empty path")
  assert_eq(
    parse_error(["--redirect", ""]),
    "--redirect needs a non-empty path",
  )
  assert_eq(
    parse_error(["--shell", "--json"]),
    "--shell needs a value (use --shell=NAME for a selector starting with `-`)",
  )
  assert_eq(
    parse_error(["--redirect", "--native", "prog"]),
    "--redirect needs a path (use --redirect=PATH for a path starting with `-`)",
  )
  assert_eq(
    parse_error(["--shell", "auto", "x"]).contains("unknown option"),
    false,
  )
  let auto = parse_flags(["--shell", "auto", "x"]).unwrap()
  assert_eq(auto.flags.shell, Some("auto"))
  // Full paths and `.exe` names only accept unambiguous shell executable names;
  // the selector is classified by target resolution, which reports the registry.
  let env = test_env([])
  for token in ["/usr/bin/ps", "ps.exe", "win.exe", "ps7.exe"] {
    let expected_unknown = "unknown shell: \{token} (expected posix, sh, bash, dash, zsh, ksh, mksh, fish, git-bash, msys2, cmd, powershell5, pwsh7, powershell, auto)"
    match resolve_selector_text(token, env) {
      Err(message) =>
        assert_eq(message, expected_unknown, msg="ambiguous path: " + token)
      Ok(_) =>
        assert_true(false, msg="ambiguous path must not resolve: " + token)
    }
  }
  let pwsh_path = parse_flags(["--shell", "/usr/bin/pwsh", "x"]).unwrap()
  assert_eq(pwsh_path.flags.shell, Some("/usr/bin/pwsh"))
  assert_eq(
    resolve_selector_text("/usr/bin/pwsh", env).unwrap().name(),
    "pwsh7",
  )
}

///|
test "cli: --help is accepted as a flag before positionals" {
  let parsed = parse_flags(["--shell", "posix", "--help", "ignored"]).unwrap()
  assert_eq(parsed.help, true)
  let after = parse_flags(["cmd", "--help"]).unwrap()
  assert_eq(after.help, false)
  assert_eq(after.positional, ["cmd", "--help"])
}

///|
test "cli: run_text reports stdout, stderr and exit codes" {
  let env = test_env([])
  let quoted = run_text(["quote", "--shell", "posix", "a b"], env)
  assert_eq(quoted.exit_code, 0)
  assert_eq(quoted.stdout, "'a b'")
  assert_eq(quoted.stderr, "")

  let missing = run_text(["quote", "a b"], env)
  assert_eq(missing.exit_code, 1)
  assert_eq(missing.stdout, "")
  assert_true(
    missing.stderr.has_prefix("shellwords: missing --shell "),
    msg="missing --shell must fail closed",
  )

  let from_env = run_text(
    ["quote", "a b"],
    test_env([("SHELLWORDS_SHELL", "cmd")]),
  )
  assert_eq(from_env.exit_code, 0)
  assert_eq(from_env.stdout, "\"a b\"")

  let split_error = run_text(["split", "a 'b"], env)
  assert_eq(split_error.exit_code, 2)
  assert_eq(
    split_error.stderr,
    "shellwords: unterminated single quote at offset 2",
  )

  let empty_split = run_text(["split", "   "], env)
  assert_eq(empty_split.exit_code, 0)
  assert_eq(empty_split.stdout, "")
  assert_eq(empty_split.has_stdout, false)

  // One empty word must still produce one output line; zero words produce none.
  let one_empty = run_text(["split", "''"], env)
  assert_eq(one_empty.exit_code, 0)
  assert_eq(one_empty.stdout, "")
  assert_eq(one_empty.has_stdout, true)
  let one_empty_json = run_text(["split", "--json", "''"], env)
  assert_eq(one_empty_json.stdout, "[\"\"]")
  assert_eq(one_empty_json.has_stdout, true)
  let no_words_json = run_text(["split", "--json", "   "], env)
  assert_eq(no_words_json.stdout, "[]")

  let help = run_text(["split", "--help"], env)
  assert_eq(help.exit_code, 0)
  assert_eq(help.stdout, usage)

  let unknown_sub = run_text(["nonsense", "--nope"], env)
  assert_eq(unknown_sub.exit_code, 1)
  assert_true(
    unknown_sub.stderr.has_prefix("shellwords: unknown subcommand: nonsense"),
  )
}

///|
test "cli: JSON output paths" {
  let env = test_env([])
  let split_json = run_text(["split", "--json", "a '' b"], env)
  assert_eq(split_json.stdout, "[\"a\", \"\", \"b\"]")
  let all_json = run_text(["quote", "--all", "--json", "a b"], env)
  assert_eq(
    all_json.stdout,
    "{\"posix\": [\"'a b'\"], \"cmd\": [\"\\\"a b\\\"\"], \"powershell\": [\"'a b'\"], \"fish\": [\"'a b'\"]}",
  )
  let join_json = run_text(
    ["join", "--shell", "powershell", "--json", "if", "x"],
    env,
  )
  assert_eq(join_json.stdout, "\"& 'if' x\"")
  // join uses the checked API: cmd CR/LF is rejected for one target and --all.
  let join_newline = run_text(
    ["join", "--shell", "cmd", "--", "echo", "a\n echo PWNED"],
    env,
  )
  assert_eq(join_newline.exit_code, 1)
  assert_true(
    join_newline.stderr.has_prefix(
      "shellwords: CR/LF is not representable in a cmd.exe command line",
    ),
  )
  let join_all_newline = run_text(
    ["join", "--all", "--", "echo", "a\n echo PWNED"],
    env,
  )
  assert_eq(join_all_newline.exit_code, 1)
  assert_true(
    join_all_newline.stderr.has_prefix(
      "shellwords: CR/LF is not representable in a cmd.exe command line",
    ),
  )
  let join_posix_newline = run_text(
    ["join", "--shell", "posix", "echo", "a\nb"],
    env,
  )
  assert_eq(join_posix_newline.exit_code, 0)
  assert_eq(join_posix_newline.stdout, "echo 'a\nb'")

  // `quote` is held to the same safety boundary as join/render: cmd CR/LF and
  // NUL would break the generated line when pasted into a .cmd file or argv.
  // Diagnostics carry the same `(target: ...)` suffix as join/render.
  let quote_cmd_newline = run_text(
    ["quote", "--shell", "cmd", "x\necho PWNED"],
    env,
  )
  assert_eq(quote_cmd_newline.exit_code, 1)
  assert_true(
    quote_cmd_newline.stderr.has_prefix(
      "shellwords: CR/LF is not representable in a cmd.exe command line",
    ),
  )
  assert_eq(
    quote_cmd_newline.stderr,
    "shellwords: CR/LF is not representable in a cmd.exe command line (target: cmd)",
  )
  let quote_cmd_cr = run_text(["quote", "--shell", "cmd", "x\recho"], env)
  assert_eq(quote_cmd_cr.exit_code, 1)
  let quote_all_newline = run_text(["quote", "--all", "x\necho PWNED"], env)
  assert_eq(quote_all_newline.exit_code, 1)
  assert_eq(
    quote_all_newline.stderr,
    "shellwords: CR/LF is not representable in a cmd.exe command line (target: cmd)",
  )
  let quote_nul = run_text(["quote", "--shell", "posix", "a\u{0}b"], env)
  assert_eq(quote_nul.exit_code, 1)
  assert_true(
    quote_nul.stderr.has_prefix("shellwords: NUL is not representable"),
  )
  assert_eq(
    quote_nul.stderr,
    "shellwords: NUL is not representable in an OS command line (target: posix)",
  )
  let quote_all_nul = run_text(["quote", "--all", "a\u{0}b"], env)
  assert_eq(quote_all_nul.exit_code, 1)
  assert_eq(
    quote_all_nul.stderr,
    "shellwords: NUL is not representable in an OS command line (target: posix)",
  )
  let quote_zsh_nul = run_text(["quote", "--shell", "zsh", "a\u{0}b"], env)
  assert_eq(quote_zsh_nul.exit_code, 1)
  assert_eq(
    quote_zsh_nul.stderr,
    "shellwords: NUL is not representable in an OS command line (target: zsh)",
  )
  let quote_posix_newline = run_text(["quote", "--shell", "posix", "a\nb"], env)
  assert_eq(quote_posix_newline.exit_code, 0)
  assert_eq(quote_posix_newline.stdout, "'a\nb'")
  let quote_all_cmd_json_newline = run_text(
    ["quote", "--all", "--json", "x\necho PWNED"],
    env,
  )
  assert_eq(quote_all_cmd_json_newline.exit_code, 1)
  // Ctrl-Z is a batch line/command separator even inside cmd double quotes;
  // the CLI quote output may be written into a .cmd file, so it fails closed.
  let quote_cmd_ctrlz = run_text(
    ["quote", "--shell", "cmd", "x\u{1a}echo PWNED"],
    env,
  )
  assert_eq(quote_cmd_ctrlz.exit_code, 1)
  assert_true(quote_cmd_ctrlz.stderr.has_prefix("shellwords: U+001A"))
  // The diagnostic must not point at `render --batch`, which rejects the same
  // Ctrl-Z input through the checked batch path.
  assert_eq(quote_cmd_ctrlz.stderr.contains("use render --batch"), false)
  assert_true(quote_cmd_ctrlz.stderr.contains("direct CreateProcess API"))
  assert_eq(
    quote_cmd_ctrlz.stderr,
    "shellwords: U+001A is not representable in a batch file; for literal Ctrl-Z use the direct CreateProcess API instead of a shell fragment (target: cmd)",
  )
  let quote_all_ctrlz = run_text(["quote", "--all", "x\u{1a}echo PWNED"], env)
  assert_eq(quote_all_ctrlz.exit_code, 1)
  assert_eq(quote_all_ctrlz.stderr, quote_cmd_ctrlz.stderr)
  let quote_cmd_batch_ctrlz = run_text(
    ["quote", "--shell", "cmd", "--batch", "x\u{1a}echo PWNED"],
    env,
  )
  assert_eq(quote_cmd_batch_ctrlz.exit_code, 1)
  assert_eq(quote_cmd_batch_ctrlz.stderr, quote_cmd_ctrlz.stderr)
  let quote_posix_ctrlz = run_text(
    ["quote", "--shell", "posix", "x\u{1a}echo"],
    env,
  )
  assert_eq(quote_posix_ctrlz.exit_code, 0)
  let render_cmd_ctrlz = run_text(
    ["render", "--shell", "cmd", "--", "echo", "x\u{1a}echo PWNED"],
    env,
  )
  // Direct cmd.exe command lines carry U+001A literally, but the CLI prints
  // a command fragment that may be written to a .cmd file, where U+001A is a
  // line/command separator; the CLI therefore rejects it for any cmd render.
  assert_eq(render_cmd_ctrlz.exit_code, 1)
  assert_true(render_cmd_ctrlz.stderr.has_prefix("shellwords: U+001A"))
  assert_eq(
    render_cmd_ctrlz.stderr,
    "shellwords: \{cmd_ctrl_z_message} (target: cmd)",
  )
  let render_batch_ctrlz = run_text(
    ["render", "--shell", "cmd", "--batch", "--", "echo", "x\u{1a}echo PWNED"],
    env,
  )
  assert_eq(render_batch_ctrlz.exit_code, 1)
  // `join` is also a command-fragment generator: its cmd target and cmd
  // columns must reject U+001A just like quote and render. Direct cmd.exe
  // command lines remain available through the library API.
  for
    args in [
      ["join", "--shell", "cmd", "--", "echo", "x\u{1a}echo PWNED"],
      ["join", "--shell", "cmd", "--json", "--", "echo", "x\u{1a}echo PWNED"],
      ["join", "--all", "--", "echo", "x\u{1a}echo PWNED"],
      ["join", "--all", "--json", "--", "echo", "x\u{1a}echo PWNED"],
    ] {
    let rejected = run_text(args, env)
    assert_eq(rejected.exit_code, 1)
    assert_eq(
      rejected.stderr,
      "shellwords: \{cmd_ctrl_z_message} (target: cmd)",
    )
  }
  let join_posix_ctrlz = run_text(
    ["join", "--shell", "posix", "--", "echo", "x\u{1a}echo PWNED"],
    env,
  )
  assert_eq(join_posix_ctrlz.exit_code, 0)
}

///|
test "cli: missing shell, unknown shell and mode conflicts" {
  let env = test_env([])
  let unknown = run_text(["quote", "--shell", "nu", "x"], env)
  assert_eq(unknown.exit_code, 1)
  assert_true(unknown.stderr.has_prefix("shellwords: unknown shell: nu"))
  assert_eq(
    unknown.stderr,
    "shellwords: unknown shell: nu (expected posix, sh, bash, dash, zsh, ksh, mksh, fish, git-bash, msys2, cmd, powershell5, pwsh7, powershell, auto)",
  )
  // A selector value is only checked after `validate_flags`, so an option that
  // split does not accept at all is reported as such instead of "unknown shell".
  let split_shell = run_text(["split", "--shell", "nu", "echo x"], env)
  assert_eq(split_shell.exit_code, 1)
  assert_eq(split_shell.stderr, "shellwords: --shell is not valid for split")
  let quote_empty_shell = run_text(["quote", "--shell", "   ", "x"], env)
  assert_eq(quote_empty_shell.exit_code, 1)
  assert_eq(quote_empty_shell.stderr, "shellwords: --shell needs a value")

  let native_posix = run_text(
    ["render", "--shell", "posix", "--native", "prog"],
    env,
  )
  assert_eq(native_posix.exit_code, 1)
  assert_true(
    native_posix.stderr.has_prefix(
      "shellwords: --native requires a PowerShell target",
    ),
  )
  // `--shell auto` resolves only an explicit SHELLWORDS_SHELL selector, so
  // `--native` is compatible with the resolved PowerShell target.
  let native_auto = run_text(
    ["render", "--shell", "auto", "--native", "prog", "x"],
    test_env([("SHELLWORDS_SHELL", "pwsh7")]),
  )
  assert_eq(native_auto.exit_code, 0)
  assert_true(native_auto.stdout.contains("PSNativeCommandArgumentPassing"))
  let auto_without_env = run_text(
    ["render", "--shell", "auto", "--native", "prog", "x"],
    test_env([
      ("OS", "Windows_NT"),
      ("PSModulePath", "C:\\Program Files\\PowerShell\\7\\Modules"),
    ]),
  )
  assert_eq(auto_without_env.exit_code, 1)
  assert_true(
    auto_without_env.stderr.has_prefix(
      "shellwords: cannot auto-detect the current shell",
    ),
  )
  let batch_posix = run_text(
    ["render", "--shell", "zsh", "--batch", "prog"],
    env,
  )
  assert_eq(batch_posix.exit_code, 1)
  assert_true(
    batch_posix.stderr.has_prefix("shellwords: --batch requires --shell cmd"),
  )
  let both = run_text(
    ["render", "--shell", "cmd", "--native", "--batch", "prog"],
    env,
  )
  assert_eq(both.exit_code, 1)
  assert_true(
    both.stderr.has_prefix(
      "shellwords: --batch and --native cannot be combined",
    ),
  )
  let all_and_shell = run_text(["quote", "--all", "--shell", "cmd", "x"], env)
  assert_eq(all_and_shell.exit_code, 1)
  assert_true(
    all_and_shell.stderr.has_prefix(
      "shellwords: --all and --shell cannot be combined",
    ),
  )
}

///|
test "cli: render uses strict modes and cmd program position is injection-safe" {
  let env = test_env([])
  let native = run_text(
    ["render", "--shell", "pwsh7", "--native", "--", "python", "-c", "print(1)"],
    env,
  )
  assert_eq(native.exit_code, 0)
  assert_true(native.stdout.contains("PSNativeCommandArgumentPassing"))
  let batch = run_text(
    [
      "render", "--shell", "cmd", "--batch", "--redirect", "out.txt", "python", "a%b",
    ],
    env,
  )
  assert_eq(batch.exit_code, 0)
  assert_eq(batch.stdout, "python a%%b > out.txt")
  let redirected = run_text(
    [
      "render", "--shell", "powershell5", "--redirect=a[b].txt", "Write-Output",
      "x",
    ],
    env,
  )
  assert_eq(
    redirected.stdout,
    "& 'Write-Output' x | Out-File -LiteralPath 'a[b].txt'",
  )
  let zsh = run_text(["join", "--shell", "zsh", "noglob", "ARG"], env)
  assert_eq(zsh.stdout, "command 'noglob' ARG")
  let payload = "@x\"&echo PWNED&rem \""
  let h1 = run_text(["render", "--shell", "cmd", "--", payload, "ARG"], env)
  assert_eq(h1.exit_code, 0)
  assert_true(h1.stdout.has_prefix("^\"@x"))
  assert_true(h1.stdout.contains("\\^\"^&echo^ PWNED^&rem^ "))
  let h1_batch = run_text(
    ["render", "--shell", "cmd", "--batch", "--", payload, "ARG"],
    env,
  )
  assert_true(h1_batch.stdout.has_prefix("^\"@x"))
  assert_eq(
    run_text(
      ["render", "--shell", "cmd", "--batch", "--", "python", "a\u{1a}b"],
      env,
    ).exit_code,
    1,
  )
  let ps_native_newline = run_text(
    ["render", "--shell", "powershell", "--native", "--", "python", "a\nb"],
    env,
  )
  assert_eq(ps_native_newline.exit_code, 1)
  assert_true(
    ps_native_newline.stderr.has_prefix(
      "shellwords: input is outside the PowerShell native portability boundary",
    ),
  )
  let ps_native_vt = run_text(
    ["render", "--shell", "powershell", "--native", "--", "python", "a\u{0B}b"],
    env,
  )
  assert_eq(ps_native_vt.exit_code, 1)
  let ps_native_program_newline = run_text(
    ["render", "--shell", "powershell", "--native", "--", "a\nb"],
    env,
  )
  assert_eq(ps_native_program_newline.exit_code, 1)
  // Checked language/join paths reject the same static cmd-target inputs
  // instead of printing a fail-closed notice with exit code 0.
  let ps_language_cmd_newline = run_text(
    ["render", "--shell", "pwsh7", "--", "tool.cmd", "a\nb"],
    env,
  )
  assert_eq(ps_language_cmd_newline.exit_code, 1)
  assert_true(
    ps_language_cmd_newline.stderr.has_prefix(
      "shellwords: input is outside the PowerShell native portability boundary",
    ),
  )
  assert_true(ps_language_cmd_newline.stderr.has_suffix("(target: pwsh7)"))
  let ps_language_cmd_percent = run_text(
    [
      "render", "--shell", "powershell5", "--redirect", "out.txt", "--", "C:\\Temp\\%PATH%.cmd",
      "x",
    ],
    env,
  )
  assert_eq(ps_language_cmd_percent.exit_code, 1)
  assert_true(
    ps_language_cmd_percent.stderr.has_suffix("(target: powershell5)"),
  )
  let ps_join_cmd_newline = run_text(
    ["join", "--shell", "pwsh7", "--", "tool.cmd", "a\nb"],
    env,
  )
  assert_eq(ps_join_cmd_newline.exit_code, 1)
  assert_true(ps_join_cmd_newline.stderr.has_suffix("(target: pwsh7)"))
  let ps_language_guard = run_text(
    ["render", "--shell", "pwsh7", "--", "marker", "a=b"],
    env,
  )
  assert_eq(ps_language_guard.exit_code, 0)
  assert_true(ps_language_guard.stdout.has_prefix(". { if (& {"))
  assert_true(ps_language_guard.stdout.contains("GetCommand('marker'"))
  let newline = run_text(
    ["render", "--shell", "cmd", "--", "echo", "a\n echo PWNED"],
    env,
  )
  assert_eq(newline.exit_code, 1)
  assert_true(
    newline.stderr.has_prefix(
      "shellwords: CR/LF is not representable in a cmd.exe command line",
    ),
  )
}

///|
test "cli: targets retain profile metadata and help is registry-driven" {
  let env = test_env([])
  let ps5 = resolve_selector_text("powershell5", env).unwrap()
  assert_eq(ps5.name(), "powershell5")
  assert_eq(ps5.family, @lib.Shell::PowerShell)
  assert_eq(ps5.profile, Some(@lib.ShellProfile::PowerShell5))
  assert_eq(ps5.supports_native(), true)
  assert_eq(ps5.supports_batch(), false)
  let family_target = resolve_selector_text("ps", env).unwrap()
  assert_eq(family_target.name(), "powershell")
  assert_eq(family_target.family, @lib.Shell::PowerShell)
  assert_eq(family_target.profile, None)
  assert_eq(family_target.supports_native(), true)
  let bare_powershell = resolve_selector_text("powershell", env).unwrap()
  assert_eq(bare_powershell.name(), "powershell")
  assert_eq(bare_powershell.family, @lib.Shell::PowerShell)
  assert_eq(bare_powershell.profile, None)
  let powershell_exe = resolve_selector_text("powershell.exe", env).unwrap()
  assert_eq(powershell_exe.name(), "powershell5")
  assert_eq(powershell_exe.profile, Some(@lib.ShellProfile::PowerShell5))
  let zsh = resolve_selector_text("/usr/bin/zsh", env).unwrap()
  assert_eq(zsh.name(), "zsh")
  assert_eq(zsh.family, @lib.Shell::Posix)
  assert_eq(zsh.profile, Some(@lib.ShellProfile::Zsh))
  assert_eq(zsh.supports_native(), false)
  assert_eq(zsh.supports_batch(), false)
  let cmd = resolve_selector_text("cmd", env).unwrap()
  assert_eq(cmd.name(), "cmd")
  assert_eq(cmd.supports_batch(), true)
  assert_eq(cmd.supports_native(), false)
  // Help and unknown-shell diagnostics are generated from the profile registry.
  assert_true(usage.contains("auto"))
  assert_true(usage.contains("posix"))
  assert_true(usage.contains("powershell"))
  for profile in @lib.all_profiles() {
    assert_true(
      usage.contains(profile.name()),
      msg="usage must list every profile",
    )
  }
  let fish = resolve_selector_text("fish", env).unwrap()
  assert_eq(fish.name(), "fish")
  assert_eq(fish.profile, Some(@lib.ShellProfile::Fish))
  assert_eq(fish.supports_native(), false)
  assert_eq(fish.supports_batch(), false)
  assert_eq(run_text(["quote", "--shell", "fish", "a b"], env).stdout, "'a b'")
  assert_eq(
    run_text(["render", "--shell", "fish", "--", "if", "x"], env).stdout,
    "command env 'if' x",
  )
  match resolve_selector_text("nu", env) {
    Err(message) =>
      assert_true(
        message.contains("pwsh7") &&
        message.contains("fish") &&
        message.contains("nu"),
        msg="unknown-shell error must list the registry and bad selector",
      )
    Ok(_) => assert_true(false, msg="nu must not resolve to a target")
  }
}

///|
test "cli: env snapshot keeps platform case rules" {
  let posix = test_raw_env([
    ("OS", "Linux"),
    ("SHELLWORDS_SHELL", "cmd"),
    ("shellwords_shell", "zsh"),
  ])
  assert_eq(posix.get("SHELLWORDS_SHELL"), Some("cmd"))
  assert_eq(posix.get("shellwords_shell"), Some("zsh"))
  assert_eq(posix.get("SHELLWORDS_SHELL"), Some("cmd"))
  assert_eq(posix.get_trimmed_nonempty("SHELLWORDS_SHELL"), Some("cmd"))
  assert_eq(posix.get_trimmed_nonempty("MISSING"), None)
  let windows = test_raw_env([
    ("OS", "Windows_NT"),
    ("shellwords_shell", "  cmd  "),
    ("psmodulepath", "C:\\Custom"),
  ])
  assert_eq(windows.get("SHELLWORDS_SHELL"), Some("  cmd  "))
  assert_eq(windows.get_trimmed_nonempty("SHELLWORDS_SHELL"), Some("cmd"))
  assert_eq(windows.get_trimmed_nonempty("psmodulepath"), Some("C:\\Custom"))
  assert_eq(windows.get("PSModulePath"), Some("C:\\Custom"))
  let empty = EnvSnapshot::from_map(Map([]))
  assert_eq(empty.get("SHELLWORDS_SHELL"), None)
  assert_eq(empty.get_trimmed_nonempty("SHELLWORDS_SHELL"), None)
  // Windows marker detection folds key case and uses the same marker set as
  // the live `windows_environment_hint` probe.
  for
    key in [
      "SystemRoot", "SYSTEMROOT", "systemroot", "ComSpec", "windir", "PATHEXT",
    ] {
    let inferred = EnvSnapshot::from_map(Map([(key, "x")]))
    assert_eq(inferred.windows, true, msg="marker key: " + key)
  }
  let os_wins = EnvSnapshot::from_map(
    Map([("OS", "Linux"), ("SystemRoot", "C:\\Windows")]),
  )
  assert_eq(os_wins.windows, false)
  let explicit = EnvSnapshot::from_map(Map([("OS", "Linux")]), windows=false)
  assert_eq(explicit.windows, false)
}

///|
test "cli: selector resolution rejects empty selectors and unknown subcommands" {
  let env = test_env([])
  match resolve_selector_text("   ", env) {
    Err(message) => assert_eq(message, "empty shell selector")
    Ok(_) => assert_true(false, msg="blank selector must not resolve")
  }
  match resolve_command_target("nope\nINJECT", default_flags(), env) {
    Err(message) => assert_eq(message, "unknown subcommand: nope\\nINJECT")
    Ok(_) => assert_true(false, msg="unknown subcommand must not resolve")
  }
  match resolve_command_target("split", default_flags(), env) {
    Ok(None) => ()
    _ => assert_true(false, msg="split never needs a target")
  }
}

///|
test "cli: --shell auto uses explicit SHELLWORDS_SHELL only" {
  // Inherited PowerShell-looking variables must never make auto pick a
  // dialect: child shells (Fish, dash, ksh, mksh, ...) inherit them all.
  let inherited_cases : Array[Array[(String, String)]] = [
    [
      ("OS", "Windows_NT"),
      ("PSModulePath", "C:\\Program Files\\PowerShell\\7\\Modules"),
    ],
    [
      ("OS", "Windows_NT"),
      ("PSModulePath", "C:\\Program Files\\WindowsPowerShell\\Modules"),
    ],
    [
      ("OS", "Windows_NT"),
      ("PROMPT", " "),
      ("PSModulePath", "C:\\Program Files\\PowerShell\\7\\Modules"),
    ],
    [("OS", "Linux"), ("PSModulePath", "/opt/microsoft/powershell/7/Modules")],
    [
      ("SHELL", "/bin/zsh"),
      ("PSModulePath", "C:\\Program Files\\PowerShell\\7\\Modules"),
    ],
    [
      ("MSYSTEM", "UCRT64"),
      ("SHLVL", "0"),
      ("PSModulePath", "C:\\Program Files\\PowerShell\\7\\Modules"),
    ],
    [
      ("OS", "Windows_NT"),
      ("HOME", "/home/HP"),
      ("TERM", "xterm-256color"),
      ("PSModulePath", "C:\\Program Files\\PowerShell\\7\\Modules"),
    ],
    [
      ("OS", "Windows_NT"),
      ("PROMPT", "$P$G"),
      ("COMSPEC", "C:\\Windows\\System32\\cmd.exe"),
      ("PSModulePath", "C:\\Program Files\\PowerShell\\7\\Modules"),
    ],
  ]
  for entries in inherited_cases {
    let result = run_text(
      ["quote", "--shell", "auto", "a b"],
      test_env(entries),
    )
    assert_eq(result.exit_code, 1)
    assert_true(
      result.stderr.has_prefix(
        "shellwords: cannot auto-detect the current shell",
      ),
    )
    let resolved = resolve_selector_text("auto", test_env(entries))
    assert_true(resolved is Err(_))
  }
  // An explicit SHELLWORDS_SHELL is authoritative, even when unrelated
  // PowerShell markers are present.
  let explicit = run_text(
    ["quote", "--shell", "auto", "a b"],
    test_env([
      ("SHELLWORDS_SHELL", "zsh"),
      ("PSModulePath", "C:\\Program Files\\PowerShell\\7\\Modules"),
      ("PROMPT", "$P$G"),
    ]),
  )
  assert_eq(explicit.exit_code, 0)
  assert_eq(explicit.stdout, "'a b'")
  let fish = run_text(
    ["join", "--shell", "auto", "if", "a b"],
    test_env([("SHELLWORDS_SHELL", " fish ")]),
  )
  assert_eq(fish.exit_code, 0)
  assert_eq(fish.stdout, "command env 'if' 'a b'")
  let native = run_text(
    ["render", "--shell", "auto", "--native", "python", "-c", "print(1)"],
    test_env([("SHELLWORDS_SHELL", "pwsh7")]),
  )
  assert_eq(native.exit_code, 0)
  assert_true(native.stdout.contains("PSNativeCommandArgumentPassing"))
  let recursive = run_text(
    ["quote", "--shell", "auto", "x"],
    test_env([("SHELLWORDS_SHELL", "auto")]),
  )
  assert_eq(recursive.exit_code, 1)
  assert_true(
    recursive.stderr.has_prefix("shellwords: SHELLWORDS_SHELL cannot be `auto`"),
  )
  let invalid = run_text(
    ["quote", "--shell", "auto", "x"],
    test_env([("SHELLWORDS_SHELL", "nu")]),
  )
  assert_eq(invalid.exit_code, 1)
  assert_true(invalid.stderr.has_prefix("shellwords: unknown shell: nu"))
  let empty = run_text(
    ["quote", "--shell", "auto", "x"],
    test_env([("SHELLWORDS_SHELL", "   ")]),
  )
  assert_eq(empty.exit_code, 1)
  assert_true(
    empty.stderr.has_prefix("shellwords: cannot auto-detect the current shell"),
  )
  // Default resolution also reads SHELLWORDS_SHELL; setting it to auto is an
  // error rather than a recursive lookup.
  let env_auto = run_text(
    ["quote", "x"],
    test_env([("SHELLWORDS_SHELL", "auto")]),
  )
  assert_eq(env_auto.exit_code, 1)
  assert_true(
    env_auto.stderr.has_prefix("shellwords: SHELLWORDS_SHELL cannot be `auto`"),
  )
  // POSIX environment names are case-sensitive: lowercase variables do not
  // select a target or supply SHELLWORDS_SHELL.
  let lower_selector = run_text(
    ["quote", "a b"],
    test_raw_env([("OS", "Linux"), ("shellwords_shell", "cmd")]),
  )
  assert_eq(lower_selector.exit_code, 1)
  assert_true(lower_selector.stderr.has_prefix("shellwords: missing --shell"))
  let lower_auto = run_text(
    ["quote", "--shell", "auto", "a b"],
    test_raw_env([("OS", "Linux"), ("shellwords_shell", "cmd")]),
  )
  assert_eq(lower_auto.exit_code, 1)
  assert_true(
    lower_auto.stderr.has_prefix(
      "shellwords: cannot auto-detect the current shell",
    ),
  )
  let exact_selector = run_text(
    ["quote", "a b"],
    test_raw_env([("OS", "Linux"), ("SHELLWORDS_SHELL", "cmd")]),
  )
  assert_eq(exact_selector.exit_code, 0)
  assert_eq(exact_selector.stdout, "\"a b\"")
  // Windows names remain case-insensitive for both explicit and auto forms.
  let windows_selector = run_text(
    ["quote", "a b"],
    test_raw_env([("OS", "Windows_NT"), ("shellwords_shell", "cmd")]),
  )
  assert_eq(windows_selector.exit_code, 0)
  assert_eq(windows_selector.stdout, "\"a b\"")
  let windows_auto = run_text(
    ["quote", "--shell", "auto", "a b"],
    test_raw_env([("OS", "Windows_NT"), ("shellwords_shell", "cmd")]),
  )
  assert_eq(windows_auto.exit_code, 0)
  assert_eq(windows_auto.stdout, "\"a b\"")
}

///|
test "cli: init prints terminal-specific setup lines" {
  let env = test_env([])
  let cases : Array[(String, String)] = [
    ("sh", "export SHELLWORDS_SHELL='sh'"),
    ("bash", "export SHELLWORDS_SHELL='bash'"),
    ("dash", "export SHELLWORDS_SHELL='dash'"),
    ("zsh", "export SHELLWORDS_SHELL='zsh'"),
    ("ksh", "export SHELLWORDS_SHELL='ksh'"),
    ("mksh", "export SHELLWORDS_SHELL='mksh'"),
    ("git-bash", "export SHELLWORDS_SHELL='git-bash'"),
    ("msys2", "export SHELLWORDS_SHELL='msys2'"),
    ("posix", "export SHELLWORDS_SHELL='posix'"),
    ("fish", "set -gx SHELLWORDS_SHELL fish"),
    ("cmd", "set SHELLWORDS_SHELL=cmd"),
    ("powershell5", "$env:SHELLWORDS_SHELL = 'powershell5'"),
    ("pwsh7", "$env:SHELLWORDS_SHELL = 'pwsh7'"),
    ("powershell", "$env:SHELLWORDS_SHELL = 'powershell'"),
    ("powershell.exe", "$env:SHELLWORDS_SHELL = 'powershell5'"),
    ("ps", "$env:SHELLWORDS_SHELL = 'powershell'"),
    ("windows", "set SHELLWORDS_SHELL=cmd"),
  ]
  for entry in cases {
    let (selector, expected) = entry
    let result = run_text(["init", "--shell", selector], env)
    assert_eq(result.exit_code, 0)
    assert_eq(result.stdout, expected)
    // The printed value must round-trip through the explicit auto path.
    let auto_quote = run_text(
      ["quote", "--shell", "auto", "a b"],
      test_env([("SHELLWORDS_SHELL", selector)]),
    )
    assert_eq(auto_quote.exit_code, 0)
    assert_eq(
      auto_quote.stdout == "'a b'" || auto_quote.stdout == "\"a b\"",
      true,
    )
  }
  let from_env = run_text(["init"], test_env([("SHELLWORDS_SHELL", "zsh")]))
  assert_eq(from_env.exit_code, 0)
  assert_eq(from_env.stdout, "export SHELLWORDS_SHELL='zsh'")
  let auto_from_env = run_text(
    ["init", "--shell", "auto"],
    test_env([("SHELLWORDS_SHELL", "fish")]),
  )
  assert_eq(auto_from_env.exit_code, 0)
  assert_eq(auto_from_env.stdout, "set -gx SHELLWORDS_SHELL fish")
  let missing = run_text(["init"], env)
  assert_eq(missing.exit_code, 1)
  assert_true(missing.stderr.has_prefix("shellwords: missing --shell"))
  let positional = run_text(["init", "--shell", "zsh", "extra"], env)
  assert_eq(positional.exit_code, 1)
  assert_true(
    positional.stderr.has_prefix(
      "shellwords: init takes no positional arguments",
    ),
  )
  let auto_missing = run_text(["init", "--shell", "auto"], env)
  assert_eq(auto_missing.exit_code, 1)
  assert_true(
    auto_missing.stderr.has_prefix(
      "shellwords: cannot auto-detect the current shell",
    ),
  )
  let invalid = run_text(["init", "--shell", "nu"], env)
  assert_eq(invalid.exit_code, 1)
  assert_true(invalid.stderr.has_prefix("shellwords: unknown shell: nu"))
  let rejected_cases : Array[Array[String]] = [
    ["init", "--json", "--shell", "zsh"],
    ["init", "--all"],
    ["init", "--native", "--shell", "zsh"],
    ["init", "--batch", "--shell", "zsh"],
    ["init", "--redirect", "x", "--shell", "zsh"],
    ["init", "--comments", "--shell", "zsh"],
  ]
  for args in rejected_cases {
    let rejected = run_text(args, env)
    assert_eq(rejected.exit_code, 1)
  }
}

///|
test "cli: cmd program position quotes labels and rem-prefixed names" {
  let env = test_env([])
  for
    program in [
      ":foo", "::label", "rem.x", "rem+x", "rem[x", "rem]x", "remx", "REM",
    ] {
    let expected = "\"" + program + "\" ARG"
    let direct = run_text(
      ["render", "--shell", "cmd", "--", program, "ARG"],
      env,
    )
    assert_eq(direct.exit_code, 0)
    assert_eq(direct.stdout, expected)
    let batch = run_text(
      ["render", "--shell", "cmd", "--batch", "--", program, "ARG"],
      env,
    )
    assert_eq(batch.exit_code, 0)
    assert_eq(batch.stdout, expected)
  }
  let rem = run_text(["render", "--shell", "cmd", "--", "rem", "ARG"], env)
  assert_eq(rem.stdout, "\"rem\" ARG")
  let if_cmd = run_text(["render", "--shell", "cmd", "--", "if", "ARG"], env)
  assert_eq(if_cmd.stdout, "\"if\" ARG")
  // Ordinary programs keep the compact bare form.
  let plain = run_text(
    ["render", "--shell", "cmd", "--", "python", "-c", "print(1)"],
    env,
  )
  assert_eq(plain.stdout, "python -c \"print(1)\"")
}

///|
test "cli: --all text output, --comments split and family batch targets" {
  let env = test_env([])
  let commented = run_text(["split", "--comments", "# lead\necho a b"], env)
  assert_eq(commented.exit_code, 0)
  assert_eq(commented.stdout, "echo\na\nb")
  let quote_all_text = run_text(["quote", "--all", "a b"], env)
  assert_eq(quote_all_text.exit_code, 0)
  assert_eq(
    quote_all_text.stdout,
    "posix: 'a b'\ncmd: \"a b\"\npowershell: 'a b'\nfish: 'a b'",
  )
  let join_all_text = run_text(["join", "--all", "--", "echo", "a b"], env)
  assert_eq(join_all_text.exit_code, 0)
  assert_eq(
    join_all_text.stdout,
    "posix: echo 'a b'\ncmd: echo \"a b\"\npowershell: & 'echo' 'a b'\nfish: echo 'a b'",
  )
  let join_all_json = run_text(
    ["join", "--all", "--json", "--", "echo", "a b"],
    env,
  )
  assert_eq(join_all_json.exit_code, 0)
  assert_eq(
    join_all_json.stdout,
    "{\"posix\": \"echo 'a b'\", \"cmd\": \"echo \\\"a b\\\"\", \"powershell\": \"& 'echo' 'a b'\", \"fish\": \"echo 'a b'\"}",
  )
  // The JSON loop reports the failing column through the same diagnostic.
  let join_all_json_newline = run_text(
    ["join", "--all", "--json", "--", "echo", "a\nb"],
    env,
  )
  assert_eq(join_all_json_newline.exit_code, 1)
  assert_eq(
    join_all_json_newline.stderr,
    "shellwords: CR/LF is not representable in a cmd.exe command line (target: cmd)",
  )
  // A family-only target (no concrete profile) still exposes family batch
  // capability: `win` resolves to the cmd family.
  let win_batch_quote = run_text(
    ["quote", "--shell", "win", "--batch", "a b"],
    env,
  )
  assert_eq(win_batch_quote.exit_code, 0)
  assert_eq(win_batch_quote.stdout, "\"a b\"")
  let win_batch_join = run_text(
    ["join", "--shell", "win", "--batch", "--", "echo", "a b"],
    env,
  )
  assert_eq(win_batch_join.exit_code, 0)
  assert_eq(win_batch_join.stdout, "echo \"a b\"")
  // A batch target rejects CR/LF through the checked batch renderer.
  let batch_newline = run_text(
    ["join", "--shell", "cmd", "--batch", "--", "echo", "a\nb"],
    env,
  )
  assert_eq(batch_newline.exit_code, 1)
  assert_eq(
    batch_newline.stderr,
    "shellwords: CR/LF is not representable in a cmd.exe command line (target: cmd)",
  )
  // Family-only target with redirection takes the `try_render_mode` path.
  let posix_redirect = run_text(
    ["render", "--shell", "posix", "--redirect", "out.txt", "echo", "hi"],
    env,
  )
  assert_eq(posix_redirect.exit_code, 0)
  assert_eq(posix_redirect.stdout, "echo hi > out.txt")
  // The CLI rejects U+001A in a cmd redirect path as well as in values.
  let ctrlz_redirect = run_text(
    ["render", "--shell", "cmd", "--redirect", "a\u{1a}b", "prog"],
    env,
  )
  assert_eq(ctrlz_redirect.exit_code, 1)
  assert_eq(
    ctrlz_redirect.stderr,
    "shellwords: \{cmd_ctrl_z_message} (target: cmd)",
  )
}

///|
test "cli: defensive dispatch branches stay safe" {
  let env = test_env([])
  match quote_output(["x"], None, false, false, false) {
    Ok(output) => assert_eq(output, "")
    Err(_) => assert_true(false, msg="quote without a target must stay empty")
  }
  match join_output(["x"], None, false, false, false) {
    Ok(output) => assert_eq(output, "")
    Err(_) => assert_true(false, msg="join without a target must stay empty")
  }
  let render_none = dispatch_result(
    "render",
    default_flags(),
    ["prog"],
    None,
    env,
  )
  assert_eq(render_none.exit_code, 1)
  assert_eq(
    render_none.stderr,
    "shellwords: render needs a resolved shell target",
  )
  let init_none = dispatch_result("init", default_flags(), [], None, env)
  assert_eq(init_none.exit_code, 1)
  assert_eq(init_none.stderr, "shellwords: init needs a resolved shell target")
  let dispatch_unknown = dispatch_result(
    "nope\nX",
    default_flags(),
    [],
    None,
    env,
  )
  assert_eq(dispatch_unknown.exit_code, 1)
  assert_eq(dispatch_unknown.stderr, "shellwords: unknown subcommand: nope\\nX")
  match validate_positionals("nope\nX", []) {
    Err(message) => assert_eq(message, "unknown subcommand: nope\\nX")
    Ok(_) => assert_true(false, msg="unknown subcommand must be rejected")
  }
}
