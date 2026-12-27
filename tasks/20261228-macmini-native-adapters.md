# Mac mini · 首发四模块的原生适配器复核

[PR #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 的六项复审意见已处理，待复核。分支 `work/macmini-native-adapters-20261227`，PR 目标为 `main`。

## 基线与分工

PR 相对 `origin/main` 的完整范围分为两层。

1. `c9ff6c6..ecfa666` 继承仓内已完成的离线后端。此段在 Package.swift 增加 MicaBackend 与测试目标，接入冻结源码和本地依赖。Sources/MicaCore 中的 AutoQuitStateMachine、ClickMateModels、MicaPreferences 与 MicaPreferencesStore 共四个文件涉及状态机和偏好结构等变更，包含偏好 schema v1 → v2 的迁移支持。此段还包含 scripts 下的隔离与串行验收、docs/CORE_CONTRACT.md、后端验收与来源说明、README、路线图及待办更新。
2. `ecfa666..d3cfd40` 是本轮 Mac mini 提交复审时的增量。从旧候选 `6d2f0c3` 仅提取 Swift 适配器和离线回归，保留原始分支。变更集中在 Sources/MicaBackend、Tests/MicaBackendTests、本任务记录、根目录 STATE.md 和 docs/BACKEND_ACCEPTANCE.md。Package.swift 仅新增对任务和进度记录的排除。此层保持 MicaCore 和冻结基线不变。复审后的补丁继续限定在本层适配器、测试与记录中。

开工时无 Longleaf 分支、在审 PR、任务文件或单独的跨端契约。依照 ROADMAP、docs/BACKEND.md 和 docs/CORE_CONTRACT.md 复核 Phase 1A0，范围为 MM-001 至 MM-018 的本机部分。

- 依赖限定为仓内现有 SwiftPM 包、冻结源码和本机 Apple SDK。保留既有设计决定。暂缓 MM-019 至 MM-022。
- 先确认关闭状态及权限隔离，再核对 Ctrl Wheel、Auto Quit、NoBadge 和 ClickMate。覆盖偏好恢复、回执、目录授权、只读路径、故障和取消。用合成输入、系统替身和临时文件验证。
- 串行运行受影响的测试及仓库离线验收入口，逐项记录失败与修复，区分 SDK 编译、隔离测试和真实宿主验收。

## 用户在场项

开发分支上的 Xcode 工程与界面已由新整机规则放行，转交下一任务。真实权限和签名信任、安装迁移及实机回归待验。具体处理与验收步骤见根目录 STATE.md 的“用户统一处理”。

## 验收记录

首轮使用 Swift 6.4.2 在 Mac mini 上用单作业编译 SDK 适配器。MicaBackend 聚焦 24 项通过，仓库全量 `bash scripts/verify-core.sh` 共 146 项通过，含上述 24 项。对应关系见 [离线验收映射](../docs/BACKEND_ACCEPTANCE.md)。本次未创建界面，无截图。真实宿主与实际系统动作待验。

复审修复 `2f0c795` 在上述第二层基础上补六项测试。先用原逻辑复现五项行为问题，再用隔离目录中的真实文件监听器复现 Focus 文件替换时的暂时缺失。修复后聚焦 6/6，全量 152/152。另按复审意见将本页两层改动范围分开。

补充复审来自原生 [PR #3](https://github.com/YuukiAS/Mica-for-macOS/pull/3)，共用后端修复见 `5647bae`。新增一项区分专注快照缺失与通知数据不可读的测试，在原替换回归中插入一次权限复查。修复前两项均复现，修复后 2/2，全量 153/153。未触碰真实通知数据、系统权限或旧服务。
