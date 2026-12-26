# shellwords — MoonBit 命令行参数引用与切分工具库

[![CI](https://github.com/sjq497/moonbit-shellwords/actions/workflows/ci.yml/badge.svg)](https://github.com/sjq497/moonbit-shellwords/actions/workflows/ci.yml)
[![license](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](#许可证)
[![mooncakes](https://img.shields.io/badge/mooncakes.io-sjq497%2Fshellwords-2ea44f)](https://mooncakes.io/docs/sjq497/shellwords)

`shellwords` 是一个零依赖的纯 MoonBit 库，只解决一个反复出现、但很容易写错的工程问题：

> 把一组参数（argv）安全地渲染成某个 shell 能正确执行的命令行，并把用户输入的简单命令行安全地切回 argv。

支持四类引用方言：**POSIX shell**（sh / bash / dash / zsh / ksh / mksh，以及 Windows 上的 Git Bash 与 MSYS2）、**Fish**（Linux / macOS / WSL / MSYS2）、**Windows cmd.exe / `.bat`** 与 **PowerShell**（Windows PowerShell 5.1 与 PowerShell 7+，含 Linux/macOS 上的 `pwsh`）。`ShellProfile` 把具体终端环境映射到这四类方言并声明能力；CLI 支持显式 `--shell`、`SHELLWORDS_SHELL` 环境变量、`init --shell <target>` 终端初始化行，以及只读取显式 `SHELLWORDS_SHELL` 的 fail-closed `--shell auto`。

```moonbit
let cmd = @shellwords.Command::new("cp")
  .arg("-r")
  .arg("src dir")
  .arg("dst dir")
println(cmd.render(@shellwords.Shell::Posix)) // cp -r 'src dir' 'dst dir'
println(cmd.render(@shellwords.Shell::Cmd))   // cp -r "src dir" "dst dir"
```

## 项目目标

几乎每个 CLI 工具、构建脚本、CI 配置或 Agent 工具链都要"拼命令行"。直接字符串拼接会在空格、引号、反斜杠、`$`、`%` 处出错，轻则参数被截断，重则把用户输入当成语法执行（命令注入）。而这些规则在各个 shell 之间并不兼容：

| 场景 | 直接拼接的结果 | 正确结果 |
| --- | --- | --- |
| `hello world` | 被拆成两个参数 | `'hello world'` |
| `it's` | 单引号被提前闭合 | `'it'\''s'` |
| `a b\` | 结尾反斜杠吃掉引号 | `"a b\\"` |
| `$HOME` | 被 shell 展开 | `'$HOME'` |
| `%PATH%` | 被 cmd.exe 展开 | `^"^%PATH^%^"`（直接 cmd）；`%%PATH%%`（批处理） |

本项目把这个"小事"做成一个边界清晰、可测试、可复现的库：纯函数、无 I/O、无第三方依赖，编译到 wasm / wasm-gc / js / native 均可。

## 特性

- **切分（splitting）**：实现 POSIX 简单命令的词识别规则——单引号、双引号、反斜杠转义、`\`+换行续行、可选 `#` 注释、空参数（`''`）保留；出错时给出**UTF-16 码元偏移**（与 `String::length`/`String::substring` 同单位，非 BMP 字符如 emoji 占 2 个码元，可直接用于切片原输入）与原因。未引用的 shell 控制运算符（`;`、`&`、`|`、`<`、`>`、`(`、`)`）以及分隔第二条命令的未引用换行/CRLF 返回 `UnsupportedOperator`，NUL 返回 `NulByte`，不会静默粘词、合并多条命令或返回 OS 不可执行的 argv。输出是**未展开的词法词**（不做变量/命令/波浪号/glob 展开），不一定是最终 argv。
- **引用（quoting）**：POSIX（含 zsh `EQUALS` 的前导 `=`、`MAGIC_EQUAL_SUBST` 的 `a==ls` 保护与程序位前导 `%` 保护）、Fish（单引号内 `\'`/`\\` 转义、`%`/`~`/通配与括号全部保守引用、关键字、预载 `trap`/`alias`/`funced`/`fish_config` 与内部 `__fish_*` 等程序名经 `command env` 运行外部程序并绕过用户 `env` 函数）、cmd.exe（含内嵌 `"` 的 caret 层、直接 cmd 的 `%`→`^%` 防护与批处理 `%` 双写、U+001A 安全处理）与 PowerShell（含 U+2018–U+201B 弯单引号、U+2018–U+201E 安全回退、原生 `|`/`&&` 保护，以及 `.cmd`/`.bat`/`cmd.exe` 的 cmd 层二次引用）四套规则，外加 `quote_create_process`（纯 `CreateProcess`/MSVCRT 参数）、`quote_posix_mixed`（尽量少加引号的"可读版"）与 `escape_posix_double_quoted`（嵌在 `"..."` 里的转义，`!` 用引号拼接抵抗交互式 Bash/zsh history expansion）。
- **命令构造器与渲染模式**：`Command` 保存私有 argv，渲染时才转义，因此同一条命令可以一次渲染成多种 shell 的写法；`Shell::join` 与 `Command::render` 共用同一个渲染器，统一处理程序位（POSIX 保留字/赋值词、zsh 前置修饰符 `noglob` 与 `-`、前导 `%` 及 `eval`/`.`/`source`/`exec`/`command`/`builtin`/`trap`/`time` 经 `command env` 强制外部查找、cmd 语法字/前导 `@`/批处理标签 `:`/`rem` 前缀/含 `/` 的路径、Fish 关键字与 `exit`、PowerShell 始终 `& '<program>'` 与字面 `~` 程序路径）。`RenderMode::{Language, Native, Batch}` 与 `Command::try_render_mode` / `try_render_profile` 用一个显式模式表达语言层、PowerShell 原生 `.exe` 和批处理，非法组合返回 `UnsupportedMode` 而不是静默回退；`render_profile` 保持语言层语义，旧 `try_render` 保留兼容语义。`ShellProfile` 使用单一能力表统一定义名称、方言与原生/批处理能力，并由独立的别名注册表解析终端别名与可执行文件路径。
- **质量**：模块共 **118 个测试**（库包 92 个，含 QuickCheck 属性测试与真实 shell 表驱动测试；CLI 包 26 个进程内执行测试；根目录 `moon test` 已包含 CLI 包），核心包 100% 行覆盖；验证脚本在真实 **bash / dash / zsh / ksh / mksh / Git Bash / MSYS2**、**Fish**、**cmd.exe**、**Windows PowerShell 5.1** 与 **PowerShell 7+（Windows 与 Linux/macOS）** 上执行 quote、split、程序位、cmd 注入回归、重定向、原生 argv 对比与 `init` 终端初始化验证（见[验证方式](#验证方式)与[设计与边界](#设计与边界)）。
- **零依赖**：库本身只依赖 MoonBit 标准库，测试包额外使用 `moonbitlang/core/quickcheck`。

## 安装

```bash
moon add sjq497/shellwords
```

或在 `moon.mod` 中声明：

```moonbit
import {
  "sjq497/shellwords@0.9.0",
}
```

然后在包的 `moon.pkg` 中把模块导入为 `@shellwords`（`moon add` 只更新 `moon.mod`，不会自动添加包级 import）：

```moonbit
import {
  "sjq497/shellwords" @shellwords,
}
```

之后即可在代码中调用 `@shellwords.split(...)`。发布到 mooncakes.io 的包名为 `sjq497/shellwords`。

## 快速开始

完整可运行示例见 [`examples/basic.mbt`](examples/basic.mbt)：

```bash
moon run examples
```

```text
argument      : it's a "test" $HOME `whoami`
posix quoting: 'it'\''s a "test" $HOME `whoami`'
cmd quoting: ^"it's^ a^ \^"test\^"^ $HOME^ `whoami`^"
powershell quoting: 'it''s a "test" $HOME `whoami`'
fish quoting: 'it\'s a "test" $HOME `whoami`'

posix         : moon test --package 'my package'
cmd.exe       : moon test --package "my package"
powershell    : & 'moon' test '--package' 'my package'

input         : git commit -m 'fix: handle spaces' --amend
argc          : 5
argv[0]       : git
argv[1]       : commit
argv[2]       : -m
argv[3]       : fix: handle spaces
argv[4]       : --amend

render        : cp -r 'src dir' 'dst dir'
roundtrip ok  : true
```

最小用法：

```moonbit
// 1) argv -> 命令行（第一个元素是程序名，走程序位规则）
let line = @shellwords.Shell::Posix.join(["git", "commit", "-m", "fix: it's fine"])

// 2) 简单命令行 -> argv（回到原来的四个元素）
let argv = @shellwords.split(line).unwrap()

// 3) 单独引用一个参数
let quoted = @shellwords.quote_cmd("C:\\Program Files") // "C:\Program Files"
```

## API

| 名称 | 说明 |
| --- | --- |
| `split(String) -> Result[Array[String], SplitError]` | 按 POSIX 单条简单命令规则切分；未引用的 shell 运算符或分隔第二条命令的换行/CRLF 返回 `UnsupportedOperator`，NUL 返回 `NulByte` |
| `split_with(String, comments? : Bool)` | 同上，可开启 `#` 注释 |
| `split_or_empty(String) -> Array[String]` | 失败时返回空数组的便捷封装 |
| `quote_posix(String) -> String` | 参数位置引用；需要时加单引号，前导 `=` 总是加引号（防 zsh `EQUALS`），出现 `==` 或 `:=` 片段时整词加引号（防 zsh `MAGIC_EQUAL_SUBST`，如 `a==ls`、`a=b:c:=ls`） |
| `quote_posix_always(String)` | 始终单引号包裹 |
| `quote_posix_mixed(String)` | 只给"必须加引号"的片段加引号，结果更易读 |
| `escape_posix_double_quoted(String)` | 用于 `"..."` 内部的转义（`\`/`"`/`$`/反引号加反斜杠，`!` 拆成 `"'!'"` 以抵抗交互式 Bash/zsh history expansion；须保留外层双引号） |
| `quote_cmd(String) -> String` | cmd.exe 直接命令行参数引用（含内嵌 `"` 的 caret 层；`%` 写为 `^%` 以防 `%VAR%` 展开） |
| `quote_fish(String) -> String` | Fish 参数位置引用：安全集外使用单引号，`\` 与 `'` 以反斜杠转义；空串为 `''`；`%`、`~`、通配、括号等全部保守引用 |
| `quote_fish_always(String) -> String` | 始终输出 Fish 单引号字面量 |
| `quote_cmd_batch(String) -> String` | `.bat`/`.cmd` 参数引用：使用批处理专用词法层（`%` 双写，内嵌 `"` 仍走 caret 层但不写 `^%`），并剥离不可表示的 U+001A、CR 与 LF |
| `quote_create_process(String) -> String` | 纯 `CreateProcess`/MSVCRT 参数引用（不经过 cmd.exe） |
| `quote_powershell(String) -> String` | PowerShell 语言层单引号字面量（`'` 与 U+2018–U+201B 双写） |
| `Shell::{Posix, Cmd, PowerShell, Fish}` | 方言分发：`quote`、`join(argv)`（含程序位）、`join_args(args)`、`try_join`（检查 NUL、Cmd 的 CR/LF 与 PowerShell 静态 cmd 目标边界）、`init_shellwords_env()`、`name`、`parse`、`supports_native`、`supports_batch`；`all_shells()` 返回四种方言数组（posix、cmd、powershell、fish）；`parse` 接受 profile 别名与可执行文件路径，也保留 `posix`/`shell`、`win`/`windows`、`powershell`/`ps`/`ps1` 等 family-only 裸名；`powershell.exe`、`/path/to/powershell` 与 `powershell5` 解析为 PowerShell 5.1 profile（`ShellProfile::parse`；`Shell::parse` 只返回 family）；与 `ShellProfile::parse` 共用解析规则，路径/`.exe` 仅接受无歧义可执行文件名（多词别名和 `.exe` 前带空白的形式会被拒绝） |
| `ShellProfile::{Sh, Bash, Dash, Zsh, Ksh, Mksh, Fish, GitBash, Msys2, Cmd, PowerShell5, Pwsh7}` | 具体终端 profile：内部单一能力表定义 `family()`、`name()`、`supports_native()`、`supports_batch()`，别名与可执行文件路径由独立的 `profile_alias` 注册表解析；`parse(text)` 接受别名/路径（如 `fish`、`/usr/bin/fish`、`git-bash`、`pwsh.exe`、`powershell5`；`ps5.exe`、`/usr/bin/git_bash`、`git bash.exe`、`bash .exe` 等带路径/多词/空白短别名会被拒绝）；`quote` / `join` / `join_args` / `try_join` 直接按该 profile 引用与拼接；`init_shellwords_env()` 输出该终端的 `SHELLWORDS_SHELL` 设置行（POSIX `export` / Fish `set -gx` / cmd `set` / PowerShell `$env:`）；`Msys2` 表示 MSYS2 的 POSIX shell（bash/zsh/ksh/mksh），MSYS2 Fish 请用 `Fish`；`all_profiles()` 返回全部 profile |
| `Command::new(program).arg(...).args([...])` | 命令构造器，字段私有；`program()`、`arg_count()`、`argv()`（旧 `.args` 字段迁移用 `argv()[1:]`）、`render(shell)`、`render_profile(profile)`（仅语言层）、`render_redirect(shell, path)`（PowerShell cmd 目标的 fail-closed 字面量不会再追加重定向） |
| `Command::try_render_mode(shell, mode, redirect?)` | 严格可失败渲染：`RenderMode::{Language, Native, Batch}` 显式选择模式；先校验模式与 shell 兼容性（不匹配返回 `UnsupportedMode(mode, shell)`），再检查 NUL、cmd CR/LF、batch U+001A、PowerShell 原生边界以及 PowerShell Language 的静态 cmd 目标边界（程序路径 `%` 或程序/参数行分隔符返回 `PowerShellNativeUnsupported`） |
| `Command::try_render_profile(profile, mode, redirect?)` | profile-first 的严格渲染入口：先按 profile 能力校验模式，再与 `try_render_mode` 共享全部检查、错误优先级与语义；`PowerShell5`/`Pwsh7` 配 `Native` 走原生渲染，`Cmd` 配 `Batch` 走批处理 `%` 双写 |
| `Command::try_render(shell, redirect?, native?, batch?)` | 兼容入口：`native` 仅对 PowerShell 生效，`batch` 仅对 Cmd 生效，两者同真时 Cmd 走 batch、PowerShell 走 native，其他 shell 走普通渲染（不匹配的 flag 会被忽略；需要严格拒绝请用 `try_render_mode`/`try_render_profile`，CLI 使用严格模式并拒绝非法组合） |
| `Command::render_cmd_batch(redirect?)` | 生成直接写入 `.bat`/`.cmd` 的命令行（`%` 双写；含 U+001A 时返回无害 `rem` 行） |
| `Command::render_powershell_native(redirect?)` | 兼容 Windows PowerShell 5.1 / PowerShell 7+ 原生 `.exe` 参数层的 PowerShell 命令：PS7.3+ 在块内临时选 `Standard` 并恢复调用方偏好，PS5.1/7.0–7.2 用 stop-parsing；`.cmd`/`.bat`/`cmd.exe` 目标改为 cmd 层引用并在 PS7.3+ 临时选 `Windows` 传参器，避免 cmd 二次解析注入；转发 PowerShell 管道输入、保留 OS stdin，重定向置于内层；含 Unicode 空格/引号/运算符保护与旧版安全回退 |
| `Command::render_create_process()` / `render_create_process_args()` | 纯 MSVCRT raw Windows 命令行 / 仅参数字符串（可配合 `Start-Process`、`ProcessStartInfo.Arguments`）；不检查 NUL |
| `Command::try_render_create_process()` / `try_render_create_process_args()` | raw CreateProcess 的受检版本：NUL 分别返回 `NulInProgram`/`NulInArgument(index)` |
| `SplitError::{kind, position, describe()}` | 结构化错误：`UnterminatedSingleQuote` / `UnterminatedDoubleQuote` / `TrailingEscape` / `UnsupportedOperator` / `NulByte`；`position` 是 UTF-16 码元偏移（可直接用于 `String::substring`） |
| `RenderError::{NulInProgram, NulInArgument, NulInPath, BatchControlCharacter, CmdLineBreak, PowerShellNativeUnsupported, UnsupportedMode, describe()}` | 可失败渲染的错误：NUL、批处理 U+001A、cmd.exe CR/LF 行注入、PowerShell 原生平台边界、模式与 shell 不匹配 |
| `RenderMode::{Language, Native, Batch}` | 渲染模式：`name()`、`parse(text)`（接受 `language`/`default`、`native`、`batch`） |

## 命令行工具

仓库自带一个可执行示例 `cmd/main`，既演示 API，也可以直接当小工具用。CLI 只读取 argv，不读取 stdin；`moon add sjq497/shellwords` 安装的是库，不会自动把 `shellwords` 命令加入 PATH，仓库内用 `moon run cmd/main -- ...` 调用。

```bash
$ moon run cmd/main -- split "git commit -m 'hello world'"
git
commit
-m
hello world

$ moon run cmd/main -- split --json "a '' b"
["a", "", "b"]

$ moon run cmd/main -- quote --all "it's"
posix: 'it'\''s'
cmd: it's
powershell: 'it''s'
fish: 'it\'s'

$ moon run cmd/main -- join --all rm -rf "my dir"
posix: rm -rf 'my dir'
cmd: rm -rf "my dir"
powershell: & 'rm' '-rf' 'my dir'
fish: rm -rf 'my dir'

$ moon run cmd/main -- render --shell powershell -- if x
& 'if' x

$ moon run cmd/main -- render --shell powershell --redirect "out file.txt" -- python -c "print(1)"
& 'python' '-c' 'print(1)' > 'out file.txt'

$ moon run cmd/main -- split "a 'b"
shellwords: unterminated single quote at offset 2
# 退出码 2（错误写到 stderr）

$ moon run cmd/main -- quote --shell posix -- -n   # `--` 之后一律按数据
-n

$ moon run cmd/main -- quote --all --json "a b"
{"posix": ["'a b'"], "cmd": ["\"a b\""], "powershell": ["'a b'"], "fish": ["'a b'"]}

$ moon run cmd/main -- join --shell posix --json a "b c"
"a 'b c'"

$ moon run cmd/main -- join --shell git-bash if x
'if' x

$ moon run cmd/main -- join --shell zsh noglob ARG
command 'noglob' ARG

$ moon run cmd/main -- quote --shell fish "it's"
'it\'s'

$ moon run cmd/main -- quote --shell cmd '%PATH%'       # 直接 cmd：^% 防展开
^"^%PATH^%^"
$ moon run cmd/main -- quote --shell cmd --batch '%PATH%'  # 批处理：% 双写
%%PATH%%
$ moon run cmd/main -- join --shell cmd --batch -- echo '%PATH%'
echo %%PATH%%
$ moon run cmd/main -- render --shell powershell --native -- tool.cmd 'x&echo.>pwned.txt'
& { if ((($PSVersionTable.PSVersion.Major -gt 7) -or ($PSVersionTable.PSVersion.Major -eq 7 -and $PSVersionTable.PSVersion.Minor -ge 3))) { $PSNativeCommandArgumentPassing = 'Windows'; }; ... & 'tool.cmd' '"x&echo.>pwned.txt"' ... }

$ moon run cmd/main -- quote --shell auto "a b"   # 未设置 SHELLWORDS_SHELL 时 fail-closed
shellwords: cannot auto-detect the current shell: --shell auto only reads SHELLWORDS_SHELL ...
# 退出码 1；auto 不会从继承的 PSModulePath/PROMPT/SHELL 等变量猜测
$ moon run cmd/main -- quote --shell zsh "a b"
'a b'
$ SHELLWORDS_SHELL=zsh moon run cmd/main -- quote "a b"
'a b'
$ SHELLWORDS_SHELL=zsh moon run cmd/main -- quote --shell auto "a b"
'a b'
$ moon run cmd/main -- init --shell zsh
export SHELLWORDS_SHELL='zsh'
$ moon run cmd/main -- init --shell fish
set -gx SHELLWORDS_SHELL fish
$ moon run cmd/main -- init --shell cmd
set SHELLWORDS_SHELL=cmd
$ moon run cmd/main -- init --shell pwsh7
$env:SHELLWORDS_SHELL = 'pwsh7'

$ moon run cmd/main -- quote "a b"                # 目标不明确时 fail-closed
shellwords: missing --shell (pass --shell <target> or set SHELLWORDS_SHELL)
# 退出码 1

$ moon run cmd/main -- split --nope a b
shellwords: unknown option: --nope (put data that starts with `-` after `--`)
# 退出码 1
```

`quote`/`join`/`render`/`init` **必须指定目标 shell**：用 `--shell <target>`、`SHELLWORDS_SHELL` 环境变量，或显式 `--shell auto`。不存在隐式 POSIX 兜底——把 POSIX 引号行粘进 cmd.exe 或 PowerShell 并不安全。`--shell auto` **不再从继承环境猜测当前 shell**：它只读取显式设置的 `SHELLWORDS_SHELL`，未设置、为空白或等于 `auto` 时退出 1。原因是 Fish、dash、ksh、mksh 都会继承父 PowerShell 的 `PSModulePath`，却不一定导出 `SHLVL`/`SHELL` 等标记；cmd 也可清除 `PROMPT`。任何基于继承变量的正向推断都会把 PowerShell 引号错误用于其他 shell，在 Fish/cmd 中可造成参数破坏甚至命令注入（v0.6.1 及更早版本的 `--shell auto` 即存在此问题）。各终端可用 `moon run cmd/main -- init --shell <target>` 生成对应的 `SHELLWORDS_SHELL` 设置行并写入 profile：

```sh
# POSIX (sh/bash/zsh/ksh/mksh/Git Bash/MSYS2)
eval "$(moon run cmd/main -- init --shell zsh)"
# Fish
moon run cmd/main -- init --shell fish | source
# cmd.exe
for /f "delims=" %L in ('moon run cmd/main -- init --shell cmd') do %L
# PowerShell 5.1 / pwsh 7
Invoke-Expression (moon run cmd/main -- init --shell pwsh7)
```

`init` 对 `--shell auto` 也适用：设置好 `SHELLWORDS_SHELL` 后 `--shell auto` 会解析该显式目标。目标可写 `posix`、`sh`、`bash`、`dash`、`zsh`、`ksh`、`mksh`、`fish`、`git-bash`、`msys2`、`cmd`、`powershell`、`powershell5`、`pwsh7`，也接受 `C:\...\pwsh.exe`、`/bin/zsh`、`/usr/bin/fish` 这样的可执行文件路径。可执行文件路径按 basename 解析（`C:\Program Files\Git\bin\bash.exe` 与 `/usr/bin/bash` 都解析为 `bash` profile；要声明 Git Bash/MSYS2 宿主环境请显式写 `git-bash`/`msys2`），`pwsh-preview`/`pwsh-preview.exe` 也解析为 `pwsh7`。`powershell` 是 PowerShell family 别名（`ps`/`ps1` 同义，`ShellProfile::parse` 对裸 `powershell` 返回 `None`）；`powershell.exe`/`powershell5` 才是 Windows PowerShell 5.1 profile 的别名，PowerShell 7+ 用 `pwsh7`。`Msys2` 表示 MSYS2 的 POSIX shell 环境（bash/zsh/ksh/mksh），MSYS2 Fish 请用 `fish`。

参数解析：各子命令只接受自己列出的选项（`split` 仅 `-c/--comments`、`--json`；`quote`/`join` 仅 `-s/--shell`、`-a/--all`、`--batch`、`--json`；`render` 额外支持 `--native`、`--batch`、`-r/--redirect`，不接受 `--json`/`--all`/`--comments`；`init` 仅 `-s/--shell` 且不接受位置参数或其他选项），无效选项报错退出（码 1）到 stderr；`--all` 与显式 `--shell`/`--batch` 不可同时使用；`--native` 需要 PowerShell 目标（`powershell`/`powershell5`/`pwsh7`），`--batch` 需要 `cmd` 目标（`quote`/`join` 生成批处理安全片段，`render` 选择批处理渲染器）；`--shell=NAME` 与 `--redirect=PATH` 等价可用（后者也让以 `-` 开头的路径无需单独处理）；`--help`/`-h` 在解析到首个位置参数之前遇到时打印全局帮助（此前若已出现未知选项仍先报错）；`--` 终止选项，其后的 `-c` / `--json` 都当数据；`join`/`render` 把第一个位置参数当程序名；`split` 只接受**一个**命令行参数，多个时报错并提示用引号包住，不会静默拼接。位置参数个数在解析 target 之前校验（缺参数时先报 `quote needs at least one value`/`init takes no positional arguments` 等，不会被 `missing --shell` 掩盖）；错误统一为单行 `shellwords: ...` 诊断，完整帮助用 `--help` 查看。`quote` 与 `join`/`render` 走同一安全检查：NUL 在任何目标下都拒绝，cmd 的 CR/LF 与 U+001A（以及 `--all` 中的 cmd 列）拒绝并退出 1，避免多行值或批处理命令分隔符破坏按行输出的格式，或写进 `.cmd`/`.bat` 变成第二条命令（`render --shell cmd` 同样拒绝 U+001A；直接 `CreateProcess` 调用需要字面量 U+001A 时用库 API，不要走会落盘的 CLI 片段）。直接 cmd 模式用 `^%` 防 `%VAR%` 展开；只有 `--batch` 输出使用 `%` 双写、可安全写入 `.bat`/`.cmd`。文本模式按行输出：含换行的值（POSIX/PowerShell/Fish 可表示）会产生多行输出；脚本/非交互消费请用 `--json`（`quote`/`join`/`split`）以保留 argv 边界。退出码：`0` 成功、`1` 用法/选项/目标/不安全输入错误、`2` split 词法错误。

## 运行环境与具体规则

**POSIX shell**（`sh` / `bash` / `dash` / `zsh` / `ksh` / `mksh`，以及 Windows Git Bash）

- 拆词：空格/制表符分隔；`'...'` 内容全字面；`"..."` 内只识别 `\` 对 `$`、`` ` ``、`"`、`\`、换行的转义；引号外的 `\x` 表示 `x` 字面；`\`+换行是续行（直接删除）；`#` 仅当位于词首才是注释（`split` 默认关闭注释）。只解析单条简单命令；未引用的 `;`、`&`、`|`、`<`、`>`、`(`、`)` 返回 `UnsupportedOperator`，不解析管道、重定向或命令列表；这些字符在引号或反斜杠内仍是普通字符。NUL 返回 `NulByte`。输入以未转义的单个 `\` 结尾时返回 `TrailingEscape`：真实 shell 对此并无统一结果（bash/dash 当作字面反斜杠，zsh/ksh/mksh 当作续行删除），库选择 fail-closed 报错而不是静默采用某一种方言。输出是**未展开的词法词**，不是最终 argv：不做 `$VAR`、`$(cmd)`、反引号、`~`、zsh `=cmd` 或 glob 展开；交互式 zsh 未开 `INTERACTIVE_COMMENTS` 时 `#` 也不一定是注释。
- 换行：`\n` 与 `\r\n` 都算行尾，`\`+`\n`、`\`+`\r\n` 都是续行（包括双引号内部）；**孤立 CR 是普通字符**。未引用的 LF/CRLF 若后面还有非空、非注释词，会被视为第二条命令的边界并返回 `UnsupportedOperator`（位置指向首个换行符）；首尾/中间空行，以及启用注释（`comments=true`）时的纯注释行，不构成命令。CRLF 处理是库的 Windows 兼容扩展，严格 POSIX shell（如 dash）把 CR 当普通字符；Git for Windows/MSYS 的 bash 与 MSYS2 zsh 在 Windows 上会从脚本文本中剥掉 CRLF 的 CR（孤立 CR 保留），dash/ksh/mksh 等则可能保留，具体取决于 shell 与输入通道；这是宿主行为，库无法在脚本文件内保留 CRLF 字面值。Git Bash/MSYS 启动原生 Windows 程序时，MSYS 运行时还可能改写形似 Unix 路径的参数（如 `/c/...`、`^/`）；必要时设置 `MSYS2_ARG_CONV_EXCL=*` 或使用原生路径。
- 引用：安全字符集 `[A-Za-z0-9@%+=:,./_-]` 之外一律单引号包裹，内部的 `'` 写成 `'\''`；**前导 `=` 无论其余字符是否安全都会加引号**，防止 zsh 默认 `EQUALS` 选项把 `=cmd` 展开成命令路径；**出现 `==` 或 `:=` 片段时也整词加引号**（如 `a==ls`、`--x==ls`、`a=b:c:=ls`），防止开启 `MAGIC_EQUAL_SUBST` 的 zsh 把赋值/冒号列表中的 `=cmd` 改写为命令路径。`quote_posix`/`quote_posix_mixed` 针对**参数位置**；程序名请用 `Shell::join(argv)` 或 `Command::render`，它们会对 POSIX/bash/zsh/ksh 保留字并集（`if`/`for`/`time`/`select`/`function`/`coproc`/`repeat`/`foreach`/`end`/`nocorrect`/`namespace` 等）、赋值词（`A=1`）强制加引号，并对**前导 `%`**（zsh job spec 与 bash ≥ 5.2 `%` 内建）、`time`（Debian/Ubuntu mksh 即使加引号仍按保留字处理）以及会求值或转派参数的 `eval`/`exec`/`command`/`builtin`/`.`/`source`/`trap` 输出 `command env '<program>' …`，强制查找同名外部可执行文件；没有外部同名程序时 fail-closed，而不会把参数当 shell 代码执行或 source 文件。zsh 还会把 `noglob` 与 `-` 当作前置修饰符，即使加引号也不执行同名外部程序，因此程序位对这两个名字输出 `command 'noglob' …` / `command '-' …`。
- 已验证：本库的输出由真实 bash、dash、zsh、ksh、mksh、sh 与 Git Bash 按"恰好一个参数"展开后与原字符串逐字节相同（`scripts/verify_posix_shells.py` 逐个 shell 打印路径与可获得的版本信息；`verified_cases_test.mbt` 表头记录生成时的单个 POSIX shell 与 PowerShell 版本）；`verify_render_argv.py` 额外验证保留字、前导 `%`、`time`、`noglob`/`-`、`eval`/`exec`/`command`/`builtin`/`source`/`trap` 与 `.` 的程序位行为。
- 边界：普通 shell 内建命令与别名仍会优先于同名外部程序（例如 `echo`/`printf`/`cd`/`export`/`read`/`declare` 等，`command` 前缀也不能绕过 bash/dash/mksh 的内建）；这些内建自身的参数语义（如 `printf -v`、`read`/`declare` 的数组下标算术求值）属于程序语义而非 shell 引用层，敏感场景请避免把不可信数据用作这些内建的变量名/表达式，或传入绝对路径/使用外部实现。`escape_posix_double_quoted` 会把 `!` 拆成 `"'!'"`（闭合双引号 + 单引号字面量 + 重新打开双引号），因此在交互式 Bash 与 zsh 的 history expansion（`!`）下也安全，但调用方必须保留外层双引号；`quote_posix` / `quote_posix_mixed` 使用单引号，不受影响。

**Fish**（Linux / macOS / WSL / MSYS2）

- 引用：安全集 `[A-Za-z0-9_./:@+,-=]` 之外一律单引号包裹；Fish 单引号内只有 `\'` 与 `\\` 是转义，因此单引号和反斜杠都写成反斜杠转义，尾随反斜杠也不会吃掉闭合引号。`$`、`(`、`)`、`~`、`%`（如 `%self`、`%1`）、`*`、`?`、`{}`、`;`、`#` 等全部保守引用；空串为 `''`。
- 程序位：普通程序按参数规则引用。含 `=` 的赋值形状程序名（如 `a=b`）强制单引号，避免 Fish 4 把它当作 `NAME=value command` 赋值前缀。Fish 即使在引号内仍会把 `!`、`if`、`time`、`command`、`builtin`、`exec`、`exit`、`return`、`break`、`continue`、`and`、`or`、`not` 等识别为关键字/关键字型内建，`.`、`source`、`eval` 也仍会按内建执行其参数；Fish 4 预载的 `trap` 与 `alias` 兼容函数、`funced`、`fish_config` 以及内部 `__fish_*` 辅助函数同样会从参数构造、执行或 `source` Fish 代码（`alias` 甚至会立即拼接函数定义，`fish_config prompt choose` 会按参数路径 `source` 文件），因此这些名字一起渲染为 `command env 'time' ...` / `command env '.' ...` / `command env 'trap' ...` / `command env 'alias' ...` / `command env 'funced' ...` / `command env 'fish_config' ...` / `command env '__fish_*' ...`。`command` 会绕过用户自定义的 `env` 函数或别名，`env` 再强制查找同名外部可执行文件；没有外部同名程序时 fail-closed，避免把参数当 Fish 代码、终止当前 shell 或触发信号。`echo` 等普通内建及用户自定义函数仍遵循内建/函数优先边界。
- 重定向：`> 'path'`，单引号内不做 `~`、通配或变量展开。
- 环境：MSYS2 Fish 使用 Cygwin 风格路径；原生 Windows 反斜杠路径（如 `C:\...\python.exe`）请写成 `C:/.../python.exe` 或 `/c/...`，这是 Fish/MSYS 的路径语义，不是引用问题。MSYS2 运行时在启动原生 Windows 程序时还可能改写 `/c/...` 等形似 POSIX 路径的参数（`MSYS2_ARG_CONV_EXCL=*` 可关闭）；这是宿主环境行为，不是 Fish 引用规则。`Msys2` profile 仅指 MSYS2 的 POSIX shell，MSYS2 Fish 必须使用 `Fish` profile。
- 已验证：`scripts/verify_fish.py` 在真实 Fish 4.0.2 上验证 86 个语料值、`render` argv、关键字程序名与字面 `~` 重定向；CI 的 Linux 作业会安装 Fish 并强制执行该脚本。

**Windows cmd.exe**（`CreateProcess` + MSVCRT 参数解析，以及 `.bat`/`.cmd`）

- 含空格、制表符、双引号、`%`、cmd 元字符（`&`、`|`、`<`、`>`、`^`、`(`、`)`）或 token 分隔符（`;`、`,`、`=`）时整体加双引号；引号前的反斜杠串翻倍，结尾反斜杠翻倍（否则会吃掉收尾引号）。元字符在引号内按字面传递，因此 `a&b` 渲染为 `"a&b"`，`a^b` 渲染为 `"a^b"`。
- 值本身含双引号或 `%` 时，再加一层 cmd.exe caret 转义（结构引号写成 `^"`，引号外语法字符写 `^x`，`%` 写成 `^%`），cmd.exe 去掉 caret 后交给 MSVCRT 的仍是正确的 `"..."` 参数。因此 `a"b&echo x` 不会让 `&` 脱离引号变成第二条命令，`%PATH%` 也不会在直接 cmd 命令行中被展开（`quote_cmd("%PATH%")` → `^"^%PATH^%^"`）。
- 直接调用 `CreateProcess` 而不经过 `cmd.exe` 时用 `quote_create_process`；它只做纯 MSVCRT 编码，不处理 cmd 元字符。`Command::render_create_process()` / `render_create_process_args()` 生成 raw Windows 命令行；`try_render_create_process()` / `try_render_create_process_args()` 额外拒绝 NUL。
- 程序位：`if`/`for` 等 cmd 语法字、所有以 `rem` 开头的名字（cmd 会把 `rem.x`/`rem+x`/`rem[x`/`rem]x` 等也当作 `rem` 注释吞掉）、前导 `@`（cmd 的回显抑制前缀）、前导 `:`（批处理标签，整行会被静默跳过）以及含 `/` 的相对/绝对路径（如 `sub/tool.exe`、`./tool.exe`、`C:/tools/tool.exe`；cmd 会把未引用的 `sub/tool.exe` 拆成程序 `sub` + 开关 `/tool.exe`，可能执行错误的 `sub.exe`）由 `Command::render`/`render_cmd_batch` 强制加引号。需要强制引用时使用带 cmd caret 层的编码（不只是 MSVCRT 双引号），因此形如 `@x"&echo PWNED&rem "` 的程序名不会提前结束引号并执行 `&` 后的命令；直接 cmd 与 `.bat` 两条路径均有真实 `cmd.exe` 注入与程序位回归测试。
- 批处理：`quote_cmd_batch` / `Command::render_cmd_batch` 使用批处理专用词法层，把所有 `%` 双写（不使用 `^%`，因为批处理在 caret 处理前先做百分号展开），使 `%1`、`%*`、`%0`、`%VAR%` 等在直接写入 `.bat`/`.cmd` 时保持字面量；内嵌 `"` 仍使用 caret 层，但 `%` 留待双写。含 `!` 的值要求批处理文件先执行 `setlocal DisableDelayedExpansion`。U+001A（Ctrl-Z）在批处理文件中是行/命令分隔符，放进引号或 caret 内都依旧生效：`quote_cmd_batch` 会剥离它，`render_cmd_batch` 会返回无害的 `rem` 行，`try_render(Cmd, batch=true)` 返回 `BatchControlCharacter`。
- 已知限制与受检边界：`cmd.exe /v:on` 的延迟展开仍会展开 `!VAR!`（即使加引号或 `^!`）；含 `!` 的不可信值必须关闭延迟展开或改用 raw `CreateProcess`。`cmd.exe` 按行解析，引号内的 CR/LF 会截断命令行并可作为新命令行执行；因此受检 API `try_render_mode`/`try_render`/`Shell::try_join` 对 Cmd 目标中的 CR/LF（程序、参数、重定向路径）返回 `CmdLineBreak`，CLI `render`、`join`、`join --all` 直接拒绝；未检查的 `Command::render`/`render_redirect`/`Shell::join`/`join_args` 对 Cmd CR/LF 返回无害 `rem` 行 fail-closed，`quote_cmd` 仍只做词法引用，不能用于不可信 CR/LF。批处理未检查入口 `render_cmd_batch` 遇到 CR/LF/U+001A 返回无害 `rem` 行，`quote_cmd_batch` 剥离 CR/LF 与 U+001A。直接 cmd 与批处理对 `%` 的编码不同（`^%` vs `%%`），不要把直接 cmd 片段直接粘进 `.bat`，反之亦然；CLI 用 `--batch` 明确选择批处理片段。
- 批处理转发限制：`.bat` 中使用 `%*`/`%1` 转发参数会触发批处理二次解析；`quote_cmd`/`quote_cmd_batch` 的输出不保证经这种转发后仍原样到达最终程序，包裹 `"` 与元字符组合可能截断/执行额外命令。对不可信参数应直接调用目标程序，避免经 `%*` 转发。`%~1` 在批处理内部读取含 ASCII `"` 的参数时可能看到 `\"` 形态（再经 CRT 转发给 `.exe` 通常还原为 `"`），不要把 `%~1` 直接当成原始 argv。

**PowerShell**（Windows PowerShell 5.1 与 PowerShell 7+）

- 语言层：安全字符集之外一律单引号包裹；单引号内不做任何展开。除 ASCII `'` 外，PowerShell 也把 U+2018–U+201B（`‘’‚‛`）当作单引号定界符，这些字符与 `'` 一样同字符双写。
- 参数类型：以 `-` 开头的值（参数名绑定）、整词 `.` / `..`（点源操作符）以及数字字面量形态（`123`、`.5`、`1e3`、`0x10`、`1kb` 等）同样加引号，避免绑定为开关或 Int32/Double 等非字符串类型。
- 命令位：`Shell::join(argv)` 与 `Command::render(PowerShell)` 始终使用调用符与单引号程序名：`& 'moon' test`、`& 'C:\Program Files\tool.exe' '-x'`，避免关键字或数字表达式占据程序位；`Shell::join_args` 仅拼参数片段。程序路径以 `~` 开头（`~/tool.exe`、`~user/tool.exe`）时会像重定向路径一样先加 `./`（`& './~/tool.exe'`），因为 PowerShell 命令发现不会把 `~` 开头当作字面相对路径，直接 `& '~/tool.exe'` 会报 `CommandNotFoundException`；该规则同时适用于语言层和 `render_powershell_native`。**`.cmd`/`.bat` 与 `cmd.exe` 是 cmd 重解析目标**：PowerShell 交给它们的命令行会再被 cmd.exe 解释一次，仅用 PowerShell 单引号会让 `&`/`|`/`>`/`%` 重新变成 cmd 语法。语言层与原生模式都会先对参数做直接 cmd 的 caret 引用（`%` 写成 `^%`、内嵌 `"` 写成 `\^"` 等），再包成 PowerShell 单引号字面量，并在 PS7.3+ 的子作用域内临时设置 `$PSNativeCommandArgumentPassing = 'Windows'`（`Standard` 会剥离 cmd 层引号）。**静态分类**按 PowerShell 命令查找语义去掉程序名尾随空白（含 ASCII 空格、NBSP 等 Unicode White_Space），因此 `cmd.exe `、`cmd `、全角空格变体以及 `C:\...\cmd.exe ` 仍按 cmd.exe 目标处理。**运行时 `GetCommand` 守卫**用于无扩展名或可能经 PATHEXT 解析为 batch 的程序名（如 `marker`、`marker.exe`）；当参数含 cmd 敏感字符（`^ & | < > % "`、`;` `,` `=`、制表符、空串、带空白且尾随 `\`、行分隔符等）或程序名含 `%` 时触发：解析到 Application 且路径以 `.cmd`/`.bat` 结尾，或解析后的基名是 `cmd`/`cmd.exe`/`cmd.com`（覆盖尾随空白与别名指向 cmd.exe）时走 cmd 层引用/`Windows` 传参器；真实 `.exe`/cmdlet/函数仍走正常参数层。普通安全参数（如 `hello`、`a b`）保持紧凑输出。由于 `;`、`,`、`=`（如 `--flag=value`）也会触发守卫，**Language 的运行时守卫使用点源脚本块 `. { ... }`**：normal 分支直接在调用方作用域执行（`Set-Variable x a=b` 仍写入调用方变量），解析变量与 cmd 分支的 `Windows` 偏好各自隔离在子作用域，不向调用方泄漏；整个块仍是单个管道元素，可继续通过 `$input` 转发管道输入。与其它守卫包装一样，`$?` 在包装后可能为 true，原生退出码请查 `$LASTEXITCODE`；PowerShell 7.4+ 需要原生到原生原始字节管道时避免经过会触发守卫的参数/包装（用未触发守卫的调用或 raw API）。cmd 目标的**程序路径本身**不支持 `%`（非受检语言/原生渲染 fail-closed 输出无害字面量），程序或参数中的行分隔符在静态/运行时 cmd 分支同样 fail-closed；受检 Language 与 Native 对这些静态 cmd 目标输入都返回 `PowerShellNativeUnsupported`，CLI 退出 1。重定向只附加在实际执行分支，fail-closed 字面量后面不会再拼 `>`/`Out-File`（因此求值 notice 不会创建/截断文件）；参数中的 `%` 仍由 caret 层支持。
- 原生 `.exe`：`Command::render_powershell_native(redirect?)` 在运行时按版本分支。**PowerShell 7.3+** 对普通原生 `.exe` 使用单引号字面量，并在生成的外层 `& { ... }` 子作用域内临时设置 `$PSNativeCommandArgumentPassing = 'Standard'`，退出作用域后自动恢复调用方偏好；**Windows PowerShell 5.1 与 PowerShell 7.0–7.2** 使用 stop-parsing 旧分支：不含 `|`/`&&` 的命令用标准 MSVCRT 编码（CRT 与 `CommandLineToArgvW` 两类目标均已实测）；含 `|` 或 PowerShell 7 仍会识别的链式运算符 `&&` 的命令改用 PowerShell 感知的双引号编码，确保运算符留在 PowerShell 引号状态内（对 CRT/UCRT 目标安全，`CommandLineToArgvW` 在同时含 ASCII `"` 与这些运算符时可能跨参数合并，精确场景请用 raw 回退）；含非 ASCII Unicode 空格（U+00A0、U+1680、U+2000–U+200A、U+202F、U+205F、U+3000）的参数额外加双引号，避免旧分词器裁掉首个参数的前导空格。参数含 U+2018–U+201E 或 CR/LF、VT/FF、NEL/LS/PS 等行分隔符时，旧分支回退到语言层单引号字面量（所有版本均无命令注入；PS7.3+ 仍走精确的 Standard 分支；PS5.1/7.0–7.2 受旧 marshaling 对空参数/内嵌引号等限制）。平台边界：旧 stop-parsing 分支仍会展开 `%VAR%`；PowerShell 7 原生命令处理器会吞掉**恰为 `--%`** 的单个参数；`try_render_mode(PowerShell, Native)` 对普通 `.exe` 目标的任何 `%`、`--%`、smart quotes 与行分隔符返回 `PowerShellNativeUnsupported`（跨版本保守契约）。**对 `.cmd`/`.bat`/`cmd.exe` 目标（包括由 PATHEXT 解析出的 batch 文件）**，渲染器改用 cmd 层引用 + PS7.3+ `Windows` 传参器：参数中的 `%`、smart quotes 与字面 `--%` 先经 cmd caret 层处理，因而可由受检 API 接受；程序路径中的 `%` 仍返回 `PowerShellNativeUnsupported`；只有 CR/LF、VT/FF、NEL/LS/PS 等行分隔符返回 `PowerShellNativeUnsupported`。生成的包装块会把 PowerShell 管道输入经 `$input` 转发给内部原生命令，同时在没有管道输入时保留 OS 级 stdin；**PS5.1 / 7.0–7.2 在存在 PowerShell 管道输入时**为转发 `$input` 会改用语言层单引号调用（`Invoke-Expression` 不接收管道输入），空参数/内嵌引号因此受旧 marshaling 限制，PS7.3+ 仍精确；需要旧版本管道输入下也保持精确 argv 时请用 raw API。管道输入经 PowerShell 对象层转发意味着 **PowerShell 7.4+ 的原生到原生原始字节管道**在任一方向涉及带参数包装命令时（无论它在上游还是下游）都会被解码/按行重编码（CRLF 规范化、非 UTF-8 字节替换为 U+FFFD）；无参数渲染保持直接调用，不受此影响。需要原生到原生字节精确时请直接 `render(Shell::PowerShell)` 调用原生程序或使用 `render_create_process`。由于 PowerShell 在调用 `& { ... }` 后会重置 `$?`，判断原生退出码请使用 `$LASTEXITCODE`。
- 精确 raw 回退：若参数落入上述原生边界，使用 `Command::render_create_process()` / `render_create_process_args()`（或拒绝 NUL 的 `try_render_create_process()` / `try_render_create_process_args()`）配合 `Start-Process -ArgumentList` 或 .NET `ProcessStartInfo.Arguments`（会改变 PowerShell 管道/流语义），或由 .NET 直接调用。普通 cmdlet/函数/脚本继续用 `render(Shell::PowerShell)`，不要用 native 版本；`.cmd`/`.bat` 目标避免依赖 `%*` 转发不可信参数。
- 重定向：PowerShell 的 `>` 即使在路径加单引号后仍按 provider 通配符解析，因此路径含 `[`/`]`/`*`/`?` 时改用 `Out-File -LiteralPath`。PowerShell 也会在单引号和 `-LiteralPath` 内展开路径开头的 `~`，所以渲染器会先给这种相对路径加 `./`（`~/out.txt` → `'./~/out.txt'`），确保写入当前目录下字面名为 `~` 的目录而不是用户主目录。provider 限定路径（如 `FileSystem::~/out.txt`、`Microsoft.PowerShell.Core\FileSystem::~/out.txt`）也会在 provider 分隔符后展开 `~`，渲染器会在已知 FileSystem provider 前缀后的**第一个** `::` 后插入 `./`（`FileSystem::./~/out.txt`），仍保持 provider 语义并写入字面 `~` 目录；后续 `::` 视为文件名数据，非 FileSystem 前缀（如 `a::~/x`）不改写。含冒号的相对路径（如 `12:30.log`）会被 PowerShell 当作 drive/provider 限定路径，Unix 上要写这种字面文件名请在调用前自行加 `./`（`./12:30.log`）。`[`/`]` 在 Windows 是合法文件名字符，会写入字面文件；`*`/`?` 在 Windows 不是合法文件名字符，运行时会报 `Illegal characters in path.`（不覆盖其他文件，fail-closed）。原生渲染器把 `>` 放在内层原生命令上，PowerShell 7.4+ 的原始字节重定向不会被外层包装块规范化；`Out-File` 路径仍按 PowerShell 文本管道语义写出（编码/换行由 PowerShell 决定）。
- 字节语义警告：PowerShell 5.1 的 `>` 会把原生输出按文本解码并写成 UTF-16LE；PowerShell 7.4+ 普通路径的 `>` 可保留原始字节，但路径含 `[`/`]`/`*`/`?` 时会切换到 `Out-File -LiteralPath`，按文本管道重编码（非法字节会变成 U+FFFD）。需要精确字节输出时请使用 .NET `ProcessStartInfo.RedirectStandardOutput`、`Start-Process -RedirectStandardOutput` 等原生进程重定向，或 `render_create_process`；不要依赖 PowerShell `>`/`Out-File` 重定向保留二进制数据。`Command::render_profile` 只生成语言层命令；需要 PowerShell 原生参数或批处理 `%` 双写时请用 `Command::try_render_profile(profile, mode)`（或 CLI 的 `--native`/`--batch`）。

## 验证方式

除了常规单测，仓库有七个针对真实 shell 的验证脚本、一个发布一致性检查、Python 辅助脚本单元测试与一组属性测试，都可以复现：

1. **主引用 oracle**：`scripts/verify_against_shell.py` 取 86 个刁钻输入（空串、纯空格、单/双引号及其组合、反斜杠串、`$`、反引号、分号、管道、`\n`、`\t`、尾随 NBSP/U+3000、CJK、emoji、数字形态、`+1`/`+1e3`、U+2018–U+201E 全部弯引号、zsh 前导 `=` 与 `a==ls`、PowerShell `x&&Set-Content`……），让本库生成引用形式，交给真实 shell 展开，再逐字节比对，并把通过的结果写成 `verified_cases_test.mbt` 表格测试。`--check` 只接受该参数；正文（第一个 `///|` 之后）逐字符比对，头部原样记录本机 shell 版本、不参与跨机器比较；表格过期即失败。POSIX 侧用 `set --` 检查**恰好一个参数**后按字节读回；PowerShell 侧把引用结果贴在参数位置（`ValueFromRemainingArguments`）验证 PowerShell 语言层的字符串绑定及类型，探针使用 `[Console]::Out.WriteLine` 并清除 `PSModulePath`，避免用户模块覆盖 `Write-Output`。
2. **多 POSIX shell 矩阵**：`scripts/verify_posix_shells.py` 自动发现 bash / dash / zsh / ksh / mksh / sh / Git Bash / MSYS2，逐个打印实际路径与可获得的版本信息并用同一语料 roundtrip，专门防止 zsh `EQUALS` 与 `MAGIC_EQUAL_SUBST` 之类的方言扩展漏网（发现 zsh 时额外在 `setopt MAGIC_EQUAL_SUBST` 下重跑语料）。Windows 上优先真实 Git/MSYS 运行时并过滤 WSL `bash.exe` 启动器，同时从运行中的 MSYS2 Python（`ucrt64`/`mingw64`/`clang64`/`msys` 前缀）、`MSYSTEM_PREFIX` 与常见安装目录自动推断 MSYS2 root；`--require bash,dash,zsh,ksh,mksh,sh` 可在缺任一目标时失败，`MSYS2_ROOT` / `SHELLWORDS_POSIX_SHELLS` 可指定非标准安装位置。运行 oracle 时会移除 `BASH_ENV`/`ENV`/`ZDOTDIR`/`SHELLOPTS`/`BASHOPTS`/`POSIXLY_CORRECT` 以及所有 `BASH_FUNC_*` 导出函数环境项，并给 bash 加 `--noprofile --norc`、给 zsh 加 `-f`，同时设置 `MSYS2_ARG_CONV_EXCL=*` 防止 MSYS 路径改写污染 argv。
3. **POSIX 切分 oracle**：`scripts/verify_split.py` 用 40+ 条静态简单命令（引号、反斜杠、续行、`#` 注释、空参数、CJK/emoji、错误位置）调用 CLI `split --json`，并把同一输入交给真实 bash / dash / zsh / ksh / mksh / sh 的 `__sw_probe` 函数，对比实际 argv；CLI-only 用例覆盖 CRLF 扩展与关闭注释时的字面 `#`，错误语料断言退出码 2 与精确错误位置。
4. **Fish oracle**：`scripts/verify_fish.py` 在真实 `fish --no-config` 中验证 86 个语料值的 `quote --shell fish` 单参数 roundtrip、`render --shell fish` 的 argv 保真（含注入形状参数）、关键字/代码执行程序名（含 `exit`、`trap`、`alias`）经 `command env` 解析且不会终止 shell 或执行参数、用户定义 `env` 函数无法拦截强制外部启动器，以及 `~/out.txt` 写入当前目录字面 `~` 目录而不是主目录。CI Linux 作业安装并强制运行；Windows 可使用 MSYS2 Fish（脚本自动发现 `SHELLWORDS_FISH`/`MSYS2_ROOT`，显式 `SHELLWORDS_FISH` 指向缺失文件时直接失败，不静默回退）。
5. **cmd.exe 独立 oracle**：`scripts/verify_cmd_argv.py`（Windows）把 `quote_cmd` 的结果交给真实 `cmd.exe /d /c`（`/d` 关闭 AutoRun 注册表命令），由 Python 打印实际收到的 argv 再逐字节比对；前缀用独立的 cmd 感知引号辅助函数（处理 `&`/空格/`%` 等元字符），dump 脚本从各自目录按相对文件名调用，因此 `TMP`/`TEMP` 或解释器路径含 `&` 时仍可验证，超时（`None`）也不会让重定向失败分支崩溃。除了 86 个共享语料值，还额外覆盖 11 个 `%` 专项值（`%PATH%`、`%1`、`%*`、`%%`、`100%`、含 `&`/`"`/空格的组合），把每个值与含元字符的哨兵参数前后拼接、并验证含 `"` 值后的重定向，覆盖跨参数引号状态与重定向劫持。直接 cmd 的 `%` 已用 `^%` 保护，因此不再列为已知限制；只剩 LF 截断（`cmd.exe` 在引号内也按行截断）是固有边界，脚本对该白名单断言**精确的预期损失结果**，其他任何偏差都失败；白名单用例重新完整通过时会报 stale 并失败。各脚本都会校验 CLI 返回数组长度与输入语料一致，防止静默缩短矩阵。
6. **命令渲染 oracle**：`scripts/verify_render_argv.py` 通过 CLI `render` 生成整条命令并在真实 shell 执行：验证程序位保留字/赋值词/zsh `repeat`/前导 `%`/`time`/zsh 前置修饰符 `noglob` 与 `-`/`eval`/`exec`/`command`/`builtin`/`source`/`trap` 经 `command env` 强制外部查找、`.` 不 source 参数、cmd `@foo`、`rem.x`/`rem+x`/`rem[x`/`rem]x`/`remx` 前缀（临时目录里的假程序，直连与批处理两条路径）、cmd 相对正斜杠路径 `sub/tool.cmd`（同时放置诱饵 `sub.cmd`，断言只执行 `sub/tool.cmd`），以及 PowerShell 字面 `~/tool.cmd` 程序路径（语言层与 native，PS5.1 与 pwsh 7），验证 cmd `cmd.exe /d /c` 直连与批处理 `%`/`!` 模式、`@` 程序名内嵌引号注入回归（检查 `pwned-program.txt` 不存在）、重定向目标（含 PowerShell `a[b].txt` 字面路径与 `~/...` 字面 `~` 路径），以及 PowerShell 5.1 与跨平台 pwsh 7 的语言层与原生 `.exe` argv 渲染（pwsh 7.3+ 分别覆盖默认、`Legacy` 与 `Standard` 参数传递模式；无 `|`/`&&`、含 `|` 与含 `&&` 的编码路径都覆盖）。针对 `.cmd`/`.bat`/`cmd.exe` 目标，额外用无 `%*` 的 marker wrapper、固定首参 wrapper 以及 PATH/相对路径上的无扩展名 `pathext-marker`（PATHEXT 解析为 `.cmd`），在语言层/native 与全部参数传递模式下验证 `&`/`|`/`>`/`^`/`%`/`--%`/弯引号不会注入、普通参数精确到达；还会断言 CLI 对 batch Ctrl-Z、cmd CR/LF（`render`/`join`/`join --all`，含批处理）与 PowerShell native smart quote 输入返回非零退出码，并在 cmd 直连与批处理中验证 `@` 程序名注入（含 redirect 变体）无副作用。新增回归还覆盖：PATHEXT 解析到 `.cmd` 时 `;`/`,`/`=` 与 `--flag=value` 的逐字节 argv、PATHEXT cmd 分支遇行分隔符 fail-closed 且不创建重定向文件、`cmd.exe ` 尾随空白/别名指向 cmd.exe 的防注入、Language 守卫对 `Set-Variable` 作用域的保留及管道转发；Linux/macOS 上还会用 `./cmd`、`./tool.cmd` 符号链接验证 PowerShell 7 按普通可执行文件保持字面 argv。POSIX 渲染覆盖完整语料（含 `%` 与换行值）；Windows 之外的 cmd 检查默认直接失败，需要 `--allow-skip` 显式确认跳过（`--require-cmd` 仅适用于 Windows）。所有外部 shell 调用都带超时，PowerShell 调用清除 `PSModulePath`，临时 batch 使用工作目录内的短相对文件名，支持 `TMP`/`TEMP` 含空格、中文或 `&` 的路径。
7. **属性测试**：用 `moonbitlang/core/quickcheck` 随机生成任意字符串与 argv，验证
   `split(join(argv))` 与 `argv` 一致（程序名为 `-`/`noglob` 时带 `command` 前缀，前导 `%` 或 `eval`/`exec`/`command`/`builtin`/`.`/`source`/`trap`/`time` 时带 `command env` 前缀）、`split(quote(x)) == [x]`、以及"切分→再拼接→再切分"的稳定性；另有固定用例覆盖 `["-", "x"]`、`["noglob", "x"]`、强制外部程序名与参数位不受影响。
8. **终端初始化验证**：`scripts/verify_init.py` 调用 CLI `init --shell <selector>`，把输出的设置行放进匹配的真实终端执行并检查 `SHELLWORDS_SHELL` 等于规范 selector；覆盖 posix/sh/bash/dash/zsh/ksh/mksh/Git Bash/MSYS2/Fish/cmd/Windows PowerShell 5.1/pwsh 7+ 与 family 别名，`--require all` 要求所有目标都发现，CI 在 Linux 与 Windows 真实 shell 作业中运行。
9. **发布一致性**：`scripts/check_release.py` 校验 `moon.mod` 的版本、包名、仓库 URL、README、许可证与描述、README 的 `moonbit` 安装代码块（不接受全文任意位置的版本字样）、README 的 `check_release.py --tag vX.Y.Z` 示例、`CHANGELOG.md` 顶层条目与 tag/ref 一致；`--ref` 接受合法的 `refs/tags/...`、`refs/heads/...` 与 `refs/pull/...` 完整 git ref，并拒绝空后缀、`..` 路径穿越、控制字符及非法 ref 字符；`--require-tag-at-head` 验证 git tag 存在且 peel 到 HEAD；`--require-clean` 额外要求 `git status --porcelain --untracked-files=all` 为空，避免 `moon package`/`moon publish` 收录未跟踪的临时文件；所有 git 子进程都会清除 `GIT_DIR`/`GIT_WORK_TREE`/`GIT_INDEX_FILE` 等继承的 `GIT_*` 覆盖，防止检查被重定向到干净的诱饵仓库。CI 的 package 作业在 `GITHUB_REF` 为 tag 时执行 `--require-tag-at-head`。`scripts/test_scripts.py` 为 oracle 环境隔离、版本后缀 shell 归一化、含 `&` 的临时/重定向路径、超时 `None`、发布检查与真实 git 仓库（clean/staged/unstaged/untracked/ignored/tag 指向/畸形 ref/Git 环境变量注入）提供负向单元测试。

```bash
# 重新跑主引用比对并刷新 verified_cases_test.mbt
python3 scripts/verify_against_shell.py

# 只校验、不写文件（CI 用），表格过期会失败
python3 scripts/verify_against_shell.py --check

# 跨 bash/dash/zsh/ksh/mksh/sh/Git Bash/MSYS2 校验 quote_posix
# Windows 的 MSYS2 会自动发现；非标准安装可设置 MSYS2_ROOT
python3 scripts/verify_posix_shells.py --require bash,dash,zsh,ksh,mksh,sh

# 跨真实 POSIX shell 校验 split / split_with
python3 scripts/verify_split.py --require bash,dash,zsh,ksh,mksh,sh

# 跨真实 Fish 校验 quote / render / 重定向（Linux 可 apt-get install fish）
python3 scripts/verify_fish.py --require-fish

# Linux/macOS（要求 pwsh 7；--allow-skip 显式跳过仅 Windows 的 cmd 检查）
python3 scripts/verify_render_argv.py --require-posix --require-pwsh --allow-skip

# Windows（验证 cmd、PowerShell 5.1 与 pwsh 7）
python scripts/verify_cmd_argv.py
python scripts/verify_render_argv.py --require-posix --require-pwsh --require-powershell5 --require-cmd

# 在真实终端求值 init 设置行（本机已安装全部终端时可用 --require all）
python scripts/verify_init.py --require all

# 发布版本一致性（moon.mod 元数据 / README 安装块与 --tag 示例 / CHANGELOG / 可选 tag；发布前加 --require-clean）
python3 scripts/check_release.py --tag v0.9.0 --require-tag-at-head --require-clean

# Python 辅助脚本单元测试（CI 也会运行）
python3 -m unittest discover -s scripts -p "test_*.py"
```

## 测试与覆盖率

```bash
moon check --deny-warn          # 静态检查（告警即失败）
moon test --target all          # wasm / wasm-gc / js / native 四个后端
moon test --enable-coverage     # 覆盖率插桩
moon coverage analyze -p sjq497/shellwords
# => All source files are fully covered
```

当前：**模块共 118 个测试全部通过（库包 92 个 + CLI 包 26 个；根目录 `moon test` 的 118 已包含 CLI 包）**，核心包 `sjq497/shellwords` **行覆盖 100%**（`cmd/main` 与 `examples` 属于可执行包，未计入覆盖率门槛）。

CI（[`.github/workflows/ci.yml`](https://github.com/sjq497/moonbit-shellwords/blob/main/.github/workflows/ci.yml)）在三个操作系统上跑 Python 辅助脚本单测（同一脚本在 `check` 矩阵的 Windows/macOS/Linux 都运行）、`moon check --deny-warn`、`moon fmt` + `moon info` 后检查已跟踪 diff 与未跟踪 `.mbti`、`moon test --target all`（debug 与 release）；另有独立作业：构建并运行示例（含 `init` 与 `--shell auto` fail-closed 烟测）、覆盖率门槛、Linux 真实 shell 比对（bash/dash/zsh/ksh/mksh/sh + Fish + pwsh 7 + split oracle + `verify_init.py`）、macOS 真实 shell 比对（在同一个 arm64 check 作业内追加 bash/zsh/sh + 强制 pwsh 7 + split oracle + `verify_init.py`，避免第二个 macOS job 争抢容量）、cmd.exe 验证（真实 cmd / Windows PowerShell 5.1 / pwsh 7 / Git Bash/MSYS2 + split oracle + `verify_init.py`）、发布包归档烟测（版本一致性 + clean-tree + tag-at-head 检查 + `moon package` 后检查 zip 清单、解压运行测试与示例）；tag `v*` 也会触发 CI。macOS 门禁使用 `macos-15`（arm64；MoonBit 官方安装脚本不支持 darwin x64，且 `macos-latest` 的 macOS 26 arm64 曾因容量队列失败），每个 job 有 `timeout-minutes` 上限；`.mbti` 格式检查忽略仅由 MoonBit 工具链版本变化的 `// Generated` 头行（0.1.20261218 已改变该行），真实 API/格式差异仍会失败。

## 项目结构

```text
.
├── moon.mod                     # 模块清单（名称、版本、许可证、关键字）
├── moon.pkg                     # 库包（零依赖；测试包用 quickcheck）
├── shell.mbt                    # Shell / ShellProfile 枚举、ProfileSpec 能力表、别名词典与 join 入口
├── quoting_posix.mbt            # POSIX 单值引用/转义与双引号内转义
├── quoting_fish.mbt             # Fish 单值引用/转义
├── quoting_cmd.mbt              # cmd.exe / 批处理 / raw CreateProcess 引用
├── quoting_powershell.mbt       # PowerShell 单引号字面量引用
├── render.mbt                   # 通用渲染层：程序位、RenderMode、PowerShell 静态/运行时 cmd 守卫、分支内重定向、RenderError
├── redirect.mbt                 # 各 shell 重定向与 PowerShell provider/~ 字面路径规则
├── powershell_native.mbt        # PowerShell 原生 argv 渲染（含 cmd 重解析目标与受检 Language/Join 边界）
├── splitting.mbt                # POSIX 简单命令切分与结构化错误
├── command.mbt                  # Command 数据与不可变构造器（字段私有）
├── render_wbtest.mbt            # 白盒防御测试：fail-closed notice 不追加重定向
├── *_test.mbt                   # 行为测试、属性测试、profile/渲染模式与真实 shell 验证表
├── cmd/main/                    # 可运行 CLI：main 执行层、options 解析、target 解析、json 输出
├── cmd/main/env.mbt             # 平台感知 EnvSnapshot（POSIX 大小写敏感 / Windows 折叠）
├── cmd/main/options.mbt         # 选项解析、子命令校验与动态帮助文本
├── cmd/main/target.mbt          # Target 元数据、shell 选择与显式 SHELLWORDS_SHELL 的 auto 解析
├── cmd/main/json.mbt            # 确定性 JSON 输出与单行人类诊断转义（diagnostic_escape）
├── cmd/main/main.mbt            # 纯 run_text -> CliResult 执行管线与进程入口（init 委托库 profile 注册表）
├── examples/                    # 最小可运行示例（moon run examples）
├── scripts/verify_against_shell.py
├── scripts/verify_posix_shells.py
├── scripts/verify_split.py
├── scripts/verify_fish.py
├── scripts/verify_cmd_argv.py
├── scripts/verify_render_argv.py
├── scripts/verify_init.py       # 真实终端 init 设置行验证（所有 profile）
├── scripts/shell_oracle_env.py
├── scripts/check_release.py
├── scripts/test_scripts.py      # Python 辅助脚本单元测试（oracle 隔离 / Git 门禁 / cmd 路径 / 发布检查）
├── verified_cases_test.mbt      # 由 verify_against_shell.py 生成，请勿手改
└── .github/workflows/ci.yml     # 三系统测试、真实 shell 对拍、打包烟测
```

## 设计与边界

- **为什么 split 只做 POSIX**：`cmd.exe`、PowerShell 与 Fish 的命令行并不存在一个"与程序无关"的统一切分规则（cmd 取决于目标程序如何解析 `argv`，PowerShell 是完整的脚本语言，Fish 还有自己的展开/关键字规则）。因此本项目对这几种方言只提供**引用与渲染**，不提供伪精确的切分；`split`/`split_with` 只解析 POSIX 简单命令。
- **split 只做词法层**：未引用的 `;`、`&`、`|`、`<`、`>`、`(`、`)` 返回 `UnsupportedOperator`，分隔第二条命令的未引用 LF/CRLF 同样返回 `UnsupportedOperator`（首尾空行、启用注释时的纯注释行允许）；管道、重定向、多命令列表、子 shell 不在返回 `Array[String]` 的模型内。它也不展开 `$VAR`、`$(cmd)`、反引号、`~`、zsh `=cmd` 或 glob，不识别保留字/复合命令，因此不是"安全简单命令"验证器；交互式 zsh 未开 `INTERACTIVE_COMMENTS` 时 `#` 也未必是注释。输入以孤立未转义 `\` 结尾返回 `TrailingEscape`（真实 shell 对 EOF 反斜杠行为不一致，库选择 fail-closed）。CRLF 换行/续行是 Windows 兼容扩展，严格 POSIX shell 把 CR 当普通字符。
- **NUL（U+0000）与 cmd CR/LF/U+001A**：`split`/`split_with` 以 `NulByte` 拒绝 NUL；`Command::try_render_mode`/`try_render`（统一覆盖重定向、PowerShell 原生与批处理模式）与 `Shell::try_join` 以 `RenderError::{NulInProgram, NulInArgument, NulInPath}` 拒绝 NUL，并对 Cmd 目标的程序、参数与重定向路径以 `CmdLineBreak` 拒绝 CR/LF；批处理模式以 `BatchControlCharacter` 拒绝 U+001A。PowerShell native 模式对普通 `.exe` 目标的**程序与参数**以 `PowerShellNativeUnsupported` 拒绝 CR/LF、VT/FF、NEL/LS/PS 等行分隔符、`%`、`--%` 与 U+2018–U+201E；对静态识别的 `.cmd`/`.bat`/`cmd.exe` 目标（裸名或 Windows 风格路径，以及 PATHEXT 解析出的 batch）则通过 cmd 层引用支持**参数中的** `%`、smart quotes 与字面 `--%`，程序路径中的 `%`（非受检语言/原生渲染输出无害字面量）与程序/参数中的行分隔符在受检 Native **与受检 Language** 中都返回 `PowerShellNativeUnsupported`（`Shell::try_join` 对静态 cmd 目标同样拒绝；CLI 退出 1，不再把 fail-closed notice 当成功命令打印）。POSIX 风格正斜杠路径（`./cmd`、`./tool.cmd` 等）在 Language 模式由 `$IsWindows` 感知的运行时守卫处理，Unix pwsh 走普通分支；静态受检边界只覆盖裸名/Windows 风格路径。重定向只附在实际执行分支；fail-closed notice 后不会追加 `>`/`Out-File`，因此即使执行非受检入口生成的命令也不会创建或截断目标文件。重定向路径不经过原生命令行参数层，始终以单引号字面量追加在 stop-parsing 片段之外，因此只需 NUL 检查（`~` 前缀由 `./` 中和，已知 FileSystem provider 前缀在第一个 `::` 后插入 `./`）。CLI 的 `quote`、`render`、`join` 与 `quote/join --all` 都走受检路径（`quote` 拒绝 NUL 与 cmd 列中的 CR/LF/U+001A；`render --shell cmd` 也拒绝 U+001A，避免生成的命令片段写入 `.cmd` 后变成第二条命令）。`quote_*` 仍是纯词法变换，不检查 OS argv 可表示性；任何 OS 命令行都不可携带 NUL。
- **cmd `%VAR%` / `!VAR!` 与批处理**：直接 cmd 的 `quote_cmd` 对含 `%` 的值强制走 caret 层并逐 `%` 写 `^%`，因此 `%VAR%` 不再展开（`%PATH%` → `^"^%PATH^%^"`）；`quote_cmd_batch`/`Command::render_cmd_batch` 使用批处理专用词法层，把所有 `%` 双写以适配直接写入 `.bat`/`.cmd`（`%PATH%` → `%%PATH%%`），内嵌引号仍走 caret 层但不写 `^%`。延迟展开下的 `!VAR!` 仍会展开，含 `!` 的值要求 `setlocal DisableDelayedExpansion`。U+001A 是批处理文件的行/命令分隔符，`try_render(Cmd, batch=true)` 以 `BatchControlCharacter` 报错，未检查的 `quote_cmd_batch` 剥离该字符、`render_cmd_batch` 返回 `rem` 安全行。直接 cmd 片段与批处理片段的 `%` 编码不同，不能混用；CLI 用 `--batch` 明确选择批处理片段。`.bat` 内用 `%*`/`%1` 转发参数会二次解析，任何引用器都难以保证 `"`+元字符组合原样到达，调用方应避免用 `%*` 转发不可信参数。
- **PowerShell 语言层与原生命令**：`quote_powershell`、`Shell::PowerShell`、`Command::render(PowerShell)` 保证语言层字面量（函数、cmdlet、脚本参数），在 PS5.1 与 pwsh 7 均验证，且对 U+2018–U+201E 弯引号安全。普通原生 `.exe` 使用 `render_powershell_native`：PowerShell 7.3+ 在生成块内临时把 `$PSNativeCommandArgumentPassing` 设为 `Standard`（退出块后恢复调用方偏好）；PS5.1 与 PowerShell 7.0–7.2 走 stop-parsing，其中不含 `|`/`&&` 的命令用标准 MSVCRT 编码（兼容 CRT 与 `CommandLineToArgvW`），含 `|` 或 `&&` 的命令用 PowerShell 感知的双引号编码（避免 `&&` 在 PS7 中被当作链式管道执行；CRT/UCRT 安全，`CommandLineToArgvW` 与 ASCII `"` 组合时存在跨参数合并边界），含 Unicode 空格的参数加双引号防止旧分词器裁剪。含 U+2018–U+201E 或 CR/LF、VT/FF、NEL/LS/PS 等行分隔符时，旧分支回退到语言层单引号字面量（无注入；PS7.3+ 精确，PS5.1/7.0–7.2 受旧 marshaling 限制）。**`.cmd`/`.bat`/`cmd.exe` 目标（含 PATHEXT 解析出的 batch，以及尾随空白或别名解析到 cmd.exe 的目标）**由 cmd.exe 再次解析，语言层与原生模式都先把每个参数经直接 cmd caret 层引用、再包成 PowerShell 单引号字面量，并在 PS7.3+ 临时设置 `$PSNativeCommandArgumentPassing = 'Windows'`；这修复了 `x&echo.>pwned.txt`、`cmd.exe ` 与别名指向 cmd.exe 等参数在 PS5.1 与 pwsh 7 下被 cmd 当作第二条命令执行的问题（Standard 传参器会剥离 cmd 层引号，因此不用于此类目标）。对无法静态判定的程序名，参数含 cmd 敏感字符（包括 `;`、`,`、`=`）或程序名含 `%` 时生成运行时 `GetCommand` 守卫，只有解析到 `.cmd`/`.bat` 或 cmd/cmd.exe/cmd.com 时才走 cmd 分支；Language 守卫为点源块，保留 normal 分支的调用方作用域且不泄漏临时变量；安全参数保持紧凑输出。cmd 目标程序路径中的 `%` 输出无害字面量并 fail-closed；受检 Language/Native 对程序路径 `%` 返回 `PowerShellNativeUnsupported`。残余平台边界：普通 `.exe` 的旧 stop-parsing 分支展开 `%VAR%`、PowerShell 7 原生调用吞掉**恰为 `--%`** 的单个参数；`.cmd`/`.bat` 的 `%*` 转发限制仍适用；Linux/macOS pwsh 上 POSIX 风格正斜杠路径（如 `./cmd`、`./tool.cmd`）经宿主机感知的运行时守卫（`$IsWindows`）走普通参数分支并保持字面 argv；裸 `cmd`/`cmd.exe`/`.cmd`/`.bat` 名称与 Windows 风格（反斜杠或盘符）路径仍按 cmd 目标保守处理，面对裸名冲突请使用 `./name` 形式或在生成前改名。包装块会把 PowerShell 管道输入转发给内部原生命令并保留 OS 级 stdin；`& { ... }`/点源守卫会重置 `$?`，原生退出码请读 `$LASTEXITCODE`，且会触发守卫的参数会让 PS7.4+ 原生到原生管道经过对象层（需要字节精确时用未触发守卫的调用或 raw API）。命中这些边界时用 `render_create_process` / `render_create_process_args`（或 `try_` 版本）配合 `Start-Process -ArgumentList` 或 `ProcessStartInfo.Arguments`（会改变 PowerShell 管道/流语义）；`try_render_mode(PowerShell, Native)` 会以 `PowerShellNativeUnsupported` 报告普通 `.exe` 的可移植性边界。
- **PowerShell 重定向**：`*`/`?`/`[`/`]` 会触发 `Out-File -LiteralPath`；路径开头的 `~` 即使加单引号或在 `-LiteralPath` 中也会被 PowerShell 展开为主目录，因此先加 `./` 变成字面相对路径；对已知 FileSystem provider 前缀且第一个 `::` 后紧跟 `~` 的路径，在第一个 `::` 后插入 `./`（`FileSystem::~/out.txt` → `FileSystem::./~/out.txt`），后续 `::` 视为文件名数据。`[`/`]` 是合法 Windows 文件名字符，会写字面文件；`*`/`?` 在 Windows 非法，运行时 fail-closed 报错且不覆盖邻居文件。原生渲染器把 `>` 放在内层原生命令上，PowerShell 7.4+ 的原始字节重定向不会被外层包装块改写；但 `Out-File` 路径（含通配符字符）以及 PowerShell 5.1 的 `>` 都是文本语义，会重编码字节；需要精确二进制输出请使用 .NET/`Start-Process` 的原生重定向或 `render_create_process`。语言层、静态 cmd 目标与运行时 PATHEXT 守卫的重定向同样绑定到实际执行分支；fail-closed notice 分支不附加重定向，避免执行 notice 时意外创建/截断文件。
- **程序位与 shell 内建/别名**：`Shell::join(argv)` 与 `Command::render` 使用同一个渲染器处理 POSIX 保留字/赋值词、前导 `%`、`time`、`eval`/`exec`/`command`/`builtin`/`.`/`source`/`trap`（经 `command env` 强制外部查找）、zsh 的 `noglob`/`-` 前置修饰符（`command` 前缀）、Fish 关键字、`exit`、预载的 `trap`/`alias` 兼容 shim、`funced`、`fish_config` 与内部 `__fish_*` 辅助函数等（经 `command env` 强制外部查找并绕过用户 `env` 函数/别名）、cmd 语法字/前导 `@`/标签 `:`/`rem` 前缀/含 `/` 的路径、PowerShell 关键字/数字表达式与字面 `~` 路径（加 `./` 前缀）；但普通 shell 内建命令与别名仍会优先于同名外部程序（`echo`/`printf`/`cd`/`export`/`read`/`declare`、Fish 的 `echo` 等），且其自身参数语义（如 `printf -v`、`read`/`declare` 的数组下标算术求值）不属于 shell 引用层防护范围。PowerShell 同样保留 cmdlet/别名语义：`Invoke-Expression`、`iex` 等会执行其参数文本；程序名若来自不可信来源，调用方应先做白名单或改用绝对路径外部程序。需要强制某个外部可执行文件时请传入绝对路径，或使用外部启动器（如 `command env`/`env`）。`Shell::join_args` 仅拼参数片段。
- **目标与模式分层**：`Shell` 是引用方言，`ShellProfile` 是具体终端 profile；内部 `ProfileSpec` 单一能力表统一定义 `name`/`family`/`supports_native`/`supports_batch`，`Command::try_render_profile` 先按 profile 校验模式，再交给 family 渲染器；CLI 的 `Target` 同样以 profile 能力为准。`RenderMode` 是显式渲染模式，CLI 在解析阶段只做语法校验，在拿到 `Target` 后用 `supports_native`/`supports_batch` 与 `try_render_mode` 做能力校验。`try_render_mode` 与 `try_render_profile` 使用同一错误优先级（先模式能力 `UnsupportedMode`，再 NUL/换行/目标边界）。`Command::render_profile` 始终是语言层；profile-first 的严格模式入口是 `Command::try_render_profile(profile, mode)`。CLI 执行管线是纯函数 `run_text(args, env : EnvSnapshot) -> CliResult`；`EnvSnapshot` 在 native Windows 上按编译期平台、在 wasm/js 上用标准 Windows 环境标记判断环境变量名大小写规则，不依赖可被覆盖的 `OS` 环境变量；`main` 只负责读取进程环境、输出与退出码。`--shell auto` 只解析显式 `SHELLWORDS_SHELL`（不读取 `PSModulePath`/`PROMPT`/`SHELL`/`SHLVL`/`MSYSTEM` 做推断），因此对所有 shell 都 fail-closed；`init --shell <target>` 通过库的 `ShellProfile::init_shellwords_env()` / `Shell::init_shellwords_env()` 从 profile 注册表生成对应终端的设置行，CLI 不再维护独立的 family 分支，支持 sh/bash/dash/zsh/ksh/mksh、Git Bash、MSYS2、Fish、cmd、Windows PowerShell 5.1 与 pwsh 7+。
- **Command 封装**：`Command` 字段私有，`arg`/`args` 复制 argv（大量参数建议一次 `.args([...])`，链式 `.arg()` 为不可变语义会复制已有数组），`argv()` 返回副本；涉及 NUL 的可失败路径使用 `try_render_mode` / `try_render_profile` / `try_join` / `try_render_create_process(_args)`。
- **Unicode 边界**：输入应为良构 Unicode 字符串。孤立 UTF-16 代理项（如 JS argv 中的 `U+D800`）不是合法 Unicode 标量，JS 后端运行库会在进入库前或 UTF-8 输出时替换为 `U+FFFD`；这不是引用规则可以保留或逆转的内容。
- **错误而非静默修复**：未闭合引号、结尾反斜杠、未引用的 shell 运算符、NUL、缺少目标 shell，以及严格入口 `try_render_mode`/`try_render_profile` 与 CLI 中的模式/目标不匹配都返回明确错误，避免"看起来跑通了"的隐性错误；兼容入口 `try_render` 保留忽略不相关 flag 的历史语义，新代码应使用严格入口。

## 从源码构建

```bash
git clone https://github.com/sjq497/moonbit-shellwords.git
cd moonbit-shellwords
moon check --deny-warn
moon test --target all
moon run examples
```

需要 MoonBit 工具链（本仓库在 `moon 0.1.20261207` / `moonc v1.0.0-rc2` 上验证；更早版本未做兼容矩阵测试）。CI 的 `setup-moonbit` 步骤使用上游 `latest` 通道并在日志打印 `moon version --all`；`moon 0.1.20261218` 起 `.mbti` 头行从 `// Generated using moon info` 改为 `// Generated file`，因此 CI/pre-commit 的 diff 检查用 `git diff --ignore-matching-lines='Generated .*EDIT IT'` 忽略仅头行变化，真实 API/格式变化仍会失败。发布前请以本机实际版本与上述记录为准。

> Windows 提示：MoonBit 的 native 后端在 Windows 上只支持 MSVC 工具链；若机器只安装了 MSYS2/MinGW 的 `gcc`（`moon` 的 `cc` 解析到 gcc），native 构建会报 `Currently only MSVC is supported on Windows`，此时请安装 Visual Studio Build Tools（MSVC）并让 `moon` 使用 MSVC，或改用 wasm / wasm-gc / js 后端。仓库路径包含非 ASCII 字符还可能额外触发 C 编译器路径编码问题，因此在本机跑 native 时建议同时使用纯 ASCII 路径。

## 发布流程

1. 同步更新 `moon.mod` 的 `version`/元数据、README 的安装版本与 `CHANGELOG.md` 对应条目。
2. 运行完整检查：`moon fmt`、`moon info`、`moon check --deny-warn`、各后端 `moon test`、覆盖率门槛、`python -m unittest discover -s scripts -p "test_*.py"` 与 `scripts/verify_*.py` 真 shell 对拍。
3. 确认 `moon whoami` 为发布账号；提交全部改动，在发布提交上创建附注 tag（`git tag -a vX.Y.Z -m "shellwords X.Y.Z"`），并运行 `python scripts/check_release.py --tag vX.Y.Z --require-tag-at-head --require-clean`。`moon package`/`moon publish` 会收录未跟踪且未被 `.gitignore` 忽略的文件，因此必须从干净 checkout 发布。
4. 推送 `main` 与 tag：`git push origin main vX.Y.Z`；等待 tag 触发的 CI（含 macOS arm64 门禁与 package 作业的 `--require-tag-at-head` 检查）全绿。
5. 在干净 checkout 上先运行 `moon publish --dry-run` 验证打包与解压检查，再执行 `moon publish` 发布到 mooncakes（版本一经发布不可覆盖，必须先递增版本号）；发布后核对 mooncakes 版本与 GitHub tag/Release 对应。

## 许可证

Apache License 2.0，见 [LICENSE](LICENSE)。

## 致谢

- 词法规则依据 POSIX.1 XCU 2.2（Shell Command Language）与 `CreateProcess`/MSVCRT 的公开文档实现，代码为本项目原创。
- 设计思路上参考了同类工具：Python 的 `shlex`（安全字符集）、Rust 的 `shell-words` 与 Go 的 `shellquote`（API 形状）；未复制其代码，许可证无冲突。
