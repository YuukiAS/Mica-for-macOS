# Mica for macOS 进度

## Mac mini

本次任务为[原生设置窗口与关闭权限下的回归](tasks/20261228-macmini-native-host.md)。分支 `work/macmini-native-host-20261228`，目标 `main`。 [PR #3](https://github.com/YuukiAS/Mica-for-macOS/pull/3) 已开，待复审。前次[适配器复核 #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 有重叠，独立保留，不合并。

### 2026-12-28 原生候选

- 从 `origin/main`（c9ff6c6）开独立分支，快进到仓内既有候选 `6d2f0c3`。保留 [#2 的适配器交接](https://github.com/YuukiAS/Mica-for-macOS/blob/3f16f11/STATE.md) 与[任务记录](https://github.com/YuukiAS/Mica-for-macOS/blob/3f16f11/tasks/20261228-macmini-native-adapters.md)。本任务曾在 `7393980` 交还，确认 #2 的六项意见处理后续做。仅移植 `2f0c795` 中本机测试和代码，未合并任何 PR。
- [原生验收记录](docs/APP_ACCEPTANCE.md)对应 `dabc914`。单作业运行 `env -u CFFIXED_USER_HOME bash scripts/verify-app.sh` 通过。152 项 SwiftPM 测试、Release 与 Isolation 两种包、265 个文字键及 132 组窗口状态均通过相应检查。Xcode 提示手动目标顺序已弃用和无 AppIntents 依赖，未阻止构建。
- 后续先复核 #2 的适配器行为，再审本次宿主。两者 Sources 与 Tests 仅差隔离适配器。合入前保留两份任务记录，协调 Package.swift、docs/BACKEND_ACCEPTANCE.md 与 STATE.md。检查入口只用隔离脚本，勿直接运行 Release 或普通 Debug。

### 2026-12-28 · PR #3 七项复审

- `96474a6` 同步 [#2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 的 `5647bae`。专注快照暂缺时复查权限不会停掉角标监听。两条分支使用同一套测试，数量不累加。
- `4ec1420` 修复 Finder 扩展初始化顺序、启动失败退出和后台选区激活，应用统一强调色，去掉文档中的本机卷名，恢复权限引导单击检查。
- 单作业离线 153/153，Release 和 Isolation 未签名构建通过。隔离进程启动失败两条路径通过，模拟点击权限引导 3/3。窗口矩阵 132/132，已并排复看。签名、实机和安装仍待验证，未合并。

### DA 观察

- 本项目。原生选区结束时弱引用未取得设置模型，取消后窗口不再显示。改为从宿主持有的模型恢复，取消后同页可见且没有输出。另修复无控件焦点时 Esc 返回和权限按钮的可访问名称。
- 本项目。旧验收只要求存在可访问树，两项容器也能通过。改读 SwiftUI 提供的原生属性并核对实际标题与状态后，发现 24/132 组仍暴露上一目录的路径。路径视图按目录重建后 132/132 通过。窗口内容图并排核对，未见主要操作重叠。通用页底端滚动和真实焦点待验。
- 本项目。独立复核与本机均复现连续导航时一次模拟点击未切页。改为按顺序投递单对进程内事件，长短路径均通过，无补点。未据此推断真实鼠标问题。冻结 NoBadge 两项测试曾因全局覆盖 CFFIXED_USER_HOME 失败，保留独立 UUID 域并仅为隔离应用固定私有目录后通过。

### 用户统一处理

- REAL_GATE，签名、信任、Finder Sync 和 App Group 必须由用户提供授权。按应用与扩展实际签名验证共享容器、目录授权和菜单。未启用项不得提示授权。
- REAL_GATE，登录项、输入、通知、真实截图与安装迁移涉及系统权限和既有助手。用户在场后按路线图 Phase 2 逐项对照，在验证回滚和旧助手可恢复后再决定是否替换。此次未安装、未切换旧服务。
- REAL_GATE，需在授权的前台环境验证实际键鼠、全键盘焦点、VoiceOver、选择器和滚动。确认通用页末端操作可达，撤权后各项能读出对应模块和权限。模拟窗口没有前台焦点证据。需从其他应用用全局快捷键呼出选区并按 Esc，确认不产生截图，焦点按预期恢复。核对活动窗口的浅深色开关。

### 资源

开工内置已用 178646448 KiB，可用 30104820 KiB，外置已用 276183056 KiB，可用 723612264 KiB，内存余量 71%。03:01 HKT 内置已用 178662200 KiB，可用 30089068 KiB，外置已用 280494692 KiB，可用 719300628 KiB。相对开工 +15752 / +4311636 KiB，含其他线程。已记录样本的内存占用峰值约 29%，交接余量 73%，压力正常。原生工作树和产物分置外置盘 Worktrees、Builds 下 Mica-for-macOS/macmini-native-host-20261228。

03:23 HKT 复审后，内置已用 178438812 KiB，可用 30312456 KiB，外置已用 282589584 KiB，可用 717205736 KiB。相对本次复审首样本，已用分别增加 38812 / 189584 KiB，包含整机并发活动。本棒内存余量采样为 73%，占用约 27%，swap 前后均为 3135.75 MiB。重型构建锁已释放。
