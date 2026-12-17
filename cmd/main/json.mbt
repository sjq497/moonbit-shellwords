// Minimal deterministic JSON serialization for CLI output. The CLI only emits
// strings, string arrays and flat string-valued objects, so a tiny serializer
// keeps the executable free of extra dependencies.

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
