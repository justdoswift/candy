# Candy

Sweetest / kiwi 的专用 macOS 桌面客户端，SwiftUI 实现。代码在 `Sources/`。

- `swift build` 编译，`swift test` 跑测试，`swift run Candy` 开窗口（开发用）。
- 核心逻辑在 `Sources/CandyKit`（模型、协议、事件归约、状态、kiwi 子进程、项目存储），界面在 `Sources/Candy`（SwiftUI 视图）。
- 状态集中在 `AppStore`（`@MainActor ObservableObject`）；主线程不阻塞，子进程读写都在后台线程。
- 后端是 `kiwi serve --stdio` 子进程（JSONL over stdio）；按 `KIWI_BIN` → 内置 `Contents/Resources/bin/kiwi` → PATH 查找。
- 打包：`bash scripts/build-app.sh` → `build/Candy.app`。
- 测试一律写到临时目录，不能碰真实用户数据。

## 版本与发布

- 版本号只有一个来源：`Sources/Candy/ComposerView.swift` 的 `CandyVersion.version`。发版时加一，并在 `CHANGELOG.md` 顶部加同名 `## x.y.z` 小节；每条一行 `-`，只写用户能感知的变化。版本号只从 main 上已推送的最大版本号往后加。
- 内置运行时取 `../kiwi/build/kiwi`：先按 kiwi 的 AGENTS.md 升 kiwi 版本并 `blood build kiwi.main -o build/kiwi`，再打包 Candy。
- 提交 `Release x.y.z：…` 推 main 后：`CANDY_NOTARIZE=1 CANDY_ZIP=1 bash scripts/build-app.sh`；核对公证 Accepted、staple、`spctl --assess --type execute build/Candy.app` 为 accepted、`Contents/Resources/bin/.kiwi-version` 等于新 kiwi 版本。
- 发布到 GitHub Releases：`gh release create vx.y.z build/Candy-x.y.z.zip -R justdoswift/candy --title 'Candy x.y.z' --notes-file <当前 CHANGELOG 小节> --latest`（`gh` 在 `~/.local/bin`）。资产只上传 zip。
- 发布后由用户在 app 内点「检查更新」更新，不本地覆盖安装。
