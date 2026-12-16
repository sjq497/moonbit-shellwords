// Behaviour tests for the `Command` builder and the `Shell` helpers.

///|
test "shell: names and parsing" {
  assert_eq(@shellwords.Shell::Posix.name(), "posix")
  assert_eq(@shellwords.Shell::Cmd.name(), "cmd")
  assert_eq(@shellwords.Shell::PowerShell.name(), "powershell")
  assert_eq(@shellwords.all_shells(), [
    @shellwords.Shell::Posix,
    @shellwords.Shell::Cmd,
    @shellwords.Shell::PowerShell,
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
  assert_eq(@shellwords.Shell::parse("fish"), None)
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
}

///|
test "command: empty program renders as an empty word" {
  let cmd = @shellwords.Command::new("")
  assert_eq(cmd.render(@shellwords.Shell::Posix), "''")
  assert_eq(cmd.arg_count(), 0)
}
