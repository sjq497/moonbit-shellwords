// Shell target resolution and environment-based `--shell auto` detection.
//
// Option parsing lives in options.mbt; this file owns the shell metadata that
// turns a validated selector into a concrete target. Keeping it separate makes
// the CLI pipeline `parse flags -> validate -> resolve target -> execute` clear
// and lets target/capability helpers evolve without growing the option parser.

///|
/// A resolved shell target: its quoting family plus the concrete profile when
/// the selector named one. Family aliases such as `posix` keep `profile = None`.
struct Target {
  family : @lib.Shell
  profile : @lib.ShellProfile?
}

///|
/// Canonical display name of a resolved target.
fn Target::name(self : Target) -> String {
  match self.profile {
    Some(profile) => profile.name()
    None => self.family.name()
  }
}

///|
/// Whether the target supports PowerShell native-executable rendering.
fn Target::supports_native(self : Target) -> Bool {
  match self.profile {
    Some(profile) => profile.supports_native()
    None => self.family.supports_native()
  }
}

///|
/// Whether the target supports `.bat`/`.cmd` batch-file rendering.
fn Target::supports_batch(self : Target) -> Bool {
  match self.profile {
    Some(profile) => profile.supports_batch()
    None => self.family.supports_batch()
  }
}

///|
/// Build a target from a concrete profile, preserving its capability metadata.
fn Target::from_profile(profile : @lib.ShellProfile) -> Target {
  { family: profile.family(), profile: Some(profile), }
}

///|
/// Build a target for a family-only selector (`posix`, `windows`, ...).
fn Target::from_family(family : @lib.Shell) -> Target {
  { family, profile: None, }
}

///|
/// Canonical target names listed by `--help` and unknown-shell diagnostics.
///
/// Generated from the library's profile registry so adding a profile cannot
/// leave the CLI help text or error message stale.
fn supported_target_selectors() -> String {
  let names : Array[String] = ["posix"]
  for profile in @lib.all_profiles() {
    names.push(profile.name())
  }
  names.push("powershell")
  names.push("auto")
  names.join(", ")
}

// ---------------------------------------------------------------------------
// Environment-based profile detection
// ---------------------------------------------------------------------------

///|
/// Read an environment variable from a normalized (uppercase-key) map, also
/// accepting mixed-case maps (for example `OS` vs `ComSpec`) so tests and
/// callers do not depend on key casing. Empty and whitespace-only values are
/// treated as unset.
fn env_value(env : Map[String, String], key : String) -> String? {
  let upper = key.to_upper()
  let raw = match env.get(upper) {
    Some(value) => Some(value)
    None => {
      let mut found : String? = None
      for candidate, value in env {
        if candidate.to_upper() == upper {
          found = Some(value)
          break
        }
      }
      found
    }
  }
  match raw {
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
/// be stale or conflicting when shells are nested (for example a cmd.exe
/// launched from PowerShell inherits `PSModulePath`, and Git Bash launched
/// from cmd inherits `PROMPT`), so callers that need certainty should pass an
/// explicit `--shell` target.
///
/// Contradictory signals return `None` (fail closed) instead of guessing:
/// * `MSYSTEM` (Git Bash/MSYS2) together with `PROMPT` or any non-empty
///   `PSModulePath` (including custom module directories). A PowerShell 5.1
///   launched from Git Bash keeps `MSYSTEM` and `SHELL`; with the standard
///   WindowsPowerShell module path it is otherwise indistinguishable from Git
///   Bash itself, so both cases fail closed;
/// * a POSIX `SHELL` together with Windows shell markers (`PROMPT`, or
///   `COMSPEC`/`OS=Windows_NT`), unless `MSYSTEM` marks an MSYS/Git Bash child;
/// * `PROMPT` together with any non-empty `PSModulePath`. This includes the
///   machine-wide WindowsPowerShell `PSModulePath` present on a standard
///   Windows installation: a clean `cmd.exe` and a Windows PowerShell 5.1
///   launched from cmd have identical environment signals, so neither dialect
///   is safe to guess;
/// * on POSIX, a non-pwsh `SHELL` together with any non-empty `PSModulePath`.
///
/// For a single unambiguous environment, the detection order is: MSYS/Git
/// Bash (`MSYSTEM` without `PROMPT` or any non-empty `PSModulePath`),
/// PowerShell 5.1's
/// WindowsPowerShell-only module path (no `PROMPT`), Windows `PROMPT` without
/// any PowerShell module path for cmd.exe, PowerShell 7 module paths, then
/// POSIX `SHELL`. `--shell auto` is best-effort; nested shells and standard
/// Windows cmd sessions should pass an explicit `--shell` or set
/// `SHELLWORDS_SHELL`.
fn detect_profile_from_env(env : Map[String, String]) -> @lib.ShellProfile? {
  let has_msystem = env_value(env, "MSYSTEM") is Some(_)
  let has_prompt = env_value(env, "PROMPT") is Some(_)
  let has_comspec = env_value(env, "COMSPEC") is Some(_)
  let has_shell = env_value(env, "SHELL") is Some(_)
  let module_path = env_value(env, "PSModulePath")
  let module_has_pwsh7 = match module_path {
    Some(value) =>
      contains_case_insensitive(value, "program files\\powershell\\") ||
      contains_case_insensitive(value, "microsoft.powershell") ||
      contains_case_insensitive(value, "/powershell/7")
    None => false
  }
  let module_has_windows_powershell = match module_path {
    Some(value) => contains_case_insensitive(value, "windowspowershell")
    None => false
  }
  let module_has_powershell = match module_path {
    Some(value) => contains_case_insensitive(value, "powershell")
    None => false
  }
  let windows = is_windows_env(env)
  // A POSIX SHELL plus Windows shell markers is ambiguous (for example cmd
  // launched from Git Bash, PowerShell launched from bash/zsh on Windows, or
  // Git Bash launched from cmd). PROMPT and MSYSTEM are both live markers set
  // by cmd/bash, so any cross-product of them is a mixed environment and must
  // fail closed instead of guessing a quoting dialect.
  if has_msystem && has_prompt {
    return None
  }
  if has_msystem && module_path is Some(_) {
    // A PowerShell child launched from Git Bash inherits MSYSTEM and SHELL.
    // Any non-empty PSModulePath (WindowsPowerShell, pwsh 7 or a custom
    // module directory) makes the environment ambiguous, including the
    // machine-wide baseline present on standard Windows installations, so
    // fail closed without trying to classify the path text.
    return None
  }
  if has_shell && !has_msystem && (has_prompt || (windows && has_comspec)) {
    return None
  }
  if !windows && has_shell && module_path is Some(_) {
    // On POSIX, SHELL plus a PowerShell module path means either bash/zsh
    // launched from pwsh or pwsh launched from bash/zsh; fail closed unless the
    // SHELL itself names pwsh (then both signals agree on PowerShell 7).
    match env_value(env, "SHELL") {
      Some(shell_path) =>
        match @lib.ShellProfile::parse(shell_path) {
          Some(@lib.ShellProfile::Pwsh7) => ()
          _ => return None
        }
      None => return None
    }
  }
  if has_prompt && module_path is Some(_) {
    // cmd.exe exports PROMPT and inherits PSModulePath from its parent; a cmd
    // launched from pwsh/PowerShell 5.1 and a PowerShell launched from cmd
    // produce the same signals (even a custom PSModulePath only known to the
    // child PowerShell). Standard Windows also sets a machine-wide
    // WindowsPowerShell PSModulePath, so a clean cmd.exe has the same signals
    // as a PowerShell 5.1 launched from cmd. None of these can be distinguished
    // safely, so any PROMPT + PSModulePath fails closed.
    return None
  }
  if has_msystem {
    let msystem = match env_value(env, "MSYSTEM") {
      Some(value) => value.to_lower()
      None => ""
    }
    if msystem.has_prefix("mingw") {
      return Some(@lib.ShellProfile::GitBash)
    }
    if msystem == "msys" ||
      msystem.has_prefix("ucrt") ||
      msystem.has_prefix("clang") {
      return Some(@lib.ShellProfile::Msys2)
    }
    return Some(@lib.ShellProfile::GitBash)
  }
  if windows &&
    module_has_windows_powershell &&
    !module_has_pwsh7 &&
    !has_prompt &&
    !has_shell {
    // Windows PowerShell 5.1 sets only the WindowsPowerShell module path and
    // does not export PROMPT (launched from Explorer or a clean parent);
    // cmd.exe exports PROMPT, and that conflicting case already failed closed.
    return Some(@lib.ShellProfile::PowerShell5)
  }
  if windows && has_prompt && module_path is None {
    // PROMPT is cmd.exe's own live marker. Any non-empty PSModulePath with
    // PROMPT was rejected above as ambiguous, even when the path text does not
    // contain "powershell" (for example a custom module directory).
    return Some(@lib.ShellProfile::Cmd)
  }
  if has_comspec && !has_shell && !has_msystem && module_path is None && windows {
    // A Windows console with COMSPEC and no POSIX/PowerShell module signal is
    // cmd. pwsh and PowerShell 5.1 inherit COMSPEC too, so this fallback must
    // not fire when a PowerShell module path is present.
    return Some(@lib.ShellProfile::Cmd)
  }
  if module_has_pwsh7 {
    return Some(@lib.ShellProfile::Pwsh7)
  }
  if !windows && module_has_powershell {
    return Some(@lib.ShellProfile::Pwsh7)
  }
  match env_value(env, "SHELL") {
    Some(shell_path) =>
      match @lib.ShellProfile::parse(shell_path) {
        Some(profile) => Some(profile)
        None => None
      }
    None => None
  }
}

///|
fn unknown_shell_error(selector : String) -> String {
  "unknown shell: \{selector} (expected \{supported_target_selectors()})"
}

///|
fn auto_detect_target(env : Map[String, String]) -> Result[Target, String] {
  match detect_profile_from_env(env) {
    Some(profile) => Ok(Target::from_profile(profile))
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
    Some(profile) => Ok(Target::from_profile(profile))
    None =>
      match @lib.Shell::parse(trimmed) {
        Some(family) => Ok(Target::from_family(family))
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
      if flags.native && !target.supports_native() {
        return Err(
          "--native requires a PowerShell target (powershell, powershell5 or pwsh7)",
        )
      }
      if flags.batch && !target.supports_batch() {
        return Err("--batch requires --shell cmd")
      }
      Ok(Some(target))
    }
    _ => Err("unknown subcommand: " + command)
  }
}
