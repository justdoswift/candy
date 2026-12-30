# Candy

Sweetest 的专用桌面客户端（macOS）。原生 UI 用 [zrowui](https://ui.zrow.dev/)（Blood），
界面风格参考 [vercel-labs/tui](https://github.com/vercel-labs/tui)：整屏按状态重绘、
等宽字符网格、键盘优先、只重画变了的格子。

- 后端是 `sweetest serve --stdio` 子进程（JSONL over stdio），客户端只负责界面与会话浏览。
- 没有远程、工作流归档、拆分 pane、真实终端；输出是类终端的只读文本流。
- 计划见 [docs/PLAN.md](docs/PLAN.md)。
