# Mica 原生候选版验收

Phase 1A 从后端分支的 `bb9d6aa` 开始。共享方案 Mica 面向 macOS 15 及以上版本，使用 Swift 6。设置窗口与后台服务共用一个 MicaBackend。首次启动各模块关闭，Auto Quit 名单为空。Finder Sync 只接收授权目录和菜单配置，文件操作交由主应用复核后执行。

## 当前范围

2026-12-28 在 Mac mini 上验证导航修复后代码 `63860ec`。Xcode 27.2、Swift 6.4.2、macOS 27.2 SDK，单作业构建。未签名的 Release 和 Isolation 均通过应用与内嵌扩展的包结构及资源检查。只运行了隔离配置。

| 范围 | 实测结果 |
| --- | --- |
| UNIT、FIXTURE、SIMULATED_HOST | SwiftPM 153/153 通过。MicaCore 30、MicaBackend 31、NoBadgeCore 85、ClickMate 7。含 [#2 的 6 项复审回归](https://github.com/YuukiAS/Mica-for-macOS/pull/2#issuecomment-8127815005) 和新增的专注快照缺失回归。 |
| 启动和恢复 | 手动启动时四模块均关闭，无权限查询和引导。关窗后后端保持运行，重开复用同一窗口。再次以后台参数启动时不显示窗口，手动重开保留已排除的 IINA。损坏的设置只显示错误和重试，修复隔离文件后可重试进入概览。单独注入后端构造失败，手动启动关掉错误窗后进程结束，后台启动无窗口退出。 |
| 导航和开关 | 三档宽度都完成 Auto Quit 启用、缺权提示、单击引导、模拟授权、添加、排除、恢复、移除及 Esc 返回。连续跳转后启用 ClickMate、切换截图、撤销和重开均通过。取消选区回到原页，无截图输出。 |
| 22 组场景 | 每组 700、820、1024 点宽，600 点高，浅深两色。132/132 通过窗口尺寸、原生可访问树标题和状态检查，另已并排查看窗口内容图。覆盖只读、离线与重连、目录重选、撤权和录屏许可返回。 |

实际运行的是 macOS 应用进程中的 AppKit / SwiftUI 视图。系统服务、权限结果、选择器和输入使用替身或本进程合成事件，证据为 SIMULATED_HOST。修正模拟事件投递后通过，真实点击待验。通用页底部的退出操作需要滚动，前台焦点、VoiceOver、真实滚动和系统交互仍须另验。窗口内容图仅留本机私有区。

复审后，三档宽度各核对一次引导事件，记录恰为 `[.accessibility]`。模拟授权前服务保持停止。每档使用七次单击和两次按键。系统设置没有打开。窗口内容图在非活动窗口采集，系统开关呈灰色。根视图已绑定 `Palette.action`，活动态的浅色 `#075FC6` 与深色 `#9DCAFF` 仍需前台核对。

## 通用页导航

先运行下节的完整命令。已构建同一版隔离配置时，可用 `bash scripts/verify-app.sh --navigation-only` 单独复验。三档进程全部通过，独立于 132 组场景。

| 实际窗口尺寸（点） | 初始退出按钮下缘 y | End 后退出按钮下缘 y | 滚轮后撤销按钮下缘 y |
| --- | ---: | ---: | ---: |
| 700 × 520 | −128 | 16 | 16 |
| 820 × 600 | −56 | 24 | 24 |
| 1024 × 600 | −56 | 24 | 24 |

坐标从窗口底部向上计算。最小档请求 400 × 280，AppKit 将其限制在 700 × 520。修复前窗口下限为零，最小档按 End 后退出按钮仍在 −128。修复后以滚动视图实际可见区域核对按钮完整可见。

每档点击通用，用 End、Home 到达末端并返回。在本窗口内把登录开关设为首响应者，按 Page Down 和 Page Up，确认同一开关保持首响应者身份。点击模拟登录开关，向滚动视图发送一次滚轮事件，点撤销后核对偏好和模拟注册状态回到关闭，点退出后核对进程结束。每档共四次点击、四个按键和一次滚轮。

非活动窗口的 Tab 探针未报告开关焦点，空格探针未切换开关。该环境只证明进程内的翻页和首响应者保持。实际 Tab 顺序、空格操作、触控板、焦点环和 VoiceOver 需在授权前台复验。未使用真实登录服务。

## 串行复验

按[资源要求](APP.md#先控制资源)先核对外置盘、工具链和内存。设置 `DEVELOPER_DIR`、`MICA_BUILD_ROOT` 和外置私有区内的 `TMPDIR`。全程监测压力与交换空间，出现警告时暂停新增编译。以下命令分别用于静态检查和全套复验。

```bash
python3 scripts/check-native.py
export HOME="${MICA_BUILD_ROOT:?请先指定外置构建目录}/home"
export XDG_CACHE_HOME="$MICA_BUILD_ROOT/cache"
export CLANG_MODULE_CACHE_PATH="$MICA_BUILD_ROOT/swift/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$MICA_BUILD_ROOT/swift/modules"
env -u CFFIXED_USER_HOME bash scripts/verify-app.sh
```

SwiftPM 使用构建目录下的 HOME、模块缓存和包缓存。冻结的 NoBadge 测试创建独立 UUID 偏好域并在退出时清理。若给整个 SwiftPM 进程另设 CFFIXED_USER_HOME，显式文件路径和系统偏好域可能分离，导致两个临时域测试失败。窗口运行脚本单独为每个隔离宿主设置私有 HOME 和 CFFIXED_USER_HOME。

全套依次执行核心离线测试、Release 构建、隔离构建和打包应用的窗口检查。单独定位故障时可用 `bash scripts/verify-core.sh`、`bash scripts/build-candidate.sh Release unsigned` 和 `bash scripts/build-candidate.sh Isolation unsigned`。共享方案只用本地依赖。Release 产物位于 `$MICA_BUILD_ROOT/xcode/DerivedData/Build/Products/Release/Mica.app`。仅运行带隔离标记的 Debug 产物。普通 Debug 和 Release 会构造生产服务。

隔离驱动在构造服务前注入独立存储、目录权限、输入、剪贴板和合成图像。手动启动与后台重开共用一份临时偏好。窗口流程使用应用内事件，场景矩阵使用受控状态。22 个场景分别检查 700、820、1024 点宽和浅深色，共 132 组。必须逐屏复核实际内容、读序、操作与恢复。隔离选取返回值无法验证系统选择器或真实书签授权。

本轮未检查个人签名身份。使用已有的开发证书、匹配的描述文件和双方获准的同一 App Group 后，才可按授权设置 `MICA_DEVELOPMENT_TEAM` 并运行 `bash scripts/build-candidate.sh Release signed`。检查主包、扩展签名与实际权限后，仍需验证系统接受该配置。

## 单独授权后的实机回归

先保留旧版、原配置和各项启动状态。一次只切换一个模块。同一功能的两个实现不能同时接管输入或文件任务。

| 顺序 | 实机检查 | 失败时回退 |
| --- | --- | --- |
| 1 | Ctrl Wheel 对照 Edge 与 Acrobat 的阈值、惯性、松键、切换应用和普通滚动。 | 先关 Mica 模块，确认监听已停止，再恢复原滚轮服务。 |
| 2 | 逐项检查总开关、拒权、撤权、登录静默和手动重开。 | 恢复原登录意愿和原服务状态，保留偏好。 |
| 3 | Auto Quit 添加、排除、恢复和移除目标。最小化、隐藏及切换空间后应保持运行。关闭最后窗口后约 600 毫秒重新检查同一进程。 | 关闭观察，保留名单，核对没有旧计时器触发退出。 |
| 4 | NoBadge 切换专注、关闭、退出和中断恢复，核对无关通知设置。 | 停止新的隐藏操作，先恢复原角标或保留待恢复日志。确认恢复后再切回旧版。 |
| 5 | ClickMate 核对 Finder 冷启动及扩展回执、空白处新建、不同选择的路径、目录重挂、归档备份、移动撤销、剪切与截图取消。从其他应用用全局快捷键呼出选区，按 Esc 后应关闭所有面板且无截图输出。 | 等待文件任务结束，按需撤销移动或从备份恢复。停用新模块和新扩展后恢复原组件。 |

具体用例见[补充验收](../TODO.md#四个首发模块的补充验收)。每项独立通过后再决定是否停用旧实现。
