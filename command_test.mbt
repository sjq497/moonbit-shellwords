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
  // PowerShell would bind `-l` as a parameter, so it must be quoted.
  assert_eq(cmd.render(@shellwords.Shell::PowerShell), "ls '-l' 'my dir'")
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
test "command: PowerShell uses the call operator for a quoted program" {
  let cmd = @shellwords.Command::new("C:\\Program Files\\tool.exe").arg("-x")
  assert_eq(
    cmd.render(@shellwords.Shell::PowerShell),
    "& 'C:\\Program Files\\tool.exe' '-x'",
  )
  // No call operator when the program name can stay bare.
  assert_eq(
    @shellwords.Command::new("moon")
    .arg("test")
    .render(@shellwords.Shell::PowerShell),
    "moon test",
  )
  // Other dialects never need the call operator.
  assert_eq(
    cmd.render(@shellwords.Shell::Posix),
    "'C:\\Program Files\\tool.exe' -x",
  )
}

///|
test "command: render_redirect quotes the target" {
  let cmd = @shellwords.Command::new("moon").arg("test")
  assert_eq(
    cmd.render_redirect(@shellwords.Shell::Posix, "out file.log"),
    "moon test > 'out file.log'",
  )
}

///|
test "command: empty program renders as an empty word" {
  let cmd = @shellwords.Command::new("")
  assert_eq(cmd.render(@shellwords.Shell::Posix), "''")
  assert_eq(cmd.arg_count(), 0)
}
