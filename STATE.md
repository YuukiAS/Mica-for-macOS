# Mica for macOS 进度

## Mac mini

本次任务为[原生设置窗口与关闭权限下的回归](tasks/20261228-macmini-native-host.md)。分支 `work/macmini-native-host-20261228`，目标 `main`。前次[适配器复核 #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 有重叠，独立保留，不合并。

### 2026-12-28 窗口回归

- 心跳 02:18 HKT 主仓干净，最新 main 为 c9ff6c6，本仓候选 6d2f0c3 包含它。开工时 #1 为选型，#2 为离线适配器。
- 心跳 02:19 HKT 从 main 单建外置工作树后快进至原候选。工具链为外置 Xcode 27.2、Swift 6.4.2、macOS 27.2 SDK。工作树和构建根分别位于外置 Dev 的 Worktrees 和 Builds 下 Mica-for-macOS/macmini-native-host-20261228。
- 心跳 02:20 HKT 已核对隔离配置、旧候选验证入口与 PR 交集。开始按现有脚本验证。
- 心跳 02:21 HKT 首次 Isolation 编译在 FinderSync.menu 失败。Swift 6 拒绝通过 MainActor.assumeIsolated 返回 NSMenu。先用最小类型检查验证 SDK 调用方式。
- 心跳 02:22 HKT SDK 最小样例证实覆写方法不可改为主线程签名。分离菜单持有者，保留同步调用和隔离边界。
- 心跳 02:23 HKT Isolation 编译及 Finder Sync 与资源包结构检查通过。Release 仅编译，不执行。
- 心跳 02:24 HKT Release 未签名构建及包检查通过。隔离检查增加启动保护和仅面向本进程窗口的按键、关窗、重开入口。
- 心跳 02:25 HKT 隔离入口首次执行在启动前被二进制标记检查拒绝。Xcode 27.2 将正文放进 Mica.debug.dylib。仅在隔离构建关闭调试动态库，保留并加强二进制门禁。
- 心跳 02:27 HKT 隔离包首屏与关窗重开已有图像。首次退出时主线程停在 AppKit 的退出循环，已留存采样并仅终止自建测试进程。AX 记录只有两项，检查子节点类型。
- 心跳 02:27 HKT 由主事件循环触发正常退出，关窗重开复验通过。SwiftUI 节点实现 AppKit 的可访问方法但未声明 NSAccessibilityProtocol，改为读取窗口自身的公开方法。
- 心跳 02:28 HKT 原生窗口内点击应用名单和启用，关窗后重开成功。首屏识别 9 个按钮和开关，已交独立复核入口。
