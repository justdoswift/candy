# Candy

Sweetest / kiwi 的专用 macOS 桌面客户端，SwiftUI 实现。代码在 `Sources/`。

- `swift build` 编译，`swift test` 跑测试，`swift run Candy` 开窗口（开发用）。
- 核心逻辑在 `Sources/CandyKit`（模型、协议、事件归约、状态、kiwi 子进程、项目存储），界面在 `Sources/Candy`（SwiftUI 视图）。
- 状态集中在 `AppStore`（`@MainActor ObservableObject`）；主线程不阻塞，子进程读写都在后台线程。
- 后端是 `kiwi serve --stdio` 子进程（JSONL over stdio）；按 `KIWI_BIN` → 内置 `Contents/Resources/bin/kiwi` → PATH 查找。
- 打包：`bash scripts/build-app.sh` → `build/Candy.app`。
- 测试一律写到临时目录，不能碰真实用户数据。
