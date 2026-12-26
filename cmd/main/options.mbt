// CLI option parsing and validation. Target resolution and explicit
// `--shell auto` configuration live in target.mbt.

///|
/// Build the help text from the canonical target registry so the displayed
/// targets cannot drift from the profiles supported by the library.
fn build_usage() -> String {
  let lines : Array[String] = [
    "shellwords - quote, escape, split and render shell command lines",
    "",
    "Usage:",
    "  shellwords split [-c|--comments] [--json] [--] <command-line>",
    "  shellwords quote [-s|--shell <target>] [-a|--all] [--batch] [--json] [--] <value>...",
    "  shellwords join  [-s|--shell <target>] [-a|--all] [--batch] [--json] [--] <program> [arg]...",
    "  shellwords render [-s|--shell <target>] [--native|--batch] [-r|--redirect <path>] [--] <program> [arg]...",
    "  shellwords init  [-s|--shell <target>]",
    "  shellwords help",
    "  shellwords <subcommand> --help|-h",
    "",
    "Targets:",
    "  " + supported_target_selectors(true),
    "",
    "`quote`, `join`, `render` and `init` need a target: pass --shell or set",
    "SHELLWORDS_SHELL. `--shell auto` only reads SHELLWORDS_SHELL; it never",
    "guesses from inherited environment variables (PSModulePath, PROMPT, SHELL,",
    "SHLVL, MSYSTEM, ...), so it fails closed when SHELLWORDS_SHELL is unset.",
    "`init --shell <target>` prints the setup line for that terminal: POSIX",
    "`export`, Fish `set -gx`, cmd `set`, or PowerShell `$env:SHELLWORDS_SHELL`.",
    "`--all` shows the four quoting families (posix, cmd, powershell, fish) and",
    "cannot be combined with --shell or --batch. Aliases such as ps, ps1, shell,",
    "win, windows, pwsh, powershell.exe, git bash and cmdline are accepted.",
    "Bare `powershell`/`ps`/`ps1` select the PowerShell family; `powershell.exe`,",
    "`/path/to/powershell` and `powershell5` select the Windows PowerShell 5.1",
    "profile; `pwsh`/`pwsh7` select PowerShell 7+.",
    "`quote` rejects NUL everywhere and cmd CR/LF (also in --all) like join/render.",
    "`--batch` requires a cmd target: for `quote`/`join` it emits .bat/.cmd-safe",
    "percent-doubled fragments, and for `render` it selects the batch renderer.",
    "Direct cmd `quote`/`join`/`render` output caret-escapes `%` (`^%`); only",
    "`--batch` output is safe to paste into a .bat/.cmd file.",
    "`render` prints one command line; `--native` requires a PowerShell target,",
    "`--batch` requires cmd, and `--redirect` appends output redirection.",
    "",
    "Each subcommand accepts only the options listed above; options must precede",
    "the first positional argument. `--` ends option parsing: everything after",
    "it is data, even when it starts with `-`. `--shell=NAME` and",
    "`--redirect=PATH` are also accepted.",
    "",
    "Exit codes: 0 success, 1 usage/option/target/input error, 2 split error.",
    "",
    "Examples:",
    "  shellwords split \"git commit -m 'hello world'\"",
    "  shellwords quote --shell posix \"hello world\"",
    "  shellwords join --shell zsh git commit -m \"hello world\"",
    "  shellwords render --shell powershell5 --native -- python -c \"print(1)\"",
    "  shellwords render --shell git-bash -- ls \"a b\"",
    "  shellwords init --shell zsh",
    "  shellwords init --shell pwsh7",
    "  shellwords quote --shell cmd -- -n",
    "  shellwords quote --all \"it's\"",
    "",
  ]
  lines.join("\n")
}

///|
let usage : String = build_usage()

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
/// Parse the tokens after the subcommand.
///
/// Options are only recognised before the first positional argument; after that
/// every token is data, like `getopt`. `--` ends option parsing explicitly, so
/// a value that starts with `-` can still be passed first, and an unknown
/// option is an error instead of being silently treated as an argument.
/// `--shell` only checks that a non-empty selector was supplied; whether the
/// selector names a real shell is decided later by target resolution, after
/// `validate_flags` has rejected `--shell` for subcommands that take no target.
/// That ordering makes `split --shell nu` report `--shell is not valid for
/// split` instead of an `unknown shell` diagnostic the user cannot act on.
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
      if i + 1 >= rest.length() {
        return Err("--shell needs a value")
      }
      let raw = rest[i + 1]
      if looks_like_option(raw) {
        return Err(
          "--shell needs a value (use --shell=NAME for a selector starting with `-`)",
        )
      }
      let value = raw.trim().to_owned()
      if value == "" {
        return Err("--shell needs a value")
      }
      shell = Some(value)
      i = i + 2
    } else if option_suffix(token, "--shell=") is Some(value) {
      let trimmed = value.trim().to_owned()
      if trimmed == "" {
        return Err("--shell needs a value")
      }
      shell = Some(trimmed)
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
        "unknown option: \{diagnostic_escape(token)} (put data that starts with `-` after `--`)",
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
        return Err("--batch is only valid for quote, join and render")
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
        if flags.batch {
          return Err("--batch and --all cannot be combined")
        }
      }
      if flags.native {
        return Err("--native is only valid for render")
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
    "init" => {
      if flags.comments {
        return Err("--comments is only valid for split")
      }
      if flags.all {
        return Err("--all is not valid for init")
      }
      if flags.json {
        return Err("--json is not valid for init")
      }
      if flags.native {
        return Err("--native is only valid for render")
      }
      if flags.batch {
        return Err("--batch is only valid for quote, join and render")
      }
      match flags.redirect {
        Some(_) => return Err("--redirect is only valid for render")
        None => ()
      }
    }
    _ => ()
  }
  Ok(())
}
