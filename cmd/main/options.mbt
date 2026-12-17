// CLI argument parsing, target selection and environment-based auto detection.

///|
let usage : String =
  #|shellwords - quote, escape, split and render shell command lines
  #|
  #|Usage:
  #|  shellwords split [-c|--comments] [--json] [--] <command-line>
  #|  shellwords quote [-s|--shell <target>] [-a|--all] [--json] [--] <value>...
  #|  shellwords join  [-s|--shell <target>] [-a|--all] [--json] [--] <program> [arg]...
  #|  shellwords render [-s|--shell <target>] [--native|--batch] [-r|--redirect <path>] [--] <program> [arg]...
  #|  shellwords help
  #|  shellwords <subcommand> --help|-h
  #|
  #|Targets:
  #|  posix, sh, bash, dash, zsh, ksh, mksh, git-bash, msys2,
  #|  cmd, powershell, powershell5, pwsh7, auto
  #|
  #|`quote`, `join` and `render` need an explicit target: pass --shell, set
  #|SHELLWORDS_SHELL, or use --shell auto for best-effort environment detection.
  #|`--all` shows the three quoting families and cannot be combined with --shell.
  #|`render` prints one command line; `--native` requires a PowerShell target,
  #|`--batch` requires cmd, and `--redirect` appends output redirection.
  #|
  #|Each subcommand accepts only the options listed above; options must precede
  #|the first positional argument. `--` ends option parsing: everything after
  #|it is data, even when it starts with `-`. `--shell=NAME` and
  #|`--redirect=PATH` are also accepted.
  #|
  #|Exit codes: 0 success, 1 usage/option error, 2 split error.
  #|
  #|Examples:
  #|  shellwords split "git commit -m 'hello world'"
  #|  shellwords quote --shell posix "hello world"
  #|  shellwords join --shell zsh git commit -m "hello world"
  #|  shellwords render --shell powershell5 --native -- python -c "print(1)"
  #|  shellwords render --shell git-bash -- ls "a b"
  #|  shellwords quote --shell cmd -- -n
  #|  shellwords quote --all "it's"
  #|

///|
/// Parsed command line options. `shell` stays as the user-supplied selector
/// (`auto`, a profile name, a family alias or an executable path) until it is
/// resolved against the environment.
struct Flags {
  shell : String?
  comments : Bool
  json : Bool
  all : Bool
  native : Bool
  batch : Bool
  redirect : String?
}

///|
/// Options plus the positional arguments that follow them.
struct Parsed {
  flags : Flags
  positional : Array[String]
  help : Bool
}

///|
fn default_flags() -> Flags {
  {
    shell: None,
    comments: false,
    json: false,
    all: false,
    native: false,
    batch: false,
    redirect: None,
  }
}

///|
/// Whether `token` looks like an option (`-c`, `--json`) rather than data.
fn looks_like_option(token : String) -> Bool {
  let chars = token.to_array()
  chars.length() > 1 && chars[0] == '-'
}

///|
/// Return the text after `prefix` when `token` starts with it.
fn option_suffix(token : String, prefix : String) -> String? {
  if !token.has_prefix(prefix) {
    return None
  }
  let chars = token.to_array()
  let prefix_chars = prefix.to_array()
  let buf = StringBuilder()
  let mut i = prefix_chars.length()
  while i < chars.length() {
    buf.write_char(chars[i])
    i = i + 1
  }
  Some(buf.to_string())
}

///|
/// Whether a `--shell` / `SHELLWORDS_SHELL` value names `auto`, a family, a
/// concrete profile, or an accepted alias/path.
fn is_valid_shell_selector(value : String) -> Bool {
  let trimmed = value.trim().to_owned()
  trimmed.to_lower() == "auto" || @lib.Shell::parse(trimmed) is Some(_)
}

///|
/// Parse the tokens after the subcommand.
///
/// Options are only recognised before the first positional argument; after that
/// every token is data, like `getopt`. `--` ends option parsing explicitly, so
/// a value that starts with `-` can still be passed first, and an unknown
/// option is an error instead of being silently treated as an argument.
fn parse_flags(rest : Array[String]) -> Result[Parsed, String] {
  let mut shell : String? = None
  let mut comments = false
  let mut json = false
  let mut show_all = false
  let mut native = false
  let mut batch = false
  let mut redirect : String? = None
  let positional : Array[String] = []
  let mut only_positional = false
  let mut i = 0
  while i < rest.length() {
    let token = rest[i]
    if only_positional {
      positional.push(token)
      i = i + 1
    } else if token == "--" {
      only_positional = true
      i = i + 1
    } else if token == "--help" || token == "-h" {
      return Ok({ flags: default_flags(), positional: [], help: true, })
    } else if token == "--shell" || token == "-s" {
      if i + 1 >= rest.length() || looks_like_option(rest[i + 1]) {
        return Err("--shell needs a value")
      }
      let value = rest[i + 1]
      if !is_valid_shell_selector(value) {
        return Err("unknown shell: " + value)
      }
      shell = Some(value)
      i = i + 2
    } else if option_suffix(token, "--shell=") is Some(value) {
      if value.trim() == "" {
        return Err("--shell needs a value")
      }
      if !is_valid_shell_selector(value) {
        return Err("unknown shell: " + value)
      }
      shell = Some(value)
      i = i + 1
    } else if token == "--comments" || token == "-c" {
      comments = true
      i = i + 1
    } else if token == "--json" {
      json = true
      i = i + 1
    } else if token == "--all" || token == "-a" {
      show_all = true
      i = i + 1
    } else if token == "--native" {
      native = true
      i = i + 1
    } else if token == "--batch" {
      batch = true
      i = i + 1
    } else if token == "--redirect" || token == "-r" {
      if i + 1 >= rest.length() {
        return Err("--redirect needs a path")
      }
      let value = rest[i + 1]
      if looks_like_option(value) {
        return Err(
          "--redirect needs a path (use --redirect=PATH for a path starting with `-`)",
        )
      }
      if value == "" {
        return Err("--redirect needs a non-empty path")
      }
      redirect = Some(value)
      i = i + 2
    } else if option_suffix(token, "--redirect=") is Some(value) {
      if value == "" {
        return Err("--redirect needs a non-empty path")
      }
      redirect = Some(value)
      i = i + 1
    } else if looks_like_option(token) {
      return Err(
        "unknown option: \{token} (put data that starts with `-` after `--`)",
      )
    } else {
      // Options end at the first positional, like getopt: everything after it
      // is data, so `join --shell posix rm -rf "my dir"` works without `--`.
      only_positional = true
      positional.push(token)
      i = i + 1
    }
  }
  Ok({
    flags: { shell, comments, json, all: show_all, native, batch, redirect, },
    positional,
    help: false,
  })
}

///|
/// Reject options that have no meaning for the selected subcommand. Target
/// compatibility (`--native` with PowerShell, `--batch` with cmd) is checked
/// after the target is resolved, so `--shell auto` can participate.
fn validate_flags(command : String, flags : Flags) -> Result[Unit, String] {
  match command {
    "split" => {
      match flags.shell {
        Some(_) => return Err("--shell is not valid for split")
        None => ()
      }
      if flags.all {
        return Err("--all is not valid for split")
      }
      if flags.native {
        return Err("--native is only valid for render")
      }
      if flags.batch {
        return Err("--batch is only valid for render")
      }
      match flags.redirect {
        Some(_) => return Err("--redirect is only valid for render")
        None => ()
      }
    }
    "quote" | "join" => {
      if flags.comments {
        return Err("--comments is only valid for split")
      }
      if flags.all {
        match flags.shell {
          Some(_) => return Err("--all and --shell cannot be combined")
          None => ()
        }
      }
      if flags.native {
        return Err("--native is only valid for render")
      }
      if flags.batch {
        return Err("--batch is only valid for render")
      }
      match flags.redirect {
        Some(_) => return Err("--redirect is only valid for render")
        None => ()
      }
    }
    "render" => {
      if flags.comments {
        return Err("--comments is only valid for split")
      }
      if flags.all {
        return Err("--all is not valid for render")
      }
      if flags.json {
        return Err("--json is not valid for render")
      }
      if flags.native && flags.batch {
        return Err("--batch and --native cannot be combined")
      }
    }
    _ => ()
  }
  Ok(())
}

///|
/// A resolved shell target: its quoting family plus the concrete profile label
/// (for diagnostics and future capability checks).
struct Target {
  family : @lib.Shell
  name : String
}

///|
/// Read an environment variable from a normalized (uppercase-key) map. Empty
/// and whitespace-only values are treated as unset.
fn env_value(env : Map[String, String], key : String) -> String? {
  match env.get(key.to_upper()) {
    Some(value) => {
      let trimmed = value.trim().to_owned()
      if trimmed == "" {
        None
      } else {
        Some(trimmed)
      }
    }
    None => None
  }
}

///|
/// Case-insensitive substring test used by environment heuristics.
fn contains_case_insensitive(text : String, needle : String) -> Bool {
  text.to_lower().contains(needle.to_lower())
}

///|
/// Whether the environment describes Windows.
fn is_windows_env(env : Map[String, String]) -> Bool {
  match env_value(env, "OS") {
    Some(value) => value.to_lower() == "windows_nt"
    None => env_value(env, "SYSTEMROOT") is Some(_)
  }
}

///|
/// Best-effort profile detection from environment variables.
///
/// This is intentionally only used for `--shell auto`: inherited variables can
/// be stale when shells are nested, so callers that need certainty should pass
/// an explicit `--shell` target. The order handles common setups: MSYS/Git
/// Bash (`MSYSTEM`), PowerShell 7+ module paths (which survive when pwsh is
/// launched from bash/zsh), `SHELL` on POSIX, then cmd.exe (`PROMPT`/`ComSpec`)
/// and Windows PowerShell 5.1's module path when cmd's `PROMPT` is absent.
fn detect_profile_from_env(env : Map[String, String]) -> @lib.ShellProfile? {
  match env_value(env, "MSYSTEM") {
    Some(msystem) => {
      let value = msystem.to_lower()
      if value.has_prefix("mingw") {
        return Some(@lib.ShellProfile::GitBash)
      }
      if value == "msys" ||
        value.has_prefix("ucrt") ||
        value.has_prefix("clang") {
        return Some(@lib.ShellProfile::Msys2)
      }
      return Some(@lib.ShellProfile::GitBash)
    }
    None => ()
  }
  if is_windows_env(env) {
    match env_value(env, "PSModulePath") {
      Some(module_path) =>
        if contains_case_insensitive(module_path, "program files\\powershell\\") ||
          contains_case_insensitive(module_path, "microsoft.powershell") {
          return Some(@lib.ShellProfile::Pwsh7)
        }
      None => ()
    }
  } else {
    match env_value(env, "PSModulePath") {
      Some(module_path) =>
        if contains_case_insensitive(module_path, "powershell") {
          return Some(@lib.ShellProfile::Pwsh7)
        }
      None => ()
    }
  }
  match env_value(env, "SHELL") {
    Some(shell_path) =>
      match @lib.ShellProfile::parse(shell_path) {
        Some(profile) => return Some(profile)
        None => ()
      }
    None => ()
  }
  if is_windows_env(env) {
    match env_value(env, "PSModulePath") {
      Some(module_path) =>
        if contains_case_insensitive(module_path, "windowspowershell") {
          // PowerShell 5.1 and cmd.exe both inherit a WindowsPowerShell module
          // path; only choose PowerShell 5.1 when cmd's PROMPT is absent.
          if env_value(env, "PROMPT") is None {
            return Some(@lib.ShellProfile::PowerShell5)
          }
        }
      None => ()
    }
    if env_value(env, "PROMPT") is Some(_) {
      return Some(@lib.ShellProfile::Cmd)
    }
    if env_value(env, "COMSPEC") is Some(_) {
      return Some(@lib.ShellProfile::Cmd)
    }
  }
  None
}

///|
fn unknown_shell_error(selector : String) -> String {
  "unknown shell: \{selector} (expected auto, posix, sh, bash, dash, zsh, ksh, mksh, git-bash, msys2, cmd, powershell, powershell5 or pwsh7)"
}

///|
fn auto_detect_target(env : Map[String, String]) -> Result[Target, String] {
  match detect_profile_from_env(env) {
    Some(profile) => Ok({ family: profile.family(), name: profile.name(), })
    None =>
      Err(
        "cannot detect the current shell from the environment; pass --shell <target> or set SHELLWORDS_SHELL",
      )
  }
}

///|
/// Resolve one selector string (`auto`, profile, family alias or path).
fn resolve_selector_text(
  selector : String,
  env : Map[String, String],
) -> Result[Target, String] {
  let trimmed = selector.trim().to_owned()
  if trimmed == "" {
    return Err("empty shell selector")
  }
  if trimmed.to_lower() == "auto" {
    return auto_detect_target(env)
  }
  match @lib.ShellProfile::parse(trimmed) {
    Some(profile) => Ok({ family: profile.family(), name: profile.name(), })
    None =>
      match @lib.Shell::parse(trimmed) {
        Some(family) => Ok({ family, name: family.name(), })
        None => Err(unknown_shell_error(trimmed))
      }
  }
}

///|
/// Resolve the target from `--shell`, then `SHELLWORDS_SHELL`, or fail closed.
/// There is no implicit POSIX fallback: a POSIX-quoted line pasted into cmd.exe
/// or PowerShell is not safe.
fn resolve_target(
  selector : String?,
  env : Map[String, String],
) -> Result[Target, String] {
  let chosen = match selector {
    Some(value) => value
    None =>
      match env_value(env, "SHELLWORDS_SHELL") {
        Some(value) => value
        None =>
          return Err(
            "missing --shell (pass --shell <target>, set SHELLWORDS_SHELL, or use --shell auto)",
          )
      }
  }
  resolve_selector_text(chosen, env)
}

///|
/// Resolve and validate the target for one subcommand. `quote --all` and
/// `join --all` return `Ok(None)`; `split` never needs a target.
fn resolve_command_target(
  command : String,
  flags : Flags,
  env : Map[String, String],
) -> Result[Target?, String] {
  match command {
    "split" => Ok(None)
    "quote" | "join" =>
      if flags.all {
        Ok(None)
      } else {
        match resolve_target(flags.shell, env) {
          Ok(target) => Ok(Some(target))
          Err(message) => Err(message)
        }
      }
    "render" => {
      let target = match resolve_target(flags.shell, env) {
        Ok(target) => target
        Err(message) => return Err(message)
      }
      if flags.native && !target.family.supports_native() {
        return Err(
          "--native requires a PowerShell target (powershell, powershell5 or pwsh7)",
        )
      }
      if flags.batch && !target.family.supports_batch() {
        return Err("--batch requires --shell cmd")
      }
      Ok(Some(target))
    }
    _ => Err("unknown subcommand: " + command)
  }
}
