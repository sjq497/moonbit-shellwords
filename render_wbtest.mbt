///|
test "render internal: append_output_redirect keeps fail-closed values inert" {
  // Defense in depth: even if a future caller appends a redirection after a
  // fail-closed command string, no `>`/Out-File pipeline may be attached.
  let cmd_rem = append_output_redirect(cmd_line_break_rem, Cmd, "out.txt")
  assert_eq(cmd_rem, cmd_line_break_rem)
  let percent_notice = append_output_redirect(
    powershell_cmd_program_percent_notice,
    PowerShell,
    "out.txt",
  )
  assert_eq(percent_notice, powershell_cmd_program_percent_notice)
  let line_break_notice = append_output_redirect(
    powershell_cmd_line_break_notice,
    PowerShell,
    "out.txt",
  )
  assert_eq(line_break_notice, powershell_cmd_line_break_notice)
  // Ordinary redirects still render exactly as before.
  assert_eq(
    append_output_redirect("& 'python' 'a b'", PowerShell, "out[a].txt"),
    "& 'python' 'a b' | Out-File -LiteralPath 'out[a].txt'",
  )
  assert_eq(
    append_output_redirect("python 'a b'", Cmd, "out&x.txt"),
    "python 'a b' > \"out&x.txt\"",
  )
}
