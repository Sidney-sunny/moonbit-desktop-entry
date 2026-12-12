# MoonDesktopEntry · Linux 桌面入口检查与启动预览

打包 Linux 应用时，可以先检查 `.desktop` 文件在不同桌面环境中是否可见，查看实际选中的语言、预览启动参数，再为应用或某个快捷动作补充翻译。所有操作均在文本上完成，不启动应用。

## 运行示例

模块 `Sidney-sunny/desktop_entry`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令，输出重定向请使用新路径。

```sh
moon run cmd/main -- check examples/studio.desktop
moon run cmd/main -- show examples/studio.desktop --locale zh_CN.UTF-8 --desktop GNOME
moon run cmd/main -- show examples/studio.desktop --desktop XFCE
moon run cmd/main -- preview examples/studio.desktop --locale zh_CN -- 'my art.svg' '图纸 2.svg'
moon run cmd/main -- preview examples/studio.desktop --action New
moon run cmd/main -- translations examples/studio.desktop zh_CN.UTF-8
moon run cmd/main -- set examples/studio.desktop Name '绘图工坊' --locale zh_CN
moon run cmd/main -- set examples/studio.desktop Name Nouveau --action New --locale fr_CA
moon run cmd/main -- unset examples/studio.desktop Comment --locale zh_CN
```

在 GNOME 下可见，中文名为“绘图工作室”。XFCE 未命中允许列表。预览中的 `my art.svg` 和 `图纸 2.svg` 各占一个参数，`New` 动作返回 `["sketch", "--new"]`。 `translations` 会分别列出应用名称、描述和动作名选用了哪个键。后三条命令分别演示更新中文名称、新增加拿大法语动作名、移除中文描述。每次都读取原始示例，将完整新文件输出到标准输出。

## 行为与边界

- 支持 Application、Link、Directory，检查分组、重复键、必填字段、常用布尔值和动作引用。区域名按语言、地区、修饰符回退。菜单判断考虑 `Hidden`、`NoDisplay` 和桌面列表。
- `translations` 中 `selected` 是实际使用的键，`exact` 表示它是否精确匹配指定的地区。`--locale zh_CN.UTF-8` 在写入时使用 `zh_CN`。新增本地化键前应先提供默认值，删除默认值前须先删除它的所有翻译。
- `set` 与 `unset` 仅修改 `Name`、`GenericName`、`Comment`、`Icon`。快捷动作支持 `Name` 和 `Icon`。必需的默认名称不能删除，`Exec` 等启动设置不能由编辑命令改写。改写保留其他键、注释、空行和原换行方式。请输出到新文件，避免重定向时清空输入。
- 预览支持双引号、`%c`、`%k`、`%i`、`%%` 及独立参数 `%f`、`%F`、`%u`、`%U`，以 JSON 数组返回。调用方按字段要求传入文件名或 URI，本工具不代为转换。
- 不会解析宿主机图标、检查 `TryExec` 的安装状态或连接 D-Bus。仅支持直接启动参数预览，不能替代完整的发行版打包检查。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

验证脚本使用 PyXDG 读取并验证双语样例与改写后的文件，核对桌面筛选、语言回退、快捷动作和带空格的文件名。需要 Python 3 与 `pyxdg`。Linux 上可以再用 `desktop-file-validate` 检查生成的 `.desktop` 文件。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

要对照 Windows 原生可执行文件，可再运行以下两条命令。其他系统使用本机生成的可执行文件路径。

```powershell
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/main/main.exe
```

## 参考与许可

依据 [freedesktop.org Desktop Entry 规范](https://specifications.freedesktop.org/desktop-entry/latest-single/) 和 [Exec 字段规则](https://specifications.freedesktop.org/desktop-entry/latest/exec-variables.html)。外部校验使用 [PyXDG](https://www.freedesktop.org/wiki/Software/pyxdg/)。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
