// A tiny, dependency free command builder that renders to any dialect.

///|
/// An argv vector: a program plus its arguments.
///
/// The builder never escapes anything until `render` is called, which keeps the
/// stored argv exact and lets one command be rendered for several shells.
///
/// ```mbt check
/// test "command" {
///   let cmd = @shellwords.Command::new("git")
///     .arg("commit")
///     .arg("-m")
///     .arg("fix: don't crash")
///   assert_eq(
///     cmd.render(@shellwords.Shell::Posix),
///     "git commit -m 'fix: don'\\''t crash'",
///   )
/// }
/// ```
pub(all) struct Command {
  program : String
  args : Array[String]
}

///|
/// Start a command with the given program name.
pub fn Command::new(program : String) -> Command {
  { program, args: [], }
}

///|
/// Append one argument and return the extended command.
///
/// The receiver is left untouched: `Command` stores its argv in an `Array`, so
/// pushing in place would make every command derived from the same base see
/// the new argument.
pub fn Command::arg(self : Command, value : String) -> Command {
  let args : Array[String] = []
  for existing in self.args {
    args.push(existing)
  }
  args.push(value)
  { program: self.program, args, }
}

///|
/// Append several arguments and return the extended command.
pub fn Command::args(self : Command, values : Array[String]) -> Command {
  let args : Array[String] = []
  for existing in self.args {
    args.push(existing)
  }
  for value in values {
    args.push(value)
  }
  { program: self.program, args, }
}

///|
/// Number of arguments, excluding the program.
pub fn Command::arg_count(self : Command) -> Int32 {
  self.args.length()
}

///|
/// The raw argv, program first.
pub fn Command::argv(self : Command) -> Array[String] {
  let all : Array[String] = [self.program]
  for value in self.args {
    all.push(value)
  }
  all
}

///|
/// Render the command line for the given shell.
///
/// PowerShell treats a quoted program name as a string expression, so a call
/// operator is emitted when the program has to be quoted.
pub fn Command::render(self : Command, shell : Shell) -> String {
  let line = shell.join(self.argv())
  match shell {
    PowerShell =>
      // `'C:\Program Files\tool.exe' -x` is a syntax error without `&`.
      if shell.quote(self.program) == self.program {
        line
      } else {
        "& \{line}"
      }
    _ => line
  }
}

///|
/// Render the command and append `>` redirection for `path`, quoted for
/// `shell`. Useful when generating shell snippets.
pub fn Command::render_redirect(
  self : Command,
  shell : Shell,
  path : String,
) -> String {
  "\{self.render(shell)} > \{shell.quote(path)}"
}
