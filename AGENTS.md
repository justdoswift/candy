# Candy

Sweetest 的专用桌面客户端（Blood + zrowui）。代码在 `app/`。

- `blood run app` 开窗口，`blood check` 检查类型，`blood test` 跑测试。
- 状态走消息：`view` 描述界面，`update` 改状态。
- 指南在 `.agents/skills`，先看 `zrowui`，动手前读对应的那份；`llms.txt` 是地图。
- 主线程不得等待。文件、网络、进程走 lane，见 `zrowui-lane`。
- 没有窗口也能看结果：测试用 `AppSession` 按按钮并存 `.shots/app.png`，见 `zrowui-ui-testing`。
- 后端是 sweetest 的 `serve --stdio` 子进程（JSONL over stdio），计划见 `docs/PLAN.md`。
- 测试一律写到临时目录，不能碰真实用户数据。
