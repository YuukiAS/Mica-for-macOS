# Mac mini 原生设置窗口与关闭权限下的回归

分支 `work/macmini-native-host-20261228`，目标 `main`，本轮隔离验收已通过。 [PR #3](https://github.com/YuukiAS/Mica-for-macOS/pull/3) 已开，待复审。从开工时的 `origin/main`（c9ff6c6）快进到本仓未发布的 `codex/mica-macos-app`（6d2f0c3）。与 [PR #2](https://github.com/YuukiAS/Mica-for-macOS/pull/2) 共享后端和适配器测试，未合并其分支。合入前由统筹对照两份变更，保留 #2 的验收记录。

## 边界

只修复本端开发分支的原生设置窗口和验证中直接暴露的问题。可改 App、Finder、Shared 中经统筹定稿的辅助功能键、Swift 编译所需的 Sources 及工程配置、scripts、Tests、Package.swift、本任务与本机记录和 docs/APP_ACCEPTANCE.md。保留后端接口、四个模块的独立开关、现有 U1 + I1 设计与文案字典、冻结源和旧助手。不引入新依赖。依据 ROADMAP、TODO、docs/APP.md 和 docs/BACKEND_ACCEPTANCE.md。当前 main 和候选均无独立 docs/contracts。

## 验收

1. 用 Xcode 串行构建未签名的 Release 和 Isolation，核验应用和内嵌 Finder Sync。仅运行隔离构建，真实系统集成不启动。
2. 在隔离窗口走完新装默认关闭、手动打开、设置导航、模拟缺权与配置、关闭重开、后台启动、跨进程偏好和异常恢复。检查运行状态与选择分离。
3. 核验 22 个画面、三档宽度和浅深主题共 132 组。分别记录窗口证据、合成操作和仍缺的真实系统验收。
4. 按仓库串行入口跑离线回归。私有证据留外置盘，正式系统权限、签名信任、安装、旧服务迁移为用户在场项。

## 结果

- `c9ff6c6..6d2f0c3` 为继承的完整候选，包含早期 Swift 后端、核心契约和应用工程。后续原生增量修正 Swift 6 的 Finder 菜单编译、隔离启动和关闭、Esc 返回、截图取消、权限操作的可访问名称和目录路径刷新。
- 在 [#2 已回复六项意见](https://github.com/YuukiAS/Mica-for-macOS/pull/2#issuecomment-8127815005) 后恢复本任务。仅移植本机代码与测试提交 `2f0c795` 为 `a5f4707`，未引入 #2 任务文档。合入时保留 #2 的测试和文档记录。
- `dabc914` 通过 [完整串行复验](../docs/APP_ACCEPTANCE.md)。离线 152/152，双配置未签名构建和包检查通过，隔离窗口 132/132。修正模拟事件投递后，长短导航及撤销均通过。真实点击、签名、授权、安装与旧服务切换均待验。详见 [Mac mini 记录](../STATE.md)。

## 七项复审补充

- `96474a6` 同步 #2 的 `5647bae`。专注文件缺失时继续等待有效快照。原权限检查和运行中重查的两项回归均在修复前复现。
- `4ec1420` 让 Finder 在父类完成初始化后由主执行器创建菜单接收端。强调色改用 Palette.action。文档使用外置盘占位符。无后端时，手动启动关窗退出，后台启动直接退出。后台快捷键拉起选区前先激活应用。隔离流程逐档点击 Auto Quit 的引导并验证仅发出一次辅助功能请求。
- `env -u CFFIXED_USER_HOME bash scripts/verify-app.sh` 通过，离线 153/153、未签名双构建、启动失败两条路径、三档引导和 132 组窗口。真实 Finder 初始化、活动控件强调色、后台快捷键与 Esc 仍属 REAL_GATE。

## 通用页导航

- `63860ec` 在两份 PR 均无新复审意见、`main` 仍未接入原生壳时继续补验 #3。只改设置窗口、隔离场景和验证脚本。宿主视图负责最小尺寸，通用页接收未处理的 Home、End、Page Up 和 Page Down。
- 先复现布局后窗口下限丢失和 End 不下滚。修复后 `bash scripts/verify-app.sh --navigation-only` 三档均通过。完整串行回归再次通过，离线 153/153、两套未签名构建、原生窗口矩阵 132/132。三档导航独立计数。已并排复看窗口图。
- 本地模拟事件和首响应者保持见[通用页导航](../docs/APP_ACCEPTANCE.md#通用页导航)。未改真实登录项、键盘设置或桌面焦点。实际 Tab、空格及 VoiceOver 未验。
