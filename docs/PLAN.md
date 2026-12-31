# Candy 计划

Sweetest / kiwi 专用客户端：原生 macOS 桌面 app，SwiftUI 实现（0.0.4 起替代 Blood + zrowui 方案）。

## 取舍

保留：项目 → 会话边栏、单画布对话流（用户卡片/助手正文/工具行/嵌套工具行/工具输出/错误/轮次摘要）、流式输出、
停止本轮、上下文与速度指示、模型选择、信息弹层（版本与 Agent）、设置窗、项目列表持久化。

去掉：Blood/zrowui 依赖与 zrowui 技能目录、远程/配对/Web、工作流归档、拆分 pane、终端仿真/PTY。

## 架构

- 客户端：SwiftPM 工程，`CandyKit`（核心逻辑）+ `Candy`（SwiftUI 可执行）。
- 后端：spawn `kiwi serve --stdio` 子进程；`KiwiClient` 在后台线程做 JSONL 读写与超时/取消，
  `EventReducer` 把事件归约为 `AppState.lines`，`AppStore` 在 `@MainActor` 上发布状态。
- 协议事件：`text.delta` / `tool.start` / `tool.end` / `turn.end` / `run.end` / `error` / `ready`；
  请求：`session.list` / `session.new` / `session.load` / `session.send` / `workspace` / `models`。

## 界面

- 216pt 可折叠侧栏 + 主面板（内容限宽 840 居中，距上/右/下统一 8pt）；界面字体系统无衬线，输出区等宽。
- 顶部红绿灯、侧栏开关/添加项目、面板标题同在 16pt 中心线；侧栏项目可展开/折叠，会话缩进在项目下；
  会话可闲置（侧栏底部折叠区）或归档（设置 › 归档）；设置页分模型/归档/关于三页。
- 输入框：白色圆角卡片、多行输入、底部工具行（运行态圆点、信息、模型、上下文圆环与速度、发送/停止）。
- 键盘：Enter 发送、Shift+Enter 换行、Esc 停止、⌘N 新会话。

## 里程碑

| # | 内容 | 状态 |
|---|---|---|
| 1 | 核心层 CandyKit：协议、事件归约、状态、子进程、项目存储 | 完成（10 项单测） |
| 2 | SwiftUI 界面：侧栏、对话流、输入框、菜单、设置 | 完成 |
| 3 | 打包脚本：SwiftPM 构建、内置 kiwi、Info.plist、签名/公证/DMG | 完成 |
| 4 | 真实 kiwi 冒烟与界面验证 | 进行中 |
