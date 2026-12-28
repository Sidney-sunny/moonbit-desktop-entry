# MoonDesktopEntry · Linux 桌面入口检查与启动预览

打包应用时，为什么 GNOME 的菜单里能看到它，XFCE 却看不到？加拿大法语用户看到的是哪个快捷动作名？打开两张带空格的图纸，程序会收到几个参数？

MoonDesktopEntry 用 MoonBit 读取 `.desktop` 和 `.directory` 文件，给出菜单判断、译文来源和启动参数。检查和编辑都在文本上进行，不会运行目标应用。

[GitHub 源码](https://github.com/Sidney-sunny/moonbit-desktop-entry) · [Mooncakes 模块](https://mooncakes.io/docs/Sidney-sunny/desktop_entry) · [自动测试](https://github.com/Sidney-sunny/moonbit-desktop-entry/actions/workflows/test.yml)

## 安装与运行

安装 [MoonBit 工具链](https://www.moonbitlang.com/download/) 后，可从 Mooncakes 安装 `0.2.0` 的原生命令。编译需要本机 C 工具链。

```sh
moon install Sidney-sunny/desktop_entry/cmd/desktop-entry@0.2.0
desktop-entry --help
```

下文示例文件都在仓库的 [examples](https://github.com/Sidney-sunny/moonbit-desktop-entry/tree/v0.2.0/examples) 目录中。要使用当前源码，可在仓库根目录执行 `moon install ./cmd/desktop-entry`，或把示例中的 `desktop-entry` 换成 `moon run cmd/main --` 直接用 Wasm 运行。

```sh
moon run cmd/main -- check --recursive examples
```

## 打包前检查译文和菜单

用 `audit` 一次检查多个地区和桌面环境。至少指定一个 `--locale` 或 `--desktop`。重复选项可分别检查多个目标，单个 `--desktop XFCE:KDE` 则表示一个按顺序匹配的会话。

```sh
desktop-entry audit --recursive --locale zh_CN --locale fr_CA --desktop GNOME --desktop XFCE examples
```

报告会先列出每个文件的缺译和菜单判断。比如 `viewer.desktop` 的 `Name[fr_CA] <- Name[fr] (line 4, fallback)` 表示加拿大法语用户看到的是第 4 行的法语名称。最后给出汇总。

```text
Files 4 | Failed 0 | Invalid 0
  zh_CN  9/9 exact
  fr_CA  0/9 exact
  GNOME  4 visible, 0 hidden
  XFCE  3 visible, 1 hidden
```

只有精确匹配且非空白的译文才计入 `exact`。共用图标不计入分母。示例中的 9 个加拿大法语字段都发生了回退，XFCE 隐藏了绘图工作室。默认情况下，这些情况只会出现在报告中。

要在 CI 中要求所有入口都有完整的中文译文且在 GNOME 可见，可运行以下命令。

```sh
desktop-entry audit --recursive --locale zh_CN --require-exact --desktop GNOME --require-visible --json examples
```

- `--require-exact` 要求所有指定地区的译文精确匹配且非空白。`--require-visible` 要求每个指定会话都能看到该入口。任一要求未满足时，命令在输出完整报告后返回 `1`。
- `--json` 输出 `summary` 和按输入顺序排列的 `files`。每项包含 `path`、`ok`、`errors`、`locales` 和 `desktops`。`locales[].gaps` 给出目标键、实际选用的键、行号、值和原因。原因分为 `blank`（空白）、`fallback`（其他地区或语言）和 `default`（默认值）。
- `summary.failed` 统计所有未通过的输入，其中 `invalid` 统计无法读取、无法解析或校验失败的输入。这些输入始终导致退出码为 `1`，并从译文和菜单统计中排除。

## 批量检查

```sh
desktop-entry check examples/*.desktop examples/*.directory
desktop-entry check --recursive examples
desktop-entry check --json examples/studio.desktop examples/spec.desktop
```

`check` 和 `audit` 都支持 `--recursive`，可混用目录、文件和标准输入 `-`。目录内按文件名排序、深度优先扫描，只选取 `.desktop` 和 `.directory` 普通文件，跳过扫描途中遇到的符号链接和特殊文件。显式指定的普通文件不受扩展名限制。指定的目录中没有匹配文件时会报错，避免空目录误通过检查。

全部通过时，普通模式只输出一行 `OK`。若有文件无法读取或内容有误，命令会继续检查余下文件，把失败路径和原因写入标准错误，最后返回状态码 `1`。文件名以 `--` 开头时，可用 `check -- --example.desktop`。

`--json` 按输入顺序把每个文件的结果写到标准输出，失败时仍返回 `1`。例如，下面的链接缺少必填的 `URL`。

```sh
printf '[Desktop Entry]\nType=Link\nName=Site\n' | desktop-entry check --json -
```

```json
[
  {
    "path": "-",
    "ok": false,
    "errors": [
      {"line": 1, "group": "Desktop Entry", "key": "URL", "message": "missing URL"}
    ]
  }
]
```

行号从 1 开始，缺失键指向所在组的标题。读取错误等无法定位的情况会省略相应字段。每份文件先收集语法错误，语法通过后再检查必填项、入口类型、布尔值、菜单规则、动作引用和启动参数。这样损坏的分组不会引发一串误报。

## 查找菜单缺项

```sh
desktop-entry show examples/studio.desktop --locale zh_CN.UTF-8 --desktop GNOME
desktop-entry show examples/studio.desktop --desktop XFCE
desktop-entry show examples/studio.desktop --desktop XFCE:KDE
```

绘图工作室的 `OnlyShowIn=GNOME;KDE;` 对应以下结果。

| 桌面环境 | 菜单显示 | `visibility.reason` | `matched_desktop` |
| --- | --- | --- | --- |
| GNOME | 是 | `OnlyShowIn` | GNOME |
| XFCE | 否 | `no matching desktop` | 无 |
| XFCE:KDE | 是 | `OnlyShowIn` | KDE |

`Hidden` 和 `NoDisplay` 优先于桌面列表。随后按冒号分隔的桌面名称依次查找，第一次命中即决定结果。没有命中时，存在 `OnlyShowIn` 的条目默认不显示，其他条目默认显示。报告包含两份过滤列表，也会返回文件中存在的本地化名称、通用名、图标、说明和链接目标。

## 查找并补齐翻译

```sh
desktop-entry translations examples/studio.desktop fr_CA
desktop-entry set examples/studio.desktop Name Nouveau --action New --locale fr_CA > studio-fr.desktop
desktop-entry translations studio-fr.desktop fr_CA --missing
desktop-entry translations examples/studio.desktop zh_CN.UTF-8 --require-exact
desktop-entry unset studio-fr.desktop Name --action New --locale fr_CA > restored.desktop
```

第一条命令里，`Desktop Action New` 选用默认的 `Name=New canvas`。补上 `Name[fr_CA]=Nouveau` 后，缺译报告只剩主组的名称和说明。默认动作名、中文译名和两条 `Exec` 都保持原样。

- `translations` 列出主组的 `Name`、`GenericName`、`Comment`、`Icon`，以及各快捷动作的 `Name` 和 `Icon`。只列出文件中存在的字段。`selected` 是实际使用的键，`exact` 表示键是否精确匹配请求的语言地区。
- `--missing` 只列出发生回退或值为空白的字段。`--require-exact` 在存在这些字段时返回 `1`，可以与 `--missing` 一起用于 CI。只有默认 `Icon` 的组共用同一图标，完整报告会列出它，缺译检查会跳过它。某组存在 `Icon[语言]` 时，该组的图标参与缺译检查。
- 语言匹配忽略编码。请求 `sr_RS.UTF-8@latin` 时，依次尝试 `sr_RS@latin`、`sr_RS`、`sr@latin`、`sr`，最后使用默认值。编辑时 `zh_CN.UTF-8` 写作 `zh_CN`。
- `set`、`unset` 可编辑上述文字字段及 `Icon`，动作只支持 `Name` 和 `Icon`。每组的翻译都要有同组默认值。默认名称不能删除，其他默认值须在删除所有对应翻译后才能移除。

例如，为应用添加法语图标后，查看加拿大法语环境选中了哪个键。

```sh
desktop-entry set examples/studio.desktop Icon studio-fr --locale fr | desktop-entry translations - fr_CA
```

图标对应的记录如下。快捷动作的图标在自己的组中查找，供菜单显示。预览动作的 `Exec` 时，`%i` 仍展开为应用图标。

```json
{"group":"Desktop Entry","key":"Icon","selected":"Icon[fr]","exact":false,"value":"studio-fr"}
```

编辑命令会把完整文件写到标准输出，保留其他键、注释、空行和原换行方式。**请重定向到新文件**，以免 shell 先清空输入。所有命令均可用 `-` 读取 UTF-8 标准输入，每批只读一次。例如，可直接验证编辑结果。

```sh
desktop-entry set examples/studio.desktop Name '绘图工坊' --locale zh_CN | desktop-entry check -
```

## 预览启动参数

```sh
desktop-entry preview examples/studio.desktop --locale zh_CN -- 'my art.svg' '图纸 2.svg'
```

```json
["sketch", "--icon", "applications-graphics", "--title", "绘图工作室", "my art.svg", "图纸 2.svg"]
```

`--` 以后的每个输入都按原样保留，即使内容是 `--locale` 或 `%c`。预览快捷动作时使用 `--action`。

```sh
desktop-entry preview examples/studio.desktop --action New
desktop-entry preview examples/viewer.desktop --all -- a.pdf 'b c.pdf'
```

第二个示例中的 `--file=%f` 每次只接受一个文件。`--all` 会列出两次调用。

```json
[
  ["paper-viewer", "--title=Paper Viewer", "--file=a.pdf"],
  ["paper-viewer", "--title=Paper Viewer", "--file=b c.pdf"]
]
```

| 占位符 | 预览规则 |
| --- | --- |
| `%f`、`%u` | 默认只取首个输入。加 `--all` 后每个输入产生一组参数，可以写在参数内部。 |
| `%F`、`%U` | 每个输入各占一个参数，属于同一次调用。 |
| `%c`、`%i` | 应用的本地化名称与图标。非空图标展开为 `--icon` 和图标值，空图标省略。 |
| `%k`、`%%` | 输入文件路径和字面百分号。标准输入没有路径，`%k` 展开为空字符串。 |

`--all` 始终返回数组的数组，无输入或没有单文件占位符时只返回一组。每条命令最多有一个文件或 URL 占位符。`%F`、`%U`、`%i` 要单独成参。双引号须包住整个参数，引号内可用 `%%`，不能使用替换字段。已废弃的 `%d`、`%D`、`%n`、`%N`、`%v`、`%m` 会被移除。

调用方负责传入文件名或 URI。工具不下载文件、不查找图标、不检查 `TryExec` 的安装状态，也不连接 D-Bus。仅通过 D-Bus 激活且没有 `Exec` 的应用可通过校验，无法生成直接启动预览。

## 在 MoonBit 代码中使用

在已有 MoonBit 模块中执行 `moon add Sidney-sunny/desktop_entry@0.2.0`。如果只运行下方两个黑盒测试，将以下导入加到包的 `moon.pkg`。业务代码直接调用时使用普通导入，去掉 `for "test"`。

```moon.pkg
import {
  "Sidney-sunny/desktop_entry",
} for "test"
```

将两个代码块依次保存到同一个 `usage_test.mbt`，在包目录运行 `moon test --deny-warn`。第一个示例对字符串做检查，无需文件系统。

```mbt
test "inspect a desktop entry" {
  let source = "[Desktop Entry]\nType=Application\nName=Draw\nExec=draw %F"
  assert_true(@desktop_entry.diagnose(source).is_empty())
  let entry = @desktop_entry.parse(source)
  let info = @desktop_entry.inspect_entry(entry, desktop="GNOME")
  assert_true(info.visibility.visible)
  let args = @desktop_entry.preview(entry, "draw.desktop", ["my art.svg"])
  assert_eq(args, ["draw", "my art.svg"])
}
```

`diagnose` 返回诊断数组。`parse` 检查文件结构，`inspect_entry` 再检查语义。可用 `translations`、`preview_all` 和 `edit_metadata` 分别查询译文、生成多组参数和改写源文本。

批量处理时可复用一个 `AuditPlan`。每次 `inspect` 只解析和校验一份文本。下面的入口语法正确，但法语回退使严格检查失败，报告仍保留可见性和译文来源。

```mbt
test "audit a directory label" {
  let plan = @desktop_entry.AuditPlan::new(
    locales=["zh_CN", "fr_CA"],
    desktops=["GNOME", "XFCE"],
    require_exact=true,
  )
  let source = "[Desktop Entry]\nType=Directory\nName=Tools\nName[zh_CN]=工具\nName[fr]=Outils"
  let report = plan.inspect(source)
  assert_true(report.errors.is_empty())
  assert_false(report.ok)
  assert_eq(report.locales[0].exact, 1)
  assert_eq(report.locales[1].gaps[0].selected, "Name[fr]")
  assert_true(report.desktops[1].visible)
}
```

## 验证

```sh
moon check --deny-warn
moon test --target wasm --deny-warn
moon test --target native --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

对照脚本需要 Python 3 和 PyXDG，工具本身无需 Python。用 `--binary` 指定原生程序路径。Linux 下加 `--linux`，可用 GLib 和 `desktop-file-validate` 复核样例及改写结果。Ubuntu 上的依赖和完整命令见 [工作流](https://github.com/Sidney-sunny/moonbit-desktop-entry/blob/main/.github/workflows/test.yml)。

PyXDG 0.28 的 `validate()` 会错误地要求含 `URL` 的链接使用 `Type=URL`。脚本对链接直接核对 `getType()` 和 `getURL()`，对应用和目录调用 `validate()`。

依据 [freedesktop.org Desktop Entry 规范](https://specifications.freedesktop.org/desktop-entry/latest-single/) 和 [Exec 字段规则](https://specifications.freedesktop.org/desktop-entry/latest/exec-variables.html) 实现。项目采用 [Apache-2.0](LICENSE) 许可证。
