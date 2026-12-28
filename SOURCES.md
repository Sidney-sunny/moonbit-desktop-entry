# 实现依据、样例与测试工具

MoonDesktopEntry 是按公开规范独立实现的 MoonBit 库与命令行工具，项目源码和随附样例采用 [Apache-2.0](LICENSE)。下文说明哪些资料影响了实现，哪些工具只用于核对结果。

## 实现依据

- [Desktop Entry Specification 1.5](https://specifications.freedesktop.org/desktop-entry/latest-single/) 定义了文件格式、语言回退、菜单过滤和 `Exec` 字段展开。支持范围及兼容性差异见 [README](README.md)。
- [D-Bus 接口名规则](https://dbus.freedesktop.org/doc/dbus-specification.html#message-protocol-names-interface) 用于检查 `Implements`。链接地址的语法检查使用 [MoonBit 标准库](https://github.com/moonbitlang/core) 的 `net/url`。标准库由工具链提供，许可和第三方声明见对应版本的 `LICENSE` 与 `NOTICE`。
- 同类功能调研涉及 [Proton 的 auto_launch 模块](https://github.com/moonbit-community/proton/blob/cc034e4e01c6c1be0603ec40647e70810ea7bf25/sys/auto_launch/rendering.mbt#L39)（[Apache-2.0](https://github.com/moonbit-community/proton/blob/cc034e4e01c6c1be0603ec40647e70810ea7bf25/sys/auto_launch/LICENSE)）。调研仅比较自动启动文件生成功能与现有文件检查的用途。本项目未移植其代码，也不依赖该模块。

## 样例和生成文件

[examples](examples/) 下的绘图工作室、文档查看器、规范链接和图形目录是为本项目编写的最小示例。程序名和图标名是文本字段，运行演示无需安装对应应用或图标。测试中的异常输入和改写结果由测试代码构造。仓库未收录系统安装的桌面文件。

各包的 `pkg.generated.mbti` 由 `moon info` 根据本项目的公开接口生成。[持续集成](.github/workflows/test.yml) 会重新生成并核对这些文件。

## 外部对照

[命令行测试](tests/verify_cli.py) 从测试环境调用下列工具。表中列出各工具的主要许可，个别文件的条款以对应版本的版权声明为准。

| 工具 | 主要许可 | 对照范围 |
| --- | --- | --- |
| [PyXDG 0.28](https://www.freedesktop.org/wiki/Software/pyxdg/) | LGPL v2 | 读取应用、目录与链接，核对类型、字段和改写结果 |
| [GLib](https://docs.gtk.org/glib/) 与 [PyGObject](https://pygobject.gnome.org/) | 均为 LGPL v2.1 或更高版本 | 在 Linux 上从 Python 调用 `GLib.KeyFile`，核对语言选择 |
| [desktop-file-utils](https://www.freedesktop.org/wiki/Software/desktop-file-utils/) | GPL v2 或更高版本 | 调用 `desktop-file-validate` 检查样例和改写后的文件 |

这些工具由测试环境单独安装。Mooncakes 源码包包含测试脚本，不包含上述工具的源码或二进制文件。运行 MoonDesktopEntry 无需安装 Python。
