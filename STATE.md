# Mica for macOS 进度

## Mac mini

- 分支 `work/macmini-native-adapters-20261227`，以 `origin/main` 为 PR 目标。[PR #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 已开，待复审。任务见 [首发四模块的原生适配器复核](tasks/20261228-macmini-native-adapters.md)。
- 已复用 `ecfa666` 的离线后端并接入 `6d2f0c3` 的适配器与测试增量，Swift 6.4.2 / macOS 27.2 SDK 串行验证 146/146 通过。原生应用、扩展工程和真实用户数据保持原状。
- 当前工作树与构建目录均在外置盘 Dev 下，分别使用 Worktrees 和 Builds 中 Mica-for-macOS 的 macmini-native-adapters-20261227 子目录。

### 2026-12-28 02:13 HKT 检查点

- `swift test --jobs 1 --no-parallel --filter MicaBackendTests` 配合外置 scratch 和 cache，24/24 通过。`bash scripts/verify-core.sh` 全量 146/146 通过，覆盖同一组适配器测试，计数不叠加。
- UNIT 为 MicaCore 30、冻结 NoBadge 85 和 ClickMate 7。MicaBackend 的 24 项使用 FIXTURE / SIMULATED_HOST，包含合成滚动、进程和焦点替身、临时目录、共享通道及合成图像。无真实授权、安装或签名宿主运行。
- 心跳 02:12 HKT 七项已存在的适配器回归随其余 17 项聚焦测试通过。
- 心跳 02:13 HKT 三个 Swift 包串行通过，已释放重型构建锁。
- 心跳 02:15 HKT 工作分支已推送并打开 PR。任务边界更新到整机规则 bfb8b12，开发分支已获准做原生工程和界面。下一任务按最新 main 新建工作分支，复用本仓既有原生候选 `codex/mica-macos-app` 的 `6d2f0c3` 并标注与本 PR 的重叠，先核实隔离构建和启动，再验证界面及四模块联动。不要合并未审 PR 或 Longleaf 分支。MM-019 至 022 暂不接入。

### DA 观察

- 本项目。用户从 Finder 菜单执行操作，要求剪切失效时其他工具继续工作。`MicaBackend.receive(.failed)` 会停用失败服务，`FinderHost.syncCut` 仅在下次协调时调用。监听失效到下一次检查之间的菜单状态尚未实测。下一步用现有模拟通道触发监听故障，先验证旧菜单是否失效，再决定补丁。
- 本项目。测试实际覆盖的是编译、模拟宿主和临时文件。未运行签名应用、真实 Finder 菜单、键鼠、通知服务或权限弹窗。旧候选界面与应用启动均未在本任务复验，独立整体验收尚未开展。

### 用户统一处理

| 事项 | 原因 | 通过条件 |
| --- | --- | --- |
| 签名、信任和权限（REAL_GATE，待验） | 需本人使用免费 Personal Team 和系统授权 | 在隔离候选中逐项启用，未启用项不弹窗，撤权只影响对应功能。核对 Finder Sync 容器、目录书签与实际读写 |
| 安装、实机回归与迁移决定（REAL_GATE，待验） | 涉及正在使用的旧助手、应用退出、真实输入和通知偏好 | 按路线图 Phase 2 保留回滚，逐项验证缩放、最后一窗、角标恢复、Finder 菜单和剪切、可选截图。逐项通过后再决定替换 |

### 资源

开工于 2026-12-28 02:08 HKT。整机台账 Mica 派工为内置已用 178376256 KiB、可用 30375012 KiB，外置已用 272540888 KiB、可用 727254432 KiB（派工相对基线 +0 / +4 KiB），内存余量 70%，压力正常。首次编译前 swap 已用 3151.75 MiB。

02:13 HKT 全量完成，内置已用 178381344 / 可用 30369924 KiB，外置已用 273929632 / 可用 725865692 KiB。相对整机基线分别 +5088 / +1388748 KiB，内存余量 71%，采样占用峰值约 30%，swap 不变。
