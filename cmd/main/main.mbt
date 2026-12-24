// `shellwords` command line interface.
//
// The pure pipeline is: parse args -> validate flags -> resolve shell target
// -> execute -> CliResult. `main` only prints the result and exits, so every
// output/exit-code path can be tested in-process without spawning a process.

///|
/// Result of running the CLI without touching process globals.
struct CliResult {
  stdout : String
  stderr : String
  exit_code : Int32
  /// Whether stdout should be printed even when it is the empty string
  /// (for example `split "''"` produces one empty word and must emit a line).
  has_stdout : Bool
}

///|
fn success_result(stdout : String) -> CliResult {
  { stdout, stderr: "", exit_code: 0, has_stdout: true, }
}

///|
fn silent_success() -> CliResult {
  { stdout: "", stderr: "", exit_code: 0, has_stdout: false, }
}

///|
fn usage_result() -> CliResult {
  { stdout: usage, stderr: "", exit_code: 0, has_stdout: true, }
}

///|
fn failure_result(message : String, exit_code : Int32) -> CliResult {
  // Keep diagnostics single-line and script-friendly; README examples show
  // only the `shellwords: ...` line. Full help remains available through
  // `shellwords --help` / `<subcommand> --help`.
  {
    stdout: "",
    stderr: "shellwords: " + message,
    exit_code,
    has_stdout: false,
  }
}

///|
fn is_known_subcommand(command : String) -> Bool {
  match command {
    "split" | "quote" | "join" | "render" | "init" => true
    _ => false
  }
}

///|
fn split_result(line : String, comments : Bool, json : Bool) -> CliResult {
  let result = if comments {
    @lib.split_with(line, comments=true)
  } else {
    @lib.split(line)
  }
  match result {
    Ok(words) =>
      if json {
        success_result(json_array(words))
      } else if words.length() == 0 {
        // Blank input has no words: print nothing, not even a blank line.
        silent_success()
      } else {
        // `words.join("\n")` is empty for a single empty word; keep the
        // has_stdout flag so `finish` still emits the required blank line.
        success_result(words.join("\n"))
      }
    Err(error) => {
      let failure : CliResult = {
        stdout: "",
        stderr: "shellwords: " + error.describe(),
        exit_code: 2,
        has_stdout: false,
      }
      failure
    }
  }
}

///|
/// Shared diagnostics for values that cannot safely be emitted as a cmd.exe or
/// batch command fragment by the line-oriented CLI.
let cmd_line_break_message : String = "CR/LF is not representable in a cmd.exe command line"

///|
let cmd_ctrl_z_message : String = "U+001A is not representable in a batch file; for literal Ctrl-Z use the direct CreateProcess API instead of a shell fragment"

///|
fn contains_nul_byte(value : String) -> Bool {
  for c in value {
    if c.to_int() == 0 {
      return true
    }
  }
  false
}

///|
fn contains_cmd_line_break_byte(value : String) -> Bool {
  for c in value {
    if c == '\n' || c == '\r' {
      return true
    }
  }
  false
}

///|
fn contains_cmd_ctrl_z(value : String) -> Bool {
  for c in value {
    if c.to_int() == 0x1A {
      return true
    }
  }
  false
}

///|
/// Why the CLI cannot safely print a quoted value: NUL cannot appear in an OS
/// argv, CR/LF ends a cmd.exe command line even inside double quotes, and
/// U+001A is a line/command separator in `.bat`/`.cmd` files. The CLI is used
/// to generate command fragments that may be written to a `.cmd` file, so it
/// fails closed on all three for cmd targets (and for the cmd column of
/// `--all`).
fn quote_unsupported_reason(value : String, shell : @lib.Shell?) -> String? {
  if contains_nul_byte(value) {
    return Some("NUL is not representable in an OS command line")
  }
  match shell {
    Some(@lib.Shell::Cmd) => {
      if contains_cmd_line_break_byte(value) {
        return Some(cmd_line_break_message)
      }
      if contains_cmd_ctrl_z(value) {
        return Some(cmd_ctrl_z_message)
      }
      None
    }
    _ => None
  }
}

///|
/// `quote` produces one quoted value per line for the selected family. With
/// `--all` every family is shown instead, prefixed with its name. The CLI
/// validates values before printing: NUL is rejected for every target and
/// cmd's CR/LF and U+001A are rejected for cmd and `--all` (the quoted text
/// would end the line or start a second command if pasted into a `.cmd` file).
/// `--batch` is accepted for cmd targets and emits `.bat`/`.cmd`-safe quoting
/// with `%` doubled instead of direct-cmd `^%` caret escaping.
fn quote_output(
  values : Array[String],
  target : Target?,
  show_all : Bool,
  json : Bool,
  batch : Bool,
) -> Result[String, String] {
  if show_all {
    // Validate every column with the same per-family rules `join --all` uses,
    // so the diagnostic names the family that actually cannot represent the
    // value (`cmd` for CR/LF and U+001A, the first column for NUL).
    for value in values {
      for current in @lib.all_shells() {
        match quote_unsupported_reason(value, Some(current)) {
          Some(message) => return Err("\{message} (target: \{current.name()})")
          None => ()
        }
      }
    }
    if json {
      let entries : Array[(String, String)] = []
      for current in @lib.all_shells() {
        let parts : Array[String] = []
        for value in values {
          parts.push(current.quote(value))
        }
        entries.push((current.name(), json_array(parts)))
      }
      Ok(json_object(entries))
    } else {
      let lines : Array[String] = []
      for current in @lib.all_shells() {
        let parts : Array[String] = []
        for value in values {
          parts.push(current.quote(value))
        }
        lines.push(current.name() + ": " + parts.join(" "))
      }
      Ok(lines.join("\n"))
    }
  } else {
    let chosen = match target {
      Some(value) => value
      None => return Ok("")
    }
    let check_shell = if batch {
      Some(@lib.Shell::Cmd)
    } else {
      Some(chosen.family)
    }
    for value in values {
      match quote_unsupported_reason(value, check_shell) {
        Some(message) => return Err("\{message} (target: \{chosen.name()})")
        None => ()
      }
    }
    let quoted : Array[String] = []
    for value in values {
      quoted.push(
        if batch {
          @lib.quote_cmd_batch(value)
        } else {
          chosen.family.quote(value)
        },
      )
    }
    if json {
      Ok(json_array(quoted))
    } else {
      Ok(quoted.join("\n"))
    }
  }
}

///|
/// Why a value cannot be emitted in a CLI command fragment targeting cmd:
/// U+001A is a line/command separator in `.bat`/`.cmd` files even though a
/// direct cmd.exe command line can carry it literally.
fn batch_control_reason(value : String) -> String? {
  if contains_cmd_ctrl_z(value) {
    Some(cmd_ctrl_z_message)
  } else {
    None
  }
}

///|
/// `join` renders argv (program first) for the selected family using the
/// checked `Shell::try_join` path, so NUL and cmd CR/LF are rejected before an
/// unsafe command line can be printed. Because the CLI output may be saved as
/// a `.bat`/`.cmd` fragment, cmd targets (and the cmd column of `--all`) also
/// reject U+001A, matching `quote` and `render --shell cmd`. `--batch` for a
/// cmd target uses the batch renderer (percent doubling and batch program
/// position rules) instead of direct-cmd quoting.
fn join_output(
  values : Array[String],
  target : Target?,
  show_all : Bool,
  json : Bool,
  batch : Bool,
) -> Result[String, String] {
  if show_all {
    for value in values {
      match batch_control_reason(value) {
        Some(message) => return Err(message)
        None => ()
      }
    }
    if json {
      let entries : Array[(String, String)] = []
      for current in @lib.all_shells() {
        match current.try_join(values) {
          Ok(line) => entries.push((current.name(), json_string(line)))
          Err(error) =>
            return Err("\{error.describe()} (target: \{current.name()})")
        }
      }
      Ok(json_object(entries))
    } else {
      let lines : Array[String] = []
      for current in @lib.all_shells() {
        match current.try_join(values) {
          Ok(line) => lines.push(current.name() + ": " + line)
          Err(error) =>
            return Err("\{error.describe()} (target: \{current.name()})")
        }
      }
      Ok(lines.join("\n"))
    }
  } else {
    let chosen = match target {
      Some(value) => value
      None => return Ok("")
    }
    if chosen.family == @lib.Shell::Cmd {
      for value in values {
        match batch_control_reason(value) {
          Some(message) => return Err(message)
          None => ()
        }
      }
    }
    if batch {
      let command = @lib.Command::new(values[0]).args(values[1:].to_owned())
      match command.try_render_mode(@lib.Shell::Cmd, @lib.RenderMode::Batch) {
        Ok(line) => if json { Ok(json_string(line)) } else { Ok(line) }
        Err(error) => Err("\{error.describe()} (target: \{chosen.name()})")
      }
    } else {
      match chosen.family.try_join(values) {
        Ok(line) => if json { Ok(json_string(line)) } else { Ok(line) }
        Err(error) => Err("\{error.describe()} (target: \{chosen.name()})")
      }
    }
  }
}

///|
/// `render` uses the strict mode API so target/mode mismatches are rejected by
/// the library rather than duplicated in the CLI.
fn render_output(
  values : Array[String],
  target : Target,
  native : Bool,
  batch : Bool,
  redirect : String?,
) -> Result[String, String] {
  let command = @lib.Command::new(values[0]).args(values[1:].to_owned())
  if target.family == @lib.Shell::Cmd {
    // cmd.exe command lines passed directly via CreateProcess treat U+001A
    // literally, but the CLI's output is a command fragment that may be pasted
    // into a .bat/.cmd file, where U+001A is a line/command separator.
    for value in values {
      if contains_cmd_ctrl_z(value) {
        return Err("\{cmd_ctrl_z_message} (target: \{target.name()})")
      }
    }
    match redirect {
      Some(path) =>
        if contains_cmd_ctrl_z(path) {
          return Err("\{cmd_ctrl_z_message} (target: \{target.name()})")
        }
      None => ()
    }
  }
  let mode = if batch {
    @lib.RenderMode::Batch
  } else if native {
    @lib.RenderMode::Native
  } else {
    @lib.RenderMode::Language
  }
  let result = match target.profile {
    Some(profile) =>
      match redirect {
        Some(path) => command.try_render_profile(profile, mode, redirect=path)
        None => command.try_render_profile(profile, mode)
      }
    None =>
      match redirect {
        Some(path) =>
          command.try_render_mode(target.family, mode, redirect=path)
        None => command.try_render_mode(target.family, mode)
      }
  }
  match result {
    Ok(line) => Ok(line)
    Err(error) => Err("\{error.describe()} (target: \{target.name()})")
  }
}

///|
/// Print the setup line that makes a terminal's target explicit through
/// `SHELLWORDS_SHELL`. This is the supported replacement for environment
/// guessing: users can add the line to their shell profile or evaluate it for
/// the current session. `target.name()` is a canonical selector built only
/// from library-controlled profile/family names, so no extra quoting is needed.
fn init_output(target : Target) -> String {
  let name = target.name()
  match target.family {
    @lib.Shell::Posix => "export SHELLWORDS_SHELL='" + name + "'"
    @lib.Shell::Fish => "set -gx SHELLWORDS_SHELL " + name
    @lib.Shell::Cmd => "set SHELLWORDS_SHELL=" + name
    @lib.Shell::PowerShell => "$env:SHELLWORDS_SHELL = '" + name + "'"
  }
}

///|
/// Validate positional arity before resolving the target shell. Otherwise a
/// missing `SHELLWORDS_SHELL` hides the real error (`quote needs at least one
/// value`, `init takes no positional arguments`, ...). Option syntax and target
/// selectors are still validated first by `parse_flags`.
fn validate_positionals(
  command : String,
  positional : Array[String],
) -> Result[Unit, String] {
  match command {
    "split" =>
      if positional.length() == 0 {
        Err("split needs a command line")
      } else if positional.length() > 1 {
        Err(
          "split takes a single command line; quote it so it stays one argument",
        )
      } else {
        Ok(())
      }
    "quote" =>
      if positional.length() == 0 {
        Err("quote needs at least one value")
      } else {
        Ok(())
      }
    "join" =>
      if positional.length() == 0 {
        Err("join needs at least one argument")
      } else {
        Ok(())
      }
    "render" =>
      if positional.length() == 0 {
        Err("render needs a program")
      } else {
        Ok(())
      }
    "init" =>
      if positional.length() > 0 {
        Err("init takes no positional arguments; pass --shell <target>")
      } else {
        Ok(())
      }
    _ => Err("unknown subcommand: " + json_escape(command))
  }
}

///|
fn dispatch_result(
  command : String,
  flags : Flags,
  positional : Array[String],
  target : Target?,
  env : EnvSnapshot,
) -> CliResult {
  match command {
    "split" => split_result(positional[0], flags.comments, flags.json)
    "quote" =>
      match
        quote_output(positional, target, flags.all, flags.json, flags.batch) {
        Ok(output) => success_result(output)
        Err(message) => failure_result(message, 1)
      }
    "join" =>
      match
        join_output(positional, target, flags.all, flags.json, flags.batch) {
        Ok(output) => success_result(output)
        Err(message) => failure_result(message, 1)
      }
    "render" => {
      let resolved = match target {
        Some(value) => value
        None => {
          // Defensive: resolve_command_target always returns a target for
          // render, but keep this path non-panicking if that changes.
          let _ = env
          return failure_result("render needs a resolved shell target", 1)
        }
      }
      match
        render_output(
          positional,
          resolved,
          flags.native,
          flags.batch,
          flags.redirect,
        ) {
        Ok(line) => success_result(line)
        Err(message) => failure_result(message, 1)
      }
    }
    "init" => {
      let resolved = match target {
        Some(value) => value
        None => return failure_result("init needs a resolved shell target", 1)
      }
      success_result(init_output(resolved))
    }
    _ => failure_result("unknown subcommand: " + json_escape(command), 1)
  }
}

///|
/// Execute the CLI with explicit argv and a platform-aware environment
/// snapshot. Pure with respect to process globals: outputs and exit code are
/// returned to the caller.
fn run_text(args : Array[String], env : EnvSnapshot) -> CliResult {
  if args.length() == 0 {
    return failure_result("missing subcommand", 1)
  }
  let command = args[0]
  if command == "help" || command == "--help" || command == "-h" {
    return usage_result()
  }
  if !is_known_subcommand(command) {
    return failure_result("unknown subcommand: " + json_escape(command), 1)
  }
  let rest = args[1:].to_owned()
  let parsed = match parse_flags(rest) {
    Err(message) => return failure_result(message, 1)
    Ok(value) => value
  }
  if parsed.help {
    return usage_result()
  }
  match validate_flags(command, parsed.flags) {
    Err(message) => return failure_result(message, 1)
    Ok(_) => ()
  }
  match validate_positionals(command, parsed.positional) {
    Err(message) => return failure_result(message, 1)
    Ok(_) => ()
  }
  let target = match resolve_command_target(command, parsed.flags, env) {
    Err(message) => return failure_result(message, 1)
    Ok(value) => value
  }
  dispatch_result(command, parsed.flags, parsed.positional, target, env)
}

///|
fn finish(result : CliResult) -> Unit {
  if result.has_stdout {
    println(result.stdout)
  }
  if result.stderr != "" {
    eprintln(result.stderr)
  }
  if result.exit_code != 0 {
    @env.exit(result.exit_code)
  }
}

///|
#cfg(target="js")
fn cli_args() -> Array[String] {
  // Node's process.argv starts with the runtime executable and script path.
  let argv = @env.args()
  let args : Array[String] = []
  let mut i = 2
  while i < argv.length() {
    args.push(argv[i])
    i = i + 1
  }
  args
}

///|
#cfg(not(target="js"))
fn cli_args() -> Array[String] {
  let argv = @env.args()
  let args : Array[String] = []
  let mut i = 1
  while i < argv.length() {
    args.push(argv[i])
    i = i + 1
  }
  args
}

///|
fn main {
  finish(run_text(cli_args(), EnvSnapshot::from_process()))
}
