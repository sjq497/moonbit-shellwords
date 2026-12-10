// Keeps the snippets in README.md honest: the code below is copied from the
// "快速开始" section, so a documentation edit that stops compiling breaks the
// test suite instead of silently rotting.

///|
test "readme: quick start snippets" {
  // 1) argv -> 命令行
  let line = @shellwords.Shell::Posix.join([
    "git", "commit", "-m", "fix: it's fine",
  ])
  assert_eq(line, "git commit -m 'fix: it'\\''s fine'")

  // 2) 命令行 -> argv（回到原来的四个元素）
  let argv = @shellwords.split(line).unwrap()
  assert_eq(argv, ["git", "commit", "-m", "fix: it's fine"])

  // 3) 单独引用一个参数
  let quoted = @shellwords.quote_cmd("C:\\Program Files")
  assert_eq(quoted, "\"C:\\Program Files\"")
}

///|
test "readme: command builder snippet" {
  let cmd = @shellwords.Command::new("cp")
    .arg("-r")
    .arg("src dir")
    .arg("dst dir")
  assert_eq(cmd.render(@shellwords.Shell::Posix), "cp -r 'src dir' 'dst dir'")
  assert_eq(cmd.render(@shellwords.Shell::Cmd), "cp -r \"src dir\" \"dst dir\"")
}
