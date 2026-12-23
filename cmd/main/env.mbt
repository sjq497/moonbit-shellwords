// Platform-aware environment snapshot used by the CLI.
//
// Environment names are case-sensitive on POSIX and case-insensitive on
// Windows. The CLI used to uppercase every key and trim every value at
// collection time, which made lowercase POSIX variables (for example
// `shellwords_shell`) look like real settings. `EnvSnapshot` keeps the raw
// keys/values and exposes platform-aware lookups for explicit selectors.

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
/// Compile-time host platform probe. Windows environment variable names are
/// case-insensitive regardless of the value of the mutable `OS` environment
/// variable, so live process snapshots must not infer the platform from env.
#cfg(platform="windows")
fn host_is_windows() -> Bool {
  true
}

///|
#cfg(not(platform="windows"))
fn host_is_windows() -> Bool {
  false
}

///|
/// Runtime fallback for non-native targets (wasm/js): standard Windows
/// environment markers that survive a user overriding `OS`. Native targets
/// already know their platform via `#cfg(platform="windows")`; this fallback
/// makes the CLI behave consistently on wasm/js hosts too. The marker names
/// are queried in lowercase so the case-sensitive POSIX lookup does not match
/// the uppercase Windows spellings unless the platform is actually Windows.
fn windows_environment_hint() -> Bool {
  @env.get_env_var("systemroot") is Some(_) ||
  @env.get_env_var("windir") is Some(_) ||
  @env.get_env_var("comspec") is Some(_) ||
  @env.get_env_var("pathext") is Some(_)
}

///|
/// Build a snapshot from the live process environment.
///
/// `@env.get_env_var` is case-insensitive on Windows and case-sensitive on
/// POSIX, so this platform probe does not need to guess from arbitrary keys.
/// Native Windows targets use the compile-time platform; wasm/js targets use
/// standard Windows environment markers rather than the mutable `OS` value.
fn EnvSnapshot::from_process() -> EnvSnapshot {
  let entries = @env.get_env_vars()
  let windows = host_is_windows() || windows_environment_hint()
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
