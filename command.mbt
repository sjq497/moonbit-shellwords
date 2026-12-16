// A tiny, dependency free command builder that renders to any dialect.

///|
/// An argv vector: a program plus its arguments.
///
/// The builder never escapes anything until `render` is called, which keeps the
/// stored argv exact and lets one command be rendered for several shells.
///
/// The raw fields are public for inspection. `arg` and `args` copy the argv and
/// never alias the receiver, but mutating `args` directly changes every alias
/// of that `Command` value; use `argv()` if an independent copy is needed.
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
/// POSIX shell reserved words that change the meaning of the first word of a
/// command if left unquoted.
fn is_posix_reserved_word(program : String) -> Bool {
  match program {
    "case"
    | "do"
    | "done"
    | "elif"
    | "else"
    | "esac"
    | "fi"
    | "for"
    | "if"
    | "in"
    | "then"
    | "until"
    | "while"
    | "time"
    | "function"
    | "select"
    | "coproc" => true
    _ => false
  }
}

///|
/// Whether `program` needs the command-position quoting treatment in a POSIX
/// shell: reserved words and assignment-shaped words (`NAME=value`) are not
/// ordinary command names when unquoted.
fn is_posix_command_word(program : String) -> Bool {
  if is_posix_reserved_word(program) {
    return true
  }
  for c in program {
    if c == '=' {
      return true
    }
  }
  false
}

///|
/// `cmd.exe` syntax words that swallow the rest of the line or fail to parse
/// when used as a bare command name.
fn is_cmd_reserved_word(program : String) -> Bool {
  match program.to_lower() {
    "if" | "for" | "rem" => true
    _ => false
  }
}

///|
/// Quote the program word for its command position. Argument quoting alone is
/// not enough: POSIX reserved/assignment words, cmd syntax words, and
/// PowerShell keywords/numeric expressions have special meaning in the first
/// position of a command.
fn render_program(shell : Shell, program : String) -> String {
  match shell {
    Posix =>
      if is_posix_command_word(program) {
        quote_posix_always(program)
      } else {
        quote_posix(program)
      }
    Cmd =>
      if is_cmd_reserved_word(program) {
        quote_windows_always(program)
      } else {
        quote_cmd(program)
      }
    PowerShell => quote_powershell_always(program)
  }
}

///|
/// Whether a PowerShell redirection target contains provider wildcard
/// characters and therefore must go through `Out-File -LiteralPath`.
fn has_powershell_wildcard(value : String) -> Bool {
  for c in value {
    if c == '*' || c == '?' || c == '[' || c == ']' {
      return true
    }
  }
  false
}

///|
/// Render the command line for the given shell.
///
/// The program is quoted for command position, and PowerShell always uses the
/// call operator with a single-quoted program literal so keywords, numeric
/// literals and expressions can never be mistaken for the program name.
pub fn Command::render(self : Command, shell : Shell) -> String {
  let rendered_program = render_program(shell, self.program)
  let parts : Array[String] = [rendered_program]
  for arg in self.args {
    parts.push(shell.quote(arg))
  }
  let line = parts.join(" ")
  match shell {
    PowerShell => "& \{line}"
    _ => line
  }
}

///|
/// Render the command and append an output redirection for `path`, quoted for
/// `shell`. Useful when generating shell snippets.
///
/// PowerShell resolves `>` targets as provider wildcard patterns even when the
/// path is quoted, so paths containing `*`, `?`, `[` or `]` use
/// `Out-File -LiteralPath` instead.
pub fn Command::render_redirect(
  self : Command,
  shell : Shell,
  path : String,
) -> String {
  let command = self.render(shell)
  let quoted_path = shell.quote(path)
  match shell {
    PowerShell =>
      if has_powershell_wildcard(path) {
        "\{command} | Out-File -LiteralPath \{quoted_path}"
      } else {
        "\{command} > \{quoted_path}"
      }
    _ => "\{command} > \{quoted_path}"
  }
}
