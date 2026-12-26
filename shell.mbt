// The shell dialects understood by this library.

///|
/// A shell family whose quoting rules differ.
#derive(Eq, Debug)
pub(all) enum Shell {
  /// POSIX shells: `sh`, `dash`, `bash`, `zsh`, `ksh`, `mksh`, Git Bash and
  /// MSYS2 POSIX environments.
  Posix
  /// The Windows command interpreter `cmd.exe`.
  Cmd
  /// Windows PowerShell 5.1 and PowerShell 7+ (language-level quoting).
  PowerShell
  /// Fish shell (Linux, macOS, WSL and MSYS2).
  Fish
}

///|
/// The canonical, lowercase name of the dialect (`posix`, `cmd`, `powershell`,
/// `fish`).
pub fn Shell::name(self : Shell) -> String {
  match self {
    Posix => "posix"
    Cmd => "cmd"
    PowerShell => "powershell"
    Fish => "fish"
  }
}

///|
/// A concrete shell implementation/profile inside a quoting family.
///
/// The quoting family stays [`Shell`]; profiles describe the actual terminal
/// environment (`bash`, `zsh`, `git-bash`, `powershell5`, `pwsh7`, ...) so
/// callers and the CLI can validate capabilities and document an explicit
/// compatibility target instead of treating every POSIX shell as identical.
#derive(Eq, Debug)
pub(all) enum ShellProfile {
  /// POSIX `sh`.
  Sh
  /// GNU bash (Linux, macOS, Git Bash, MSYS2).
  Bash
  /// Debian Almquist shell.
  Dash
  /// Z shell (Linux, macOS, MSYS2).
  Zsh
  /// Korn shell.
  Ksh
  /// MirBSD Korn shell.
  Mksh
  /// Fish shell (Linux, macOS, WSL and MSYS2).
  Fish
  /// Git for Windows Bash (MSYS2-based POSIX shell). When it launches native
  /// Windows programs, MSYS2 may rewrite POSIX-looking path arguments unless
  /// `MSYS2_ARG_CONV_EXCL` is set; quoting cannot prevent that host behavior.
  GitBash
  /// MSYS2 POSIX shell environment (bash/zsh/ksh/mksh in UCRT64, CLANG64 or
  /// MSYS). MSYS2 is a host environment, not a Fish dialect: use [`Fish`] for
  /// MSYS2 Fish, where keyword and backslash quoting rules differ.
  Msys2
  /// Windows `cmd.exe`.
  Cmd
  /// Windows PowerShell 5.1 (`powershell.exe`).
  PowerShell5
  /// PowerShell 7+ (`pwsh`), including PowerShell Core on Linux/macOS.
  Pwsh7
}

///|
/// Last path component of a shell executable or path, preserving case.
fn shell_basename(text : String) -> String {
  let chars = text.to_array()
  let mut start = 0
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '/' || chars[i] == '\\' {
      start = i + 1
    }
    i = i + 1
  }
  let out = StringBuilder()
  let mut j = start
  while j < chars.length() {
    out.write_char(chars[j])
    j = j + 1
  }
  out.to_string()
}

///|
/// Drop a trailing `.exe` (case-insensitive) from a shell executable name.
fn strip_exe_suffix(name : String) -> String {
  let lower = name.to_lower()
  if lower.length() > 4 && lower.has_suffix(".exe") {
    let chars = name.to_array()
    let out = StringBuilder()
    let mut i = 0
    while i + 4 < chars.length() {
      out.write_char(chars[i])
      i = i + 1
    }
    out.to_string()
  } else {
    name
  }
}

///|
/// Normalize a shell selector: trim, take the basename, drop `.exe`, lowercase.
/// Accepting paths makes `--shell /bin/zsh` and `--shell C:\...\pwsh.exe` work.
/// Do not trim again after dropping `.exe`: `bash .exe` is a different file
/// name from `bash.exe` and must not normalize to the `bash` profile.
fn normalize_shell_token(text : String) -> String {
  let trimmed = text.trim().to_owned()
  strip_exe_suffix(shell_basename(trimmed)).to_lower()
}

///|
/// Internal metadata for one concrete profile. Keeping name, family and
/// capabilities in a single table prevents the profile registry, parser and
/// render-mode checks from drifting apart as new shells are added.
priv struct ProfileSpec {
  canonical_name : String
  family : Shell
  supports_native : Bool
  supports_batch : Bool
}

///|
fn profile_spec(self : ShellProfile) -> ProfileSpec {
  match self {
    Sh =>
      {
        canonical_name: "sh",
        family: Posix,
        supports_native: false,
        supports_batch: false,
      }
    Bash =>
      {
        canonical_name: "bash",
        family: Posix,
        supports_native: false,
        supports_batch: false,
      }
    Dash =>
      {
        canonical_name: "dash",
        family: Posix,
        supports_native: false,
        supports_batch: false,
      }
    Zsh =>
      {
        canonical_name: "zsh",
        family: Posix,
        supports_native: false,
        supports_batch: false,
      }
    Ksh =>
      {
        canonical_name: "ksh",
        family: Posix,
        supports_native: false,
        supports_batch: false,
      }
    Mksh =>
      {
        canonical_name: "mksh",
        family: Posix,
        supports_native: false,
        supports_batch: false,
      }
    Fish =>
      {
        canonical_name: "fish",
        family: Fish,
        supports_native: false,
        supports_batch: false,
      }
    GitBash =>
      {
        canonical_name: "git-bash",
        family: Posix,
        supports_native: false,
        supports_batch: false,
      }
    Msys2 =>
      {
        canonical_name: "msys2",
        family: Posix,
        supports_native: false,
        supports_batch: false,
      }
    Cmd =>
      {
        canonical_name: "cmd",
        family: Cmd,
        supports_native: false,
        supports_batch: true,
      }
    PowerShell5 =>
      {
        canonical_name: "powershell5",
        family: PowerShell,
        supports_native: true,
        supports_batch: false,
      }
    Pwsh7 =>
      {
        canonical_name: "pwsh7",
        family: PowerShell,
        supports_native: true,
        supports_batch: false,
      }
  }
}

///|
/// Canonical lowercase name of a concrete profile.
pub fn ShellProfile::name(self : ShellProfile) -> String {
  profile_spec(self).canonical_name
}

///|
/// The quoting family that implements this profile.
pub fn ShellProfile::family(self : ShellProfile) -> Shell {
  profile_spec(self).family
}

///|
/// Whether this profile's family has a PowerShell native-executable renderer.
///
/// This is a capability check only: `Command::render_profile` always renders
/// language mode. Select `RenderMode::Native` explicitly with
/// `Command::try_render_profile` or `Command::try_render_mode`.
pub fn ShellProfile::supports_native(self : ShellProfile) -> Bool {
  profile_spec(self).supports_native
}

///|
/// Whether this profile's family supports `.bat`/`.cmd` batch-file rendering.
///
/// This is a capability check only: `Command::render_profile` always renders
/// language mode. Select `RenderMode::Batch` explicitly with
/// `Command::try_render_profile` or `Command::try_render_mode`.
pub fn ShellProfile::supports_batch(self : ShellProfile) -> Bool {
  profile_spec(self).supports_batch
}

///|
/// Quote one argument value with this concrete profile's quoting family.
///
/// Profiles inherit the exact argument-position rules of [`Shell::quote`];
/// this convenience keeps profile-aware callers from having to unwrap the
/// family manually.
pub fn ShellProfile::quote(self : ShellProfile, value : String) -> String {
  self.family().quote(value)
}

///|
/// Join an argv vector (program first) with this concrete profile's rules.
pub fn ShellProfile::join(self : ShellProfile, args : Array[String]) -> String {
  self.family().join(args)
}

///|
/// Join argument fragments without program-position rules for this profile.
pub fn ShellProfile::join_args(
  self : ShellProfile,
  args : Array[String],
) -> String {
  self.family().join_args(args)
}

///|
/// Checked variant of [`ShellProfile::join`] with the same NUL and cmd CR/LF
/// rejection contract as [`Shell::try_join`].
pub fn ShellProfile::try_join(
  self : ShellProfile,
  args : Array[String],
) -> Result[String, RenderError] {
  self.family().try_join(args)
}

///|
/// Single profile-alias registry shared by both parsing entry points.
///
/// `path_style` is true when the caller supplied a path separator or `.exe`
/// suffix. In that mode, short or host-ambiguous aliases are rejected so that
/// real executables such as `/usr/bin/ps`, `ps.exe`, `cmdline.exe` or
/// `/usr/bin/git_bash` are never mistaken for a shell profile.
fn profile_alias(token : String, path_style : Bool) -> ShellProfile? {
  match token {
    "sh" => Some(Sh)
    "bash" => Some(Bash)
    "dash" => Some(Dash)
    "zsh" => Some(Zsh)
    "ksh" | "ksh93" => Some(Ksh)
    "mksh" => Some(Mksh)
    "fish" => Some(Fish)
    // Shell-specific executable names that are safe in path/`.exe` form.
    "git-bash" | "gitbash" => Some(GitBash)
    "git bash" => if path_style { None } else { Some(GitBash) }
    "msys" | "msys2" | "ucrt64" | "clang64" | "clangarm64" => Some(Msys2)
    "cmd" => Some(Cmd)
    // Bare `powershell` is the PowerShell family alias (see `Shell::parse`);
    // `powershell.exe` and `/path/to/powershell` name the Windows PowerShell
    // 5.1 executable, while `powershell5`/`powershell5.1` are explicit aliases.
    "powershell" => if path_style { Some(PowerShell5) } else { None }
    "powershell5" | "powershell5.1" | "windowspowershell" => Some(PowerShell5)
    "powershell 5"
    | "powershell 5.1"
    | "windows powershell"
    | "windows powershell 5"
    | "windows powershell 5.1" =>
      if path_style {
        None
      } else {
        Some(PowerShell5)
      }
    // `pwsh-preview` is the real executable name of PowerShell 7 preview
    // installs (for example `...\PowerShell\7-preview\pwsh-preview.exe`).
    "pwsh7" | "pwsh" | "powershell7" | "pwsh-preview" => Some(Pwsh7)
    "pwsh 7" | "powershell 7" => if path_style { None } else { Some(Pwsh7) }
    // Bare-only convenience aliases. Their names collide with ordinary
    // executables or are not real executable file names.
    "git_bash" | "gitforwindows" | "git for windows" =>
      if path_style {
        None
      } else {
        Some(GitBash)
      }
    "cmdline" => if path_style { None } else { Some(Cmd) }
    "ps5" | "winps" => if path_style { None } else { Some(PowerShell5) }
    "ps7" => if path_style { None } else { Some(Pwsh7) }
    _ => None
  }
}

///|
/// Parse a concrete profile name, alias, or executable path.
///
/// Bare aliases (`ps5`, `winps`, `cmdline`, `git_bash`, ...) and path-style or
/// `.exe` selectors share the same unambiguous subset as [`Shell::parse`];
/// ambiguous short names are rejected once the input looks like a path.
pub fn ShellProfile::parse(text : String) -> ShellProfile? {
  let raw = text.trim().to_owned()
  let token = normalize_shell_token(raw)
  profile_alias(token, has_path_separator(raw) || has_exe_suffix(raw))
}

///|
/// All concrete profiles, in documentation order.
pub fn all_profiles() -> Array[ShellProfile] {
  [
    Sh,
    Bash,
    Dash,
    Zsh,
    Ksh,
    Mksh,
    Fish,
    GitBash,
    Msys2,
    Cmd,
    PowerShell5,
    Pwsh7,
  ]
}

///|
/// Build the terminal-specific setup line that assigns `SHELLWORDS_SHELL` to
/// `name` for a quoting family. `name` always comes from canonical family or
/// profile names, so no extra selector quoting is needed.
fn init_shellwords_env_line(family : Shell, name : String) -> String {
  match family {
    Posix => "export SHELLWORDS_SHELL='" + name + "'"
    Fish => "set -gx SHELLWORDS_SHELL " + name
    Cmd => "set SHELLWORDS_SHELL=" + name
    PowerShell => "$env:SHELLWORDS_SHELL = '" + name + "'"
  }
}

///|
/// Terminal setup line for a concrete profile (for example
/// `export SHELLWORDS_SHELL='zsh'`, `set -gx SHELLWORDS_SHELL fish`,
/// `set SHELLWORDS_SHELL=cmd`, or `$env:SHELLWORDS_SHELL = 'pwsh7'`).
///
/// Evaluate the line in an interactive shell or add it to the shell profile
/// so a later `--shell auto` resolves the explicit `SHELLWORDS_SHELL` target.
/// This keeps per-terminal setup in the same profile registry as names and
/// capabilities, so every supported shell (`bash`/`zsh`/`ksh`/`mksh`/Git
/// Bash/MSYS2, Fish, cmd.exe, PowerShell 5.1 and PowerShell 7+) gets a setup
/// line without CLI-side family switches.
pub fn ShellProfile::init_shellwords_env(self : ShellProfile) -> String {
  init_shellwords_env_line(self.family(), self.name())
}

///|
/// Terminal setup line for a family-only selector (`posix`, `fish`, `cmd`,
/// `powershell`). See [`ShellProfile::init_shellwords_env`] for a concrete
/// profile.
pub fn Shell::init_shellwords_env(self : Shell) -> String {
  init_shellwords_env_line(self, self.name())
}

///|
/// Whether `text` contains a `/` or `\` path separator.
fn has_path_separator(text : String) -> Bool {
  for c in text {
    if c == '/' || c == '\\' {
      return true
    }
  }
  false
}

///|
/// Whether `text` ends with an executable `.exe` suffix (case-insensitive).
fn has_exe_suffix(text : String) -> Bool {
  text.to_lower().has_suffix(".exe")
}

///|
/// Short table of accepted aliases, used by the command line interface.
///
/// Also accepts executable paths (`/bin/zsh`, `powershell.exe`,
/// `C:\Program Files\PowerShell\7\pwsh.exe`) and family aliases. Profile names
/// are resolved through [`ShellProfile::parse`], so both parsers agree on every
/// alias and path form. `Shell::parse` returns only the quoting family;
/// `ShellProfile::parse` retains the concrete profile. `Shell::parse`
/// additionally keeps the family-only bare aliases `posix`/`shell`,
/// `powershell`, `win`/`windows` and `ps`/`ps1`. Bare `powershell` is the
/// family alias; `powershell.exe`, `/path/powershell` and `powershell5`
/// resolve to the PowerShell 5.1 profile in `ShellProfile::parse` (and to the
/// PowerShell family in `Shell::parse`). Path and `.exe` inputs only match
/// unambiguous executable names, so `/bin/posix`, `posix.exe`, `/usr/bin/ps`,
/// `ps.exe`, `win.exe`, `/usr/bin/git bash` and `bash .exe` are rejected by
/// both parsers.
pub fn Shell::parse(text : String) -> Shell? {
  match ShellProfile::parse(text) {
    Some(profile) => Some(profile.family())
    None => {
      let raw = text.trim().to_owned()
      let token = normalize_shell_token(raw)
      if has_path_separator(raw) || has_exe_suffix(raw) {
        None
      } else {
        match token {
          "posix" | "shell" => Some(Posix)
          "windows" | "win" => Some(Cmd)
          "powershell" | "ps" | "ps1" => Some(PowerShell)
          _ => None
        }
      }
    }
  }
}

///|
/// Whether this family has a PowerShell native-executable renderer.
pub fn Shell::supports_native(self : Shell) -> Bool {
  self == PowerShell
}

///|
/// Whether this family supports `.bat`/`.cmd` batch-file rendering.
pub fn Shell::supports_batch(self : Shell) -> Bool {
  self == Cmd
}

///|
/// All dialects, in documentation order.
pub fn all_shells() -> Array[Shell] {
  [Posix, Cmd, PowerShell, Fish]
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
    Fish => quote_fish(value)
  }
}

///|
/// Join an argv vector (program first) into a shell command line for `self`.
///
/// The first element is rendered for command position (reserved words,
/// assignment-shaped words, zsh precommand names `-`/`noglob` which gain a
/// leading `command` word, cmd syntax words and PowerShell call operator),
/// and the remaining elements use `quote`. An empty argv renders as an empty
/// string. For `Cmd`, CR/LF in any element returns a harmless `rem` line
/// (fail-closed); use `try_join` for a structured `CmdLineBreak` error. This
/// is the same renderer used by `Command::render`.
pub fn Shell::join(self : Shell, args : Array[String]) -> String {
  render_argv(self, args)
}

///|
/// Join argument fragments only, without treating the first element as a
/// program name. Useful when composing an argument list by hand. For `Cmd`,
/// CR/LF in any fragment returns a harmless `rem` line (fail-closed); use
/// `try_join` or `Command::try_render_mode` for checked rendering.
pub fn Shell::join_args(self : Shell, args : Array[String]) -> String {
  if self == Cmd {
    for arg in args {
      if contains_cmd_line_break(arg) {
        return cmd_line_break_rem
      }
    }
  }
  let parts : Array[String] = []
  for arg in args {
    parts.push(self.quote(arg))
  }
  parts.join(" ")
}

///|
/// Checked version of `join`: reject U+0000 in the program or any argument
/// before rendering an operating-system command line. For `Cmd`, CR/LF in any
/// argument is also rejected with `CmdLineBreak` because cmd.exe treats it as
/// a command separator even inside quotes. For `PowerShell`, a statically
/// cmd-reparsed program (a bare name or Windows-style path naming
/// `.cmd`/`.bat`/`cmd.exe`; POSIX-style slash paths use the host-aware runtime
/// guard) additionally rejects `%` in the program path and line separators in
/// the program/arguments with `PowerShellNativeUnsupported`, so checked joining
/// never returns a fail-closed notice as if it were a usable command.
pub fn Shell::try_join(
  self : Shell,
  args : Array[String],
) -> Result[String, RenderError] {
  match check_argv(args) {
    Err(error) => Err(error)
    Ok(_) => {
      if self == PowerShell && args.length() > 0 {
        let rest : Array[String] = []
        let mut i = 1
        while i < args.length() {
          rest.push(args[i])
          i = i + 1
        }
        match check_powershell_language_cmd_target(args[0], rest) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
      }
      if self == Cmd {
        for arg in args {
          if contains_cmd_line_break(arg) {
            return Err(CmdLineBreak)
          }
        }
      }
      Ok(render_argv(self, args))
    }
  }
}
