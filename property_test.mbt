// Property based tests: quoting followed by splitting must reproduce the
// original argv exactly, for arbitrary inputs. NUL is skipped because OS argv
// strings cannot contain U+0000 and `split` rejects it.

///|
fn property_contains_nul(value : String) -> Bool {
  for c in value {
    if c.to_int() == 0 {
      return true
    }
  }
  false
}

///|
fn property_argv_contains_nul(args : Array[String]) -> Bool {
  for value in args {
    if property_contains_nul(value) {
      return true
    }
  }
  false
}

///|
/// Whether `program` is rendered through an external launcher in POSIX
/// program position. Mirrors the library's program-position policy:
/// `-`/`noglob` get `command`, while leading-`%` job-spec names and
/// code-executing builtins get `command env`.
fn expected_posix_launcher(program : String) -> Array[String] {
  if program == "-" || program == "noglob" {
    ["command"]
  } else if program == "eval" ||
    program == "exec" ||
    program == "command" ||
    program == "builtin" ||
    program == "." ||
    program == "source" ||
    program == "trap" ||
    program == "time" ||
    (program.length() > 0 && program[0:1].to_owned() == "%") {
    ["command", "env"]
  } else {
    []
  }
}

///|
/// `Shell::Posix.join` adds a launcher prefix for zsh precommand names,
/// leading-`%` job-spec names and code-executing builtins, so join -> split
/// yields the prefix words followed by the original argv.
fn expected_posix_join_roundtrip(args : Array[String]) -> Array[String] {
  let expected : Array[String] = []
  if args.length() > 0 {
    for word in expected_posix_launcher(args[0]) {
      expected.push(word)
    }
  }
  for arg in args {
    expected.push(arg)
  }
  expected
}

///|
test "property: posix join then split is the identity" {
  @quickcheck.check(fn(args : Array[String]) {
    if property_argv_contains_nul(args) {
      true
    } else {
      let line = @shellwords.Shell::Posix.join(args)
      match @shellwords.split(line) {
        Ok(roundtrip) => roundtrip == expected_posix_join_roundtrip(args)
        Err(_) => false
      }
    }
  })
}

///|
test "property: zsh precommand program names get the command prefix" {
  assert_eq(
    @shellwords.split(@shellwords.Shell::Posix.join(["-", "x"])).unwrap(),
    ["command", "-", "x"],
  )
  assert_eq(
    @shellwords.split(@shellwords.Shell::Posix.join(["noglob", "x"])).unwrap(),
    ["command", "noglob", "x"],
  )
  // Only the program position is special; `-`/`noglob` in argument position
  // stay ordinary words.
  assert_eq(
    @shellwords.split(@shellwords.Shell::Posix.join(["echo", "-", "noglob"])).unwrap(),
    ["echo", "-", "noglob"],
  )
}

///|
test "property: quote then split yields a single word" {
  @quickcheck.check(fn(value : String) {
    if property_contains_nul(value) {
      true
    } else {
      let quoted = @shellwords.quote_posix(value)
      match @shellwords.split(quoted) {
        Ok(words) => words == [value]
        Err(_) => false
      }
    }
  })
}

///|
test "property: quote_posix_mixed also roundtrips" {
  @quickcheck.check(fn(value : String) {
    if property_contains_nul(value) {
      true
    } else {
      let quoted = @shellwords.quote_posix_mixed(value)
      match @shellwords.split(quoted) {
        Ok(words) => words == [value]
        Err(_) => false
      }
    }
  })
}

///|
test "property: splitting never panics and results are quote-stable" {
  @quickcheck.check(fn(line : String) {
    match @shellwords.split(line) {
      Ok(words) => {
        // Re-joining and re-splitting a successfully parsed line is stable,
        // except that the documented zsh precommand prefix adds `command` in
        // program position for `-`/`noglob`.
        let rejoined = @shellwords.Shell::Posix.join(words)
        match @shellwords.split(rejoined) {
          Ok(again) => again == expected_posix_join_roundtrip(words)
          Err(_) => false
        }
      }
      Err(_) => true
    }
  })
}
