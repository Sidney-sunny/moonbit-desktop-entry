# MoonDesktopEntry · Linux 桌面入口检查与启动预览

Linux 软件包安装后，启动器可能在某个桌面环境里消失，或者把一个带空格的文件名拆成两个参数。MoonDesktopEntry 能在打包前检查 `.desktop` 文件，解释菜单可见性并预览最终参数。整个过程无需启动目标程序。

## 运行示例

模块 `Sidney-sunny/desktop_entry`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令。

```sh
moon run cmd/main -- check examples/studio.desktop
moon run cmd/main -- show examples/studio.desktop --locale zh_CN.UTF-8 --desktop GNOME
moon run cmd/main -- show examples/studio.desktop --desktop XFCE
moon run cmd/main -- preview examples/studio.desktop --locale zh_CN -- 'my art.svg' '图纸 2.svg'
moon run cmd/main -- preview examples/studio.desktop --action New
```

在 GNOME 下可见，中文名为“绘图工作室”。XFCE 未命中允许列表。预览中的 `my art.svg` 和 `图纸 2.svg` 各占一个参数，`New` 动作返回 `["sketch", "--new"]`。

## 行为与边界

- 支持 Application、Link、Directory，检查分组、重复键、必填字段、常用布尔值和动作引用。区域名按语言、地区、修饰符回退。菜单判断考虑 `Hidden`、`NoDisplay` 和桌面列表。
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

验证脚本用 PyXDG 解析并验证双语样例，比较桌面筛选、动作和翻译，再测试带空格文件名和无效命令。需要 Python 3 与 `pyxdg`。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

## 参考与许可

依据 [freedesktop.org Desktop Entry 规范](https://specifications.freedesktop.org/desktop-entry/latest-single/) 和 [Exec 字段规则](https://specifications.freedesktop.org/desktop-entry/latest/exec-variables.html)。外部校验使用 [PyXDG](https://www.freedesktop.org/wiki/Software/pyxdg/)。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
