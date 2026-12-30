# 首发后端接入与离线验收

[任务书](BACKEND.md) / [核心契约](CORE_CONTRACT.md) / [build 17 移植范围](BUILD17.md)

以下三节来自 [PR #2 的提交 `2812885814f5b6086b86c1268063dbe14cd20d1e`](https://github.com/YuukiAS/Mica-for-macOS/blob/2812885814f5b6086b86c1268063dbe14cd20d1e/docs/BACKEND_ACCEPTANCE.md#L5-L28)。146、152 和 153 分别是各次离线验收的总数，包含重复用例，不能相加。

## 2026-12-28 · 专注快照替换时复查权限

[PR #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 的 `5647bae` 修复了 [PR #3](https://github.com/YuukiAS/Mica-for-macOS/pull/3) 复审发现的共用问题。模拟权限层调用与生产相同的 `DiskFocus.accessible`。临时移走 Assertions.json 后发出 `.recheck`，观察保持运行，旧角标保持不变。写回有效数据后自动恢复。通知存储不可访问时仍拒绝操作。未读取用户的通知设置。

`BadgeTests` 聚焦两项修复前均失败，修复后均通过。单作业运行 `bash scripts/verify-core.sh`，MicaCore 30、MicaBackend 31、NoBadgeCore 85、ClickMate 7，共 153/153，含两项聚焦回归。

## 2026-12-28 Mac mini 复审修复

[PR #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 修复提交 `2f0c795`。在原 146 项上增加 6 项，合计 152 项通过。原有测试均保留。以下测试使用隔离目录和替身，不操作真实权限、通知偏好、键鼠或 Finder。

| 模块 | 故障与验证 |
| --- | --- |
| Finder | 监听失效时立即更新菜单版本，旧剪切命令被拒绝，拷贝路径仍工作。投递移动前失焦则清除待移动对象，保留下一次剪切。 |
| Auto Quit | 单个应用监听失败不会影响其他目标。缺少可选最小化属性的对话框仍然是窗口。AX 调用失败仍会拒绝快照，撤权会触发复查。 |
| NoBadge | 通过真实监听回调合并连续通知。残缺 JSON 或文件替换空挡保留上次成功的状态，下一次有效快照触发更新。单独检验权限拒绝会停止观察。 |

复审聚焦命令沿用下文的外置路径、单作业和禁止并行参数，过滤器为 `testWatchFailure|testDialogOptional|testTapFailure|testCutFocusRace|testFocusWatcher|testFocusFileReplacement`。随后执行 `bash scripts/verify-core.sh`。MicaBackend 30 项通过，含上述六项。其余三套共 122 项通过。

## 2026-12-28 Mac mini 首轮复核

在 `work/macmini-native-adapters-20261227` 上复用下述离线库，提取 `6d2f0c3` 的适配器和七项回归，不接入应用工程。用 Swift 6.4.2、macOS 27.2 SDK 串行运行 `bash scripts/verify-core.sh`，146 项通过，0 失败。MicaCore 30 项、MicaBackend 24 项、NoBadgeCore 85 项、ClickMate 7 项。七项增量覆盖登录失败后的重试、截图确认及部分输出、批量书签诊断、容器缺失、损坏命令和通道重连。

本页编号沿用 [后端任务书](BACKEND.md)，仅描述离线行为。应用画面、签名宿主与实际外设仍需另验。

## 早期后端基线

工作分支 `codex/mica-launch-backend` 从 `c9ff6c6` 开始。代码截至 `caf939b`，使用现有 Swift 6.4.2 和 macOS 27.2 SDK，以 macOS 15 为最低目标。单作业串行运行 `bash scripts/verify-core.sh`，139 项通过，0 失败。MicaCore 30 项、MicaBackend 17 项、冻结 NoBadgeCore 85 项、冻结 ClickMate 7 项。核心隔离正反例、UI 与部署边界、敏感信息、两份冻结清单和兼容资源检查通过。

回归修复覆盖扩展早于宿主启动时的首次配置投递。扩展会先监听空共享目录。目录中普通命令和回执更新不会重复打开书签。该检查在临时目录内通过。生产签名、真实权限与系统动作未运行。

## 宿主最小调用

Swift 6，macOS 15 起。主进程持有一个后端实例。传入 Mica 自有支持目录和签名宿主解析出的共享容器 URL。构造时只读取兼容清单和平台版本，不订阅系统事件。容器不可用时由宿主报告接入错误，禁止代用其他应用的容器。

```swift
import Foundation
import MicaCore
import MicaBackend

@MainActor
func connect(support: URL, shared: URL,
             render: @escaping @MainActor (BackendState) -> Void) async throws -> MicaBackend {
    let backend = try MicaBackend.production(supportDirectory: support, groupContainer: shared)
    let updates = backend.updates()
    Task { for await state in updates { render(state) } }
    try await backend.send(.start)
    return backend
}
```

登录启动只调用 `.start`。手动启动的窗口逻辑归宿主。窗口订阅用完取消任务，应用退出前等待 `.shutdown` 完成。后台进程继续运行时，关闭窗口只取消对应订阅。

```swift
@MainActor
func enableFinder(_ backend: MicaBackend, picked: [URL]) async throws {
    try await backend.send(.change(.module(.clickMate, true)))
    try await backend.send(.change(.feature(.finderTools, true)))
    try await backend.selectFolders(picked)
}
```

- `preferences` 表示意愿，`running` 和 `activeFeatures` 为生效范围。`clickMate` 区分关闭、未选、受阻、部分生效和全部生效。其他模块用 `.module(id)` 查询，ClickMate 子项用 `.clickMate(id)`。
- `missing` 对应可引导的设置项。只在用户明确点击后调用 `.guide(requirement)`。目录由宿主多选后提交。卷挂载变化由后端监听。返回设置窗口或授权变更后调用 `.recheck`。`failures` 是各项运行错误。修改配置后重查。快捷键相同时 Finder Cut 优先，截图保留选择并报告冲突。
- `login` 是系统实际注册状态。只有显式提交 `.change(.login(true))` 等操作会改注册。意愿可与系统待批准、不可用等状态并存。
- 存储 v2 迁移 v1 时保留原开关和名单。无文件用安全默认值。文件读取失败、损坏或版本过高时启动失败，保留原件。成功保存后才改变运行状态。操作串行，设置编辑带版本，旧的 `.undo(id)`、`.retry(id)` 会被拒绝。持久化失败重试用 `retryID`，撤销最近一次修改用 `undoID`。
- `recoveryPending` 独立于开关。恢复权限后显式提交 `.restoreBadges`。只读写 Mica 自己的恢复日志对应的角标。正常隐藏期间查看 `badgeStatus.hidden` 和当前专注模式。
- `file` 返回任务 ID、进度、失败项、产物和移动撤销 ID。`performFile(_:id:)`、`cancelFile(_:)`、`.undoMove(id)` 由宿主调用。压缩和批处理支持中途取消。ZIP/JAR 单条编辑从安全提交点开始后不强制中断。移动撤销凭据只在当前运行会话内有效。
- 截图热键产生 `.selectArea`。宿主传显示器 ID 和以该显示器为基准的点坐标。单次调用 `.single`。长截图在 `.begin` 后随用户滚动提交稳定的 `.append`，最后 `.finish` 或 `.cancel`。输出按设置复制或保存。没有常驻抓屏。

## 验收映射

以下按 [MF-P2-R1 / U1 + I1](APP.md) 的 macOS 主画面重新索引。原离线测试运行记录不变。节点指向设计页中的原画面，交接目录中的缩略副本不重复计数。补充状态复用主流程。离线证据仅覆盖相关逻辑，界面、真实系统交互和签名身份另行验收。

| 场景 | 节点 | 接入与预期 | 现有证据与限制 |
| --- | --- | --- | --- |
| MM-001 四模块总览 | `15:51` | 启动与订阅，区分偏好、实际生效、缺权、部分可用与失败 | BackendTests 的生命周期和部分可用 |
| MM-002 启用后待设置 | `15:142` | change.module，保留配置并停用相关服务，避免重复注册 | BackendTests 的并发与迟到回调 |
| MM-003 登录启动偏好 | `16:13` | change.login 与 login，分别显示注册意愿和系统结果 | BackendTests.testLoginAndConflicts |
| MM-004 快捷键冲突 | `16:72` | change.shortcut，Finder Cut 优先，截图保留选择并提示冲突 | BackendTests.testLoginAndConflicts |
| MM-005 Ctrl Wheel 范围 | `16:114` | MacWheel → WheelPipeline → CtrlWheelPolicyEngine | LightTests、CtrlWheelPolicyTests 的合成事件和二次确认 |
| MM-006 Auto Quit 空名单 | `16:154` | 新装空名单，按应用 ID 添加并开始观察已运行进程 | PreferencesTests、LightTests，空态显示待验 |
| MM-007 应用与例外 | `16:193` | add / remove / exclude，区分移除、临时排除和恢复 | LightTests 的 IINA、计时器、PID 测试 |
| MM-008 NoBadge 范围 | `16:234` | change.badges，按已选应用与专注模式计算范围 | BadgeTests 的范围和专注切换 |
| MM-009 专注恢复 | `16:278` | restoreBadges 与 recoveryPending，关闭后保留待恢复入口 | BadgeTests、NoBadgeCore 日志与回执测试 |
| MM-010 Finder 工具与剪切 | `16:317` | feature / activeFeatures，分别启停工具与剪切 | BackendTests、FinderTests |
| MM-011 多选前说明 | `16:376` | 说明授权范围，确认后调用 selectFolders，取消保留原配置 | FinderTests 的批选，原生对话框待验 |
| MM-012 父目录覆盖 | `16:410` | selectFolders / directoryAccess，对照授权、监控回执和可达性 | FinderTests 的父子、同前缀、符号链接 |
| MM-013 只读目录 | `16:510` | directoryAccess / performFile，保留拷贝路径，限制新建 | FinderTests 的临时目录和模拟只读权限 |
| MM-014 外置盘离线 | `16:602` | 卷监听、书签解析、监控回执，保留离线项 | FinderTests 的离线、重挂及错卷 |
| MM-015 授权失效 | `16:693` | selectFolders(_:replacing:)，只换目标授权，失败保留原记录 | FinderTests 的事务式重选 |
| MM-016 截图配置 | `16:781` | 独立录屏授权、单次与滚动捕获、输出和取消 | CaptureTests 的合成帧、拼接、取消与撤权 |
| MM-017 授权后返回 | `16:830` | 显式 guide，返回时 recheck，按实际结果更新 | BackendTests 的模拟授权，系统返回待验 |
| MM-018 撤权影响 | `16:870` | recheck 后停用依赖项，保留偏好与未受影响功能 | BackendTests、BadgeTests、CaptureTests |
| MM-001A 已授权 | `17:2598` | 授权后重新读取当前状态，按稳定模块 ID 保持焦点 | BackendTests 的再检查，界面与完全磁盘访问待验 |
| MM-015R 重新选取目录 | `17:2683` | 从失效目录发起原生重选，取消回原项 | FinderTests 的重选，焦点与取消待验 |
| MM-015A 目录重新授权 | `17:2780` | 重新授权后更新同一目录并复核 Finder 覆盖 | FinderTests 的重选，签名扩展待验 |
| MM-014A 重新连接外置盘 | `17:2866` | 同卷重连后刷新实际能力，异卷保持不可用 | FinderTests 的模拟卷，真盘待验 |

以下回归跨越多个画面，单独保留。FinderTests 覆盖 FinderReceiver 菜单、上下文与版本、首次配置投递、文件任务和移动撤销、剪切会话及复制等待。冻结测试另查事件标记和投递位置。BackendTests 另查偏好迁移、损坏及未来版本保护、拒写、重试、撤销和重启。原任务书的六项结果仍是行为检查，独立于设计画面数量。

| 结果 | 可观察证据 |
| --- | --- |
| 排除 IINA | allowlist 保留，monitored 排除，旧计时器无动作 |
| 恢复角标 | 已管理应用恢复原位，原本关闭的位保持，待恢复标志解除 |
| 启用 Finder 工具 | 已授予扩展和有效目录时子项独立运行，截图缺权不阻断 |
| 外置盘接回 | 同卷解析恢复监控，同名异卷拒绝 |
| 重新授权 | 失败保留原列表，成功只替换目标 ID |
| 拷贝只读路径 | 复制得到所选路径，新建返回 readOnly |

## 复验

先按任务书验证外置卷、空间、工具链和压力。设置当前任务的 `DEVELOPER_DIR`、已验证的绝对路径 `MICA_BUILD_ROOT` 及该根下独立的 `TMPDIR`。在仓库根执行。按阶段选择过滤器，收尾串行验全包。

```bash
: "${MICA_BUILD_ROOT:?}" "${TMPDIR:?}" "${DEVELOPER_DIR:?}"
test -d "$MICA_BUILD_ROOT" && test -w "$MICA_BUILD_ROOT" || exit 1
export CLANG_MODULE_CACHE_PATH="$MICA_BUILD_ROOT/swift/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$MICA_BUILD_ROOT/swift/modules"
swift test --jobs 1 --no-parallel --scratch-path "$MICA_BUILD_ROOT/swift/mica" \
  --cache-path "$MICA_BUILD_ROOT/swift/cache" --filter 'FinderTests|CaptureTests'
bash scripts/verify-core.sh
```

## 宿主和实机边界

- 主应用和 Finder Sync 还需 Xcode 目标、签名、书签权限、App Group、登录项 plist 及系统授权。扩展用同一容器创建 `FinderReceiver`，启动调用 `start()`，挂载变化调用 `reload()`，菜单构造时保存上下文和版本，点击时传入最新上下文并调用 `submit`。结束调用 `stop()`。同一配置版本的监控回执通过 `finderCoverage` 回到主进程，未收到回执时不能推断扩展已覆盖。调用 `directoryAccess(_:)` 对照实际监控、读取和写入能力。真实扩展沙盒的书签访问和 Finder 菜单可见性尚待实测。
- SDK 编译覆盖生产适配器。真实 AX、事件拦截与发键、登录注册、TCC、Finder 操作、剪贴板、应用打开、隐藏文件、屏幕捕获、通知偏好和守护进程刷新均未执行。NoBadge 生产刷新沿用冻结实现，部署前单独审阅与回归。任何模块在新设备上生效前仍需 Phase 2 的实机验收。
- 目录问题仅通过隔离目录和模拟卷验收。真实 Downloads、桌面、文稿、重定向与可移动卷、重新登录、扩展冷启动、真实键鼠及远程输入仍待验证。旧服务保持原状。
