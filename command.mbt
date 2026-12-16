// A tiny, dependency free command builder that renders to any dialect.

///|
/// An argv vector: a program plus its arguments.
///
/// The builder never escapes anything until rendering is called, which keeps
/// the stored argv exact and lets one command be rendered for several shells.
/// `arg` and `args` copy the argv and never alias the receiver; the raw fields
/// are private so external code cannot mutate a shared array behind the
/// builder's back.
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
  priv program : String
  priv args : Array[String]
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
/// The program name.
pub fn Command::program(self : Command) -> String {
  self.program
}

///|
/// Number of arguments, excluding the program.
pub fn Command::arg_count(self : Command) -> Int32 {
  self.args.length()
}

///|
/// The raw argv, program first. The returned array is an independent copy.
pub fn Command::argv(self : Command) -> Array[String] {
  let all : Array[String] = [self.program]
  for value in self.args {
    all.push(value)
  }
  all
}
