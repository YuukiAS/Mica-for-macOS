# ClickMate build 17 后端来源

基线为 [YuukiAS/ClickMate 1.3.7 build 17](https://github.com/YuukiAS/ClickMate/tree/ad73e61570b4a2302a8207246b172fdbc958d038)，分支 `fix/hide-dock-icon`，发行版 `v1.3.7-yuukias.4`。代码使用 [ClickMate Contributors 的 MIT 许可](../legacy/clickmate-core/LICENSE)。分发时保留该许可和 [NoBadge 许可](../legacy/nobadge-core/LICENSE)。

SwiftPM 直接把 `legacy/clickmate-core/Sources/ClickMateCoreBaseline` 编入 MicaBackend，因原类型只在模块内可见。冻结包仍独立验证。未修改原始清单、源码、编译支持文件或测试。

| 上游相对路径 | 产品接入点和调整 |
| --- | --- |
| Shared/ClickMateCore/QuickFeatures.swift | Backend、Cut、Capture 使用冻结快捷键、剪切会话、标记与登录会话投递策略 |
| Shared/ClickMateCore/{MenuCommand,FinderCommandToken,PathFormatter,FileTemplate,FileCreator}.swift | FinderLink 和 Files 直接使用冻结枚举、路径、模板校验与排重创建 |
| Shared/ClickMateCore/{FileCompressor,FileHasher,ZipArchiveEditor}.swift | Build17 同名源，Files 在后台调用压缩、流式摘要、ZIP/JAR 读写与原位替换。压缩沿用系统 zip/unzip 固定参数 |
| Shared/ClickMateCore/{FileActions,DirectoryAccess}.swift | Build17 保留批处理、冲突处理、撤销凭据、元数据和文件错误分类。剪贴板和打开应用移到可注入的 FinderEffects |
| Shared/ClickMateCore/FinderMenuContext.swift | 移除本地化依赖，FinderLink 返回标题键和参数。保留空白处丢弃旧选择和执行前复核 |
| Shared/ClickMateCore/{ClickMatePreferences,AppLauncher}.swift、ClickMateFinderExtension/FinderSync.swift | 复用菜单配置快照、按目录更新监控、宿主复核的设计。Mica 自有设置与通信格式，只监控经书签解析的授权目录，固定应用用 bundle ID |
| ClickMate/Services/{LongScreenshot,GlobalHotKeyRegistrar}.swift | Build17 的拼接和 Carbon 快捷键实现，由 Capture 管理生命周期。宿主提供选区与滚动后稳定帧的触发时机 |
| ClickMate/Services/FinderCutController.swift | Cut 将主线程事件处理、AX 文本输入保护与合成事件投递同等待逻辑分离。每次粘贴重新检查 changeCount，省去常驻剪贴板轮询 |
| ClickMate/Services/FileTaskCenter.swift | Files 提供带 ID 的进度、取消、失败项和撤销。沿用原批处理与恢复检查，不带入窗口、HUD 或独立 Helper |

## Phase 1A 宿主

MicaFinder 目标使用接收端、目录解析、菜单数据和 MicaCore。菜单标题从共享字典取得，提交时复核目录、选择和配置版本。宿主在同一进程里执行文件任务和剪切，保留移动撤销及带备份的 UTF-8 归档条目替换。设置窗口可配置一级菜单、隐藏命令、固定应用、自定义模板和快捷键。

截图支持拖选、逐帧追加、预览、取消与确认输出。桌面写入后若剪贴板失败，界面保留已保存文件的位置。偏好导入导出、截图标注、二进制条目编辑和独立更新界面未接入。Finder 实际挂载、分发签名和登录会话事件仍需实机回归。详见[候选版验收记录](APP_ACCEPTANCE.md)。
