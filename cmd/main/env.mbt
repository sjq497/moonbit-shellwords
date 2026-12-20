// Platform-aware environment snapshot used by the CLI.
//
// Environment names are case-sensitive on POSIX and case-insensitive on
// Windows. The CLI used to uppercase every key and trim every value at
// collection time, which made lowercase POSIX variables (for example
// `shellwords_shell`) look like real settings and made a whitespace-only
// `PROMPT` look unset. `EnvSnapshot` keeps the raw keys/values and exposes
// explicit presence vs. trimmed-selector lookups.

///|
struct EnvSnapshot {
  entries : Map[String, String]
  windows : Bool
}

///|
/// Build a snapshot from an already collected environment map.
///
/// `run_text` and unit tests pass synthetic maps; infer Windows from the
/// canonical `OS=Windows_NT` value (or a `SystemRoot` key) without folding
/// POSIX keys case-insensitively.
fn EnvSnapshot::from_map(
  entries : Map[String, String],
  windows? : Bool,
) -> EnvSnapshot {
  let is_windows = match windows {
    Some(value) => value
    None =>
      match entries.get("OS") {
        Some(value) => value.trim().to_lower() == "windows_nt"
        None =>
          entries.get("SYSTEMROOT") is Some(_) ||
          entries.get("SystemRoot") is Some(_)
      }
  }
  { entries, windows: is_windows, }
}

///|
/// Build a snapshot from the live process environment.
///
/// `@env.get_env_var` is case-insensitive on Windows and case-sensitive on
/// POSIX, so this platform probe does not need to guess from arbitrary keys.
fn EnvSnapshot::from_process() -> EnvSnapshot {
  let entries = @env.get_env_vars()
  let windows = match @env.get_env_var("OS") {
    Some(value) => value.trim().to_lower() == "windows_nt"
    None =>
      @env.get_env_var("SystemRoot") is Some(_) ||
      @env.get_env_var("SYSTEMROOT") is Some(_)
  }
  EnvSnapshot::from_map(entries, windows~)
}

///|
/// Look up a raw environment value, preserving key case on POSIX and folding
/// key case only on Windows.
fn EnvSnapshot::get(self : EnvSnapshot, key : String) -> String? {
  match self.entries.get(key) {
    Some(value) => Some(value)
    None =>
      if self.windows {
        let upper = key.to_upper()
        let mut found : String? = None
        for candidate, value in self.entries {
          if candidate.to_upper() == upper {
            found = Some(value)
            break
          }
        }
        found
      } else {
        None
      }
  }
}

///|
/// Look up a selector/identifier value, trimming surrounding whitespace and
/// treating an empty or whitespace-only value as unset.
fn EnvSnapshot::get_trimmed_nonempty(
  self : EnvSnapshot,
  key : String,
) -> String? {
  match self.get(key) {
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
/// Whether a variable is present, even when its raw value is empty or only
/// whitespace. Used for shell markers such as `PROMPT`, where `" "` is a valid
/// prompt and must still count as a live marker.
fn EnvSnapshot::has_key(self : EnvSnapshot, key : String) -> Bool {
  self.get(key) is Some(_)
}
