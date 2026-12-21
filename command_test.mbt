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
  // Fish keywords are routed through `env` so an external program with that
  // name is not mistaken for Fish syntax even though quoting alone does not
  // suppress keyword recognition in Fish.
  assert_eq(@shellwords.Shell::Fish.join(["if", "x"]), "env 'if' x")
  // Quoting does not stop Fish from treating `!` as the negation keyword.
  assert_eq(
    @shellwords.Shell::Fish.join(["!", "echo", "PWNED"]),
    "env '!' echo PWNED",
  )
  // Fish 4 accepts `NAME=value command`; an assignment-shaped program word
  // must be quoted so it is not consumed as an assignment prefix.
  assert_eq(
    @shellwords.Shell::Fish.join(["a=b", "sh", "-c", "echo PWNED"]),
    "'a=b' sh -c 'echo PWNED'",
  )
  // Code-executing Fish builtins must not source/evaluate arguments supplied
  // through the argv renderer.
  assert_eq(@shellwords.Shell::Fish.join([".", "pwn.fish"]), "env '.' pwn.fish")
  assert_eq(
    @shellwords.Shell::Fish.join(["source", "pwn.fish"]),
    "env 'source' pwn.fish",
  )
  assert_eq(
    @shellwords.Shell::Fish.join(["eval", "echo PWNED"]),
    "env 'eval' 'echo PWNED'",
  )
  assert_eq(
    @shellwords.Shell::Fish.join(["time", "--version"]),
    "env 'time' --version",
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
    "'time' echo hi",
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
  // A leading `%` is a zsh job specification in command position.
  assert_eq(
    @shellwords.Command::new("%x").arg("ARG").render(@shellwords.Shell::Posix),
    "'%x' ARG",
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
    Ok("python a%b"),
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
    "env 'time' --version",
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
test "command: PowerShell native renderer scopes Standard for legacy Windows targets" {
  // PowerShell 7.3+ Windows mode uses its historical lossy argument passer for
  // cmd.exe, cscript.exe, find.exe, sqlcmd.exe, wscript.exe and batch/script
  // extensions even though the preference is not 'Legacy'. The renderer must
  // therefore select Standard locally before invoking any native program.
  let cmd = @shellwords.Command::new("cmd.exe").arg("").arg("a b").arg("a\"b")
  let rendered = cmd.render_powershell_native()
  assert_true(rendered.contains("$PSNativeCommandArgumentPassing = 'Standard'"))
  assert_true(rendered.contains("& 'cmd.exe' '' 'a b' 'a\"b'"))
  assert_true(rendered.contains("Invoke-Expression"))
  assert_eq(
    cmd.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Ok(rendered),
  )
  // A batch file is also on PowerShell's legacy-passing list.
  let batch = @shellwords.Command::new("C:\\Temp\\tool.cmd").arg("a|b")
  let batch_rendered = batch.render_powershell_native()
  assert_true(batch_rendered.contains("& 'C:\\Temp\\tool.cmd' 'a|b'"))
  assert_true(
    batch_rendered.contains("$PSNativeCommandArgumentPassing = 'Standard'"),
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
  let piped_ps7 = "& 'python' 'a\"b|c'"
  let expected = ps_native_wrapper(
    ps_native_forwarding(piped_ps7),
    ps_native_stop_parsing(piped_ps7, "& ''python'' --% \"a\"\"b|c\"", ""),
  )
  assert_eq(piped.render_powershell_native(), expected)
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
