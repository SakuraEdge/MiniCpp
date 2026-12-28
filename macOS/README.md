# Mini C++ · macOS

使用 Swift、SwiftUI 和 AppKit 编写的单窗口、多标签 C++ IDE。每个标签独立保留源码、撤销记录、断点、编译信息和运行输出。无需 Windows、.NET 或第三方 Swift 包。

## 构建与启动

目标系统为 macOS 14 或更高版本。本机已用 Apple Silicon、Swift 6.3.3 和 Apple Command Line Tools 验证。未安装开发工具时，先在终端执行 `xcode-select --install`，按提示完成安装。

从仓库根目录运行：

```sh
cd macOS
./build.sh
open ../dist/MiniCpp.app
```

`./build.sh` 默认构建当前架构的 Release 版本，生成 `dist/MiniCpp.app` 和 `dist/MiniCpp-macOS-<架构>.zip`。

在 `macOS/` 目录运行 `./build.sh --universal`，可一次生成 Universal 2 版 `dist/MiniCpp.app` 和三个分发包：

- `dist/MiniCpp-macOS-universal.dmg`：适用于 Intel 和 Apple Silicon。双击打开，将 MiniCpp 拖到「应用程序」即可安装。
- `dist/MiniCpp-macOS-x86_64.zip`：仅适用于 Intel Mac 的原生版本。
- `dist/MiniCpp-macOS-arm64.zip`：仅适用于 Apple Silicon Mac 的原生版本。

应用使用本地临时签名，未经 Developer ID 签名或公证，不内置编译器，也不使用 Windows 版的自动更新器。开发时可在 `macOS/` 中直接执行 `swift run MiniCpp`。

## 第一次运行

1. 在空白编辑器中输入 `/main`，按回车展开框架。在 `return 0;` 前插入 `cout << 6 * 7 << endl;`。
2. 按 `⌘R`，首次编译选择 `.cpp` 保存位置。在「运行输出」中应看到 `42`，状态栏显示退出码 `0`。
3. 对需要输入的程序，可以预先粘贴样例，运行时会一次送入并关闭标准输入。留空则进入交互模式，逐行按回车发送，用 **EOF** 结束输入。已发送的内容会保留，下一次如需重新交互，请先点「清空」。
4. 单击行号设置断点，按 `F5` 调试，`F8` 单步。没有断点时先停在 `main`。暂停时可在侧栏查看局部变量，也可将指针悬停在变量名上。

编译和调试会先保存当前文件。磁盘内容已变化时会先询问是否覆盖。程序在源文件目录中运行，**不在沙箱内**，请只编译、运行和调试可信代码。一次只能执行一个任务，任务期间可编辑其他标签。

## 操作

| 操作 | 快捷键 |
| --- | --- |
| 新建、打开、关闭标签 | `⌘N`、`⌘O`、`⌘W` |
| 保存、另存为 UTF-8 | `⌘S`、`⇧⌘S` |
| 查找、替换 | `⌘F`、`⌥⌘F` |
| 撤销、重做 | `⌘Z`、`⇧⌘Z` |
| 缩进、反缩进、格式化选区或全文 | `Tab`、`⇧Tab`、`Control + Tab` |
| 编译、编译并运行 | `⌘B` 或 `F9`、`⌘R` 或 `F11` |
| 运行上次的普通构建（不编译）、清理后重新编译 | `F10`、`F12` |
| 切换当前行断点、开始或继续、单步 | `F2`、`F5`、`F8` |
| 暂停调试、停止当前任务 | `⌃⌘P`、`⇧F5` 或 `⌘.` |
| 收起或展开底部面板、设置 | `⌘J`、`⌘,` |

若功能键控制亮度或音量，请同时按 `Fn`。也可以从菜单或工具栏执行对应操作。

- **编辑**：可从访达打开文件或将文件拖入窗口。支持 UTF-8、带 BOM 的 UTF-8 和可无损往返的 GB18030 文件，保留原换行风格。按住 `⌘` 滚轮缩放代码。在「设置 → 框架与快捷指令」定制新建文件、`/main`、`/fremain` 和 `/solve`，用 `${cursor}` 标出插入后的光标位置。
- **诊断**：点击「问题」中的中文建议定位，右键可跳到编译器原始报告位置。「编译日志」保留构建命令和原始诊断。
- **输入输出**：底部面板可拖动调整高度。支持自动识别常见 `freopen` 和文件流用法；误判时在面板右上角指定标准或文件模式。标准输出和 `stderr` 分开显示，单页超过 10 行默认折叠，长输出按 64 KiB 分页。经管道或文件重定向的程序若需即时显示提示，可使用 `std::flush` 或 `fflush(stdout)`。
- **调试**：使用独立的 `-g3 -O0` 构建，不覆盖普通的 `-O2` 产物。运行中采样局部变量默认关闭；开启后会短暂暂停程序。为避免中断阻塞读取，交互模式在发送 EOF 后才开始自动采样。

## 工具链与数据

默认使用 `/usr/bin/clang++`，可选 C++98、11、14、17、20 和 23，实际支持程度取决于本机工具链。Clang 下的 `bits/stdc++.h` 是由常用标准头组成的兼容文件，不提供所有 GNU 扩展。需要 GNU 专有头文件时，可在「设置 → 通用与工具链」选择已安装的 Homebrew `g++-版本号` 或手动指定编译器。

格式化和调试分别依赖 `clang-format` 和 `lldb-dap`。如果某项功能不可用，请检查当前开发工具目录和对应工具，调试时按系统提示授予开发者工具权限：

```sh
xcode-select -p
xcrun --find clang++
xcrun --find clang-format
xcrun --find lldb-dap
```

偏好和模板通过 `UserDefaults` 存储，应用标识为 `io.github.SakuraEdge.MiniCpp.macOS`。构建产物按源文件绝对路径分别放在 `~/Library/Caches/MiniCpp/Build/`。运行记录保存在临时目录中，下一次运行或关闭标签时释放。

## 测试

在 `macOS/` 目录使用含 Swift Testing 的 Swift 6 工具链运行：

```sh
./test.sh
./test.sh --filter WorkspaceTests
```

测试会在临时目录中生成并运行 C++ 程序，验证编译器、调试器、标准流、编码、错误定位及 AppKit 窗口交互。需要可用的图形登录会话和上述开发工具。
