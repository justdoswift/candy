# Candy

Sweetest / kiwi 的专用 macOS 桌面客户端，版本 **0.0.54**（以 `CandyVersion.version` 为准）。原生 SwiftUI 界面：
左侧项目与会话边栏，右侧单画布等宽输出流与 Sweet 风格输入框。

## 集成 kiwi

- 后端是 `kiwi serve --stdio` 子进程（JSONL over stdio）：请求 `session.list` / `session.new` /
  `session.load` / `session.send` / `workspace` / `models`，事件 `text.delta` / `tool.start` /
  `tool.end` / `turn.end` / `run.end` / `error`。
- 客户端按 `KIWI_BIN` → 内置 `Contents/Resources/bin/kiwi` → PATH 上的 `kiwi` 顺序查找。
- `KIWI_BASE_URL` / `KIWI_API_KEY` / `KIWI_MODEL` 传给内置 kiwi。

## 构建

```sh
swift build                 # 调试构建
swift test                  # 核心逻辑单元测试
bash scripts/build-app.sh   # -> build/Candy.app (0.0.54)，内置 kiwi
.build/debug/Candy --snapshot .shots/app.png   # 离屏渲染界面截图（假数据，不开窗）
```

`scripts/build-app.sh` 环境变量：

- `KIWI_BIN_SOURCE`：要内置的 kiwi 可执行文件；默认 `../kiwi/build/kiwi`，其次 `$PATH` 上的 `kiwi`。
- `CANDY_SKIP_SIGN=1`：跳过 ad-hoc 签名。
- `CANDY_SIGN_IDENTITY`：设置后用 Developer ID 签名（hardened runtime + timestamp）。
- `CANDY_NOTARIZE=1`：签名后提交 notarytool（keychain profile `justwrite-notary`）并 staple。
- `CANDY_DMG=1`：额外生成 `build/Candy-<version>.dmg`（同样签名、公证、staple）。

## 功能

- 左侧边栏：顶部红绿灯同排的侧栏开关与添加项目；项目列表可展开/折叠（悬停显示新建会话、移除），会话缩进显示在所属项目下；
  会话悬停可置为闲置或归档；底部有闲置折叠区（点击恢复）；底部刷新、设置、运行中停止。
- 右侧面板：标题行、等宽对话流（用户卡片、助手正文、工具调用行、嵌套工具行、工具输出、错误与下一步提示、轮次摘要）、
  底部白色圆角输入框（Enter 发送、Shift+Enter 换行、Esc 停止、⌘N 新会话）。
- 输入框工具行：运行态呼吸圆点、信息弹层（版本与 Agent）、模型选择菜单、上下文圆环与速度图标、发送/停止圆按钮。
- 设置页：左侧分页——模型（选择与上下文窗口）、归档（恢复或删除已归档会话）、关于（版本、Agent、模型、工作目录）。
- 色板为中性暖灰（面板 #F7F5F0、侧栏 #FAF9F6），界面字体系统无衬线，输出流等宽。

## 目录

```
Sources/CandyKit/   核心：Model / Protocol / TextUtil / EventReducer / AppState / AppStore / KiwiClient
Sources/Candy/      SwiftUI：CandyApp / RootView / SidebarView / MainPanel / TranscriptView / ComposerView / SettingsView / Theme
Tests/CandyKitTests 核心逻辑测试
scripts/build-app.sh
```
