// Tests for shell profiles, render modes and program-position hardening.

///|
test "profile: concrete profiles map to quoting families" {
  assert_eq(@shellwords.all_profiles().length(), 12)
  // Every profile round-trips through its canonical name and exposes
  // capabilities consistent with its quoting family.
  for profile in @shellwords.all_profiles() {
    assert_eq(@shellwords.ShellProfile::parse(profile.name()).unwrap(), profile)
    assert_eq(
      profile.supports_native(),
      profile.family() == @shellwords.Shell::PowerShell,
    )
    assert_eq(
      profile.supports_batch(),
      profile.family() == @shellwords.Shell::Cmd,
    )
  }
  let zsh = @shellwords.ShellProfile::parse("zsh").unwrap()
  assert_eq(zsh.name(), "zsh")
  assert_eq(zsh.family(), @shellwords.Shell::Posix)
  assert_eq(zsh.supports_native(), false)
  assert_eq(zsh.supports_batch(), false)
  let git_bash = @shellwords.ShellProfile::parse("Git Bash").unwrap()
  assert_eq(git_bash.name(), "git-bash")
  assert_eq(git_bash.family(), @shellwords.Shell::Posix)
  let cmd = @shellwords.ShellProfile::parse("cmd.exe").unwrap()
  assert_eq(cmd.family(), @shellwords.Shell::Cmd)
  assert_eq(cmd.supports_batch(), true)
  assert_eq(cmd.supports_native(), false)
  let ps5 = @shellwords.ShellProfile::parse("powershell.exe").unwrap()
  assert_eq(ps5, @shellwords.ShellProfile::PowerShell5)
  assert_eq(ps5.family(), @shellwords.Shell::PowerShell)
  assert_eq(ps5.supports_native(), true)
  assert_eq(ps5.supports_batch(), false)
  let pwsh = @shellwords.ShellProfile::parse("pwsh.exe").unwrap()
  assert_eq(pwsh, @shellwords.ShellProfile::Pwsh7)
  assert_eq(pwsh.family(), @shellwords.Shell::PowerShell)
  assert_eq(
    @shellwords.ShellProfile::parse("Windows PowerShell 5.1"),
    Some(@shellwords.ShellProfile::PowerShell5),
  )
  let fish = @shellwords.ShellProfile::parse("fish").unwrap()
  assert_eq(fish.name(), "fish")
  assert_eq(fish.family(), @shellwords.Shell::Fish)
  assert_eq(fish.supports_native(), false)
  assert_eq(fish.supports_batch(), false)
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/fish"),
    Some(@shellwords.ShellProfile::Fish),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("fish.exe"),
    Some(@shellwords.ShellProfile::Fish),
  )
  assert_eq(@shellwords.ShellProfile::parse("nu"), None)
}

///|
test "profile: single alias registry keeps both parsers in sync" {
  let bare_aliases : Array[(String, @shellwords.ShellProfile)] = [
    ("git_bash", @shellwords.ShellProfile::GitBash),
    ("gitforwindows", @shellwords.ShellProfile::GitBash),
    ("git for windows", @shellwords.ShellProfile::GitBash),
    ("cmdline", @shellwords.ShellProfile::Cmd),
    ("ps5", @shellwords.ShellProfile::PowerShell5),
    ("winps", @shellwords.ShellProfile::PowerShell5),
    ("ps7", @shellwords.ShellProfile::Pwsh7),
  ]
  for entry in bare_aliases {
    let (selector, expected) = entry
    assert_eq(@shellwords.ShellProfile::parse(selector), Some(expected))
    assert_eq(@shellwords.Shell::parse(selector), Some(expected.family()))
  }
  let path_ambiguous = [
    "/usr/bin/git_bash", "git_bash.exe", "/usr/bin/gitforwindows", "gitforwindows.exe",
    "/usr/bin/cmdline", "cmdline.exe", "/usr/bin/ps5", "ps5.exe", "/usr/bin/winps",
    "winps.exe", "/usr/bin/ps7", "ps7.exe", "git for windows.exe", "/usr/bin/git bash",
    "git bash.exe", "C:/x/powershell 5", "powershell 5.exe", "/usr/bin/powershell 5.1",
    "powershell 5.1.exe", "windows powershell.exe", "/usr/bin/windows powershell 5.1",
    "pwsh 7.exe", "/usr/bin/powershell 7", "bash .exe", "C:\\tmp\\bash .exe", "fish .exe",
    "powershell .exe", "zsh .exe", "/usr/bin/git-bash .exe",
  ]
  for selector in path_ambiguous {
    assert_eq(@shellwords.ShellProfile::parse(selector), None)
    assert_eq(@shellwords.Shell::parse(selector), None)
  }
  // Multi-word aliases remain available as bare selectors.
  assert_eq(
    @shellwords.ShellProfile::parse("git bash"),
    Some(@shellwords.ShellProfile::GitBash),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("powershell 5.1"),
    Some(@shellwords.ShellProfile::PowerShell5),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("pwsh 7"),
    Some(@shellwords.ShellProfile::Pwsh7),
  )
  // PowerShell 7 preview installs ship `pwsh-preview.exe`.
  assert_eq(
    @shellwords.ShellProfile::parse("pwsh-preview"),
    Some(@shellwords.ShellProfile::Pwsh7),
  )
  assert_eq(
    @shellwords.ShellProfile::parse(
      "C:\\Program Files\\PowerShell\\7-preview\\pwsh-preview.exe",
    ),
    Some(@shellwords.ShellProfile::Pwsh7),
  )
  // Executable paths resolve by basename: Git Bash / MSYS2 installs point at
  // the same `bash.exe`/`zsh.exe`; declare the host profile explicitly with
  // `git-bash`/`msys2` when host-specific metadata matters.
  let executable_paths : Array[(String, @shellwords.ShellProfile)] = [
    ("C:\\Program Files\\Git\\bin\\bash.exe", @shellwords.ShellProfile::Bash),
    ("C:\\Program Files\\Git\\usr\\bin\\zsh.exe", @shellwords.ShellProfile::Zsh),
    ("/usr/bin/pwsh", @shellwords.ShellProfile::Pwsh7),
    ("powershell.exe", @shellwords.ShellProfile::PowerShell5),
    ("C:\\Windows\\System32\\cmd.exe", @shellwords.ShellProfile::Cmd),
  ]
  for entry in executable_paths {
    let (path, expected) = entry
    assert_eq(@shellwords.ShellProfile::parse(path), Some(expected))
    assert_eq(@shellwords.Shell::parse(path), Some(expected.family()))
  }
}

///|
test "profile: profile-first quote and render delegate to the family" {
  let command = @shellwords.Command::new("if").arg("a b")
  for profile in @shellwords.all_profiles() {
    assert_eq(profile.quote("a b"), profile.family().quote("a b"))
    assert_eq(profile.join(["if", "a b"]), profile.family().join(["if", "a b"]))
    assert_eq(
      profile.join_args(["a b", "-n"]),
      profile.family().join_args(["a b", "-n"]),
    )
    assert_eq(
      profile.try_join(["if", "a b"]),
      profile.family().try_join(["if", "a b"]),
    )
    assert_eq(command.render_profile(profile), command.render(profile.family()))
  }
  assert_eq(
    @shellwords.ShellProfile::Zsh.join(["noglob", "ARG"]),
    "command 'noglob' ARG",
  )
  assert_eq(@shellwords.ShellProfile::Cmd.join(["if", "ARG"]), "\"if\" ARG")
  assert_eq(
    @shellwords.ShellProfile::PowerShell5.join(["if", "ARG"]),
    "& 'if' ARG",
  )
  assert_eq(
    @shellwords.ShellProfile::Cmd.try_join(["echo", "a\nb"]),
    Err(@shellwords.RenderError::CmdLineBreak),
  )
}

///|
test "profile: try_render_profile selects strict modes" {
  let native = @shellwords.Command::new("python")
    .arg("dump.py")
    .arg("")
    .arg("a\"b")
  assert_eq(
    native.try_render_profile(
      @shellwords.ShellProfile::PowerShell5,
      @shellwords.RenderMode::Native,
    ),
    Ok(native.render_powershell_native()),
  )
  let percent = @shellwords.Command::new("python").arg("a%b")
  assert_eq(
    percent.try_render_profile(
      @shellwords.ShellProfile::Cmd,
      @shellwords.RenderMode::Batch,
    ),
    Ok("python a%%b"),
  )
  assert_eq(
    percent.try_render_profile(
      @shellwords.ShellProfile::Bash,
      @shellwords.RenderMode::Batch,
    ),
    Err(
      @shellwords.RenderError::UnsupportedMode(
        @shellwords.RenderMode::Batch,
        @shellwords.Shell::Posix,
      ),
    ),
  )
  assert_eq(
    percent.try_render_profile(
      @shellwords.ShellProfile::Cmd,
      @shellwords.RenderMode::Native,
    ),
    Err(
      @shellwords.RenderError::UnsupportedMode(
        @shellwords.RenderMode::Native,
        @shellwords.Shell::Cmd,
      ),
    ),
  )
  assert_eq(
    percent.try_render_profile(
      @shellwords.ShellProfile::GitBash,
      @shellwords.RenderMode::Native,
    ),
    Err(
      @shellwords.RenderError::UnsupportedMode(
        @shellwords.RenderMode::Native,
        @shellwords.Shell::Posix,
      ),
    ),
  )
  let language = percent.render_profile(@shellwords.ShellProfile::PowerShell5)
  assert_true(language.contains("GetCommand('python'"))
  let redirected = percent
    .try_render_profile(
      @shellwords.ShellProfile::PowerShell5,
      @shellwords.RenderMode::Language,
      redirect="a[b].txt",
    )
    .unwrap()
  // Every runtime branch redirects its own invocation; the redirect is not
  // appended after the whole guard, where it would also turn a fail-closed
  // cmd-target notice into a file-writing pipeline.
  assert_true(
    redirected.contains(
      "& 'python' '^\"a^%b^\"' | Out-File -LiteralPath 'a[b].txt'",
    ),
  )
  assert_true(
    redirected.contains("& 'python' 'a%b' | Out-File -LiteralPath 'a[b].txt'"),
  )
  assert_eq(
    redirected.has_suffix("} | Out-File -LiteralPath 'a[b].txt'"),
    false,
  )
}

///|
test "profile: shell parser accepts paths and concrete aliases" {
  assert_eq(
    @shellwords.Shell::parse("/usr/bin/zsh"),
    Some(@shellwords.Shell::Posix),
  )
  assert_eq(
    @shellwords.Shell::parse("C:\\Program Files\\Git\\bin\\bash.exe"),
    Some(@shellwords.Shell::Posix),
  )
  assert_eq(@shellwords.Shell::parse("mksh"), Some(@shellwords.Shell::Posix))
  assert_eq(
    @shellwords.Shell::parse("git-bash"),
    Some(@shellwords.Shell::Posix),
  )
  assert_eq(@shellwords.Shell::parse("fish"), Some(@shellwords.Shell::Fish))
  assert_eq(
    @shellwords.Shell::parse("powershell5"),
    Some(@shellwords.Shell::PowerShell),
  )
  assert_eq(
    @shellwords.Shell::parse("pwsh7.exe"),
    Some(@shellwords.Shell::PowerShell),
  )
  assert_eq(
    @shellwords.Shell::parse("C:\\Windows\\System32\\cmd.exe"),
    Some(@shellwords.Shell::Cmd),
  )
  // Ambiguous bare aliases are not applied to paths or `.exe` names.
  assert_eq(@shellwords.Shell::parse("/usr/bin/ps"), None)
  assert_eq(@shellwords.Shell::parse("/usr/bin/win"), None)
  assert_eq(@shellwords.Shell::parse("/usr/bin/ps5"), None)
  assert_eq(@shellwords.Shell::parse("/usr/bin/ps7"), None)
  assert_eq(@shellwords.Shell::parse("/usr/bin/winps"), None)
  assert_eq(@shellwords.Shell::parse("/usr/bin/git_bash"), None)
  assert_eq(@shellwords.Shell::parse("ps.exe"), None)
  assert_eq(@shellwords.Shell::parse("ps1.exe"), None)
  assert_eq(@shellwords.Shell::parse("ps5.exe"), None)
  assert_eq(@shellwords.Shell::parse("win.exe"), None)
  assert_eq(@shellwords.Shell::parse("winps.exe"), None)
  assert_eq(@shellwords.Shell::parse("cmdline.exe"), None)
  assert_eq(@shellwords.Shell::parse("shell.exe"), None)
  assert_eq(@shellwords.Shell::parse("ps7.exe"), None)
  // ShellProfile::parse follows the same path/exe rule, so the two parsers
  // cannot disagree on a selector accepted by the CLI.
  assert_eq(@shellwords.ShellProfile::parse("/usr/bin/ps5"), None)
  assert_eq(@shellwords.ShellProfile::parse("ps5.exe"), None)
  assert_eq(@shellwords.ShellProfile::parse("/usr/bin/git_bash"), None)
  assert_eq(
    @shellwords.ShellProfile::parse("git_bash"),
    Some(@shellwords.ShellProfile::GitBash),
  )
  assert_eq(
    @shellwords.ShellProfile::parse(
      "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe",
    ),
    Some(@shellwords.ShellProfile::PowerShell5),
  )
  assert_eq(@shellwords.Shell::parse("posix"), Some(@shellwords.Shell::Posix))
  assert_eq(@shellwords.Shell::parse("/bin/posix"), None)
  assert_eq(@shellwords.Shell::parse("posix.exe"), None)
  assert_eq(@shellwords.Shell::parse("windows"), Some(@shellwords.Shell::Cmd))
  assert_eq(@shellwords.Shell::parse("ps"), Some(@shellwords.Shell::PowerShell))
  // Bare `powershell` is the family alias; only executable/path forms and
  // explicit powershell5 aliases name the Windows PowerShell 5.1 profile.
  assert_eq(@shellwords.ShellProfile::parse("powershell"), None)
  assert_eq(
    @shellwords.Shell::parse("powershell"),
    Some(@shellwords.Shell::PowerShell),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("powershell.exe"),
    Some(@shellwords.ShellProfile::PowerShell5),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("powershell5"),
    Some(@shellwords.ShellProfile::PowerShell5),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/powershell"),
    Some(@shellwords.ShellProfile::PowerShell5),
  )
  // Path-style profile parsing accepts every unambiguous POSIX executable
  // name, including sh/dash/ksh/ksh93.
  assert_eq(
    @shellwords.ShellProfile::parse("/bin/sh"),
    Some(@shellwords.ShellProfile::Sh),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/dash"),
    Some(@shellwords.ShellProfile::Dash),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/ksh"),
    Some(@shellwords.ShellProfile::Ksh),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/ksh93"),
    Some(@shellwords.ShellProfile::Ksh),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("C:\\Program Files\\Git\\bin\\bash.exe"),
    Some(@shellwords.ShellProfile::Bash),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("C:\\Windows\\System32\\cmd.exe"),
    Some(@shellwords.ShellProfile::Cmd),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/pwsh"),
    Some(@shellwords.ShellProfile::Pwsh7),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/msys2"),
    Some(@shellwords.ShellProfile::Msys2),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/mksh"),
    Some(@shellwords.ShellProfile::Mksh),
  )
  assert_eq(
    @shellwords.ShellProfile::parse("/usr/bin/git-bash"),
    Some(@shellwords.ShellProfile::GitBash),
  )
  assert_eq(
    @shellwords.Shell::parse("pwsh7.exe"),
    Some(@shellwords.Shell::PowerShell),
  )
  assert_eq(
    @shellwords.Shell::parse("powershell.exe"),
    Some(@shellwords.Shell::PowerShell),
  )
  assert_eq(
    @shellwords.Shell::parse("pwsh.exe"),
    Some(@shellwords.Shell::PowerShell),
  )
  assert_eq(
    @shellwords.Shell::parse("bash.exe"),
    Some(@shellwords.Shell::Posix),
  )
  assert_eq(@shellwords.Shell::parse("cmd.exe"), Some(@shellwords.Shell::Cmd))
  assert_eq(
    @shellwords.Shell::parse("/usr/bin/pwsh"),
    Some(@shellwords.Shell::PowerShell),
  )
  assert_eq(@shellwords.Shell::parse("auto"), None)
  assert_eq(@shellwords.Shell::PowerShell.supports_native(), true)
  assert_eq(@shellwords.Shell::Cmd.supports_batch(), true)
  assert_eq(@shellwords.Shell::Posix.supports_native(), false)
  assert_eq(@shellwords.Shell::Fish.supports_native(), false)
  assert_eq(@shellwords.Shell::Fish.supports_batch(), false)
}

///|
test "render mode: names, parsing and strict compatibility" {
  assert_eq(@shellwords.RenderMode::Language.name(), "language")
  assert_eq(@shellwords.RenderMode::Native.name(), "native")
  assert_eq(@shellwords.RenderMode::Batch.name(), "batch")
  assert_eq(
    @shellwords.RenderMode::parse("NATIVE"),
    Some(@shellwords.RenderMode::Native),
  )
  assert_eq(
    @shellwords.RenderMode::parse("default"),
    Some(@shellwords.RenderMode::Language),
  )
  assert_eq(
    @shellwords.RenderMode::parse("batch"),
    Some(@shellwords.RenderMode::Batch),
  )
  assert_eq(@shellwords.RenderMode::parse("bogus"), None)

  let cmd = @shellwords.Command::new("python").arg("a%b")
  assert_eq(
    cmd.try_render_mode(@shellwords.Shell::Cmd, @shellwords.RenderMode::Batch),
    Ok("python a%%b"),
  )
  assert_eq(
    cmd.try_render_mode(@shellwords.Shell::Cmd, @shellwords.RenderMode::Native),
    Err(
      @shellwords.RenderError::UnsupportedMode(
        @shellwords.RenderMode::Native,
        @shellwords.Shell::Cmd,
      ),
    ),
  )
  assert_eq(
    cmd.try_render_mode(@shellwords.Shell::Posix, @shellwords.RenderMode::Batch),
    Err(
      @shellwords.RenderError::UnsupportedMode(
        @shellwords.RenderMode::Batch,
        @shellwords.Shell::Posix,
      ),
    ),
  )
  assert_eq(
    @shellwords.RenderError::UnsupportedMode(
      @shellwords.RenderMode::Batch,
      @shellwords.Shell::Posix,
    ).describe(),
    "batch mode is not supported by the posix shell family",
  )
  let native = @shellwords.Command::new("python").arg("hello world")
  assert_eq(
    native.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Native,
    ),
    Ok(native.render_powershell_native()),
  )
  assert_eq(
    native.try_render_mode(
      @shellwords.Shell::PowerShell,
      @shellwords.RenderMode::Language,
      redirect="a[b].txt",
    ),
    Ok("& 'python' 'hello world' | Out-File -LiteralPath 'a[b].txt'"),
  )
}

///|
test "cmd checked rendering rejects CR/LF command injection" {
  let newline = @shellwords.Command::new("echo").arg("a\n echo PWNED")
  assert_eq(
    newline.try_render_mode(
      @shellwords.Shell::Cmd,
      @shellwords.RenderMode::Language,
    ),
    Err(@shellwords.RenderError::CmdLineBreak),
  )
  assert_eq(
    newline.try_render_mode(
      @shellwords.Shell::Cmd,
      @shellwords.RenderMode::Batch,
    ),
    Err(@shellwords.RenderError::CmdLineBreak),
  )
  assert_eq(
    @shellwords.Command::new("echo")
    .arg("ok")
    .try_render_mode(
      @shellwords.Shell::Cmd,
      @shellwords.RenderMode::Language,
      redirect="out\r\n.txt",
    ),
    Err(@shellwords.RenderError::CmdLineBreak),
  )
  assert_eq(
    @shellwords.Command::new("prog\r\nrem").try_render_mode(
      @shellwords.Shell::Cmd,
      @shellwords.RenderMode::Language,
    ),
    Err(@shellwords.RenderError::CmdLineBreak),
  )
  assert_eq(
    @shellwords.RenderError::CmdLineBreak.describe(),
    "CR/LF is not representable in a cmd.exe command line",
  )
  // Other shells may legitimately carry newlines inside single/double quotes.
  assert_eq(
    @shellwords.Command::new("printf")
    .arg("a\nb")
    .try_render_mode(@shellwords.Shell::Posix, @shellwords.RenderMode::Language),
    Ok("printf 'a\nb'"),
  )
  // Unchecked batch rendering fails closed with a harmless rem line.
  let rem_line = "rem shellwords: CR/LF is not valid in a batch file"
  assert_eq(
    @shellwords.Command::new("echo").arg("a\nb").render_cmd_batch(),
    rem_line,
  )
  assert_eq(@shellwords.Command::new("a\nb").render_cmd_batch(), rem_line)
  assert_eq(
    @shellwords.Command::new("echo").render_cmd_batch(redirect="a\r\nb"),
    rem_line,
  )
  assert_eq(@shellwords.quote_cmd_batch("a\r\nb"), "ab")
  // Checked join uses the same cmd boundary; other families keep newlines.
  assert_eq(
    @shellwords.Shell::Cmd.try_join(["echo", "a\n echo PWNED"]),
    Err(@shellwords.RenderError::CmdLineBreak),
  )
  assert_eq(
    @shellwords.Shell::Cmd.try_join(["a\rb", "ARG"]),
    Err(@shellwords.RenderError::CmdLineBreak),
  )
  assert_eq(
    @shellwords.Shell::Posix.try_join(["echo", "a\nb"]),
    Ok("echo 'a\nb'"),
  )
  // Unchecked Cmd renderers also fail closed instead of emitting CR/LF.
  let rem_render = "rem shellwords: CR/LF is not valid in a cmd.exe command line"
  let hostile = @shellwords.Command::new("@x\"\r\npwned\r\nrem ").arg("ARG")
  assert_eq(hostile.render(@shellwords.Shell::Cmd), rem_render)
  assert_eq(
    hostile.render_cmd_batch(),
    "rem shellwords: CR/LF is not valid in a batch file",
  )
  assert_eq(
    @shellwords.Command::new("echo").render_redirect(
      @shellwords.Shell::Cmd,
      "out\npwned.txt",
    ),
    rem_render,
  )
  assert_eq(@shellwords.Shell::Cmd.join(["echo", "a\npwned"]), rem_render)
  assert_eq(@shellwords.Shell::Cmd.join_args(["echo", "a\npwned"]), rem_render)
  assert_eq(
    @shellwords.Shell::Posix.join(["echo", "a\npwned"]),
    "echo 'a\npwned'",
  )
}

///|
test "cmd program position: leading @ with embedded quote is caret-escaped" {
  let payload = "@x\"&echo PWNED&rem \""
  let cmd = @shellwords.Command::new(payload).arg("ARG")
  assert_eq(
    cmd.render(@shellwords.Shell::Cmd),
    "^\"@x\\^\"^&echo^ PWNED^&rem^ \\^\"^\" ARG",
  )
  assert_eq(
    cmd.render_cmd_batch(),
    "^\"@x\\^\"^&echo^ PWNED^&rem^ \\^\"^\" ARG",
  )
  // Plain reserved names keep their simple double-quoted form.
  assert_eq(
    @shellwords.Command::new("@foo").arg("ARG").render(@shellwords.Shell::Cmd),
    "\"@foo\" ARG",
  )
  assert_eq(
    @shellwords.Command::new("if").arg("ARG").render(@shellwords.Shell::Cmd),
    "\"if\" ARG",
  )
  // Batch percent doubling still applies after the caret layer.
  assert_eq(
    @shellwords.Command::new("@x\"&%PATH%").render_cmd_batch(),
    "^\"@x\\^\"^&%%PATH%%^\"",
  )
  // A forced-quoted command-position word containing `%` also uses the caret
  // layer (not plain double quotes, where cmd.exe would expand %VAR%).
  assert_eq(
    @shellwords.Command::new("rem%PATH%")
    .arg("ARG")
    .render(@shellwords.Shell::Cmd),
    "^\"rem^%PATH^%^\" ARG",
  )
}

///|
test "cmd program position: labels and rem-prefixed names are quoted" {
  for
    program in [
      ":foo", "::label", "rem.x", "rem+x", "rem[x", "rem]x", "remx", "REM",
    ] {
    let expected = "\"" + program + "\" ARG"
    let cmd = @shellwords.Command::new(program).arg("ARG")
    assert_eq(cmd.render(@shellwords.Shell::Cmd), expected)
    assert_eq(cmd.render_cmd_batch(), expected)
    assert_eq(@shellwords.Shell::Cmd.join([program, "ARG"]), expected)
  }
  // Plain `rem` still uses the simple quoted form, and ordinary names stay bare.
  assert_eq(
    @shellwords.Command::new("rem").arg("ARG").render(@shellwords.Shell::Cmd),
    "\"rem\" ARG",
  )
  assert_eq(
    @shellwords.Command::new("python").arg("ARG").render(@shellwords.Shell::Cmd),
    "python ARG",
  )
}

///|
test "cmd program position: relative forward-slash paths are quoted" {
  for
    program in [
      "sub/tool.exe", "./tool.exe", "../tool.exe", "C:/tools/tool.exe", "//server/share/tool.exe",
    ] {
    let expected = "\"" + program + "\" ARG"
    let cmd = @shellwords.Command::new(program).arg("ARG")
    assert_eq(cmd.render(@shellwords.Shell::Cmd), expected)
    assert_eq(cmd.render_cmd_batch(), expected)
    assert_eq(@shellwords.Shell::Cmd.join([program, "ARG"]), expected)
    assert_eq(
      cmd.try_render_mode(
        @shellwords.Shell::Cmd,
        @shellwords.RenderMode::Language,
      ),
      Ok(expected),
    )
  }
  // Backslash paths do not trigger cmd's `/switch` split and stay compact.
  assert_eq(
    @shellwords.Command::new("sub\\tool.exe")
    .arg("ARG")
    .render(@shellwords.Shell::Cmd),
    "sub\\tool.exe ARG",
  )
}

///|
test "powershell program position: literal tilde paths get ./ prefix" {
  for program in ["~/tool.exe", "~user/tool.exe", "~"] {
    let expected = "& './" + program + "' ARG"
    let cmd = @shellwords.Command::new(program).arg("ARG")
    assert_eq(cmd.render(@shellwords.Shell::PowerShell), expected)
    assert_eq(@shellwords.Shell::PowerShell.join([program, "ARG"]), expected)
    assert_eq(@shellwords.ShellProfile::Pwsh7.join([program, "ARG"]), expected)
    let native = cmd.render_powershell_native()
    assert_true(native.contains("& './" + program + "'"))
    assert_eq(
      cmd.try_render_profile(
        @shellwords.ShellProfile::Pwsh7,
        @shellwords.RenderMode::Native,
      ),
      Ok(native),
    )
  }
  // Other relative and provider-qualified program names are untouched.
  assert_eq(
    @shellwords.Command::new("./tool.exe")
    .arg("ARG")
    .render(@shellwords.Shell::PowerShell),
    "& './tool.exe' ARG",
  )
}

///|
test "posix program position: code-executing builtins and job-spec names are forced external" {
  for
    word in [
      "noglob", "-", "%x", "%", "eval", "exec", "command", "builtin", ".", "source",
      "trap", "time",
    ] {
    let expected = if word == "noglob" || word == "-" {
      "command '" + word + "' ARG"
    } else {
      "command env '" + word + "' ARG"
    }
    assert_eq(
      @shellwords.Command::new(word).arg("ARG").render(@shellwords.Shell::Posix),
      expected,
    )
    assert_eq(@shellwords.Shell::Posix.join([word, "ARG"]), expected)
  }
  // Ordinary builtins remain in the documented builtin-precedence boundary:
  // wrapping every POSIX builtin in `env` would break commands that have no
  // external implementation.
  assert_eq(
    @shellwords.Command::new("echo").arg("ARG").render(@shellwords.Shell::Posix),
    "echo ARG",
  )
  assert_eq(
    @shellwords.Command::new("printf")
    .arg("%s")
    .arg("ARG")
    .render(@shellwords.Shell::Posix),
    "printf %s ARG",
  )
  // Forced names in argument position stay ordinary words.
  assert_eq(
    @shellwords.Command::new("git")
    .arg("eval")
    .arg("time")
    .render(@shellwords.Shell::Posix),
    "git eval time",
  )
  // Ordinary programs are untouched.
  assert_eq(
    @shellwords.Command::new("git")
    .arg("status")
    .render(@shellwords.Shell::Posix),
    "git status",
  )
}

///|
test "profile: init_shellwords_env covers every supported terminal" {
  let cases : Array[(@shellwords.ShellProfile, String)] = [
    (@shellwords.ShellProfile::Sh, "export SHELLWORDS_SHELL='sh'"),
    (@shellwords.ShellProfile::Bash, "export SHELLWORDS_SHELL='bash'"),
    (@shellwords.ShellProfile::Dash, "export SHELLWORDS_SHELL='dash'"),
    (@shellwords.ShellProfile::Zsh, "export SHELLWORDS_SHELL='zsh'"),
    (@shellwords.ShellProfile::Ksh, "export SHELLWORDS_SHELL='ksh'"),
    (@shellwords.ShellProfile::Mksh, "export SHELLWORDS_SHELL='mksh'"),
    (@shellwords.ShellProfile::Fish, "set -gx SHELLWORDS_SHELL fish"),
    (@shellwords.ShellProfile::GitBash, "export SHELLWORDS_SHELL='git-bash'"),
    (@shellwords.ShellProfile::Msys2, "export SHELLWORDS_SHELL='msys2'"),
    (@shellwords.ShellProfile::Cmd, "set SHELLWORDS_SHELL=cmd"),
    (
      @shellwords.ShellProfile::PowerShell5,
      "$env:SHELLWORDS_SHELL = 'powershell5'",
    ),
    (@shellwords.ShellProfile::Pwsh7, "$env:SHELLWORDS_SHELL = 'pwsh7'"),
  ]
  for entry in cases {
    let (profile, expected) = entry
    assert_eq(profile.init_shellwords_env(), expected)
  }
  assert_eq(
    @shellwords.Shell::Posix.init_shellwords_env(),
    "export SHELLWORDS_SHELL='posix'",
  )
  assert_eq(
    @shellwords.Shell::Fish.init_shellwords_env(),
    "set -gx SHELLWORDS_SHELL fish",
  )
  assert_eq(
    @shellwords.Shell::Cmd.init_shellwords_env(),
    "set SHELLWORDS_SHELL=cmd",
  )
  assert_eq(
    @shellwords.Shell::PowerShell.init_shellwords_env(),
    "$env:SHELLWORDS_SHELL = 'powershell'",
  )
}
