# Candy 计划

Sweetest 专用客户端：原生 macOS 桌面 app，zrowui（Blood）绘制，TUI 风格（vercel-labs/tui 参考）。

## 取舍

保留：文件夹 → 会话边栏、单画布对话流（用户行/助手正文/工具行/工具输出/错误）、流式输出、
停止本轮、轮次/耗时/用量一行摘要、同色等宽工具输出、设置（模型/Base URL/Key/cwd/max-turns/时间预算/主题）、
会话 JSONL 与 trace 共用。

去掉：远程/配对/Web、工作流归档、拆分 pane、终端仿真/PTY、notch 用量、Tailscale、权限页、i18n 大框架。

## 架构

- 客户端：本仓库，zrowui 包，spawn `sweetest serve --stdio` 子进程；管道读取放到 zrowui Lane 后台线程，
  事件转成 Msg 驱动 update/view，主线程不碰 LLM/bash/QuickJS。
- sweetest 侧：agent.blood 改为向事件 sink 发结构化事件，CLI 行为不变；新增 `sweetest serve --stdio`，
  stdin 收请求、stdout 只走协议事件。
- 协议事件：turn.start / text.delta / tool.start / tool.end / turn.end / error / state / session.list
  请求：session.new、session.list、session.load、session.send、run.cancel、config.set

## 界面

- 220pt 可折叠侧栏 + 全高滚动输出区 + 两行输入框；界面字体跟随系统，输出区等宽
  （JetBrains Mono，中文回退 PingFang SC），按字符列对齐，可选中可复制可滚轮。
- 用户 `❯ 你的话`；助手正文等宽流式，末尾方块光标；工具行 `● bash(npm test)  12.3s ✓` 可展开缩进输出，
  超过约 20 行显示 `… +N 行（点击展开）`；diff 绿/红 +/−；轮次尾 `── 14s · 3 turns · 12.4k tokens ──`。
- 虚拟滚动只渲染可视区。
- 键盘：Enter 发送、Shift+Enter 换行、Esc 停止、Cmd+K 命令面板、↑/↓ 历史、PgUp/PgDn、Cmd+C 复制、
  Cmd+B 折叠侧栏、Cmd+N 新会话。

## 里程碑

| # | 内容 | 验证 |
|---|---|---|
| 0 | zrowui 探针：counter + 多行文本输入 + 中文/等宽字体 + 复制粘贴 + Lane 读子进程输出 | 离屏 AppSession 出图 + 一次真实子进程回显 |
| 1 | sweetest 加事件 sink + serve --stdio；CLI 输出不变 | blood test 全过；协议冒烟；FHT 对照不改结果 |
| 2 | 客户端骨架：spawn 子进程、单会话发送、流式正文与工具行、停止、侧栏会话列表/新建/继续 | AppSession 假事件流读屏断言；真实跑一次 agent 任务 |
| 3 | 类终端输出打磨：虚拟滚动、工具行折叠、截断提示、diff 着色、命令面板、快捷键、浅/深主题 | 离屏截图审查；长输出滚动帧时间 |
| 4 | 设置与状态：模型/URL/Key/cwd/max-turns/时间预算、窗口尺寸与会话恢复 | 临时 SWEETEST_HOME 测试 |
| 5 | 打包发布：Sweetest.app/Candy.app、图标、签名+公证+staple、DMG、自更新 | spctl 通过；app 内更新 |
| 6 | 回归与隔离：测试全在临时目录；真实数据目录无变化；FHT 同口径记录 | 前后比对 |

## 待定（用户未反对即按默认）

1. UI 框架 zrowui（Blood）。
2. app spawn `sweetest serve` 子进程。
3. 不做文件抽屉、成本统计页（只留一行用量摘要）。
4. 先 macOS arm64 正式签名分发。

## 进度

- [x] 里程碑 0：zrowui 0.3.0 探针可编译、离屏渲染出 `.shots/app.png`，测试 1/1 通过。
- [x] 里程碑 1：sweetest `run_agent_ex_sink` 事件 sink + `serve --stdio`（ping/session.new/session.list/session.send 冒烟通过）；CLI 输出不变，`blood test` 36/36。
- [ ] 里程碑 2：客户端骨架（下一步）。
- [x] 里程碑 2（骨架）：zrowui 客户端 `app/main.blood` —— 侧栏会话列表/新建/打开、单画布等宽输出流（用户行/助手正文/工具行/工具输出/用量行）、底部输入框（Enter 发送、Shift+Enter 换行、Esc 停止）、Lane 工作线程持有 `sweetest serve --stdio` 子进程做阻塞读写与超时轮询；`blood check` 通过，3 项无窗口测试通过（事件解析/会话解析/视图渲染）。
- [x] 深度打磨（oil-ui-pro，3 轮独立评审）：7/10 → 8/10 → 9/10，无阻断缺陷。会话标题、中文状态/错误归因与下一步、空状态引导与直接输入即开会话、行级 marker+content 两列（折行悬挂缩进）、三层明度分级、920 居中内容列、运行态主按钮切「停止」、用量行中文化。过程证据在 `.oil-ui/candy-polish/shots/`（本地忽略）。
- [x] 0.0.1 集成：sweetest 作为 git submodule（`sweetest/`，e41c74f）内置为 `Candy.app/Contents/Resources/bin/sweetest`；`scripts/build-app.sh` 组装 `Candy.app`（0.0.1，ad-hoc 签名）并写入 `.sweetest-version`；客户端运行时按 `SWEETEST_BIN` → 内置 → PATH 查找；内置 sweetest `serve --stdio` 冒烟通过。正式签名/公证/DMG/自更新待做。
