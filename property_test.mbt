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
test "property: posix join then split is the identity" {
  @quickcheck.check(fn(args : Array[String]) {
    if property_argv_contains_nul(args) {
      true
    } else {
      let line = @shellwords.Shell::Posix.join(args)
      match @shellwords.split(line) {
        Ok(roundtrip) => roundtrip == args
        Err(_) => false
      }
    }
  })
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
        // Re-joining and re-splitting a successfully parsed line is stable.
        let rejoined = @shellwords.Shell::Posix.join(words)
        match @shellwords.split(rejoined) {
          Ok(again) => again == words
          Err(_) => false
        }
      }
      Err(_) => true
    }
  })
}
