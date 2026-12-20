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

///|
/// Case-insensitive substring test used by environment heuristics.
fn contains_case_insensitive(text : String, needle : String) -> Bool {
  text.to_lower().contains(needle.to_lower())
}

///|
/// Best-effort profile detection from environment variables.
///
/// Auto detection is deliberately **fail-closed** and only recognizes a
/// PowerShell family when `PSModulePath` positively names PowerShell and no
/// live-shell marker can have been inherited from a different shell:
///
/// * `PROMPT` (even a whitespace-only prompt) marks a cmd.exe environment;
///   PowerShell launched from cmd inherits it, so it is ambiguous.
/// * `MSYSTEM` and `SHLVL` mark POSIX/MSYS shells; PowerShell launched from
///   Git Bash/MSYS2 or a bare `usr/bin/bash.exe` inherits them.
/// * `SHELL` is inherited by PowerShell on POSIX; only a value that itself
///   names pwsh agrees with the PowerShell module path.
/// * Empty, whitespace-only or unrecognised `PSModulePath` values are not
///   evidence of PowerShell. A PowerShell session that clears `PSModulePath`
///   therefore fails closed instead of being mistaken for cmd.exe or POSIX.
///
/// Cmd.exe, Git Bash, MSYS2 and POSIX shells are intentionally **not**
/// inferred from inherited variables: a child PowerShell can inherit every
/// one of their markers while clearing its own. Callers in those terminals
/// must pass `--shell <target>` or set `SHELLWORDS_SHELL`.
fn detect_profile_from_env(env : EnvSnapshot) -> @lib.ShellProfile? {
  let module_path = match env.get_trimmed_nonempty("PSModulePath") {
    Some(value) => value
    None => return None
  }
  if env.has_key("PROMPT") ||
    env.get_trimmed_nonempty("MSYSTEM") is Some(_) ||
    env.get_trimmed_nonempty("SHLVL") is Some(_) {
    return None
  }
  match env.get_trimmed_nonempty("SHELL") {
    Some(shell_path) =>
      match @lib.ShellProfile::parse(shell_path) {
        Some(@lib.ShellProfile::Pwsh7) => ()
        _ => return None
      }
    None => ()
  }
  let module_has_pwsh7 = contains_case_insensitive(
      module_path, "program files\\powershell\\",
    ) ||
    contains_case_insensitive(module_path, "microsoft.powershell") ||
    contains_case_insensitive(module_path, "/powershell/7")
  let module_has_windows_powershell = contains_case_insensitive(
    module_path, "windowspowershell",
  )
  let module_has_powershell = contains_case_insensitive(
    module_path, "powershell",
  )
  if env.windows {
    if module_has_pwsh7 {
      Some(@lib.ShellProfile::Pwsh7)
    } else if module_has_windows_powershell {
      Some(@lib.ShellProfile::PowerShell5)
    } else {
      None
    }
  } else if module_has_powershell {
    Some(@lib.ShellProfile::Pwsh7)
  } else {
    None
  }
}

///|
fn unknown_shell_error(selector : String) -> String {
  "unknown shell: \{selector} (expected \{supported_target_selectors()})"
}

///|
fn auto_detect_target(env : EnvSnapshot) -> Result[Target, String] {
  match detect_profile_from_env(env) {
    Some(profile) => Ok(Target::from_profile(profile))
    None =>
      Err(
        "cannot detect the current shell from the environment (auto only recognizes a clean PowerShell environment via PSModulePath); pass --shell <target> or set SHELLWORDS_SHELL",
      )
  }
}

///|
/// Resolve one selector string (`auto`, profile, family alias or path).
fn resolve_selector_text(
  selector : String,
  env : EnvSnapshot,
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
  env : EnvSnapshot,
) -> Result[Target, String] {
  let chosen = match selector {
    Some(value) => value
    None =>
      match env.get_trimmed_nonempty("SHELLWORDS_SHELL") {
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
  env : EnvSnapshot,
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
