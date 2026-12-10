// `shellwords` command line interface.
//
// Usage:
//   shellwords split   [--comments] [--json] <command-line>
//   shellwords quote   [--shell <posix|cmd|powershell>] <value>...
//   shellwords join    [--shell <posix|cmd|powershell>] <arg>...
//   shellwords help

///|
let usage : String =
  #|shellwords - quote, escape and split shell command lines
  #|
  #|Usage:
  #|  shellwords split [--comments] [--json] <command-line>
  #|  shellwords quote [--shell <posix|cmd|powershell>] <value>...
  #|  shellwords join  [--shell <posix|cmd|powershell>] <arg>...
  #|  shellwords help
  #|
  #|Examples:
  #|  shellwords split "git commit -m 'hello world'"
  #|  shellwords quote --shell posix "hello world"
  #|  shellwords join --shell cmd git commit -m "hello world"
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
    parts.push("\"" + json_escape(value) + "\"")
  }
  "[" + parts.join(", ") + "]"
}

///|
fn fail(message : String) -> Unit {
  println("shellwords: \{message}")
  println("")
  println(usage)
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
      println("shellwords: \{error.describe()}")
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
    for current in @lib.all_shells() {
      let parts : Array[String] = []
      for value in values {
        parts.push(current.quote(value))
      }
      println(current.name() + ": " + parts.join(" "))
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
) -> Unit {
  if show_all {
    for current in @lib.all_shells() {
      println(current.name() + ": " + current.join(values))
    }
    return
  }
  let chosen = match shell {
    Some(value) => value
    None => @lib.Shell::Posix
  }
  println(chosen.join(values))
}

///|
fn run(args : Array[String]) -> Unit {
  if args.length() == 0 {
    fail("missing subcommand")
  }
  let command = args[0]
  let rest = args[1:]
  if command == "help" || command == "--help" || command == "-h" {
    println(usage)
    return
  }
  let mut shell : @lib.Shell? = None
  let mut comments = false
  let mut json = false
  let mut show_all = false
  let positional : Array[String] = []
  let mut i = 0
  while i < rest.length() {
    let token = rest[i]
    if token == "--shell" || token == "-s" {
      if i + 1 >= rest.length() {
        fail("--shell needs a value")
      }
      match @lib.Shell::parse(rest[i + 1]) {
        Some(parsed) => shell = Some(parsed)
        None => fail("unknown shell: " + rest[i + 1])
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
    } else {
      positional.push(token)
      i = i + 1
    }
  }
  match command {
    "split" => {
      if positional.length() == 0 {
        fail("split needs a command line")
      }
      show_split(positional.join(" "), comments, json)
    }
    "quote" => {
      if positional.length() == 0 {
        fail("quote needs at least one value")
      }
      quote_values(positional, shell, show_all, json)
    }
    "join" => {
      if positional.length() == 0 {
        fail("join needs at least one argument")
      }
      join_values(positional, shell, show_all)
    }
    _ => fail("unknown subcommand: " + command)
  }
}

///|
fn main {
  let argv = @env.args()
  let args : Array[String] = []
  let mut i = 1
  while i < argv.length() {
    args.push(argv[i])
    i = i + 1
  }
  run(args)
}
