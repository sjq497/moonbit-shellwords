// A minimal, runnable example: `moon run examples`.
//
// It shows the three things this library is for:
//   1. quoting one argument for a specific shell,
//   2. building a command line from a typed argv,
//   3. parsing a command line typed by a user back into an argv.

///|
fn main {
  // 1. Quoting a single, hostile argument.
  let hostile = "it's a \"test\" $HOME `whoami`"
  println("argument      : " + hostile)
  for shell in @lib.all_shells() {
    println(shell.name() + " quoting: " + shell.quote(hostile))
  }
  println("")

  // 2. Building a command line that is safe to paste into a POSIX shell.
  let cmd = @lib.Command::new("moon")
    .arg("test")
    .arg("--package")
    .arg("my package")
  println("posix         : " + cmd.render(@lib.Shell::Posix))
  println("cmd.exe       : " + cmd.render(@lib.Shell::Cmd))
  println("powershell    : " + cmd.render(@lib.Shell::PowerShell))
  println("")

  // 3. Turning a user supplied command line back into an argv vector.
  let line = "git commit -m 'fix: handle spaces' --amend"
  println("input         : " + line)
  match @lib.split(line) {
    Ok(argv) => {
      println("argc          : " + argv.length().to_string())
      for index, word in argv {
        println("argv[" + index.to_string() + "]       : " + word)
      }
    }
    Err(error) => println("split error   : " + error.describe())
  }
  println("")

  // 4. Roundtrip: join -> split reproduces the original argv.
  let argv = ["cp", "-r", "src dir", "dst dir"]
  let rendered = @lib.Shell::Posix.join(argv)
  println("render        : " + rendered)
  println(
    "roundtrip ok  : " + (@lib.split(rendered).unwrap() == argv).to_string(),
  )
}
