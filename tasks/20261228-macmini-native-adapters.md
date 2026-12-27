# Mac mini · 首发四模块的原生适配器复核

状态为离线复核通过，[PR #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 待复审。分支 `work/macmini-native-adapters-20261227`，PR 目标为 `main`。

## 基线与分工

从 `origin/main` 的 `c9ff6c6` 起步，快进到仓内既有离线 SwiftPM 后端 `ecfa666`。只提取旧候选 `6d2f0c3` 中与原生适配器相关的 Swift 代码和离线回归，保留其原始分支。开工时无 Longleaf 分支、在审 PR、任务文件或单独的跨端契约。依照 ROADMAP、docs/BACKEND.md 和 docs/CORE_CONTRACT.md 复核 Phase 1A0，范围为 MM-001 至 MM-018 的本机部分。

- 可改范围为 Sources/MicaBackend、Tests/MicaBackendTests、本任务记录、根目录 STATE.md、docs/BACKEND_ACCEPTANCE.md。SwiftPM 如需排除新增的记录文件，仅更新 Package.swift 的排除项。
- 依赖限定为仓内现有 SwiftPM 包、冻结源码和本机 Apple SDK。保持 MicaCore、冻结基线、既有设计决定不变。暂缓 MM-019 至 MM-022。
- 先确认关闭状态及权限隔离，再核对 Ctrl Wheel、Auto Quit、NoBadge 和 ClickMate。覆盖偏好恢复、回执、目录授权、只读路径、故障和取消。用合成输入、系统替身和临时文件验证。
- 串行运行受影响的测试及仓库离线验收入口，逐项记录失败与修复，区分 SDK 编译、隔离测试和真实宿主验收。

## 用户在场项

开发分支上的 Xcode 工程与界面已由新整机规则放行，转交下一任务。真实权限和签名信任、安装迁移及实机回归待验。具体处理与验收步骤见根目录 STATE.md 的“用户统一处理”。

## 验收记录

Swift 6.4.2 在 Mac mini 上用单作业编译 SDK 适配器。MicaBackend 聚焦 24 项通过，仓库全量 `bash scripts/verify-core.sh` 共 146 项通过，含上述 24 项。对应关系见 [离线验收映射](../docs/BACKEND_ACCEPTANCE.md)。本次未创建界面，无截图。真实宿主与实际系统动作待验。
