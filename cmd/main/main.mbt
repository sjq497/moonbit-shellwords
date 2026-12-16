// `shellwords` command line interface.
//
// Usage:
//   shellwords split   [-c|--comments] [--json] [--] <command-line>
//   shellwords quote   [-s|--shell <posix|cmd|powershell>] [-a|--all] [--json] [--] <value>...
//   shellwords join    [-s|--shell <posix|cmd|powershell>] [-a|--all] [--json] [--] <program> [arg]...
//   shellwords render  [-s|--shell <posix|cmd|powershell>] [--native|--batch] [--redirect <path>] [--] <program> [arg]...
//   shellwords help

///|
let usage : String =
  #|shellwords - quote, escape, split and render shell command lines
  #|
  #|Usage:
  #|  shellwords split [-c|--comments] [--json] [--] <command-line>
  #|  shellwords quote [-s|--shell <posix|cmd|powershell>] [-a|--all] [--json] [--] <value>...
  #|  shellwords join  [-s|--shell <posix|cmd|powershell>] [-a|--all] [--json] [--] <program> [arg]...
  #|  shellwords render [-s|--shell <posix|cmd|powershell>] [--native|--batch] [--redirect <path>] [--] <program> [arg]...
  #|  shellwords help
  #|
  #|`join` treats the first positional as the program and applies command-position
  #|quoting. `render` prints one command line; `--native` selects the
  #|Windows PowerShell 5.1/7+ native-executable renderer (requires
  #|`--shell powershell`), `--batch` selects .bat/.cmd percent escaping
  #|(requires `--shell cmd`), and `--redirect` appends output redirection.
  #|
  #|Each subcommand accepts only the options listed above; options must precede
  #|the first positional argument, and `--all` cannot be combined with `--shell`.
  #|
  #|`--` ends option parsing: everything after it is data, even when it starts
  #|with `-`.
  #|
  #|Examples:
  #|  shellwords split "git commit -m 'hello world'"
  #|  shellwords quote --shell posix "hello world"
  #|  shellwords join --shell cmd git commit -m "hello world"
  #|  shellwords render --shell powershell --native -- python -c "print(1)"
  #|  shellwords quote -- -n
  #|

///|
/// Two lowercase hex digits for a value in `0 .. 15`, taken from a lookup
/// table so no numeric to char conversion is needed.
fn hex_pair(value : Int32) -> String {
  let digits = "0123456789abcdef"
  let hi = value / 16
  let lo = value % 16
  digits[hi:hi + 1].to_owned() + digits[lo:lo + 1].to_owned()
}

///|
fn json_escape(text : String) -> String {
  let buf = StringBuilder()
  for c in text {
    match c {
      '"' => buf.write_string("\\\"")
      '\\' => buf.write_string("\\\\")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      _ =>
        if c.is_ascii_control() {
          buf.write_string("\\u00" + hex_pair(c.to_int()))
        } else {
          buf.write_char(c)
        }
    }
  }
  buf.to_string()
}

///|
fn json_array(values : Array[String]) -> String {
  let parts : Array[String] = []
  for value in values {
    parts.push(json_string(value))
  }
  "[" + parts.join(", ") + "]"
}

///|
fn json_string(value : String) -> String {
  "\"" + json_escape(value) + "\""
}

///|
fn json_object(entries : Array[(String, String)]) -> String {
  let parts : Array[String] = []
  for entry in entries {
    let (key, value) = entry
    parts.push(json_string(key) + ": " + value)
  }
  "{" + parts.join(", ") + "}"
}

///|
fn fail(message : String) -> Unit {
  eprintln("shellwords: \{message}")
  eprintln("")
  eprintln(usage)
  @env.exit(1)
}

///|
fn show_split(line : String, comments : Bool, json : Bool) -> Unit {
  let result = if comments {
    @lib.split_with(line, comments=true)
  } else {
    @lib.split(line)
  }
  match result {
    Ok(words) =>
      if json {
        println(json_array(words))
      } else {
        for word in words {
          println(word)
        }
      }
    Err(error) => {
      eprintln("shellwords: \{error.describe()}")
      @env.exit(2)
    }
  }
}

///|
/// `quote` prints one quoted value per line for the selected shell. With
/// `--all` every dialect is shown instead, one labelled line each.
fn quote_values(
  values : Array[String],
  shell : @lib.Shell?,
  show_all : Bool,
  json : Bool,
) -> Unit {
  if show_all {
    if json {
      let entries : Array[(String, String)] = []
      for current in @lib.all_shells() {
        let parts : Array[String] = []
        for value in values {
          parts.push(current.quote(value))
        }
        entries.push((current.name(), json_array(parts)))
      }
      println(json_object(entries))
    } else {
      for current in @lib.all_shells() {
        let parts : Array[String] = []
        for value in values {
          parts.push(current.quote(value))
        }
        println(current.name() + ": " + parts.join(" "))
      }
    }
    return
  }
  let chosen = match shell {
    Some(value) => value
    None => @lib.Shell::Posix
  }
  let quoted : Array[String] = []
  for value in values {
    quoted.push(chosen.quote(value))
  }
  if json {
    println(json_array(quoted))
  } else {
    for value in quoted {
      println(value)
    }
  }
}

///|
fn join_values(
  values : Array[String],
  shell : @lib.Shell?,
  show_all : Bool,
  json : Bool,
) -> Unit {
  if show_all {
    if json {
      let entries : Array[(String, String)] = []
      for current in @lib.all_shells() {
        entries.push((current.name(), json_string(current.join(values))))
      }
      println(json_object(entries))
    } else {
      for current in @lib.all_shells() {
        println(current.name() + ": " + current.join(values))
      }
    }
    return
  }
  let chosen = match shell {
    Some(value) => value
    None => @lib.Shell::Posix
  }
  let line = chosen.join(values)
  if json {
    println(json_string(line))
  } else {
    println(line)
  }
}

///|
/// `render` prints one rendered command line for the selected shell. `native`
/// selects the PowerShell native-executable renderer, `batch` selects batch
/// percent escaping for cmd.exe, and `redirect` appends an output redirection.
fn render_values(
  values : Array[String],
  shell : @lib.Shell?,
  native : Bool,
  batch : Bool,
  redirect : String?,
) -> Unit {
  let chosen = match shell {
    Some(value) => value
    None => @lib.Shell::Posix
  }
  let command = @lib.Command::new(values[0]).args(values[1:].to_owned())
  let result = match redirect {
    Some(path) =>
      if batch {
        command.try_render(chosen, batch=true, redirect=path)
      } else if native {
        command.try_render(chosen, native=true, redirect=path)
      } else {
        command.try_render(chosen, redirect=path)
      }
    None =>
      if batch {
        command.try_render(chosen, batch=true)
      } else if native {
        command.try_render(chosen, native=true)
      } else {
        command.try_render(chosen)
      }
  }
  match result {
    Ok(line) => println(line)
    Err(error) => fail(error.describe())
  }
}

///|
/// Parsed command line options.
struct Flags {
  shell : @lib.Shell?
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
}

///|
/// Whether `token` looks like an option (`-c`, `--json`) rather than data.
fn looks_like_option(token : String) -> Bool {
  let chars = token.to_array()
  chars.length() > 1 && chars[0] == '-'
}

///|
/// Parse the tokens after the subcommand.
///
/// Options are only recognised before the first positional argument; after that
/// every token is data, like `getopt`. `--` ends option parsing explicitly, so a
/// value that starts with `-` can still be passed first, and an unknown option
/// is an error instead of being silently treated as an argument.
fn parse_flags(rest : Array[String]) -> Result[Parsed, String] {
  let mut shell : @lib.Shell? = None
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
    } else if token == "--shell" || token == "-s" {
      if i + 1 >= rest.length() {
        return Err("--shell needs a value")
      }
      match @lib.Shell::parse(rest[i + 1]) {
        Some(value) => shell = Some(value)
        None => return Err("unknown shell: " + rest[i + 1])
      }
      i = i + 2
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
      redirect = Some(rest[i + 1])
      i = i + 2
    } else if looks_like_option(token) {
      return Err(
        "unknown option: \{token} (put data that starts with `-` after `--`)",
      )
    } else {
      // Options end at the first positional, like getopt: everything after it
      // is data, so `join rm -rf "my dir"` works without `--`.
      only_positional = true
      positional.push(token)
      i = i + 1
    }
  }
  Ok({
    flags: { shell, comments, json, all: show_all, native, batch, redirect, },
    positional,
  })
}

///|
/// Reject options that have no meaning for the selected subcommand.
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
      if flags.native {
        let chosen_is_powershell = match flags.shell {
          Some(value) => value == @lib.Shell::PowerShell
          None => false
        }
        if !chosen_is_powershell {
          return Err("--native requires --shell powershell")
        }
      }
      if flags.batch {
        let chosen_is_cmd = match flags.shell {
          Some(value) => value == @lib.Shell::Cmd
          None => false
        }
        if !chosen_is_cmd {
          return Err("--batch requires --shell cmd")
        }
      }
    }
    _ => ()
  }
  Ok(())
}

///|
/// Run one subcommand with already parsed options.
fn dispatch(
  command : String,
  flags : Flags,
  positional : Array[String],
) -> Unit {
  match validate_flags(command, flags) {
    Err(message) => return fail(message)
    Ok(_) => ()
  }
  match command {
    "split" => {
      if positional.length() == 0 {
        return fail("split needs a command line")
      }
      if positional.length() > 1 {
        return fail(
          "split takes a single command line; quote it so it stays one argument",
        )
      }
      show_split(positional[0], flags.comments, flags.json)
    }
    "quote" => {
      if positional.length() == 0 {
        return fail("quote needs at least one value")
      }
      quote_values(positional, flags.shell, flags.all, flags.json)
    }
    "join" => {
      if positional.length() == 0 {
        return fail("join needs at least one argument")
      }
      join_values(positional, flags.shell, flags.all, flags.json)
    }
    "render" => {
      if positional.length() == 0 {
        return fail("render needs a program")
      }
      render_values(
        positional,
        flags.shell,
        flags.native,
        flags.batch,
        flags.redirect,
      )
    }
    _ => fail("unknown subcommand: " + command)
  }
}

///|
fn run(args : Array[String]) -> Unit {
  if args.length() == 0 {
    return fail("missing subcommand")
  }
  let command = args[0]
  let rest = args[1:].to_owned()
  if command == "help" || command == "--help" || command == "-h" {
    println(usage)
    return
  }
  match parse_flags(rest) {
    Err(message) => fail(message)
    Ok(parsed) => dispatch(command, parsed.flags, parsed.positional)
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
  run(cli_args())
}
