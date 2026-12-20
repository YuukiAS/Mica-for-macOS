# Mica for macOS ROADMAP

## Current decision

Mica for macOS is the standalone product owner for the small native macOS helpers previously planned or implemented inside `YuukiAS/Local_Compute_Infrastructure`.

v1.0 starts with four modules:

- **Ctrl Wheel** — migrate the already validated Edge / Acrobat `Control + wheel` behavior.
- **Auto Quit** — automatically quit user-selected macOS apps after their last real window is closed.
- **NoBadge** — follow selected Focus modes and suppress/restore selected Dock notification badges using the validated NoBadge behavior as the migration baseline.
- **ClickMate** — migrate the validated Finder tools, Finder Cut, file utilities and optional screenshot features into Mica while preserving the required Finder Sync extension boundary.

The product is intentionally extensible at the feature level: future small macOS quality-of-life modules may be added when a real need appears. Each module must have its own user-facing enable/disable toggle. This is not a plugin framework and does not imply dynamic module loading.

## Platform ownership

Mica for macOS owns macOS desktop app enhancements and system integration, including standalone clients built with web technologies. [Mica for Web](https://github.com/YuukiAS/Mica-for-Web) covers browser pages and extension output only. [Mica for Windows](https://github.com/YuukiAS/Mica-for-Windows) owns Windows desktop apps and system integration. For cross-platform workflows, assign each change to the project that controls that step. Share test cases and verify each surface independently. Add new features to the backlog only after user approval.

## Desktop app priorities

Gemini and Notion on macOS are primary workflows. Start with [copying a Gemini answer into Notion](TODO.md#gemini-回答复制到-notion), then [changing the colors of an existing Notion equation block](TODO.md#notion-独立公式块改色). Also support [exporting an entire Gemini desktop conversation](TODO.md#gemini-macos-客户端对话导出). [Temporary Gemini highlights](TODO.md#gemini-临时高亮与-pdf-导出) stay in memory during reading and travel with the exported PDF. Reopening a chat does not require restoring marks. Verify in-app selection and placement separately from PDF rendering. Each workflow needs its own toggle and desktop acceptance. Use Mica for Web as a reference for formatting and as a fallback. Verify what each client actually exposes before choosing an integration method.

These priorities have no assigned release yet. The four-module v1.0 scope remains unchanged. [TODO.md](TODO.md) tracks the desktop work and additional migration checks. This roadmap retains the release sequence, local transfers and companion software lists.

## Product identity

Frozen unless the user explicitly changes it:

- product: **Mica for macOS**
- app display name: **Mica**
- repository: `YuukiAS/Mica-for-macOS`
- app bundle: `Mica.app`
- install path: `~/Applications/Mica.app`
- bundle identifier: `org.yuukias.mica.macos`
- LaunchAgent label: `org.yuukias.mica.macos`

The controlled migration replaces the standalone Ctrl Wheel, NoBadge and ClickMate product identities only after their corresponding Mica modules pass real-device regression.

## Ownership boundary

### This repository owns

- Swift source;
- Ctrl Wheel, Auto Quit and future Mica modules;
- settings UI and persisted Mica preferences;
- tests;
- app/LaunchAgent identity;
- build/install/update/uninstall/verify scripts;
- user-facing documentation;
- tags, release packaging and GitHub Releases.

### Local_Compute_Infrastructure owns

Only machine facts after migration:

- installed Mica version;
- actual install path;
- actual Accessibility/TCC state;
- login-start state;
- Mac mini validation evidence;
- recovery/uninstall notes;
- pointer back to this repository.

The validated old Ctrl Wheel product implementation is preserved in this repository under `legacy/ctrl-wheel/`. Local Compute retains only machine-specific facts about the still-running legacy deployment. New Mica product development happens here.

## Settings model

Mica remains a lightweight background app, but it has a minimal settings window.

Launch behavior:

- when started by the login LaunchAgent, Mica runs in background mode without opening a window;
- when the user manually opens `Mica.app`, Mica shows its settings window;
- no permanent menu-bar item is required for v1.0.

The settings window exposes one section per feature module.

Every module must have an independent toggle:

- **Ctrl Wheel**: on/off;
- **Auto Quit**: on/off;
- **NoBadge**: on/off;
- **ClickMate**: on/off;
- future modules: the same pattern.

ClickMate may additionally retain feature-level toggles for Finder Tools, Finder Cut and Screenshots because those capabilities require different setup and permissions.

Turning a module off should stop that module's observers/event handling without requiring a logout or separate daemon. Turning it on should activate the module in the existing Mica process.

Preferences should use Mica's own persistent user settings, such as `UserDefaults` under the Mica bundle identity. Machine-specific repositories must not become the source of truth for ordinary Mica feature preferences.

This settings model is intentionally small. Do not build a generic plugin manager, module marketplace, scripting UI or dynamic loader.

## Permissions model

Mica requests permissions only after explicit user intent. Login/background launch must not prompt for unrelated permissions.

The flow is:

1. the user enables a module or ClickMate sub-feature;
2. Mica checks only the permission/setup required by that feature;
3. if missing, the feature enters an Enabled — Setup required state;
4. Mica requests the permission or offers an Open System Settings action only from that user-initiated flow;
5. unrelated modules remain active;
6. background launch does not repeatedly nag.

Disabling a feature stops its behavior but does not try to revoke macOS TCC permission automatically.

Permission/setup mapping:

| Feature | Required setup |
| --- | --- |
| Ctrl Wheel | Accessibility / device-control |
| Auto Quit | Accessibility if reliable window observation requires it |
| NoBadge | Full Disk Access |
| ClickMate Finder Tools | embedded Finder Sync extension enabled + access to selected/monitored folders |
| ClickMate Finder Cut | Accessibility |
| ClickMate Screenshots / scrolling capture | Screen Recording |
| ClickMate broader disk access | folder authorization first; Full Disk Access only when validated diagnostics show a real need |

Accessibility is shared by the Mica app identity once granted, but every feature still respects its own toggle.

Full Disk Access is process-wide once granted. Mica must use it only in code paths that actually require it. Missing Full Disk Access must not break Ctrl Wheel, Auto Quit, or ClickMate capabilities that do not require it. Missing Screen Recording affects only screenshot features. Missing Finder extension setup affects only Finder integration.

Offline verification must never alter TCC state, enable extensions, open System Settings, or trigger permission prompts.

## v1.0 behavior

### Ctrl Wheel

Source of migration behavior:

`legacy/ctrl-wheel/`, imported from `YuukiAS/Local_Compute_Infrastructure/macos/ctrl-wheel/`

Targets:

- Microsoft Edge: `com.microsoft.edgemac`
- Adobe Acrobat Pro: `com.adobe.Acrobat.Pro`

Migration must preserve the already validated behavior, including:

- per-app wheel thresholds;
- cooldowns;
- gesture segmentation;
- inertia filtering;
- second foreground-app and Control-state checks before synthetic output;
- ordinary scrolling passthrough;
- horizontal/mixed-axis passthrough;
- zero behavior change in non-target apps.

The Ctrl Wheel module has its own settings toggle. Disabling Ctrl Wheel must restore ordinary scrolling behavior immediately.

Do not use migration as an excuse to redesign the validated Ctrl Wheel policy.

### Auto Quit

Auto Quit is no longer a hard-coded two-application feature. It manages a user-editable allowlist of apps.

A fresh install starts with an empty allowlist. Migration candidates are:

- Preview: `com.apple.Preview`
- Markdown Preview: `doc.md-preview`
- IINA: `com.colliderli.iina`

The user must be able to add or remove applications later without changing source code.

The Auto Quit settings section should provide:

- an Auto Quit on/off toggle;
- a visible list of currently allowed applications;
- add application;
- remove selected application.

Store targets by bundle identifier. Display the app name and icon when available, but do not use display names as identity.

Adding an app should use a normal macOS application picker / file chooser for `.app` bundles or another equally simple native picker. Read the selected bundle's identifier and persist it. Do not require the user to type bundle IDs manually for ordinary use.

Required semantics for every selected application:

1. A target PID must first be observed with at least one real window before it becomes armed.
2. Minimizing, hiding, changing Spaces, or losing focus must not cause a quit.
3. When the last real window disappears, wait about 600 ms.
4. Recheck the same PID.
5. If it still runs and still has zero real windows, request normal termination with `NSRunningApplication.terminate()`.
6. If a window returns during the delay, cancel the pending quit.
7. Clear state when the process exits or its PID changes.
8. Removing an app from the allowlist stops future Auto Quit handling for that app.
9. Disabling the Auto Quit module stops all Auto Quit monitoring without deleting the saved allowlist.

Do not use `kill`, `killall`, `kill -9`, or patch target applications.

### NoBadge

Migration sources:

- source repository: `YuukiAS/NoBadge`;
- validated deployed commit: `795f37f02bb6b05f4813bc0e86e3616f3a093ff1`;
- validated release: `v0.1.48-yuukias.1`;
- Mac mini deployment record: `YuukiAS/Local_Compute_Infrastructure/macos/nobadge/README.md`.

Preserve the validated Focus decoding, badge hide/restore policy, compatibility checks, restoration journal and recovery behavior before refactoring. The current Mac mini baseline is WeChat (`com.tencent.xinWeChat`) following Do Not Disturb.

Mica should migrate the NoBadge core behavior rather than reimplement private notification-preference mutation from scratch. Standalone NoBadge concerns such as Sparkle/self-update, purchase/license UI, review prompts, menu-bar lifecycle and its own Open at Login handling do not belong in Mica.

NoBadge has its own toggle. Turning it off must leave badges safely restored or recovery pending rather than stranding hidden state. Its settings should expose managed apps, selected Focus modes and permission/recovery status.

The NoBadge source is MIT licensed; copied or adapted code must preserve required attribution and license notices.

### ClickMate

Migration source:

- repository: YuukiAS/ClickMate;
- validated branch: fix/hide-dock-icon;
- validated Mac mini build: 1.3.7 build 17;
- validated commit: ad73e61570b4a2302a8207246b172fdbc958d038;
- validated release: v1.3.7-yuukias.4;
- Local Compute deployment record: macos/clickmate/README.md.

ClickMate is a Mica v1.0 module.

Preserve the currently validated behavior before redesign:

- Finder context-menu tools and menu customization;
- file creation/templates;
- copy-path commands;
- open-with/pinned-app actions;
- file utilities;
- archive editing;
- file tasks and progress/recovery behavior;
- Finder Cut, including the build-17 login-session event posting that preserves the UU/Karabiner path;
- optional screenshots and scrolling capture;
- existing settings import/export semantics where still applicable.

The Finder Sync extension remains an embedded extension target inside Mica because macOS owns that process boundary. When Finder Tools are disabled, the installed extension must expose no ClickMate actions and perform no user-facing Finder behavior.

The existing ClickMate background helper must not be copied mechanically. Because Mica itself is an always-running login-session process, Phase 1D should first fold the helper's global-shortcut, Finder Cut, permission-request and screenshot runtime into the Mica main process. Keep a separate helper only if a concrete lifecycle or entitlement constraint proves it necessary.

ClickMate permissions are feature-gated:

- enabling Finder Tools checks Finder extension + selected-folder setup;
- enabling Finder Cut checks/requests Accessibility;
- enabling Screenshots checks/requests Screen Recording;
- Full Disk Access is offered only when actual Finder diagnostics/use require it.

ClickMate source is MIT licensed. Preserve required attribution and license notices.

## Technical shape

ClickMate makes a real Xcode project and entitlements part of the product architecture. The earlier direct-swiftc preference no longer applies to the unified product.

The intended v1.0 shape is:

Mica.app main/background process + embedded Finder Sync extension + only the minimum additional helper target proven necessary + one settings surface + one release/install path.

The main Mica process should own, when technically appropriate:

- module toggles and lifecycle;
- Ctrl Wheel event tap;
- Auto Quit observers/state;
- NoBadge orchestration;
- ClickMate Finder Cut/global shortcut runtime;
- ClickMate screenshot runtime;
- settings and permission UX;
- shared logging and health state.

The Finder Sync extension remains an embedded extension process. macOS owns its lifecycle, so a toggle cannot turn it into ordinary main-process code.

Modules share the Mica identity but keep state, observers and failure paths separate. Auto Quit/NoBadge/File Tasks must not block Ctrl Wheel event handling. NoBadge recovery remains transactional. A permission failure degrades only the requesting feature.


## Explicitly out of scope

The exclusions below cover ownership of third-party products and machine policy. The post-v1.0 backlog covers download links and app-specific configuration for selected tools. Their underlying engines stay with the original applications.

- UU Remote / UU session / UUFlow / snug;
- Karabiner-Elements;
- BetterDisplay;
- AltTab;
- Sleight;
- qView / MacPacker / iTerm2 and other unrelated third-party apps;
- ncmdump and other on-demand CLIs;
- Edge update governance;
- local AI / agent services;
- Finder/network/storage/system-settings governance;
- plugin framework;
- dynamic modules;
- generic automation engine.

Third-party apps such as Preview, Markdown Preview and IINA may be Auto Quit targets; their source or configuration does not become part of Mica.


## Phase 0 — repository split and ownership freeze

Status: **DONE**

- public repository `YuukiAS/Mica-for-macOS` created;
- product name and product identity selected;
- repository README / AGENTS / ROADMAP bootstrap created;
- `YuukiAS/Mica-for-macOS` registered as the external product owner in Local Compute;
- duplicate transitional Auto Quit/Mica ROADMAP removed from Local Compute;
- validated Ctrl Wheel product source, tests and packaging snapshot imported into `legacy/ctrl-wheel/`;
- Local Compute reduced to current machine deployment facts;
- current legacy Ctrl Wheel deployment left running and not migrated;
- Auto Quit and the Mica NoBadge module are not implemented.

The next stage is Phase 1: build the unified Mica candidate from the preserved legacy baseline. License selection remains deferred until before the first public release unless the user chooses it earlier.

## Phase 1A0 — Pre-UI Core Foundation

Status: **DONE**

Completed without Xcode or real system integration:

- root Swift package and command-line test suite;
- four-module and ClickMate feature desired-state/runtime-state model;
- on-demand permission/setup requirement and readiness model;
- versioned `MicaPreferences` with safe defaults and memory/file stores;
- Ctrl Wheel policy migration with legacy thresholds, cooldowns, gesture/inertia handling, passthrough and second-confirmation contract;
- complete Auto Quit allowlist/PID/window/recheck/termination-request state machine;
- frozen NoBadgeCore baseline from commit `795f37f02bb6b05f4813bc0e86e3616f3a093ff1`;
- frozen ClickMate backend subset from commit `ad73e61570b4a2302a8207246b172fdbc958d038`;
- `docs/CORE_CONTRACT.md` for later UI/platform adapters;
- `scripts/verify-core.sh` offline verification entry point.

Deferred at the end of Phase 1A0 (see the backend update below):

- Xcode project;
- `Mica.app` target;
- Finder Sync extension target;
- entitlements and App Group;
- SwiftUI/AppKit settings UI and visual design;
- actual TCC permission checks/requests and System Settings links;
- LaunchAgent, installer, app bundle and real deployment;
- real Finder, screenshot, application, badge and event-tap adapters;
- real-device regression.

This milestone covered the core prerequisites and frozen migration baselines only.

## Backend integration before the app shell

[Backend scope](docs/BACKEND.md) / [Integration, tests and remaining host checks](docs/BACKEND_ACCEPTANCE.md)

The SwiftPM product MicaBackend owns the four adapters, settings lifecycle and Finder communication. MicaCore remains independent of the platform. Use the serial verification command in the integration guide. The app, signed extension, UI, actual permissions and live regression are separate milestones.

## Phase 1A — unified shell, settings and permission UX

Phase 1A is in progress. The Xcode project connects the four modules to a single settings host and embeds Finder Sync. See [candidate checks](docs/APP_ACCEPTANCE.md), the [native brief](docs/APP.md) and the [review protocol](docs/APP_REVIEW.md). Phase 2 covers deployment and real permissions.

Goal: establish the real Mica application architecture before feature migration.

Work:

1. create the Mica Xcode project;
2. create the main/background app target using org.yuukias.mica.macos;
3. add the minimal settings window;
4. implement the compile-time four-module registry;
5. implement persisted top-level toggles and setup-required runtime states;
6. implement user-initiated permission/setup flows;
7. ensure login launch never opens settings or permission prompts;
8. build and embed Finder Sync with the Mica App Group and target-specific entitlements, then verify it in isolation;
9. establish test seams for permissions and module lifecycle;
10. do not migrate or replace any deployed legacy app yet.

Acceptance:

- all four modules appear with independent toggles;
- ClickMate can expose feature-level Finder Tools / Finder Cut / Screenshots controls;
- toggles can represent disabled / active / setup-required / degraded states;
- no permission prompt occurs on background launch;
- missing permission affects only the relevant feature;
- Mica builds without changing current deployments.

## Phase 1B — Ctrl Wheel + Auto Quit

Status: **SwiftPM adapter implemented. Signed host and live regression pending.**

Goal: migrate the small modules first.

Work:

1. migrate Ctrl Wheel from legacy/ctrl-wheel with behavior unchanged;
2. implement Auto Quit and editable allowlist;
3. wire both to the unified lifecycle and permission UX;
4. keep tests independent of real user apps/TCC.

Acceptance:

- original Ctrl Wheel policy tests pass;
- Ctrl Wheel toggle changes behavior immediately;
- Auto Quit tests cover arming, minimized/multi-window safety, delayed cancel/quit, PID lifecycle and allowlist persistence;
- current deployed Ctrl Wheel remains untouched.

## Phase 1C — NoBadge migration

Status: **SwiftPM adapter implemented. Signed host and live regression pending.**

Goal: migrate NoBadge core/recovery without standalone-product baggage.

Work:

1. import the validated NoBadge baseline;
2. preserve Focus decoding, compatibility, hide/restore and journal tests;
3. integrate NoBadge settings/toggle;
4. gate Full Disk Access setup behind explicit NoBadge enable/setup;
5. remove standalone update/licensing/review/login/menu-bar concerns.

Acceptance:

- NoBadge core/recovery tests pass;
- WeChat + Do Not Disturb baseline is represented;
- disabling NoBadge restores safely or preserves pending recovery;
- missing Full Disk Access affects only NoBadge;
- standalone NoBadge remains untouched.

## Phase 1D — ClickMate migration

Status: **SwiftPM adapter implemented. Signed host and live regression pending.**

Goal: migrate validated ClickMate into Mica while reducing redundant app/helper infrastructure.

Work:

1. freeze/import the validated build-17 baseline from commit ad73e61570b4a2302a8207246b172fdbc958d038;
2. preserve the existing regression suite as migration evidence;
3. migrate ClickMate core/preferences to Mica-owned identities;
4. migrate the Finder Sync extension into the Mica Xcode project;
5. migrate folder authorization/bookmarks/App Group communication;
6. first attempt to fold ClickMateHelper runtime into the Mica main process;
7. retain a separate helper only for a documented technical requirement;
8. preserve Finder Cut build-17 login-session event posting unchanged;
9. migrate optional screenshot/scrolling-capture features;
10. migrate ClickMate settings sections under the Mica ClickMate module;
11. gate Finder Extension, Accessibility, Screen Recording and broader disk access by explicit feature enable/setup;
12. preserve MIT notices.

Acceptance:

- preserved ClickMate migration tests pass;
- Finder menus are absent/inert when Finder Tools are disabled;
- Finder Cut asks for Accessibility only when Finder Cut is enabled;
- screenshots ask for Screen Recording only when screenshot functionality is enabled;
- Finder extension setup is requested only when Finder Tools are enabled;
- directory access is requested only for configured folders;
- Full Disk Access is not requested merely because ClickMate exists;
- build-17 Finder Cut behavior remains covered;
- standalone ClickMate remains untouched.

## Phase 2 — controlled Mac mini migration

Goal: replace the deployed Ctrl Wheel, standalone NoBadge and standalone ClickMate only after the complete four-module Mica candidate is verified.

Include the [additional settings and migration checks](TODO.md#四个首发模块的补充验收) when verifying each module.

Sequence:

1. build and verify the Phase 1 candidate;
2. install `~/Applications/Mica.app`;
3. stop the old Ctrl Wheel LaunchAgent;
4. start Mica;
5. if macOS requires it, user authorizes the fixed Mica app for Accessibility;
6. regress Ctrl Wheel first;
7. validate module toggles;
8. validate Auto Quit with Preview, Markdown Preview and IINA;
9. validate add/remove application behavior;
10. authorize Full Disk Access only when enabling NoBadge;
11. validate NoBadge with WeChat + Do Not Disturb, including restoration/recovery;
12. enable ClickMate and complete only the Finder/permission setup required by the ClickMate features actually enabled;
13. validate ClickMate Finder menu and Finder Cut baseline;
14. validate screenshot behavior only if the screenshot feature is enabled;
15. retire each standalone component only after its Mica replacement passes.

Ctrl Wheel real-device checks:

- Edge zoom in/out;
- Acrobat zoom in/out;
- ordinary wheel behavior;
- immediate ordinary scrolling after Control release;
- no change in non-target apps;
- toggle off restores ordinary behavior;
- toggle on restores Ctrl Wheel behavior.

Auto Quit real-device checks:

- Preview, Markdown Preview and IINA remain running while a real window exists;
- minimizing the last window does not quit;
- closing one of multiple windows does not quit;
- closing the last real window triggers normal termination after the recheck;
- recreating a window during the delay cancels termination;
- relaunch attaches correctly;
- non-target/unlisted apps are unchanged;
- removing a listed app disables Auto Quit for that app;
- adding an app enables Auto Quit without a code change;
- toggling Auto Quit off stops handling but keeps the list;
- toggling Auto Quit on resumes handling.

NoBadge real-device checks must confirm that Do Not Disturb hides the WeChat Dock badge, Focus off restores the previous state, disabling the module does not strand hidden state, relaunch recovers pending state, unrelated badges remain unchanged, and missing Full Disk Access does not break the other modules.

ClickMate real-device checks must at minimum preserve the current Mac mini validated behavior:

- Finder context-menu configuration;
- copy-path command;
- Finder Cut by context menu and keyboard;
- Windows/UU Ctrl+X → Ctrl+V path;
- Finder extension setup/status;
- [batch folder setup and coverage](TODO.md#finder-新建文件与拷贝路径的目录覆盖) for file creation and copying paths beyond Downloads, including nested and external work folders;
- feature toggles and permission-on-demand behavior.

If screenshot capability remains disabled, Screen Recording is not part of the migration requirement.

Migration failure restores the legacy component that failed. Never intentionally leave old and new implementations handling the same behavior simultaneously.

## Phase 3 — v1.0 release

After Phase 2 passes:

1. freeze v1.0 source and docs;
2. run full verification;
3. package `Mica.app`;
4. produce SHA-256;
5. select/add the public repository license if still pending;
6. tag `v1.0.0`;
7. publish GitHub Release **Mica for macOS v1.0.0**;
8. update Local Compute with only the final Mac mini deployment facts;
9. update Local Compute with the retired legacy deployment and final recovery facts.

## After v1.0

Mica is allowed to grow by adding small first-party modules, but each new module must:

- solve a real macOS interaction problem;
- be maintained in this repository;
- naturally share the login-session background lifecycle;
- expose its own enable/disable toggle;
- keep its state and failure path separate from other modules;
- fit the AppKit / Accessibility / event-tap model or have a similarly lightweight local implementation;
- materially reduce deployment, permission or maintenance overhead by living in Mica.

Add modules explicitly in source. Do not prebuild a general plugin framework for hypothetical features.

### Backlog — Private local transfers (2026-12-17)

- [ ] Send selected items from Finder and the macOS Share menu. Receive in the background, with a configurable destination, progress and cancellation. Plan a single Finder send action shared with the transfer module. Keep it independent of ClickMate’s file tools. Disabling transfers removes the send action and stops discovery and reception. Keep the four v1.0 modules and current development phase unchanged.
- [ ] Coordinate with [Mica for Windows](https://github.com/YuukiAS/Mica-for-Windows/blob/main/TODO.md). Support LAN file transfers with LocalSend interoperability as a goal. Test both directions with an official LocalSend client against the [LocalSend protocol](https://github.com/localsend/protocol) and record versions, supported item types and limitations separately. Transfers start with an explicit send action. Cross-device clipboard integration is out of scope. Use [NekoDrop](https://github.com/zheznanohana/nekodrop) as a reference for native sharing on Windows. Verify direct Mica-to-Mica transfers on machines with neither third-party client installed. Keep any compatibility trade-offs explicit.
- [ ] After initial setup, send directly from Photos, Files or a browser via the system share sheet → Mica → device. Evaluate lightweight Mica for iOS/iPadOS and Android clients. Select the destination inside the iOS Share Extension and support single and multiple Android shares. Return to the source app without opening the main app or reselecting files. Test consecutive shares and large uploads after switching apps. Assess background reception separately.
- [ ] Default to encrypted LAN-only transfers without cloud accounts or relays. Verify the peer before sending names, previews or content. Allow automatic receipt only for explicitly trusted devices, support revocation and omit sensitive filenames and contents from logs.
- [ ] With internet access disconnected, test both directions between Mac and Windows, Android, iPhone and iPad. Cover text, links, original photos, video, multiple items, arbitrary file types and desktop folders. Compare names, counts and checksums. Test interrupted transfers, duplicate device names and unpaired peers.

### Backlog — 配套软件（2026-12-17）

配套软件集中在一个设置页。四个首发模块和后续局域网互传由 Mica 自身提供。独立版 Ctrl Wheel、NoBadge、ClickMate 按既定迁移方案保留至验收通过，配套页省去这三项下载。配套页只列下方指定的工具，所有推荐均为可选项。

- [ ] **五款工具提供下载入口和配置支持。** 未安装时说明用途并链接官方发布页，检测到安装后显示该应用可用的配置项。优先使用原应用提供的设置界面或官方接口，按实际安装版本核对支持范围。具体配置由用户选择。

| 工具与官方入口 | 配置范围 |
| --- | --- |
| [Karabiner-Elements](https://karabiner-elements.pqrs.org/) | 通过[官方命令行](https://karabiner-elements.pqrs.org/docs/manual/misc/command-line-interface/)识别当前配置和键盘，提供[原应用配置导入导出说明](https://karabiner-elements.pqrs.org/docs/manual/operation/export/)。区分内置键盘、Mac 布局和 Windows 布局外接键盘，保留现有规则顺序。 |
| [BetterDisplay](https://github.com/waydabber/BetterDisplay) | 按实际显示器核对 HiDPI、分辨率、刷新率、DDC/CI 亮度、步长和亮度键，提供[原应用设置入口说明](https://github.com/waydabber/BetterDisplay/wiki/Export-and-import-app-settings)。 |
| [iTerm2](https://iterm2.com/downloads.html) | 选中即复制、允许终端程序写入剪贴板、仅在备用屏幕报告鼠标事件。 |
| [AltTab](https://alt-tab.app/) | 正反向切换窗口的快捷键和应用排除名单。 |
| [Sleight](https://github.com/kamenlevi/Sleight/releases) | 触控板手势和对应动作。 |

- [ ] **三款工具仅推荐下载。** 只展示用途和官方下载链接，点击后由用户在官网自行下载。此处省去安装检测、配置和文件关联。IINA 仍可由用户加入自动退出名单。ClickMate 的 Finder 归档操作独立于 MacPacker。

| 用途 | 官方下载 |
| --- | --- |
| 视频播放 | [IINA](https://iina.io/) |
| 图片浏览 | [qView](https://interversehq.com/qview/download/) |
| 浏览嵌套压缩包、单独提取文件 | [MacPacker](https://github.com/MacPacker/MacPacker/releases) |

参考 Local Compute 的 [软件清单](https://github.com/YuukiAS/Local_Compute_Infrastructure/blob/main/macos/SOFTWARE.md)、[键盘记录](https://github.com/YuukiAS/Local_Compute_Infrastructure/blob/main/macos/karabiner/CURRENT_STATE.md)、[显示记录](https://github.com/YuukiAS/Local_Compute_Infrastructure/blob/main/macos/betterdisplay/README.md)和 [iTerm2 设置](https://github.com/YuukiAS/Local_Compute_Infrastructure/blob/main/macos/iterm/README.md)。
