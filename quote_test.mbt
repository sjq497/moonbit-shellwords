// Behaviour tests for the quoting and escaping rules.

///|
test "quote_posix: safe words stay bare" {
  assert_eq(@shellwords.quote_posix("hello"), "hello")
  assert_eq(
    @shellwords.quote_posix("a-b_c.d/e:f,g@h%i+j=k"),
    "a-b_c.d/e:f,g@h%i+j=k",
  )
  assert_eq(@shellwords.quote_posix("build/out.o"), "build/out.o")
  // Leading `=` is quoted for zsh's EQUALS expansion; mid-word `=` stays bare.
  assert_eq(@shellwords.quote_posix("=ls"), "'=ls'")
  assert_eq(@shellwords.quote_posix("a=b"), "a=b")
  // zsh MAGIC_EQUAL_SUBST expands a trailing `=cmd` when the first `=` is
  // immediately followed by another `=`; the whole word must be quoted.
  assert_eq(@shellwords.quote_posix("a==ls"), "'a==ls'")
  assert_eq(@shellwords.quote_posix("a:==ls"), "'a:==ls'")
  assert_eq(@shellwords.quote_posix("--x==ls"), "'--x==ls'")
  assert_eq(@shellwords.quote_posix("a=="), "'a=='")
  // MAGIC_EQUAL_SUBST also expands an `=cmd` component after a colon in an
  // assignment-style value. Whole-word quoting is conservative but safe.
  assert_eq(@shellwords.quote_posix("a:=ls"), "'a:=ls'")
  assert_eq(@shellwords.quote_posix("a=b:c:=ls"), "'a=b:c:=ls'")
  // Any `==` is quoted conservatively; this also covers mixed-quoted values
  // where an otherwise inert `==` can follow a quoted segment.
  assert_eq(@shellwords.quote_posix("a=b==ls"), "'a=b==ls'")
}

///|
test "quote_posix: everything else is single quoted" {
  assert_eq(@shellwords.quote_posix("hello world"), "'hello world'")
  assert_eq(@shellwords.quote_posix(""), "''")
  assert_eq(@shellwords.quote_posix("$HOME"), "'$HOME'")
  assert_eq(@shellwords.quote_posix("a*b"), "'a*b'")
  assert_eq(@shellwords.quote_posix("a;b"), "'a;b'")
  assert_eq(@shellwords.quote_posix("a b\nc"), "'a b\nc'")
}

///|
test "quote_posix: embedded single quotes" {
  assert_eq(@shellwords.quote_posix("it's"), "'it'\\''s'")
  assert_eq(@shellwords.quote_posix("'"), "''\\'''")
  assert_eq(@shellwords.quote_posix("''"), "''\\'''\\'''")
}

///|
test "quote_posix_always" {
  assert_eq(@shellwords.quote_posix_always("hello"), "'hello'")
  assert_eq(@shellwords.quote_posix_always("it's"), "'it'\\''s'")
  assert_eq(@shellwords.quote_posix_always(""), "''")
}

///|
test "quote_posix_mixed" {
  assert_eq(@shellwords.quote_posix_mixed(""), "''")
  assert_eq(@shellwords.quote_posix_mixed("hello"), "hello")
  assert_eq(@shellwords.quote_posix_mixed("hello world"), "hello' 'world")
  assert_eq(@shellwords.quote_posix_mixed("a b'c"), "a' 'b\\'c")
  assert_eq(@shellwords.quote_posix_mixed("--x=a b"), "--x=a' 'b")
  assert_eq(@shellwords.quote_posix_mixed("=ls"), "'=ls'")
  assert_eq(@shellwords.quote_posix_mixed("=a b"), "'=a b'")
  // MAGIC_EQUAL_SUBST protection must quote the whole word, even when the
  // `==` occurs after a part that would otherwise stay bare.
  assert_eq(@shellwords.quote_posix_mixed("a b==ls"), "'a b==ls'")
  assert_eq(@shellwords.quote_posix_mixed("a:==ls"), "'a:==ls'")
  assert_eq(@shellwords.quote_posix_mixed("a=b c:=ls"), "'a=b c:=ls'")
  assert_eq(@shellwords.quote_posix_mixed("a=b==ls"), "'a=b==ls'")
}

///|
test "quote_fish: bare safe words and single-quote escaping" {
  assert_eq(@shellwords.quote_fish("hello"), "hello")
  assert_eq(
    @shellwords.quote_fish("a-b_c.d/e:f,g@h+i=j"),
    "a-b_c.d/e:f,g@h+i=j",
  )
  assert_eq(@shellwords.quote_fish(""), "''")
  assert_eq(@shellwords.quote_fish("hello world"), "'hello world'")
  assert_eq(@shellwords.quote_fish("it's"), "'it\\'s'")
  // Fish single quotes only recognise \\' and \\\\ escapes; every backslash
  // must be doubled, including a trailing one before the closing quote.
  assert_eq(@shellwords.quote_fish("a\\b"), "'a\\\\b'")
  assert_eq(@shellwords.quote_fish("a\\"), "'a\\\\'")
  assert_eq(@shellwords.quote_fish("a\\'b"), "'a\\\\\\'b'")
  // Fish expansion and syntax characters are always quoted.
  assert_eq(@shellwords.quote_fish("$HOME"), "'$HOME'")
  assert_eq(@shellwords.quote_fish("(cmd)"), "'(cmd)'")
  assert_eq(@shellwords.quote_fish("~"), "'~'")
  assert_eq(@shellwords.quote_fish("%self"), "'%self'")
  assert_eq(@shellwords.quote_fish("a*b"), "'a*b'")
  assert_eq(@shellwords.quote_fish("{a,b}"), "'{a,b}'")
  assert_eq(@shellwords.quote_fish("a;b"), "'a;b'")
  assert_eq(@shellwords.quote_fish("a#b"), "'a#b'")
  assert_eq(@shellwords.quote_fish("a=b"), "a=b")
  assert_eq(@shellwords.quote_fish("a\nb"), "'a\nb'")
  assert_eq(@shellwords.quote_fish_always("hello"), "'hello'")
}

///|
test "escape_posix_double_quoted" {
  assert_eq(@shellwords.escape_posix_double_quoted("plain"), "plain")
  assert_eq(@shellwords.escape_posix_double_quoted("a\"b"), "a\\\"b")
  assert_eq(@shellwords.escape_posix_double_quoted("a$b"), "a\\$b")
  assert_eq(@shellwords.escape_posix_double_quoted("a\\b"), "a\\\\b")
  assert_eq(@shellwords.escape_posix_double_quoted("a`b"), "a\\`b")
  assert_eq(@shellwords.escape_posix_double_quoted("it's"), "it's")
  // `!` is quote-spliced so interactive bash/zsh history expansion cannot
  // rewrite it inside the caller's surrounding double quotes.
  assert_eq(@shellwords.escape_posix_double_quoted("x!echo"), "x\"'!'\"echo")
  assert_eq(@shellwords.escape_posix_double_quoted("!"), "\"'!'\"")
}

///|
test "quote_cmd: no quoting needed" {
  assert_eq(@shellwords.quote_cmd("hello"), "hello")
  assert_eq(
    @shellwords.quote_cmd("C:\\Windows\\System32"),
    "C:\\Windows\\System32",
  )
  assert_eq(@shellwords.quote_cmd("x\ty"), "\"x\ty\"")
}

///|
test "quote_cmd: quoting and backslash doubling" {
  assert_eq(@shellwords.quote_cmd(""), "\"\"")
  assert_eq(@shellwords.quote_cmd("hello world"), "\"hello world\"")
  assert_eq(@shellwords.quote_cmd("a\"b"), "^\"a\\^\"b^\"")
  assert_eq(@shellwords.quote_cmd("\""), "^\"\\^\"^\"")
  // A trailing backslash would otherwise escape the closing quote.
  assert_eq(@shellwords.quote_cmd("a b\\"), "\"a b\\\\\"")
  assert_eq(
    @shellwords.quote_cmd("C:\\Program Files\\"),
    "\"C:\\Program Files\\\\\"",
  )
  // Backslashes not followed by a quote are left alone.
  assert_eq(@shellwords.quote_cmd("a b\\c"), "\"a b\\c\"")
  assert_eq(@shellwords.quote_cmd("a\\\\\"b"), "^\"a\\\\\\\\\\^\"b^\"")
}

///|
test "quote_cmd: shell metacharacters are quoted" {
  assert_eq(@shellwords.quote_cmd("a&b"), "\"a&b\"")
  assert_eq(@shellwords.quote_cmd("a|b"), "\"a|b\"")
  assert_eq(@shellwords.quote_cmd("a>b"), "\"a>b\"")
  assert_eq(@shellwords.quote_cmd("a<b"), "\"a<b\"")
  assert_eq(@shellwords.quote_cmd("a^b"), "\"a^b\"")
  assert_eq(@shellwords.quote_cmd("a(b)"), "\"a(b)\"")
  // `;`, `,` and `=` are token delimiters for cmd.exe's command parser.
  assert_eq(@shellwords.quote_cmd("a;b"), "\"a;b\"")
  assert_eq(@shellwords.quote_cmd("a,b"), "\"a,b\"")
  assert_eq(@shellwords.quote_cmd("a=b"), "\"a=b\"")
  // Direct cmd quoting caret-escapes `%` so `%VAR%` is not expanded by
  // cmd.exe; batch quoting doubles `%` instead (see quote_cmd_batch tests).
  assert_eq(@shellwords.quote_cmd("%PATH%"), "^\"^%PATH^%^\"")
  assert_eq(@shellwords.quote_cmd("a%PATH%b"), "^\"a^%PATH^%b^\"")
  assert_eq(@shellwords.quote_cmd("%1"), "^\"^%1^\"")
  assert_eq(@shellwords.quote_cmd("%%"), "^\"^%^%^\"")
  assert_eq(@shellwords.quote_cmd("100%"), "^\"100^%^\"")
  assert_eq(@shellwords.quote_cmd("a b%PATH%"), "^\"a^ b^%PATH^%^\"")
  assert_eq(@shellwords.quote_cmd("a\"%PATH%"), "^\"a\\^\"^%PATH^%^\"")
  // Ordinary paths and non-metacharacters stay bare.
  assert_eq(
    @shellwords.quote_cmd("C:\\Windows\\System32"),
    "C:\\Windows\\System32",
  )
  assert_eq(@shellwords.quote_cmd("a*b"), "a*b")
}

///|
test "quote_cmd: embedded quotes add a cmd-aware caret layer" {
  assert_eq(@shellwords.quote_cmd("a\"b"), "^\"a\\^\"b^\"")
  assert_eq(@shellwords.quote_cmd("a\"&b"), "^\"a\\^\"^&b^\"")
  assert_eq(@shellwords.quote_cmd("a\" b"), "^\"a\\^\"^ b^\"")
  assert_eq(@shellwords.quote_cmd("a\"^b"), "^\"a\\^\"^^b^\"")
  assert_eq(@shellwords.quote_cmd("a\"b\\"), "^\"a\\^\"b\\\\^\"")
  assert_eq(@shellwords.quote_cmd("a\"\\\\b"), "^\"a\\^\"\\\\b^\"")
}

///|
test "quote_cmd_batch: percent signs are doubled for batch files" {
  assert_eq(@shellwords.quote_cmd_batch("a%b"), "a%%b")
  assert_eq(@shellwords.quote_cmd_batch("%1"), "%%1")
  assert_eq(@shellwords.quote_cmd_batch("%*"), "%%*")
  assert_eq(@shellwords.quote_cmd_batch("%0"), "%%0")
  assert_eq(@shellwords.quote_cmd_batch("%%"), "%%%%")
  assert_eq(@shellwords.quote_cmd_batch("a b%"), "\"a b%%\"")
  assert_eq(@shellwords.quote_cmd_batch("A&B%1"), "\"A&B%%1\"")
  // Embedded quotes use the caret layer without `^%`; percent signs are
  // doubled for batch expansion instead (single `^%` does not survive .bat).
  assert_eq(@shellwords.quote_cmd_batch("a\"%PATH%"), "^\"a\\^\"%%PATH%%^\"")
  assert_eq(@shellwords.quote_cmd_batch("a b%PATH%"), "\"a b%%PATH%%\"")
  // Delayed expansion must be disabled by the batch file for literal `!`.
  assert_eq(@shellwords.quote_cmd_batch("!x"), "!x")
  // Ctrl-Z is stripped by the unchecked batch helper; try_render reports it.
  assert_eq(@shellwords.quote_cmd_batch("a\u{1a}b"), "ab")
}

///|
test "quote_create_process: raw CreateProcess argv quoting" {
  assert_eq(@shellwords.quote_create_process("hello"), "hello")
  assert_eq(@shellwords.quote_create_process("a&b"), "a&b")
  assert_eq(@shellwords.quote_create_process(""), "\"\"")
  assert_eq(@shellwords.quote_create_process("hello world"), "\"hello world\"")
  assert_eq(@shellwords.quote_create_process("a\tb"), "\"a\tb\"")
  assert_eq(@shellwords.quote_create_process("a\nb"), "\"a\nb\"")
  assert_eq(@shellwords.quote_create_process("a\rb"), "\"a\rb\"")
  assert_eq(@shellwords.quote_create_process("a\"b"), "\"a\\\"b\"")
  assert_eq(@shellwords.quote_create_process("a\\\"b"), "\"a\\\\\\\"b\"")
  assert_eq(@shellwords.quote_create_process("a b\\"), "\"a b\\\\\"")
  assert_eq(@shellwords.quote_create_process("a\"\\\\b"), "\"a\\\"\\\\b\"")
}

///|
test "quote_powershell: leading dash and dot are quoted" {
  assert_eq(@shellwords.quote_powershell("-n"), "'-n'")
  assert_eq(@shellwords.quote_powershell("--verbose"), "'--verbose'")
  assert_eq(@shellwords.quote_powershell("-"), "'-'")
  assert_eq(@shellwords.quote_powershell("."), "'.'")
  assert_eq(@shellwords.quote_powershell(".."), "'..'")
  assert_eq(
    @shellwords.Shell::PowerShell.join(["Write-Output", "-n"]),
    "& 'Write-Output' '-n'",
  )
  assert_eq(
    @shellwords.Shell::PowerShell.join_args(["Write-Output", "-n"]),
    "Write-Output '-n'",
  )
  // A dash that is not leading stays bare.
  assert_eq(@shellwords.quote_powershell("a-b"), "a-b")
}

///|
test "quote_powershell: bare and quoted" {
  assert_eq(@shellwords.quote_powershell("hello"), "hello")
  assert_eq(@shellwords.quote_powershell("C:\\temp\\x.txt"), "C:\\temp\\x.txt")
  assert_eq(@shellwords.quote_powershell("hello world"), "'hello world'")
  assert_eq(@shellwords.quote_powershell("it's"), "'it''s'")
  assert_eq(@shellwords.quote_powershell("$env:PATH"), "'$env:PATH'")
  assert_eq(@shellwords.quote_powershell("a;b"), "'a;b'")
  assert_eq(@shellwords.quote_powershell(""), "''")
}

///|
test "quote_powershell: numeric-like tokens stay strings" {
  assert_eq(@shellwords.quote_powershell("123"), "'123'")
  assert_eq(@shellwords.quote_powershell("1.5"), "'1.5'")
  assert_eq(@shellwords.quote_powershell(".5"), "'.5'")
  assert_eq(@shellwords.quote_powershell("1e3"), "'1e3'")
  assert_eq(@shellwords.quote_powershell("0x10"), "'0x10'")
  assert_eq(@shellwords.quote_powershell("1kb"), "'1kb'")
  // A leading `+` and a dot-led identifier are plain strings.
  assert_eq(@shellwords.quote_powershell("+1"), "+1")
  assert_eq(@shellwords.quote_powershell(".foo"), ".foo")
}

///|
test "quote_powershell: Unicode smart single quotes are escaped" {
  assert_eq(@shellwords.quote_powershell("a‘b"), "'a‘‘b'")
  assert_eq(@shellwords.quote_powershell("a’b"), "'a’’b'")
  assert_eq(@shellwords.quote_powershell("a‚b"), "'a‚‚b'")
  assert_eq(@shellwords.quote_powershell("a‛b"), "'a‛‛b'")
  assert_eq(
    @shellwords.quote_powershell("a’ ; Write-Output PWNED; #"),
    "'a’’ ; Write-Output PWNED; #'",
  )
}
