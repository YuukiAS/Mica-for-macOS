# Mac mini 原生设置窗口与关闭权限下的回归

分支 `work/macmini-native-host-20261228`，目标 `main`，施工中。从开工时的 `origin/main`（c9ff6c6）快进到本仓未发布的 `codex/mica-macos-app`（6d2f0c3）。与 [PR #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 共享后端和适配器测试，未合并其分支。合入前由统筹对照两份变更，保留 #2 的验收记录。

## 边界

只修复本端开发分支的原生设置窗口和验证中直接暴露的问题。可改 App、Finder、Swift 编译所需的 Sources 及工程配置、scripts、Tests、Package.swift、本任务与本机记录和 docs/APP_ACCEPTANCE.md。保留后端接口、四个模块的独立开关、现有 U1 + I1 设计与文案字典、冻结源和旧助手。不引入新依赖。依据 ROADMAP、TODO、docs/APP.md 和 docs/BACKEND_ACCEPTANCE.md。当前 main 和候选均无独立 docs/contracts。

## 验收

1. 用 Xcode 串行构建未签名的 Release 和 Isolation，核验应用和内嵌 Finder Sync。仅运行隔离构建，真实系统集成不启动。
2. 在隔离窗口走完新装默认关闭、手动打开、设置导航、模拟缺权与配置、关闭重开、后台启动、跨进程偏好和异常恢复。检查运行状态与选择分离。
3. 核验 22 个画面、三档宽度和浅深主题共 132 组。分别记录窗口证据、合成操作和仍缺的真实系统验收。
4. 按仓库串行入口跑离线回归。私有证据留外置盘，正式系统权限、签名信任、安装、旧服务迁移为用户在场项。

## 断点

2026-12-28 02:36 HKT 按整机新规则暂停，先由独立棒处理 [PR #2 复审](https://github.com/YuukiAS/Mica-for-macOS/pull/2)。本任务尚未完成，续做点见 [Mac mini 记录](../STATE.md)。已跑过原生窗口默认关闭、跨进程偏好、损坏设置重试恢复和三档名单操作。取消选区的弱引用修复未复验，132 组矩阵、最终全量执行和本任务 PR 待做。沿同一工作树继续。
