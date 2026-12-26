// Minimal deterministic JSON serialization for CLI output. The CLI only emits
// strings, string arrays and flat string-valued objects, so a tiny serializer
// keeps the executable free of extra dependencies.

///|
/// Two lowercase hex digits for a byte in `0 .. 255`, taken from a lookup
/// table so no numeric to char conversion is needed.
fn hex_pair(value : Int32) -> String {
  let digits = "0123456789abcdef"
  let hi = value / 16
  let lo = value % 16
  digits[hi:hi + 1].to_owned() + digits[lo:lo + 1].to_owned()
}

///|
/// Escape a user-supplied token for a one-line human diagnostic.
///
/// Unlike [`json_escape`], ordinary backslashes stay readable (Windows paths
/// are common selectors), while C0 controls, DEL/C1 controls (including NEL
/// and the CSI character), and Unicode line/paragraph separators are rendered
/// as `\n`/`\r`/`\t`/`\uXXXX` so a hostile token cannot break the diagnostic
/// onto multiple visual lines or inject terminal control sequences.
fn diagnostic_escape(text : String) -> String {
  let buf = StringBuilder()
  for c in text {
    match c {
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      _ => {
        let code = c.to_int()
        if c.is_ascii_control() || (code >= 0x7F && code <= 0x9F) {
          buf.write_string("\\u00" + hex_pair(code))
        } else if code == 0x2028 || code == 0x2029 {
          buf.write_string("\\u" + hex_pair(code / 256) + hex_pair(code % 256))
        } else {
          buf.write_char(c)
        }
      }
    }
  }
  buf.to_string()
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
