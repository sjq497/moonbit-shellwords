// The shell dialects understood by this library.

///|
/// A shell family whose quoting rules differ.
#derive(Eq, Debug)
pub(all) enum Shell {
  /// POSIX shells: `sh`, `bash`, `dash`, `zsh`, `ksh`.
  Posix
  /// The Windows command interpreter `cmd.exe` (`CreateProcess` argv rules).
  Cmd
  /// Windows PowerShell 5.1 and PowerShell 7+.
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
/// Quote a single argument with the rules of `self`.
pub fn Shell::quote(self : Shell, value : String) -> String {
  match self {
    Posix => quote_posix(value)
    Cmd => quote_cmd(value)
    PowerShell => quote_powershell(value)
  }
}

///|
/// Join already-final argument strings into one command line for `self`.
///
/// Each element is quoted independently, so `join` is the inverse of
/// `split` for the POSIX shell.
pub fn Shell::join(self : Shell, args : Array[String]) -> String {
  let parts : Array[String] = []
  for arg in args {
    parts.push(self.quote(arg))
  }
  parts.join(" ")
}
