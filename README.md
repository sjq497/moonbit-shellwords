# shellwords — MoonBit 命令行参数引用与切分工具库

[![CI](https://github.com/sjq497/moonbit-shellwords/actions/workflows/ci.yml/badge.svg)](https://github.com/sjq497/moonbit-shellwords/actions/workflows/ci.yml)
[![license](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](#许可证)
[![mooncakes](https://img.shields.io/badge/mooncakes.io-sjq497%2Fshellwords-2ea44f)](https://mooncakes.io/docs/sjq497/shellwords)

`shellwords` 是一个零依赖的纯 MoonBit 库，只解决一个反复出现、但很容易写错的工程问题：

> 把一组参数（argv）安全地渲染成某个 shell 能正确执行的命令行，并把用户输入的简单命令行安全地切回 argv。

支持三种方言：**POSIX sh**（bash/dash/zsh/ksh）、**Windows cmd.exe** 与 **PowerShell**。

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
| `%PATH%` | 被 cmd.exe 展开 | 见[规则说明](#三种方言的具体规则) |

本项目把这个"小事"做成一个边界清晰、可测试、可复现的库：纯函数、无 I/O、无第三方依赖，编译到 wasm / wasm-gc / js / native 均可。

## 特性

- **切分（splitting）**：实现 POSIX 简单命令的词识别规则——单引号、双引号、反斜杠转义、`\`+换行续行、可选 `#` 注释、空参数（`''`）保留；出错时给出**字符位置**与原因。未引用的 shell 控制运算符（`;`、`&`、`|`、`<`、`>`、`(`、`)`）返回 `UnsupportedOperator`，不会静默粘进相邻词。
- **引用（quoting）**：POSIX、cmd.exe（含内嵌 `"` 的 caret 层）与 PowerShell（含 U+2018–U+201B 弯单引号）三套规则，外加 `quote_create_process`（纯 `CreateProcess`/MSVCRT 参数）、`quote_posix_mixed`（尽量少加引号的"可读版"）与 `escape_posix_double_quoted`（嵌在 `"..."` 里的转义）。
- **命令构造器**：`Command` 保存原始 argv，渲染时才转义，因此同一条命令可以一次渲染成三种 shell 的写法；`render` 会处理程序位（POSIX 保留字/赋值词、cmd 语法字、PowerShell 始终用 `& '<program>'`）。
- **质量**：63 个测试（含 QuickCheck 属性测试与 CLI 解析测试）、核心包 100% 行覆盖、并与真实的 **bash** 和 **Windows PowerShell 5.1** 的函数参数位置逐字节对比验证，cmd.exe 另有独立 argv/重定向 oracle（见[验证方式](#验证方式)与[设计与边界](#设计与边界)）。
- **零依赖**：库本身只依赖 MoonBit 标准库，测试包额外使用 `moonbitlang/core/quickcheck`。

## 安装

```bash
moon add sjq497/shellwords
```

或在 `moon.mod` 中声明：

```moonbit
import {
  "sjq497/shellwords@0.1.2",
}
```

然后在代码中 `@shellwords.split(...)`。发布到 mooncakes.io 的包名为 `sjq497/shellwords`。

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
// 1) argv -> 命令行
let line = @shellwords.Shell::Posix.join(["git", "commit", "-m", "fix: it's fine"])

// 2) 命令行 -> argv（回到原来的四个元素）
let argv = @shellwords.split(line).unwrap()

// 3) 单独引用一个参数
let quoted = @shellwords.quote_cmd("C:\\Program Files") // "C:\Program Files"
```

## API

| 名称 | 说明 |
| --- | --- |
| `split(String) -> Result[Array[String], SplitError]` | 按 POSIX 简单命令规则切分；未引用的 shell 运算符返回 `UnsupportedOperator` |
| `split_with(String, comments? : Bool)` | 同上，可开启 `#` 注释 |
| `split_or_empty(String) -> Array[String]` | 失败时返回空数组的便捷封装 |
| `quote_posix(String) -> String` | 需要时才加单引号（安全字符集与 Python `shlex.quote` 一致） |
| `quote_posix_always(String)` | 始终单引号包裹 |
| `quote_posix_mixed(String)` | 只给"必须加引号"的片段加引号，结果更易读 |
| `escape_posix_double_quoted(String)` | 用于 `"..."` 内部的转义 |
| `quote_cmd(String) -> String` | cmd.exe 命令行参数引用（含内嵌 `"` 的 caret 层） |
| `quote_create_process(String) -> String` | 纯 `CreateProcess`/MSVCRT 参数引用（不经过 cmd.exe） |
| `quote_powershell(String) -> String` | PowerShell 语言层单引号字面量（`'` 与 U+2018–U+201B 双写） |
| `Shell::{Posix, Cmd, PowerShell}` | 方言分发：`quote`、`join`、`name`、`parse` |
| `Command::new(program).arg(...).args([...])` | 命令构造器；`render(shell)` 处理程序位与参数位、`argv()`、`arg_count()`、`render_redirect(shell, path)` |
| `SplitError::{kind, position, describe()}` | 结构化的错误：`UnterminatedSingleQuote` / `UnterminatedDoubleQuote` / `TrailingEscape` / `UnsupportedOperator` |

## 命令行工具

仓库自带一个可执行示例 `cmd/main`，既演示 API，也可以直接当小工具用：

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

$ moon run cmd/main -- join --all rm -rf "my dir"
posix: rm -rf 'my dir'
cmd: rm -rf "my dir"
powershell: rm '-rf' 'my dir'

$ moon run cmd/main -- split "a 'b"
shellwords: unterminated single quote at character 2
# 退出码 2

$ moon run cmd/main -- quote -- -n        # `--` 之后一律按数据
-n

$ moon run cmd/main -- quote --all --json "a b"
{"posix": ["'a b'"], "cmd": ["\"a b\""], "powershell": ["'a b'"]}

$ moon run cmd/main -- join --json a "b c"
"a 'b c'"

$ moon run cmd/main -- split --nope a b
shellwords: unknown option: --nope (put data that starts with `-` after `--`)
# 退出码 1
```

参数解析：各子命令只接受自己列出的选项（`split` 仅 `-c/--comments`、`--json`；`quote`/`join` 仅 `-s/--shell`、`-a/--all`、`--json`），无效选项报错退出（码 1）；`--all` 与 `--shell` 不能同时使用；`--` 终止选项，其后的 `-c` / `--json` 都当数据；`split` 只接受**一个**命令行参数，多个时报错并提示用引号包住，不会静默拼接。

## 三种方言的具体规则

**POSIX sh**（`sh`/`bash`/`dash`/`zsh`/`ksh`）

- 拆词：空白分隔；`'...'` 内容全字面；`"..."` 内只识别 `\` 对 `$`、`` ` ``、`"`、`\`、换行的转义；引号外的 `\x` 表示 `x` 字面；`\`+换行是续行（直接删除）；`#` 仅当位于词首才是注释（`split` 默认关闭注释）。只解析简单命令；未引用的 `;`、`&`、`|`、`<`、`>`、`(`、`)` 返回 `UnsupportedOperator`，不解析管道、重定向或命令列表；这些字符在引号或反斜杠内仍是普通字符。
- 换行：`\n` 与 `\r\n` 都算行尾（CRLF 兼容 Windows 文本），`\`+`\n`、`\`+`\r\n` 都是续行（包括双引号内部）；**孤立 CR 是普通字符**（与 POSIX 一致，不会被当成空白）。
- 引用：安全字符集 `[A-Za-z0-9@%+=:,./_-]` 之外一律单引号包裹，内部的 `'` 写成 `'\''`。`quote_posix`/`quote_posix_mixed` 针对**参数位置**；程序名请用 `Command::render`，它会对保留字（`if`/`for`/`time` 等）与赋值词（`A=1`）强制加引号。
- 已验证：本库的输出由真实 GNU bash 按"恰好一个参数"展开后与原字符串逐字节相同（具体版本记录在 `verified_cases_test.mbt` 表头）。

**Windows cmd.exe**（`CreateProcess` + MSVCRT 参数解析）

- 含空格、制表符、双引号、cmd 元字符（`&`、`|`、`<`、`>`、`^`、`(`、`)`）或 token 分隔符（`;`、`,`、`=`）时整体加双引号；引号前的反斜杠串翻倍，结尾反斜杠翻倍（否则会吃掉收尾引号）。元字符在引号内按字面传递，因此 `a&b` 渲染为 `"a&b"`，`a^b` 渲染为 `"a^b"`。
- 值本身含双引号时，再加一层 cmd.exe caret 转义（结构引号写成 `^"`，引号外语法字符写 `^x`），cmd.exe 去掉 caret 后交给 MSVCRT 的仍是正确的 `"..."` 参数。因此 `a"b&echo x` 不会让 `&` 脱离引号变成第二条命令。
- 直接调用 `CreateProcess` 而不经过 `cmd.exe` 时用 `quote_create_process`；它只做纯 MSVCRT 编码，不处理 cmd 元字符。
- 程序位：`if`/`for`/`rem` 等 cmd 语法字由 `Command::render` 强制加引号。
- 已知限制：cmd.exe 会在引号内也展开 `%VAR%`（延迟展开下还有 `!VAR!`），本库**不**做该层转义——该行为取决于调用方是否需要保留变量语义，详见下文"设计与边界"。
- 已知限制：`cmd.exe` 按行解析，引号内的 CR/LF 仍会截断命令行，含换行的参数无法经命令行传递；`quote_cmd` 会对这类值加引号，但不保证跨行可用。

**PowerShell**（5.1 与 7+，语言层参数）

- 安全字符集之外一律单引号包裹；单引号内不做任何展开。除 ASCII `'` 外，PowerShell 也把 U+2018–U+201B（`‘’‚‛`）当作单引号定界符，这些字符与 `'` 一样同字符双写。
- 以 `-` 开头的值（PowerShell 会当成参数名绑定）、整词 `.` / `..`（点源操作符）以及数字字面量形态（`123`、`.5`、`1e3`、`0x10`、`1kb` 等）同样加引号，避免绑定为开关或 Int32/Double 等非字符串类型。
- `Command::render(PowerShell)` 始终使用调用符与单引号程序名：`& 'moon' test`、`& 'C:\Program Files\tool.exe' '-x'`，避免关键字或数字表达式占据程序位；只拼参数的 `Shell::join` 不加调用符。
- 已知限制（Windows PowerShell 5.1 原生可执行文件）：这里保证的是 PowerShell **语言层**单引号字面量。PowerShell 5.1 把参数传给原生 `.exe` 时还有一层 legacy marshaling，可能丢弃空参数、破坏内嵌 `"`/尾部 `\` 或把 `--%` 当停止解析符；详见下文"设计与边界"。

## 验证方式

除了常规单测，仓库里有三层"对抗性"验证，都可以复现：

1. **与真实 shell 对比**：`scripts/verify_against_shell.py` 取 60 个刁钻输入（空串、纯空格、单/双引号及其组合、反斜杠串、`$`、反引号、分号、管道、`\n`、`\t`、CJK、emoji、数字形态、弯单引号……），让本库生成引用形式，交给真实 shell 展开，再逐字节比对，并把通过的结果写成 `verified_cases_test.mbt` 表格测试。生成文件的头部记录了验证时的 shell 版本；`--check` 会把生成结果与仓库里的表格逐字符比对，表格过期即失败。POSIX 侧用 `set --` 检查**恰好一个参数**后按字节读回；PowerShell 侧把引用结果贴在参数位置（`ValueFromRemainingArguments`）验证 PowerShell 语言层的字符串绑定及类型（**不是** Windows PowerShell 5.1 原生 `.exe` 的 argv）。
2. **cmd.exe 独立 oracle**：`scripts/verify_cmd_argv.py`（Windows）把 `quote_cmd` 的结果交给真实 `cmd.exe /c`，由 Python 打印实际收到的 argv 再逐字节比对；前缀用 `subprocess.list2cmdline` 这个独立实现引用，避免自证。除了单值，还会把每个值与含元字符的哨兵参数前后拼接、并验证含 `"` 值后的重定向，覆盖跨参数引号状态与重定向劫持。`%VAR%` 展开与 CR/LF 截断是 cmd.exe 的固有边界，脚本以白名单显式记录；白名单用例重新通过时会报 stale 并失败；其余任何偏差都算失败。
3. **属性测试**：用 `moonbitlang/core/quickcheck` 随机生成任意字符串与 argv，验证
   `split(join(argv)) == argv`、`split(quote(x)) == [x]`、以及"切分→再拼接→再切分"的稳定性。

```bash
# 重新跑真实 shell 比对并刷新 verified_cases_test.mbt
python3 scripts/verify_against_shell.py

# 只校验、不写文件（CI 用），表格过期会失败
python3 scripts/verify_against_shell.py --check

# Windows：用真实 cmd.exe 校验 quote_cmd（CI 的 windows 作业）
python scripts/verify_cmd_argv.py
```

## 测试与覆盖率

```bash
moon check --deny-warn          # 静态检查（告警即失败）
moon test --target all          # wasm / wasm-gc / js / native 四个后端
moon test --enable-coverage     # 覆盖率插桩
moon coverage analyze -p sjq497/shellwords
# => All source files are fully covered
```

当前：**63 个测试全部通过**，核心包 `sjq497/shellwords` **行覆盖 100%**（`cmd/main` 与 `examples` 属于演示可执行包，未计入覆盖率门槛）。

CI（[`.github/workflows/ci.yml`](.github/workflows/ci.yml)）在三个操作系统上跑 `moon check --deny-warn`、`moon fmt` 后 `git diff` 干净、`moon test --target all`（debug 与 release），另有四个独立作业：构建并运行示例、覆盖率门槛、真实 shell 比对、cmd.exe 验证；Windows 作业还会用 Windows PowerShell 5.1 复核语言层参数绑定。

## 项目结构

```text
.
├── moon.mod                     # 模块清单（名称、版本、许可证、关键字）
├── moon.pkg                     # 库包（零依赖；测试包用 quickcheck）
├── shell.mbt                    # Shell 方言枚举与分发
├── quoting.mbt                  # 三种方言的引用/转义规则
├── splitting.mbt                # POSIX 命令行切分与结构化错误
├── command.mbt                  # Command 构造器
├── *_test.mbt                   # 行为测试、属性测试、真实 shell 验证表
├── cmd/main/                    # 可运行的命令行工具（示例 + 工具）
├── examples/                    # 最小可运行示例（moon run examples）
├── scripts/verify_against_shell.py
├── verified_cases_test.mbt      # 由上面的脚本生成，请勿手改
└── .github/workflows/ci.yml
```

## 设计与边界

- **为什么 split 只做 POSIX**：`cmd.exe` 与 PowerShell 的命令行并不存在一个"与程序无关"的统一切分规则（前者取决于目标程序如何解析 `argv`，后者是完整的脚本语言）。因此本项目对这两者只提供**引用**，不提供伪精确的切分。
- **split 只解析简单命令**：未引用的 `;`、`&`、`|`、`<`、`>`、`(`、`)` 返回 `UnsupportedOperator`；管道、重定向、命令列表、子 shell 不在返回 `Array[String]` 的模型内。`split` 不展开 `$VAR`、`$(cmd)`、反引号，也不做 glob；它只负责简单命令的词法层。
- **`%VAR%` 与 `!VAR!`**：cmd.exe 在把参数交给程序之前就展开了 `%NAME%`（延迟展开下还有 `!NAME!`），这与引号无关，甚至可能把元字符带进命令。除不含 `%NAME%`/`!NAME!` 形式的输入外，`quote_cmd` 只保证"一个参数能被目标程序原样收到"；若需要字面量 `%`，请在批处理层自行写成 `%%`，或由调用方拒绝/预处理这类输入。PowerShell 的 `--%` 停止解析模式也有同类 `%VAR%` 展开。
- **NUL（U+0000）前置条件**：任何 OS argv 与 shell 命令行都不能携带 NUL 字节；`quote_*`/`split` 不会转义或拒绝它，含 NUL 的输入无法经 shell 往返。调用方必须在传入库之前拒绝含 U+0000 的值。
- **PowerShell 5.1 原生可执行文件**：`quote_powershell`/`Shell::PowerShell`/`Command::render(PowerShell)` 保证的是 PowerShell 语言层字面量（函数、cmdlet、脚本参数）。Windows PowerShell 5.1 在向原生 `.exe` 传参时会经过 legacy marshaling：空参数可能被丢弃，内嵌 `"`、尾部 `\`、`--%` 等可能被改写或拆分。需要精确原生 argv 时，请使用 PowerShell 7.3+ 的标准参数传递，或由调用方做版本适配；不要把这层限制归因于单引号本身。
- **程序位与 shell 内建/别名**：`Command::render` 处理保留字、赋值词、cmd 语法字以及 PowerShell 关键字/数字表达式，但 shell 内建命令与别名仍会优先于同名外部程序；需要强制某个外部可执行文件时请传入绝对路径（POSIX 也可加 `command` 前缀）。
- **错误而非静默修复**：未闭合引号、结尾反斜杠、未引用的 shell 运算符都返回带位置的错误，避免"看起来跑通了"的隐性错误。

## 从源码构建

```bash
git clone https://github.com/sjq497/moonbit-shellwords.git
cd moonbit-shellwords
moon update
moon check --deny-warn
moon test --target all
moon run examples
```

需要 MoonBit 工具链（`moonc` 版本 ≥ 0.10.16；本仓库在 `moon 0.1.20261207` / `moonc v1.0.0-rc2` 上验证）。

> Windows 提示：若仓库路径包含非 ASCII 字符（例如中文目录），native 后端调用 C 编译器时可能因路径编码失败；把仓库放在纯 ASCII 路径下即可，wasm/js 后端不受影响。

## 许可证

Apache License 2.0，见 [LICENSE](LICENSE)。

## 致谢

- 词法规则依据 POSIX.1 XCU 2.2（Shell Command Language）与 `CreateProcess`/MSVCRT 的公开文档实现，代码为本项目原创。
- 设计思路上参考了同类工具：Python 的 `shlex`（安全字符集）、Rust 的 `shell-words` 与 Go 的 `shellquote`（API 形状）；未复制其代码，许可证无冲突。
