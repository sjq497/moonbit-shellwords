// Shell target resolution.
//
// Option parsing lives in options.mbt; this file owns the shell metadata that
// turns a validated selector into a concrete target. Keeping it separate makes
// the CLI pipeline `parse flags -> validate -> resolve target -> execute` clear
// and lets target/capability helpers evolve without growing the option parser.
//
// `--shell auto` is intentionally not an environment-sniffing heuristic. A
// child shell can inherit every PowerShell-looking variable (PSModulePath and
// friends) from its parent, and several POSIX shells (Fish, dash, ksh, mksh)
// export no reliable marker of their own. Guessing from inherited variables
// therefore misquotes commands in those shells. `auto` only reads the explicit
// SHELLWORDS_SHELL selector; without it, resolution fails closed.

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
///
/// A concrete profile is authoritative; family-only selectors fall back to the
/// family capability table.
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
/// Build a target for a family-only selector (`posix`, `ps`, ...).
fn Target::from_family(family : @lib.Shell) -> Target {
  { family, profile: None, }
}

///|
/// Canonical target names listed by `--help` and unknown-shell diagnostics.
///
/// Generated from the library's profile registry so adding a profile cannot
/// leave the CLI help text or error message stale. `include_auto` is false for
/// `SHELLWORDS_SHELL` diagnostics because `auto` is a CLI selector only, not a
/// concrete environment value.
fn supported_target_selectors(include_auto : Bool) -> String {
  let names : Array[String] = ["posix"]
  for profile in @lib.all_profiles() {
    names.push(profile.name())
  }
  names.push("powershell")
  if include_auto {
    names.push("auto")
  }
  names.join(", ")
}

///|
fn unknown_shell_error(selector : String, include_auto : Bool) -> String {
  "unknown shell: \{diagnostic_escape(selector)} (expected \{supported_target_selectors(include_auto)})"
}

///|
/// Resolve a concrete profile, family alias or executable path (never `auto`).
fn resolve_non_auto_selector(
  selector : String,
  include_auto : Bool,
) -> Result[Target, String] {
  match @lib.ShellProfile::parse(selector) {
    Some(profile) => Ok(Target::from_profile(profile))
    None =>
      match @lib.Shell::parse(selector) {
        Some(family) => Ok(Target::from_family(family))
        None => Err(unknown_shell_error(selector, include_auto))
      }
  }
}

///|
/// Resolve `auto` from the explicit `SHELLWORDS_SHELL` selector only.
///
/// Inherited environment variables such as `PSModulePath`, `PROMPT`, `SHELL`,
/// `SHLVL` or `MSYSTEM` are never used as positive evidence of the current
/// shell: a child shell can inherit all of them while being a different shell
/// entirely. This keeps `auto` fail-closed in cmd, Git Bash, MSYS2, zsh,
/// Fish and other POSIX shells.
fn resolve_auto_target(env : EnvSnapshot) -> Result[Target, String] {
  match env.get_trimmed_nonempty("SHELLWORDS_SHELL") {
    Some(value) =>
      if value.to_lower() == "auto" {
        Err(
          "SHELLWORDS_SHELL cannot be `auto`; set a concrete target such as zsh, fish, cmd, powershell5 or pwsh7",
        )
      } else {
        resolve_non_auto_selector(value, false)
      }
    None =>
      Err(
        "cannot auto-detect the current shell: --shell auto only reads SHELLWORDS_SHELL and never guesses from inherited environment variables; pass --shell <target> or set SHELLWORDS_SHELL",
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
    return resolve_auto_target(env)
  }
  resolve_non_auto_selector(trimmed, true)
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
            "missing --shell (pass --shell <target> or set SHELLWORDS_SHELL)",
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
        let target = match resolve_target(flags.shell, env) {
          Ok(target) => target
          Err(message) => return Err(message)
        }
        if flags.batch && !target.supports_batch() {
          return Err("--batch requires --shell cmd")
        }
        Ok(Some(target))
      }
    "render" | "init" => {
      let target = match resolve_target(flags.shell, env) {
        Ok(target) => target
        Err(message) => return Err(message)
      }
      if command == "render" {
        if flags.native && !target.supports_native() {
          return Err(
            "--native requires a PowerShell target (powershell, powershell5 or pwsh7)",
          )
        }
        if flags.batch && !target.supports_batch() {
          return Err("--batch requires --shell cmd")
        }
      }
      Ok(Some(target))
    }
    _ => Err("unknown subcommand: " + diagnostic_escape(command))
  }
}
