// The shell dialects understood by this library.

///|
/// A shell family whose quoting rules differ.
#derive(Eq, Debug)
pub(all) enum Shell {
  /// POSIX shells: `sh`, `bash`, `dash`, `zsh`, `ksh`.
  Posix
  /// The Windows command interpreter `cmd.exe`.
  Cmd
  /// Windows PowerShell 5.1 and PowerShell 7+ (language-level quoting).
  PowerShell
}

///|
/// The canonical, lowercase name of the dialect (`posix`, `cmd`, `powershell`).
pub fn Shell::name(self : Shell) -> String {
  match self {
    Posix => "posix"
    Cmd => "cmd"
    PowerShell => "powershell"
  }
}

///|
/// Short table of accepted aliases, used by the command line interface.
pub fn Shell::parse(text : String) -> Shell? {
  match text.to_string().to_lower() {
    "posix" | "sh" | "bash" | "dash" | "zsh" | "ksh" | "shell" => Some(Posix)
    "cmd" | "cmd.exe" | "cmdline" | "windows" | "win" => Some(Cmd)
    "powershell" | "pwsh" | "ps" | "ps1" => Some(PowerShell)
    _ => None
  }
}

///|
/// All dialects, in documentation order.
pub fn all_shells() -> Array[Shell] {
  [Posix, Cmd, PowerShell]
}

///|
/// Quote a single value for argument position with the rules of `self`.
///
/// This does not apply program-position rules; use `Shell::join` or
/// `Command::render` when the first element is a program name.
pub fn Shell::quote(self : Shell, value : String) -> String {
  match self {
    Posix => quote_posix(value)
    Cmd => quote_cmd(value)
    PowerShell => quote_powershell(value)
  }
}

///|
/// Join an argv vector (program first) into a shell command line for `self`.
///
/// The first element is rendered for command position (reserved words,
/// assignment-shaped words, cmd syntax words and PowerShell call operator),
/// and the remaining elements use `quote`. An empty argv renders as an empty
/// string. This is the same renderer used by `Command::render`.
pub fn Shell::join(self : Shell, args : Array[String]) -> String {
  render_argv(self, args)
}

///|
/// Join argument fragments only, without treating the first element as a
/// program name. Useful when composing an argument list by hand.
pub fn Shell::join_args(self : Shell, args : Array[String]) -> String {
  let parts : Array[String] = []
  for arg in args {
    parts.push(self.quote(arg))
  }
  parts.join(" ")
}

///|
/// Checked version of `join`: reject U+0000 in the program or any argument
/// before rendering an operating-system command line.
pub fn Shell::try_join(
  self : Shell,
  args : Array[String],
) -> Result[String, RenderError] {
  match check_argv(args) {
    Err(error) => Err(error)
    Ok(_) => Ok(render_argv(self, args))
  }
}
