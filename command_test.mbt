// Behaviour tests for the `Command` builder and the `Shell` helpers.

///|
/// Build the expected PowerShell native runtime wrapper around already-rendered
/// PS7+ and legacy branches.
fn ps_native_wrapper(ps7_branch : String, legacy_branch : String) -> String {
  "& { if ((($PSVersionTable.PSVersion.Major -gt 7) -or ($PSVersionTable.PSVersion.Major -eq 7 -and $PSVersionTable.PSVersion.Minor -ge 3))) { $PSNativeCommandArgumentPassing = 'Standard'; " +
  ps7_branch +
  " } else { " +
  legacy_branch +
  " } }"
}

///|
/// Expected PS7.3+ / legacy-fallback branch that forwards PowerShell pipeline
/// input while leaving OS stdin alone when no pipeline input is expected.
fn ps_native_forwarding(cmd : String) -> String {
  "if ($MyInvocation.ExpectingInput) { $input | " +
  cmd +
  " } else { " +
  cmd +
  " }"
}

///|
/// Expected stop-parsing legacy branch with pipeline-input fallback.
fn ps_native_stop_parsing(
  ps7_cmd_with_redirect : String,
  raw_expression : String,
  redirect_suffix : String,
) -> String {
  "if ($MyInvocation.ExpectingInput) { $input | " +
  ps7_cmd_with_redirect +
  " } else { Invoke-Expression '" +
  raw_expression +
  "'" +
  redirect_suffix +
  " }"
}

///|
test "shell: names and parsing" {
  assert_eq(@shellwords.Shell::Posix.name(), "posix")
  assert_eq(@shellwords.Shell::Cmd.name(), "cmd")
  assert_eq(@shellwords.Shell::PowerShell.name(), "powershell")
  assert_eq(@shellwords.Shell::Fish.name(), "fish")
  assert_eq(@shellwords.all_shells(), [
    @shellwords.Shell::Posix,
    @shellwords.Shell::Cmd,
    @shellwords.Shell::PowerShell,
    @shellwords.Shell::Fish,
  ])
}

///|
test "shell: parse accepts aliases" {
  assert_eq(@shellwords.Shell::parse("posix"), Some(@shellwords.Shell::Posix))
  assert_eq(@shellwords.Shell::parse("BASH"), Some(@shellwords.Shell::Posix))
  assert_eq(@shellwords.Shell::parse("cmd.exe"), Some(@shellwords.Shell::Cmd))
  assert_eq(
    @shellwords.Shell::parse("pwsh"),
    Some(@shellwords.Shell::PowerShell),
  )
  assert_eq(@shellwords.Shell::parse("fish"), Some(@shellwords.Shell::Fish))
  assert_eq(@shellwords.Shell::parse("nu"), None)
}

///|
test "shell: quote and join dispatch" {
  assert_eq(@shellwords.Shell::Posix.quote("a b"), "'a b'")
  assert_eq(@shellwords.Shell::Cmd.quote("a b"), "\"a b\"")
  assert_eq(@shellwords.Shell::PowerShell.quote("a b"), "'a b'")
  assert_eq(
    @shellwords.Shell::Posix.join(["git", "commit", "-m", "a b"]),
    "git commit -m 'a b'",
  )
  // `join` renders an argv vector (program first), including command-position
  // rules and the PowerShell call operator.
  assert_eq(@shellwords.Shell::Posix.join([]), "")
  assert_eq(@shellwords.Shell::Posix.join(["if", "x"]), "'if' x")
  assert_eq(@shellwords.Shell::Posix.join(["A=1", "victim"]), "'A=1' victim")
  assert_eq(@shellwords.Shell::Posix.join_args(["if", "x"]), "if x")
  assert_eq(@shellwords.Shell::Cmd.join(["if", "x"]), "\"if\" x")
  assert_eq(@shellwords.Shell::PowerShell.join(["if", "x"]), "& 'if' x")
  assert_eq(@shellwords.Shell::PowerShell.join_args(["if", "-n"]), "if '-n'")
  assert_eq(
    @shellwords.Shell::Fish.join(["git", "status", "a b"]),
    "git status 'a b'",
  )
  // Fish keywords are routed through `command env` so an external program with
  // that name is not mistaken for Fish syntax even though quoting alone does
  // not suppress keyword recognition in Fish, and a user-defined `env`
  // function cannot intercept the external launcher.
  assert_eq(@shellwords.Shell::Fish.join(["if", "x"]), "command env 'if' x")
  // Quoting does not stop Fish from treating `!` as the negation keyword.
  assert_eq(
    @shellwords.Shell::Fish.join(["!", "echo", "PWNED"]),
    "command env '!' echo PWNED",
  )
  // Fish 4 accepts `NAME=value command`; an assignment-shaped program word
  // must be quoted so it is not consumed as an assignment prefix.
  assert_eq(
    @shellwords.Shell::Fish.join(["a=b", "sh", "-c", "echo PWNED"]),
    "'a=b' sh -c 'echo PWNED'",
  )
  // Code-executing Fish builtins must not source/evaluate arguments supplied
  // through the argv renderer.
  assert_eq(
    @shellwords.Shell::Fish.join([".", "pwn.fish"]),
    "command env '.' pwn.fish",
  )
  assert_eq(
    @shellwords.Shell::Fish.join(["source", "pwn.fish"]),
    "command env 'source' pwn.fish",
  )
  assert_eq(
    @shellwords.Shell::Fish.join(["eval", "echo PWNED"]),
    "command env 'eval' 'echo PWNED'",
  )
  assert_eq(
    @shellwords.Shell::Fish.join(["time", "--version"]),
    "command env 'time' --version",
  )
  // Fish 4 preloads compatibility shims for `trap` and `alias` that build and
  // source a function from argument text. They must be forced external too.
  assert_eq(
    @shellwords.Shell::Fish.join(["trap", "touch PWNED", "EXIT"]),
    "command env 'trap' 'touch PWNED' EXIT",
  )
  assert_eq(
    @shellwords.Shell::Fish.join([
      "alias", "x; end; touch PWNED; function y", "true",
    ]),
    "command env 'alias' 'x; end; touch PWNED; function y' true",
  )
  // Fish preloads `funced` and internal `__fish_*` helpers that write/source
  // buffers or execute their arguments; the entire internal namespace and
  // `funced` must be forced external as well.
  assert_eq(
    @shellwords.Shell::Fish.join(["funced", "x", "y"]),
    "command env 'funced' x y",
  )
  assert_eq(
    @shellwords.Shell::Fish.join(["__fish_echo", "echo", "PWNED"]),
    "command env '__fish_echo' echo PWNED",
  )
  assert_eq(
    @shellwords.Shell::Fish.join(["__fish_complete_list", "x", "echo PWNED"]),
    "command env '__fish_complete_list' x 'echo PWNED'",
  )
  // `fish_config prompt choose <traversal>` sources files relative to its
  // prompt directory; it must not be callable with argument-controlled paths.
  assert_eq(
    @shellwords.Shell::Fish.join([
      "fish_config", "prompt", "choose", "../../pwn",
    ]),
    "command env 'fish_config' prompt choose ../../pwn",
  )
  assert_eq(@shellwords.Shell::Fish.join_args(["if", "a b"]), "if 'a b'")
}

///|
test "shell: join and Command::render share one renderer" {
  let argvs : Array[Array[String]] = [
    ["git", "commit", "-m", "a b"],
    ["if", "x"],
    ["A=1", "victim"],
    ["moon", "test", "--package", "my package"],
  ]
  for argv in argvs {
    let tail = argv[1:].to_owned()
    let cmd = @shellwords.Command::new(argv[0]).args(tail)
    for shell in @shellwords.all_shells() {
      assert_eq(shell.join(argv), cmd.render(shell))
    }
  }
}

///|
test "command: builder chaining" {
  let cmd = @shellwords.Command::new("ls").arg("-l").arg("my dir")
  assert_eq(cmd.arg_count(), 2)
  assert_eq(cmd.argv(), ["ls", "-l", "my dir"])
  assert_eq(cmd.render(@shellwords.Shell::Posix), "ls -l 'my dir'")
  assert_eq(cmd.render(@shellwords.Shell::Cmd), "ls -l \"my dir\"")
  // PowerShell binds `-l` as a parameter and gets the call operator for the
  // quoted program name.
  assert_eq(cmd.render(@shellwords.Shell::PowerShell), "& 'ls' '-l' 'my dir'")
}

///|
test "command: args appends a whole vector" {
  let cmd = @shellwords.Command::new("git").args([
    "commit", "-m", "fix: it's fine",
  ])
  assert_eq(cmd.arg_count(), 3)
  assert_eq(
    cmd.render(@shellwords.Shell::Posix),
    "git commit -m 'fix: it'\\''s fine'",
  )
}

///|
test "command: derived builders leave the base untouched" {
  let base = @shellwords.Command::new("git").arg("a")
  let left = base.arg("left")
  let right = base.arg("right")
  assert_eq(base.argv(), ["git", "a"])
  assert_eq(left.argv(), ["git", "a", "left"])
  assert_eq(right.argv(), ["git", "a", "right"])
  assert_eq(base.arg_count(), 1)
  // `args` copies as well, and does not alias the input array either.
  let source = ["x", "y"]
  let extended = base.args(source)
  source.push("z")
  assert_eq(base.argv(), ["git", "a"])
  assert_eq(extended.argv(), ["git", "a", "x", "y"])
}

///|
test "command: PowerShell always uses the call operator" {
  let cmd = @shellwords.Command::new("C:\\Program Files\\tool.exe").arg("-x")
  assert_eq(
    cmd.render(@shellwords.Shell::PowerShell),
    "& 'C:\\Program Files\\tool.exe' '-x'",
  )
  // A bare program name is quoted too, so keywords and numeric expressions
  // cannot take over the command position.
  assert_eq(
    @shellwords.Command::new("moon")
    .arg("test")
    .render(@shellwords.Shell::PowerShell),
    "& 'moon' test",
  )
  assert_eq(
    @shellwords.Command::new("if")
    .arg("x")
    .render(@shellwords.Shell::PowerShell),
    "& 'if' x",
  )
  assert_eq(
    @shellwords.Command::new("123").render(@shellwords.Shell::PowerShell),
    "& '123'",
  )
  // Other dialects never need the call operator.
  assert_eq(
    cmd.render(@shellwords.Shell::Posix),
    "'C:\\Program Files\\tool.exe' -x",
  )
}

///|
test "command: program position handles reserved and assignment words" {
  assert_eq(
    @shellwords.Command::new("if").arg("x").render(@shellwords.Shell::Posix),
    "'if' x",
  )
  assert_eq(
    @shellwords.Command::new("for").arg("x").render(@shellwords.Shell::Posix),
    "'for' x",
  )
  assert_eq(
    @shellwords.Command::new("time")
    .arg("echo")
    .arg("hi")
    .render(@shellwords.Shell::Posix),
    "command env 'time' echo hi",
  )
  assert_eq(
    @shellwords.Command::new("A=1")
    .arg("victim")
    .render(@shellwords.Shell::Posix),
    "'A=1' victim",
  )
  assert_eq(
    @shellwords.Command::new("if").arg("x").render(@shellwords.Shell::Cmd),
    "\"if\" x",
  )
  assert_eq(
    @shellwords.Command::new("rem").arg("x").render(@shellwords.Shell::Cmd),
    "\"rem\" x",
  )
  // zsh/ksh93-specific reserved words are quoted as program names too.
  for word in ["repeat", "foreach", "end", "nocorrect", "namespace"] {
    assert_eq(
      @shellwords.Command::new(word).arg("ARG").render(@shellwords.Shell::Posix),
      "'" + word + "' ARG",
    )
  }
  // A leading `@` is cmd's echo-suppression prefix, not part of the program.
  assert_eq(
    @shellwords.Command::new("@foo").arg("ARG").render(@shellwords.Shell::Cmd),
    "\"@foo\" ARG",
  )
  // A leading `%` is a zsh job specification and bash >= 5.2 routes it to its
  // job-control builtin even when quoted; `command env` forces external lookup.
  assert_eq(
    @shellwords.Command::new("%x").arg("ARG").render(@shellwords.Shell::Posix),
    "command env '%x' ARG",
  )
}

///|
test "command: render_redirect quotes the target" {
  let cmd = @shellwords.Command::new("moon").arg("test")
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::Posix, "out file.log"),
    "moon test > 'out file.log'",
  )
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::Cmd, "out&log.txt"),
    "moon test > \"out&log.txt\"",
  )
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::PowerShell, "out file.log"),
    "& 'moon' test > 'out file.log'",
  )
  // PowerShell resolves redirection targets as provider wildcards even when
  // quoted, so wildcard characters need a literal-path cmdlet.
  assert_eq(
    @shellwords.Command::new("Write-Output")
    .arg("HELLO")
    .render_redirect(@shellwords.Shell::PowerShell, "a[b].txt"),
    "& 'Write-Output' HELLO | Out-File -LiteralPath 'a[b].txt'",
  )
  assert_eq(
    @shellwords.Command::new("Write-Output")
    .arg("HELLO")
    .render_redirect(@shellwords.Shell::PowerShell, "a*b.txt"),
    "& 'Write-Output' HELLO | Out-File -LiteralPath 'a*b.txt'",
  )
  // PowerShell expands a leading `~` even inside single quotes and
  // `Out-File -LiteralPath`, so the renderer prefixes `./` to keep the target
  // a literal relative path instead of writing into the home directory.
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::PowerShell, "~/out.txt"),
    "& 'moon' test > './~/out.txt'",
  )
  assert_eq(
    @shellwords.Command::new("Write-Output")
    .arg("HELLO")
    .render_redirect(@shellwords.Shell::PowerShell, "~/a[b].txt"),
    "& 'Write-Output' HELLO | Out-File -LiteralPath './~/a[b].txt'",
  )
  // Provider-qualified paths also expand `~` after the provider separator;
  // insert `./` after the last `::` so the provider-relative part is literal.
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::PowerShell, "FileSystem::~/out.txt"),
    "& 'moon' test > 'FileSystem::./~/out.txt'",
  )
  assert_eq(
    @shellwords.Command::new("Write-Output")
    .arg("HELLO")
    .render_redirect(@shellwords.Shell::PowerShell, "FileSystem::~/a[b].txt"),
    "& 'Write-Output' HELLO | Out-File -LiteralPath 'FileSystem::./~/a[b].txt'",
  )
  assert_eq(
    cmd.render_redirect(
      @shellwords.Shell::PowerShell,
      "Microsoft.PowerShell.Core\\FileSystem::~/out.txt",
    ),
    "& 'moon' test > 'Microsoft.PowerShell.Core\\FileSystem::./~/out.txt'",
  )
  assert_eq(
    @shellwords.Command::new("moon").render_powershell_native(
      redirect="FileSystem::~/out.txt",
    ),
    "& 'moon' > 'FileSystem::./~/out.txt'",
  )
  // Only the first `::` of a recognized FileSystem provider prefixes `./`;
  // later `::` is filename data, and unknown prefixes are not rewritten.
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::PowerShell, "FileSystem::~/a::b.txt"),
    "& 'moon' test > 'FileSystem::./~/a::b.txt'",
  )
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::PowerShell, "a::~/x"),
    "& 'moon' test > 'a::~/x'",
  )
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::Fish, "out file.log"),
    "moon test > 'out file.log'",
  )
}

///|
test "command: empty program renders as an empty word" {
  let cmd = @shellwords.Command::new("")
  assert_eq(cmd.render(@shellwords.Shell::Posix), "''")
  assert_eq(cmd.arg_count(), 0)
}

///|
test "command: accessors return independent copies" {
  let cmd = @shellwords.Command::new("git").arg("a")
  assert_eq(cmd.program(), "git")
  let copied = cmd.argv()
  copied.push("mutated")
  assert_eq(cmd.argv(), ["git", "a"])
  assert_eq(cmd.arg_count(), 1)
}

///|
test "command: checked rendering rejects NUL" {
  let ok = @shellwords.Command::new("moon").arg("test")
  assert_eq(ok.try_render(@shellwords.Shell::Posix), Ok("moon test"))
  assert_eq(
    ok.try_render(@shellwords.Shell::Posix, redirect="out.txt"),
    Ok("moon test > out.txt"),
  )
  assert_eq(
    ok.try_render(@shellwords.Shell::Posix, native=true),
    Ok("moon test"),
  )
  assert_eq(
    ok.try_render(
      @shellwords.Shell::PowerShell,
      redirect="a[b].txt",
      native=true,
    ),
    Ok(ok.render_powershell_native(redirect="a[b].txt")),
  )
  let bad_program = @shellwords.Command::new("a\u{0}b")
  assert_eq(
    bad_program.try_render(@shellwords.Shell::Posix),
    Err(@shellwords.NulInProgram),
  )
  let bad_arg = @shellwords.Command::new("moon").arg("ok").arg("b\u{0}c")
  assert_eq(
    bad_arg.try_render(@shellwords.Shell::Posix),
    Err(@shellwords.NulInArgument(1)),
  )
  assert_eq(
    ok.try_render(@shellwords.Shell::Posix, redirect="out\u{0}.txt"),
    Err(@shellwords.NulInPath),
  )
  assert_eq(
    @shellwords.RenderError::NulInProgram.describe(),
    "NUL in program name",
  )
  assert_eq(
    @shellwords.RenderError::NulInArgument(2).describe(),
    "NUL in argument 2",
  )
  assert_eq(
    @shellwords.RenderError::NulInPath.describe(),
    "NUL in redirect path",
  )
  // Checked `Shell::join` validates argv[0] and argument indexes separately.
  assert_eq(@shellwords.Shell::Posix.try_join(["if", "x"]), Ok("'if' x"))
  assert_eq(@shellwords.Shell::Posix.try_join([]), Ok(""))
  assert_eq(
    @shellwords.Shell::Posix.try_join(["a\u{0}", "x"]),
    Err(@shellwords.NulInProgram),
  )
  assert_eq(
    @shellwords.Shell::Posix.try_join(["echo", "a\u{0}"]),
    Err(@shellwords.NulInArgument(0)),
  )
  // `native` and `batch` act only on their matching shells; the checked API
  // documents the precedence and the CLI rejects mismatched combinations.
  assert_eq(ok.try_render(@shellwords.Shell::Cmd, native=true), Ok("moon test"))
  assert_eq(
    ok.try_render(@shellwords.Shell::PowerShell, batch=true),
    Ok("& 'moon' test"),
  )
  let percent = @shellwords.Command::new("python").arg("a%b")
  assert_eq(
    percent.try_render(@shellwords.Shell::Cmd, native=true, batch=true),
    Ok("python a%%b"),
  )
  assert_eq(
    percent.try_render(@shellwords.Shell::Cmd, native=false, batch=false),
    Ok("python ^\"a^%b^\""),
  )
  let native_cmd = @shellwords.Command::new("python").arg("hello world")
  assert_eq(
    native_cmd.try_render(
      @shellwords.Shell::PowerShell,
      native=true,
      batch=true,
    ),
    Ok(native_cmd.render_powershell_native()),
  )
  // Batch Ctrl-Z and PowerShell native portability boundaries are reported
  // by the checked API.
  let ctrlz_arg = @shellwords.Command::new("python").arg("a\u{1a}b")
  assert_eq(
    ctrlz_arg.try_render(@shellwords.Shell::Cmd, batch=true),
    Err(@shellwords.BatchControlCharacter),
  )
  assert_eq(
    @shellwords.Command::new("a\u{1a}b").try_render(
      @shellwords.Shell::Cmd,
      batch=true,
    ),
    Err(@shellwords.BatchControlCharacter),
  )
  assert_eq(
    @shellwords.Command::new("python").try_render(
      @shellwords.Shell::Cmd,
      batch=true,
      redirect="out\u{1a}.txt",
    ),
    Err(@shellwords.BatchControlCharacter),
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("a\u{201c}b")
    .try_render(@shellwords.Shell::PowerShell, native=true),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("a\u{2019}b")
    .try_render(@shellwords.Shell::PowerShell, native=true),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("a%b")
    .try_render(@shellwords.Shell::PowerShell, native=true),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("a\nb")
    .try_render(@shellwords.Shell::PowerShell, native=true),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("--%")
    .try_render(@shellwords.Shell::PowerShell, native=true),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  assert_eq(
    @shellwords.Command::new("--%").try_render(
      @shellwords.Shell::PowerShell,
      native=true,
    ),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  assert_eq(
    @shellwords.RenderError::BatchControlCharacter.describe(),
    "U+001A is not representable in a batch file",
  )
  assert_eq(
    @shellwords.RenderError::PowerShellNativeUnsupported.describe(),
    "input is outside the PowerShell native portability boundary; use render_create_process for exact argv",
  )
}

///|
test "command: batch rendering doubles percent signs" {
  assert_eq(
    @shellwords.Command::new("python").arg("a%b").render_cmd_batch(),
    "python a%%b",
  )
  assert_eq(
    @shellwords.Command::new("@foo").arg("%1").render_cmd_batch(),
    "\"@foo\" %%1",
  )
  assert_eq(
    @shellwords.Command::new("if").arg("%*").render_cmd_batch(),
    "\"if\" %%*",
  )
  assert_eq(
    @shellwords.Command::new("python").arg("a b%").render_cmd_batch(),
    "python \"a b%%\"",
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("a%b")
    .render_cmd_batch(redirect="out%1.txt"),
    "python a%%b > out%%1.txt",
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("a%b")
    .try_render(@shellwords.Shell::Cmd, batch=true),
    Ok("python a%%b"),
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("a%b")
    .try_render(@shellwords.Shell::Cmd, batch=true, redirect="out%1.txt"),
    Ok("python a%%b > out%%1.txt"),
  )
  // Ctrl-Z is a batch line separator; the unchecked renderer fails closed.
  let ctrlz_comment = "rem shellwords: U+001A is not valid in a batch file"
  assert_eq(
    @shellwords.Command::new("python").arg("a\u{1a}b").render_cmd_batch(),
    ctrlz_comment,
  )
  assert_eq(
    @shellwords.Command::new("a\u{1a}b").render_cmd_batch(),
    ctrlz_comment,
  )
  assert_eq(
    @shellwords.Command::new("python").render_cmd_batch(
      redirect="out\u{1a}.txt",
    ),
    ctrlz_comment,
  )
}

///|
test "command: raw CreateProcess rendering" {
  let cmd = @shellwords.Command::new("C:\\Program Files\\tool.exe")
    .arg("a b")
    .arg("a&b")
  assert_eq(
    cmd.render_create_process(),
    "\"C:\\Program Files\\tool.exe\" \"a b\" a&b",
  )
  assert_eq(cmd.render_create_process_args(), "\"a b\" a&b")
  assert_eq(
    @shellwords.Command::new("python").render_create_process(),
    "python",
  )
  assert_eq(@shellwords.Command::new("python").render_create_process_args(), "")
}

///|
test "command: Fish rendering and checked modes" {
  let cmd = @shellwords.Command::new("python").arg("a b").arg("it's")
  assert_eq(cmd.render(@shellwords.Shell::Fish), "python 'a b' 'it\\'s'")
  assert_eq(
    cmd.try_render_mode(
      @shellwords.Shell::Fish,
      @shellwords.RenderMode::Language,
      redirect="~/out.txt",
    ),
    Ok("python 'a b' 'it\\'s' > '~/out.txt'"),
  )
  assert_eq(
    cmd.try_render_mode(@shellwords.Shell::Fish, @shellwords.RenderMode::Native),
    Err(
      @shellwords.RenderError::UnsupportedMode(
        @shellwords.RenderMode::Native,
        @shellwords.Shell::Fish,
      ),
    ),
  )
  assert_eq(
    cmd.try_render_mode(@shellwords.Shell::Fish, @shellwords.RenderMode::Batch),
    Err(
      @shellwords.RenderError::UnsupportedMode(
        @shellwords.RenderMode::Batch,
        @shellwords.Shell::Fish,
      ),
    ),
  )
  assert_eq(
    @shellwords.Command::new("time")
    .arg("--version")
    .render(@shellwords.Shell::Fish),
    "command env 'time' --version",
  )
  assert_eq(
    @shellwords.Command::new("exit").arg("0").render(@shellwords.Shell::Fish),
    "command env 'exit' 0",
  )
  assert_eq(
    @shellwords.Shell::Fish.try_join(["git", "a\u{0}"]),
    Err(@shellwords.NulInArgument(0)),
  )
  // Checked native PowerShell rendering applies the same literal `~` rule.
  assert_eq(
    @shellwords.Command::new("moon").try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
      redirect="~",
    ),
    Ok("& 'moon' > './~'"),
  )
}

///|
test "command: PowerShell cmd targets use cmd-safe arguments and the Windows passer" {
  // `.cmd`/`.bat` and cmd.exe re-parse the command line after PowerShell
  // hands it over. PowerShell's Standard argument passer only protects MSVCRT
  // syntax, so `x&echo.>pwned.txt` would execute a second cmd command. The
  // renderer must select the Windows passer on PS7.3+ and pass cmd-quoted
  // tokens through PowerShell single-quoted literals.
  let cmd = @shellwords.Command::new("cmd.exe").arg("").arg("a b").arg("a\"b")
  let rendered = cmd.render_powershell_native()
  assert_true(rendered.contains("$PSNativeCommandArgumentPassing = 'Windows'"))
  assert_eq(
    rendered.contains("$PSNativeCommandArgumentPassing = 'Standard'"),
    false,
  )
  assert_eq(rendered.contains("Invoke-Expression"), false)
  assert_true(rendered.contains("& 'cmd.exe' '\"\"' '\"a b\"' '^\"a\\^\"b^\"'"))
  assert_eq(
    cmd.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Ok(rendered),
  )
  // A batch file is re-parsed by cmd.exe too.
  let batch = @shellwords.Command::new("C:\\Temp\\tool.cmd").arg("a|b")
  let batch_rendered = batch.render_powershell_native()
  assert_true(
    batch_rendered.contains("$PSNativeCommandArgumentPassing = 'Windows'"),
  )
  assert_true(batch_rendered.contains("& 'C:\\Temp\\tool.cmd' '\"a|b\"'"))
  assert_eq(batch_rendered.contains("Invoke-Expression"), false)
  // Language mode has the same cmd re-parse boundary.
  let language = @shellwords.Command::new("C:\\Temp\\tool.cmd").arg("a&b")
  let language_rendered = language.render(@shellwords.Shell::PowerShell)
  assert_true(
    language_rendered.contains("$PSNativeCommandArgumentPassing = 'Windows'"),
  )
  assert_true(language_rendered.contains("& 'C:\\Temp\\tool.cmd' '\"a&b\"'"))
  // The injection payload is passed as one quoted cmd token, never as raw
  // `&`/`>` syntax.
  let payload = @shellwords.Command::new("C:\\Temp\\tool.cmd").arg(
    "x&echo.>pwned.txt",
  )
  let payload_rendered = payload.render_powershell_native()
  assert_true(payload_rendered.contains("'\"x&echo.>pwned.txt\"'"))
  assert_eq(payload_rendered.contains("'x&echo.>pwned.txt'"), false)
  // `%`, smart quotes and a literal `--%` are cmd-quoted before PowerShell
  // sees them, so strict native mode can accept them for cmd targets; line
  // breaks remain unrepresentable.
  let percent = @shellwords.Command::new("C:\\Temp\\tool.cmd").arg("%PATH%")
  assert_true(
    percent.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    )
    is Ok(_),
  )
  let literal_stop = @shellwords.Command::new("C:\\Temp\\tool.cmd").arg("--%")
  assert_true(
    literal_stop.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    )
    is Ok(_),
  )
  // Smart quotes in a cmd-reparsed program path are doubled by the PowerShell
  // single-quoted literal (as in language mode); only `%` and line breaks
  // remain outside the checked native contract.
  let smart_program = @shellwords.Command::new("C:\\Temp\\tool\u{2019}s.cmd").arg(
    "x",
  )
  assert_true(
    smart_program.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    )
    is Ok(_),
  )
  assert_true(
    smart_program
    .render_powershell_native()
    .contains("'C:\\Temp\\tool\u{2019}\u{2019}s.cmd'"),
  )
  assert_eq(
    @shellwords.Command::new("C:\\Temp\\tool.cmd")
    .arg("a\nb")
    .try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  // Unchecked language/native cmd-target rendering fails closed with a
  // harmless literal when a line break cannot be represented.
  let notice = "'shellwords: CR/LF is not representable in a cmd.exe command line'"
  assert_eq(
    @shellwords.Command::new("C:\\Temp\\tool.cmd")
    .arg("a\nb")
    .render(@shellwords.Shell::PowerShell),
    notice,
  )
  assert_eq(
    @shellwords.Command::new("a\nb.cmd")
    .arg("x")
    .render(@shellwords.Shell::PowerShell),
    notice,
  )
  assert_eq(
    @shellwords.Command::new("C:\\Temp\\tool.cmd")
    .arg("a\nb")
    .render_powershell_native(),
    notice,
  )
  assert_eq(
    @shellwords.Command::new("a\nb.cmd").arg("x").render_powershell_native(),
    notice,
  )
  // Cmd-target native rendering also carries redirects inside the inner
  // invocation and still selects the Windows argument passer.
  let redirected = @shellwords.Command::new("C:\\Temp\\tool.cmd")
    .arg("a&b")
    .render_powershell_native(redirect="out file.txt")
  assert_true(
    redirected.contains("$PSNativeCommandArgumentPassing = 'Windows'"),
  )
  assert_true(
    redirected.contains("& 'C:\\Temp\\tool.cmd' '\"a&b\"' > 'out file.txt'"),
  )
}

///|
test "command: PowerShell runtime guard covers PATHEXT cmd targets" {
  // Safe arguments keep compact output unchanged even for an extensionless
  // program that might resolve to a batch file.
  assert_eq(
    @shellwords.Command::new("marker")
    .arg("hello")
    .render(@shellwords.Shell::PowerShell),
    "& 'marker' hello",
  )
  // A cmd-sensitive argument triggers a runtime command-resolution check so a
  // PATHEXT-resolved `.cmd`/`.bat` target gets cmd-layer quoting, while a real
  // `.exe` keeps normal PowerShell argument marshaling.
  let unsafe_lang = @shellwords.Command::new("marker")
    .arg("x&echo.>pwned.txt")
    .render(@shellwords.Shell::PowerShell)
  assert_true(unsafe_lang.contains("GetCommand('marker'"))
  assert_true(
    unsafe_lang.contains("$PSNativeCommandArgumentPassing = 'Windows'"),
  )
  assert_true(unsafe_lang.contains("'\"x&echo.>pwned.txt\"'"))
  assert_true(unsafe_lang.contains("& 'marker' 'x&echo.>pwned.txt'"))
  let unsafe_native = @shellwords.Command::new("marker")
    .arg("x&echo.>pwned.txt")
    .render_powershell_native()
  assert_true(unsafe_native.contains("GetCommand('marker'"))
  assert_true(
    unsafe_native.contains("$PSNativeCommandArgumentPassing = 'Standard'"),
  )
  assert_true(
    unsafe_native.contains("$PSNativeCommandArgumentPassing = 'Windows'"),
  )
  assert_true(unsafe_native.contains("'\"x&echo.>pwned.txt\"'"))
  // cmd-target program paths cannot carry `%`: cmd.exe would expand it even
  // inside quotes. Argument `%` remains supported through the caret layer.
  let percent_program = "'shellwords: % is not representable in a PowerShell cmd-target program path'"
  assert_eq(
    @shellwords.Command::new("C:\\Temp\\%PATH%.cmd")
    .arg("x")
    .render(@shellwords.Shell::PowerShell),
    percent_program,
  )
  assert_eq(
    @shellwords.Command::new("C:\\Temp\\%PATH%.cmd")
    .arg("x")
    .render_powershell_native(),
    percent_program,
  )
  assert_eq(
    @shellwords.Command::new("C:\\Temp\\%PATH%.cmd")
    .arg("x")
    .try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  // A non-static program containing `%` gets a runtime guard: if it resolves
  // to a batch file the cmd branch fails closed instead of expanding `%`.
  let pct_lang = @shellwords.Command::new("marker%PATH%")
    .arg("x")
    .render(@shellwords.Shell::PowerShell)
  assert_true(pct_lang.contains("GetCommand('marker%PATH%'"))
  assert_true(pct_lang.contains("shellwords: % is not representable"))
  let pct_native = @shellwords.Command::new("marker%PATH%").render_powershell_native()
  assert_true(pct_native.contains("GetCommand('marker%PATH%'"))
  assert_true(pct_native.contains("shellwords: % is not representable"))
  let pct_redirect = @shellwords.Command::new("marker%PATH%").render_powershell_native(
    redirect="out.txt",
  )
  assert_true(pct_redirect.contains(" > out.txt"))
}

///|
test "command: checked raw CreateProcess rendering rejects NUL" {
  let cmd = @shellwords.Command::new("python").arg("a b")
  assert_eq(cmd.try_render_create_process(), Ok("python \"a b\""))
  assert_eq(cmd.try_render_create_process_args(), Ok("\"a b\""))
  assert_eq(
    @shellwords.Command::new("a\u{0}b").try_render_create_process(),
    Err(@shellwords.NulInProgram),
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("ok")
    .arg("a\u{0}b")
    .try_render_create_process(),
    Err(@shellwords.NulInArgument(1)),
  )
  assert_eq(
    @shellwords.Command::new("python")
    .arg("ok")
    .arg("a\u{0}b")
    .try_render_create_process_args(),
    Err(@shellwords.NulInArgument(1)),
  )
}

///|
test "command: PowerShell native renderer covers PS5 and PS7 branches" {
  assert_eq(
    @shellwords.Command::new("moon").render_powershell_native(),
    "& 'moon'",
  )
  // No-argument invocations stay direct (no runtime wrapper) and still apply
  // literal-path redirection rules.
  assert_eq(
    @shellwords.Command::new("moon").render_powershell_native(
      redirect="out.txt",
    ),
    "& 'moon' > out.txt",
  )
  assert_eq(
    @shellwords.Command::new("moon").render_powershell_native(
      redirect="a[b].txt",
    ),
    "& 'moon' | Out-File -LiteralPath 'a[b].txt'",
  )
  let native = @shellwords.Command::new("python").arg("hello world")
  let hello_ps7 = "& 'python' 'hello world'"
  let hello_raw = "& ''python'' --% \"hello world\""
  assert_eq(
    native.render_powershell_native(),
    ps_native_wrapper(
      ps_native_forwarding(hello_ps7),
      ps_native_stop_parsing(hello_ps7, hello_raw, ""),
    ),
  )
  assert_eq(
    native.render_powershell_native(redirect="out.txt"),
    ps_native_wrapper(
      ps_native_forwarding(hello_ps7 + " > out.txt"),
      ps_native_stop_parsing(hello_ps7 + " > out.txt", hello_raw, " > out.txt"),
    ),
  )
  let wildcard_suffix = " | Out-File -LiteralPath 'a[b].txt'"
  assert_eq(
    native.render_powershell_native(redirect="a[b].txt"),
    ps_native_wrapper(
      ps_native_forwarding(hello_ps7 + wildcard_suffix),
      ps_native_stop_parsing(
        hello_ps7 + wildcard_suffix,
        hello_raw,
        wildcard_suffix,
      ),
    ),
  )
  // PS5 stop-parsing uses doubled quotes so `|` stays inside PowerShell's
  // naive quote state and every argument leaves an even quote parity.
  let piped = @shellwords.Command::new("python").arg("a\"b|c")
  let piped_rendered = piped.render_powershell_native()
  assert_true(piped_rendered.contains("GetCommand('python'"))
  assert_true(
    piped_rendered.contains("$PSNativeCommandArgumentPassing = 'Standard'"),
  )
  assert_true(
    piped_rendered.contains("$PSNativeCommandArgumentPassing = 'Windows'"),
  )
  assert_true(piped_rendered.contains("--% \"a\"\"b|c\""))
  assert_true(piped_rendered.contains("^\"a\\^\"b^|c^\""))
  assert_eq(
    piped.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Ok(piped_rendered),
  )
  // Pipe-containing args use doubled-quote escaping (CRT/UCRT safe); cover
  // backslash runs before a quote and at the end of the value.
  let pipe_backslashes = @shellwords.Command::new("python")
    .arg("a\\\"b|c")
    .arg("tail|c\\")
    .render_powershell_native()
  assert_eq(pipe_backslashes.contains("\"\""), true)
  // PowerShell 7 still parses unquoted `&&` as a pipeline chain in the legacy
  // stop-parsing branch; any argument containing it switches the whole legacy
  // argument vector to the PowerShell-aware double-quoted encoding.
  let chained = @shellwords.Command::new("python")
    .arg("x&&Set-Content")
    .arg("a\"b&&c")
  let chained_rendered = chained.render_powershell_native()
  assert_eq(
    chained_rendered.contains("--% \"x&&Set-Content\" \"a\"\"b&&c\""),
    true,
  )
  assert_eq(
    chained.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Ok(chained_rendered),
  )
  // Smart quotes are PowerShell delimiters; the PS7.3+ branch uses single
  // quoted literals, while the PS5.1/7.0-7.2 branch falls back to the same
  // safe language-level literals instead of embedding them in stop-parsing.
  let smart = @shellwords.Command::new("python").arg("a\u{201c}| b\u{201d}")
  let smart_rendered = smart.render_powershell_native()
  assert_eq(smart_rendered.contains("Invoke-Expression"), false)
  assert_eq(
    smart_rendered.contains("$PSNativeCommandArgumentPassing = 'Standard'"),
    true,
  )
  assert_eq(
    smart.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  let smart_single = @shellwords.Command::new("python").arg("a\u{2019}|b")
  let smart_single_rendered = smart_single.render_powershell_native()
  assert_eq(smart_single_rendered.contains("Invoke-Expression"), false)
  assert_eq(smart_single_rendered.contains("& 'python' 'a’’|b'"), true)
  // Commands without `|`/`&&` use standard CRT escaping in the legacy branch,
  // which is also compatible with CommandLineToArgvW targets.
  let quoted = @shellwords.Command::new("python").arg("a\"b")
  assert_eq(quoted.render_powershell_native().contains("a\\\"b"), true)
  // Non-ASCII Unicode spaces are token separators to PowerShell's legacy
  // stop-parsing branch even though MSVCRT does not need to quote them; they
  // must be double-quoted there so a leading U+3000 is not trimmed.
  let unicode_space = @shellwords.Command::new("python")
    .arg("\u{3000}a")
    .arg("a\u{00A0}b")
  let unicode_space_rendered = unicode_space.render_powershell_native()
  assert_eq(
    unicode_space_rendered.contains("--% \"\u{3000}a\" \"a\u{00A0}b\""),
    true,
  )
  assert_eq(
    unicode_space_rendered.contains("& 'python' '\u{3000}a' 'a\u{00A0}b'"),
    true,
  )
  assert_eq(
    unicode_space.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Ok(unicode_space_rendered),
  )
  // Line separators cannot be embedded in the PS5.1/Legacy stop-parsing
  // branch without starting a new command there; the unchecked renderer keeps
  // the PS7.3+ branch exact and falls back to safe single-quoted literals on
  // older versions, while the checked API fails closed.
  let newline_cmd = @shellwords.Command::new("python").arg("a\nb")
  let newline_rendered = newline_cmd.render_powershell_native()
  assert_eq(newline_rendered.contains("Invoke-Expression"), false)
  assert_eq(
    newline_rendered.contains("$PSNativeCommandArgumentPassing = 'Standard'"),
    true,
  )
  assert_eq(
    newline_cmd.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  for raw in ["a\u{0B}b", "a\u{0C}b", "a\u{2028}b", "a\u{2029}b", "a\u{0085}b"] {
    let cmd = @shellwords.Command::new("python").arg(raw)
    assert_eq(
      cmd.render_powershell_native().contains("Invoke-Expression"),
      false,
    )
    assert_eq(
      cmd.try_render_mode(
        @shellwords.Shell::PowerShell,
        @shellwords.RenderMode::Native,
      ),
      Err(@shellwords.PowerShellNativeUnsupported),
    )
  }
  assert_eq(
    @shellwords.Command::new("python\nx")
    .arg("ok")
    .try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  // Program-position smart quotes/line separators must also avoid
  // Invoke-Expression in the legacy branch.
  let prog_newline = @shellwords.Command::new("py\nthon").arg("ok")
  assert_eq(
    prog_newline.render_powershell_native().contains("Invoke-Expression"),
    false,
  )
  let prog_smart = @shellwords.Command::new("py\u{2019}thon").arg("ok")
  assert_eq(
    prog_smart.render_powershell_native().contains("Invoke-Expression"),
    false,
  )
  // A program with no arguments is emitted directly as a safe single literal.
  assert_eq(
    @shellwords.Command::new("py\nthon").render_powershell_native(),
    "& 'py\nthon'",
  )
}

///|
test "command: PowerShell runtime guard covers PATHEXT delimiters and no-arg percent" {
  // cmd.exe tokenizes unquoted `;`, `,` and `=` even when PowerShell's normal
  // argument passer leaves them bare. Extensionless programs may resolve to a
  // `.cmd` via PATHEXT, so all three must trigger the runtime guard.
  for value in ["a;b", "a,b", "a=b", "--flag=value", "a\tb"] {
    let lang = @shellwords.Command::new("pathext-marker")
      .arg(value)
      .render(@shellwords.Shell::PowerShell)
    assert_true(lang.has_prefix(". { if (& { "))
    assert_true(lang.contains("GetCommand('pathext-marker'"))
    assert_true(lang.contains("$PSNativeCommandArgumentPassing = 'Windows'"))
    assert_true(lang.contains("'\"" + value + "\"'"))
    let native = @shellwords.Command::new("pathext-marker")
      .arg(value)
      .render_powershell_native()
    assert_true(native.contains("GetCommand('pathext-marker'"))
    assert_true(native.contains("$PSNativeCommandArgumentPassing = 'Windows'"))
    assert_true(native.contains("'\"" + value + "\"'"))
  }
  // Even without arguments, `%` in an extensionless program name must use the
  // runtime guard in language mode: a PATHEXT-resolved .cmd target would let
  // cmd.exe expand the percent expression and run a different file.
  let percent = @shellwords.Command::new("marker%FOO%").render(
    @shellwords.Shell::PowerShell,
  )
  assert_true(percent.has_prefix(". { if (& { "))
  assert_true(percent.contains("GetCommand('marker%FOO%'"))
  assert_true(percent.contains("shellwords: % is not representable"))
  // The language guard is dot-sourced so stateful cmdlets keep the caller's
  // scope; the resolver and cmd preference live in nested child scopes.
  let set_var = @shellwords.Command::new("Set-Variable")
    .arg("sw_x")
    .arg("a=b")
    .render(@shellwords.Shell::PowerShell)
  assert_true(set_var.has_prefix(". { if (& { "))
  assert_true(
    set_var.contains(
      "else { if ($MyInvocation.ExpectingInput) { $input | & 'Set-Variable' sw_x 'a=b' } else { & 'Set-Variable' sw_x 'a=b' } } }",
    ),
  )
}

///|
test "command: PowerShell trailing-whitespace cmd names are cmd-reparsed targets" {
  // PowerShell resolves `cmd.exe `, `cmd ` and non-breaking-space variants to
  // the real cmd.exe. Treating them as ordinary .exe targets previously let
  // `&` escape into a second cmd command, so every variant must take the
  // statically cmd-safe branch in both language and native mode.
  for
    program in [
      "cmd.exe ", "cmd.exe  ", "cmd ", "cmd.exe\u{00A0}", "cmd.exe\u{3000}", "C:\\Windows\\System32\\cmd.exe ",
    ] {
    let cmd = @shellwords.Command::new(program).arg("x&echo.>pwned.txt")
    let lang = cmd.render(@shellwords.Shell::PowerShell)
    assert_true(lang.has_prefix("& { "))
    assert_true(lang.contains("$PSNativeCommandArgumentPassing = 'Windows'"))
    assert_true(lang.contains("'\"x&echo.>pwned.txt\"'"))
    assert_eq(lang.contains("'x&echo.>pwned.txt'"), false)
    assert_true(
      cmd.try_render_mode(
        @shellwords.Shell::PowerShell,
        @shellwords.RenderMode::Language,
      )
      is Ok(_),
    )
    let native = cmd.render_powershell_native()
    assert_eq(native.contains("Invoke-Expression"), false)
    assert_true(native.contains("$PSNativeCommandArgumentPassing = 'Windows'"))
    assert_eq(native.contains("'x&echo.>pwned.txt'"), false)
    assert_true(
      cmd.try_render_mode(
        @shellwords.Shell::PowerShell,
        @shellwords.RenderMode::Native,
      )
      is Ok(_),
    )
  }
  // The runtime guard's resolved-target test also recognises a PATH/alias
  // resolution to cmd.exe, not only `.cmd`/`.bat` applications.
  let guessed = @shellwords.Command::new("mycmd")
    .arg("x&echo.>pwned.txt")
    .render(@shellwords.Shell::PowerShell)
  assert_true(guessed.contains("(\\\\|^)(cmd|cmd\\.exe|cmd\\.com)$"))
}

///|
test "command: checked PowerShell language and join reject cmd-target notices" {
  let line_break = @shellwords.Command::new("C:\\Temp\\tool.cmd").arg("a\nb")
  let program_break = @shellwords.Command::new("a\nb.cmd").arg("x")
  let percent_program = @shellwords.Command::new("C:\\Temp\\%PATH%.cmd").arg(
    "x",
  )
  for cmd in [line_break, program_break, percent_program] {
    assert_eq(
      cmd.try_render_mode(
        @shellwords.Shell::PowerShell,
        @shellwords.RenderMode::Language,
      ),
      Err(@shellwords.PowerShellNativeUnsupported),
    )
    assert_eq(
      cmd.try_render_mode(
        @shellwords.Shell::PowerShell,
        @shellwords.RenderMode::Language,
        redirect="out.txt",
      ),
      Err(@shellwords.PowerShellNativeUnsupported),
    )
    assert_eq(
      cmd.try_render_profile(
        @shellwords.ShellProfile::Pwsh7,
        @shellwords.RenderMode::Language,
        redirect="out.txt",
      ),
      Err(@shellwords.PowerShellNativeUnsupported),
    )
  }
  assert_eq(
    @shellwords.Shell::PowerShell.try_join(["C:\\Temp\\tool.cmd", "a\nb"]),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  assert_eq(
    @shellwords.Shell::PowerShell.try_join(["C:\\Temp\\%PATH%.cmd", "x"]),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  // Non-cmd PowerShell programs may still carry line separators in a
  // single-quoted literal.
  assert_true(
    @shellwords.Shell::PowerShell.try_join(["__probe", "a\nb"]) is Ok(_),
  )
  // Unchecked language/native rendering keeps the harmless literal, and a
  // redirection is never appended to that literal (which would turn it into a
  // file-writing pipeline if evaluated).
  let notice = "'shellwords: CR/LF is not representable in a cmd.exe command line'"
  assert_eq(
    line_break.render_redirect(@shellwords.Shell::PowerShell, "out.txt"),
    notice,
  )
  assert_eq(
    program_break.render_redirect(@shellwords.Shell::PowerShell, "out.txt"),
    notice,
  )
  // A static cmd target with a line separator in the program name fails closed
  // even when there are no arguments, and never gains a redirect suffix.
  let program_break_no_args = @shellwords.Command::new("a\nb.cmd")
  assert_eq(program_break_no_args.render(@shellwords.Shell::PowerShell), notice)
  assert_eq(program_break_no_args.render_powershell_native(), notice)
  assert_eq(
    program_break_no_args.render_redirect(
      @shellwords.Shell::PowerShell,
      "out.txt",
    ),
    notice,
  )
  assert_eq(
    program_break_no_args.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Language,
    ),
    Err(@shellwords.PowerShellNativeUnsupported),
  )
  assert_eq(
    percent_program.render_redirect(@shellwords.Shell::PowerShell, "out.txt"),
    "'shellwords: % is not representable in a PowerShell cmd-target program path'",
  )
}

///|
test "command: mode capability errors take priority in both checked entry points" {
  let nul = @shellwords.Command::new("echo").arg("a\u{0}b")
  let expected = Err(
    @shellwords.RenderError::UnsupportedMode(
      @shellwords.RenderMode::Batch,
      @shellwords.Shell::Posix,
    ),
  )
  assert_eq(
    nul.try_render_mode(@shellwords.Shell::Posix, @shellwords.RenderMode::Batch),
    expected,
  )
  assert_eq(
    nul.try_render_profile(
      @shellwords.ShellProfile::Bash,
      @shellwords.RenderMode::Batch,
    ),
    expected,
  )
}

///|
test "command: POSIX-style cmd paths defer to the platform-aware runtime guard" {
  // Forward-slash paths are ordinary executables on Unix-like pwsh hosts
  // (`./cmd`, `./tool.cmd`) and can also resolve through PATHEXT on Windows.
  // They therefore use the host-aware runtime guard instead of the static
  // Windows-cmd branch, keeping the literal normal invocation on Unix.
  for
    program in [
      "./cmd", "./tool.cmd", "sub/tool.cmd", "/usr/local/bin/tool.bat",
    ] {
    let lang = @shellwords.Command::new(program)
      .arg("a&b")
      .render(@shellwords.Shell::PowerShell)
    assert_true(lang.has_prefix(". { if (& {"))
    assert_true(lang.contains("$IsWindows"))
    assert_true(lang.contains("& '" + program + "' 'a&b'"))
    assert_true(lang.contains("'\"" + "a&b" + "\"'"))
    let native = @shellwords.Command::new(program)
      .arg("a&b")
      .render_powershell_native()
    assert_true(native.contains("$IsWindows"))
    assert_true(native.contains("'\"a&b\"'"))
    assert_true(native.contains("& '" + program + "' 'a&b'"))
    // Language mode cannot know the runtime host, but the generated guard is
    // safe on both: Unix takes the normal branch, Windows fails closed in the
    // cmd branch for line separators.
    let newline = @shellwords.Command::new(program).arg("a\nb")
    let generated = newline
      .try_render_mode(
        @shellwords.Shell::PowerShell,
        @shellwords.RenderMode::Language,
      )
      .unwrap()
    assert_true(generated.contains("shellwords: CR/LF is not representable"))
    assert_true(generated.contains("'a\nb'"))
  }
  // A Windows drive prefix stays statically classified as a cmd target.
  let drive = @shellwords.Command::new("C:/Temp/tool.cmd")
    .arg("a&b")
    .render(@shellwords.Shell::PowerShell)
  assert_true(drive.has_prefix("& { "))
  assert_eq(drive.contains("GetCommand("), false)
}
