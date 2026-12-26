// Redirect rendering helpers shared by every shell family. PowerShell's
// provider/wildcard and leading-tilde rules live here rather than in the
// native-argument marshaling file.

///|
/// Whether a PowerShell redirection target contains provider wildcard
/// characters and therefore must go through `Out-File -LiteralPath`.
fn has_powershell_wildcard(value : String) -> Bool {
  for c in value {
    if c == '*' || c == '?' || c == '[' || c == ']' {
      return true
    }
  }
  false
}

///|
/// PowerShell expands a leading `~` in provider paths even inside single
/// quotes and with `Out-File -LiteralPath`, so `'~/out.txt'` would silently
/// write to the user's home directory instead of a literal `~` directory.
/// Prefixing `./` keeps the path relative and literal (`./~/out.txt`), which
/// both `>` and `-LiteralPath` resolve without tilde expansion.
///
/// Provider-qualified paths (`FileSystem::~/out.txt`,
/// `Microsoft.PowerShell.Core\FileSystem::~/out.txt`) also expand `~` after
/// the provider separator; insert `./` immediately after the first `::` when
/// the prefix names the FileSystem provider and the remainder starts with `~`.
/// Later `::` sequences are part of the path, not provider separators, and
/// paths without a known provider prefix are left untouched.
fn powershell_literal_path(path : String) -> String {
  let chars = path.to_array()
  if chars.length() > 0 && chars[0] == '~' {
    return "./" + path
  }
  let mut first_sep = -1
  let mut i = 0
  while i + 1 < chars.length() {
    if chars[i] == ':' && chars[i + 1] == ':' {
      first_sep = i + 2
      break
    }
    i = i + 1
  }
  if first_sep >= 0 && first_sep < chars.length() && chars[first_sep] == '~' {
    let prefix = StringBuilder()
    let mut j = 0
    while j < first_sep {
      prefix.write_char(chars[j])
      j = j + 1
    }
    let prefix_text = prefix.to_string()
    if !prefix_text.to_lower().has_suffix("filesystem::") {
      return path
    }
    let rest = StringBuilder()
    let mut k = first_sep
    while k < chars.length() {
      rest.write_char(chars[k])
      k = k + 1
    }
    return prefix_text + "./" + rest.to_string()
  }
  path
}

///|
/// PowerShell redirection suffix for `path`: `>` normally, or `Out-File
/// -LiteralPath` when the path contains provider wildcard characters. A
/// leading `~` is neutralised with `./` first so it cannot expand to the home
/// directory.
fn powershell_redirect_suffix(path : String) -> String {
  let literal_path = powershell_literal_path(path)
  let quoted_path = quote_powershell(literal_path)
  if has_powershell_wildcard(literal_path) {
    " | Out-File -LiteralPath " + quoted_path
  } else {
    " > " + quoted_path
  }
}

///|
/// Append an output redirection for `path`.
///
/// PowerShell resolves `>` targets as provider wildcard patterns even when the
/// path is quoted, so paths containing `*`, `?`, `[` or `]` use
/// `Out-File -LiteralPath` instead.
fn append_output_redirect(
  command : String,
  shell : Shell,
  path : String,
) -> String {
  if shell == Cmd &&
    (contains_cmd_line_break(path) || command == cmd_line_break_rem) {
    return cmd_line_break_rem
  }
  if shell == PowerShell &&
    (
      command == powershell_cmd_program_percent_notice ||
      command == powershell_cmd_line_break_notice
    ) {
    // A fail-closed notice must stay inert even when a caller appends a
    // redirect. Appending `> path` would make evaluating the notice create or
    // overwrite a file with its text.
    return command
  }
  match shell {
    PowerShell => command + powershell_redirect_suffix(path)
    _ => "\{command} > \{shell.quote(path)}"
  }
}
