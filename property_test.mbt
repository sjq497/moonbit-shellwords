// Property based tests: quoting followed by splitting must reproduce the
// original argv exactly, for arbitrary inputs.

///|
test "property: posix join then split is the identity" {
  @quickcheck.check(fn(args : Array[String]) {
    let line = @shellwords.Shell::Posix.join(args)
    match @shellwords.split(line) {
      Ok(roundtrip) => roundtrip == args
      Err(_) => false
    }
  })
}

///|
test "property: quote then split yields a single word" {
  @quickcheck.check(fn(value : String) {
    let quoted = @shellwords.quote_posix(value)
    match @shellwords.split(quoted) {
      Ok(words) => words == [value]
      Err(_) => false
    }
  })
}

///|
test "property: quote_posix_mixed also roundtrips" {
  @quickcheck.check(fn(value : String) {
    let quoted = @shellwords.quote_posix_mixed(value)
    match @shellwords.split(quoted) {
      Ok(words) => words == [value]
      Err(_) => false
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
