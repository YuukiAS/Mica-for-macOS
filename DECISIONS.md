# Mica for macOS 决策记录（`DECISIONS.md`）

本文件登记 `Mica-for-macOS` 的长期用户决定；当前进度与临时事项放在 `STATE.md`、`TODO.md` 或交接文档。

| 编号 | 日期 | 定案 | 来源 |
| --- | --- | --- | --- |
| D-MICA-MAC-001 | 2026-12-27 | Mica 家族（macOS、Windows、Web 三仓）因涉及多台机器，由 Longleaf 上一个 Codex Astra Ultra 线程统筹（拆任务、维护 `STATE.md`、审各端 PR），Longleaf 除统筹外也施工与平台无关的部分（共享核心、令牌导出脚本、无界面测试，`node_modules` 与构建缓存放 scratch；与本机线程按任务文件写明的目录划分归属，不改同一处）；macOS 端施工由 Mac mini 本机 Codex 线程按任务执行（内置盘 256 GB，工作树与构建缓存放外置盘），Windows 端在 CUHK Workstation（64 GB 内存）。改动只走 PR，不直推 `main`；Claude 只经 GitHub 只读检查与复审，不向仓库派活。 | AIC D6 |
| D-MICA-MAC-002 | 2026-12-27 | Mica 三端共享语义令牌（强调 `#075FC6`、主文本 `#172435`、圆角 `12`），各端保留原生底色与材质（macOS 保持 `#F5F5F7` 原生窗口底色与系统材质）。 | AIC D6 |
| D-MICA-MAC-003 | 2026-12-27 | 不付费，Apple 签名与调试只用免费 Personal Team。现阶段付费与模型选择不管，先把前后端搭起来调通。 | AIC D6 |
| D-MICA-MAC-004 | 2026-12-27 | Mica 局域网互传由 macOS 用 Swift、Windows 用 C# 各自实现 LocalSend 协议并互通。 | AIC D6 |
| D-MICA-MAC-005 | 2026-12-27 | 生产代码不引入 GPL、AGPL 与非商用许可（`libgit2` 链接例外与 MPL 可用）。 | AIC D6 |
| D-MICA-MAC-006 | 2026-12-27 | 本机运行与不阻塞规则：每次连续运行约 5 小时后暂停并写交接，期间不中途停下请示；遇问题记入 `STATE.md`“等用户定”，需要用户本人的事（导入凭据、真实登录、真机安装与签名信任、拍板）一律不阻塞并记入 `STATE.md`“用户统一处理”清单，跳过继续做其余；本机 Codex 不停也不等 Longleaf，依赖未就绪按统筹先定的接口契约用 mock 继续，只在任务边界 `git fetch` 拉取，队列空了按 `ROADMAP`/`TODO` 自取下一项并写任务文件；全程盯内存与硬盘，每轮汇报各盘用量增量，Mac mini 内置盘低于阈值立即停止写入。 | AIC D6 |
| D-MICA-MAC-007 | 2026-12-27 | 凭据边界与“用户在场项”：2FA seed、密码、Token 等凭据一律只在用户本机由用户本人导入，不进 Git、任务文件、`STATE.md`、日志或 Longleaf；需要真实登录或真凭据的测试标为“用户在场项”，由对应本机线程在用户在场时执行，Longleaf 统筹线程只用假凭据和模拟接口。 | AIC D6 |

来源：AIC（`AI_Instruction_Configuration/global/HARD_RULES.md`）D6。
