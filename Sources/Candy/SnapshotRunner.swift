import SwiftUI
import AppKit
import CandyKit

/// Offscreen renderer used by `Candy --snapshot <png>`: builds a deterministic fake state,
/// never spawns kiwi and never reads real user data.
enum SnapshotContext {
    nonisolated(unsafe) static var isRendering = false
    nonisolated(unsafe) static var debugTooltip: (text: String, rect: CGRect)?
    /// Snapshot-only: expand the todo / subagent / background panels, which
    /// are all collapsed by default.
    nonisolated(unsafe) static var todoExpanded = false
    nonisolated(unsafe) static var subagentExpanded = false
    nonisolated(unsafe) static var backgroundExpanded = false
}

enum SnapshotRunner {
    @MainActor
    static func demoState(scenario: String = "default") -> AppState {
        var s = AppState()
        s.sessions = [
            SessionRow(id: "s-1", title: "修复解析边界", messages: 3),
            SessionRow(id: "s-2", title: "重写 SwiftUI 客户端", messages: 1),
            SessionRow(id: "s-3", title: "检查构建脚本", messages: 1),
        ]
        s.current = "s-1"
        s.projects = [
            ProjectRow(name: "Candy", path: "/tmp/Candy"),
            ProjectRow(name: "kiwi", path: "/tmp/kiwi"),
        ]
        s.activeProject = "/tmp/Candy"
        s.repo = "Candy"
        s.branch = "dark-willow"
        s.cwd = "/Users/gepeng/Documents/coolweb/Candy"
        s.model = "openkodo/deepseek-v4.1-flash-1214"
        s.models = [ModelRow(id: "openkodo/deepseek-v4.1-flash-1214", context: 1000000)]
        s.ctxTokens = 4450
        s.ctxWindow = 1000000
        s.speedRate10 = 4230
        s.sessionMeta = [
            "s-1": SessionMeta(project: "/tmp/Candy", place: .active),
            "s-2": SessionMeta(project: "/tmp/Candy", place: .active),
            "s-3": SessionMeta(project: "/tmp/Candy", place: .idle),
        ]
        s.lines = [
            Line(kind: .user, marker: "❯", text: "把客户端重写成 SwiftUI，先搭核心再补界面"),
            Line(kind: .assistant, marker: " ", text: "好的，我先看现有实现和后端协议，再清空目录重建。\n\n### 要点\n- 核心逻辑 `CandyKit`\n- 界面 **SwiftUI**\n\n```swift\nlet app = CandyApp()\n```"),
            Line(kind: .meta, marker: " ", text: "── 1 轮 · 1 秒 · 15 词元 ──"),
        ]
        switch scenario {
        case "empty":
            s.current = ""
            s.lines = []
        case "running":
            s.running = true
            s.status = .running
            s.input = "继续"
        case "real":
            s.running = false
            s.lines = [
                Line(kind: .user, marker: "❯", text: "看一下这个仓库"),
                Line(kind: .assistant, marker: " ", text: #"""
这个目录不是单个仓库，而是发票/乐享智税项目的**多仓库工作区**（`/Users/gepeng/gitlab`），包含 29 个独立 git 仓库，以及 `AGENTS.md`（Agent 工作规范）和 `MAGI.md`（本地模型规则）。

**仓库分组概览：**

| 类别 | 仓库 |
|---|---|
| 发票业务 | `tax-invoice`、`tax-invoice-business`、`tax-invoice-analysis`、`tax-invoice-deliver`、`tax-invoice-used` |
| 网关/公共 | `tax-api`、`tax-api-manager`、`tax-api-proxy`、`tax-baseinfo`、`tax-common-building-blocks`、`tax-file-sdk` |
| 采集/乐享云 | `tax-collect`、`tax-data-extraction`、`tax-lxcloud-baseinfo`、`tax-lxcloud-collect`、`tax-lxcloud-configure`、`tax-lxcloud-invoice-used` |
| 数据/配置 | `tax-database`、`tax-template`、`tax-resource-upgrade`、`tax-user`、`tax-cli` |
| 挡板平台 | `taxjoy-opt-server`、`taxjoy-opt-frontend` |
| 其他 | `saas-server-runtime-tax`、`tax-thirdparty-rpa-server`、`invoice-script`、`leqi-mock-server` |

**`AGENTS.md` 中的关键约束（后续动手前我会遵守）：**
- 改代码前先 `git branch --show-current`，必须工作在 `feature/日期_版本号` 分支；`develop` 只作合并目标，合并前需你明确同意
- JDK 8 + Maven 用 IntelliJ 捆绑版，本地仓库 `/Users/gepeng/博思/maven_resp`
- 提交信息用中文、无 `fix:`/`feat:` 前缀、写入 UTF-8 文件用 `git commit -F`，并清掉 `AMP_CURRENT_THREAD_ID` 等环境变量避免尾注
- 依赖库（`tax-collect`、`tax-api` 等）改动要先发 Jenkins「发票依赖」任务
- 备份表以 `_bak` 结尾，日期放中间
- 数据库脚本例外：`tax-database` 默认在 `develop/3.0.0` 维护

你想具体看哪个仓库、哪块功能？告诉我目标，我再深入。
"""#),
            ]
        case "code":
            s.running = false
            s.lines = [
                Line(kind: .user, marker: "❯", text: "写一段 swift"),
                Line(kind: .assistant, marker: " ", text: "好的：\n\n\u{60}\u{60}\u{60}swift\nstruct Foo {\n  let x = 42\n  func run() -> String {\n    // comment\n    return \"hi\"\n  }\n}\n\u{60}\u{60}\u{60}\n\n- 列表 **粗体** `inline`"),
            ]
            s.lines[1].dividerBefore = true
            s.newest = 1
        case "unread":
            s.unread = ["s-2"]
            var rt = SessionRuntime()
            rt.running = true
            rt.status = .running
            s.runtimes["s-1"] = rt
        case "slashspan":
            s.input = "/thinking "
        case "slashskillchip":
            s.input = "/skill:oil-ui-pro 优化一下"
        case "slashskill":
            s.input = "/bo"
            s.skills = [
                SkillRow(name: "bosskill", description: "发票/乐享智税（博思）工作的默认入口，动手前先加载。"),
                SkillRow(name: "browseros-neo", description: "Dedicated browser for agents."),
                SkillRow(name: "other", description: "Unrelated skill."),
            ]
        case "streaming":
            s.running = true
            s.status = .running
            s.lines = [
                Line(kind: .user, marker: "❯", text: "介绍一下这个项目"),
                Line(kind: .assistant, marker: " ", text: "好的，Candy 是一个基于 SwiftUI 的桌面客户端，\n\n- 核心逻辑在 **CandyKit**\n- 界面在 Candy target\n- 通过 kiwi serve 通信"),
            ]
        case "progress":
            // Loaded-history path (Wire.messages) so the zero-height .gap rows
            // between assistant messages are exercised.
            s.running = false
            s.lines = Wire.messages(fromArray: [
                ["role": "user", "content": "看一下这个仓库"],
                ["role": "assistant", "content": "我先读一下相关文件，确认间距是在哪一层控制的。"],
                ["role": "assistant", "content": "找到原因了：历史消息之间多了一条空占位行，间距被算成了 0。"],
                ["role": "assistant", "content": "现在修复并重新渲染验证。"],
            ])
        case "thinking":
            s.running = true
            s.status = .running
            s.activity = "正在思考下一步"
            s.runStartedAt = Date().addingTimeInterval(-7)
            s.thinkingTokens = 128
            s.lines = [
                Line(kind: .user, marker: "❯", text: "把客户端重写成 SwiftUI，先搭核心再补界面"),
                Line(kind: .assistant, marker: " ", text: ""),
            ]
        case "settings":
            s.settingsOpen = true
            s.settingsTab = .general
        case "archive":
            s.sessionMeta["s-3"] = SessionMeta(project: "/tmp/Candy", place: .archived)
            s.settingsOpen = true
            s.settingsTab = .archive
        case "about":
            s.settingsOpen = true
            s.settingsTab = .about
        case "idle":
            s.idleExpanded = true
        case "collapsed":
            s.collapsedProjects = ["/tmp/Candy"]
        case "sidecollapsed":
            s.sideCollapsed = true
        case "info":
            s.infoOpen = true
        case "updateconfirm":
            s.updateDialogOpen = true
        case "theme", "themedark", "candydark":
            s.settingsOpen = true
            s.settingsTab = .theme
        case "tooltip":
            SnapshotContext.debugTooltip = ("选择模型", CGRect(x: 264, y: 662, width: 176.5, height: 24))
        case "menu":
            s.modelMenu = true
            s.models = [
                ModelRow(id: "vercel/deepseek/deepseek-v4.1-flash-1214", context: 1048576),
                ModelRow(id: "routerplus/deepseek/deepseek-v4.1-flash-1214", context: 1048576),
                ModelRow(id: "openkodo-cache/deepseek-v4.1-flash-1214", context: 1000000),
                ModelRow(id: "fireworks-nexus/accounts/fireworks/routers/deepseek-v4p1-flash-1214-ultrafast", context: 1048576),
                ModelRow(id: "workbuddy/deepseek-v4.1-flash", context: 1000000),
                ModelRow(id: "openkodo/deepseek-v4.1-flash-1214", context: 1000000),
            ]
        case "resources":
            s.resourceOpen = true
            s.models = [
                ModelRow(id: "vercel/deepseek/deepseek-v4.1-flash-1214", context: 1000000),
                ModelRow(id: "vercel/deepseek/deepseek-v4.1-flash-1214-fast", context: 1000000),
                ModelRow(id: "openkodo/deepseek-v4.1-flash-1214", context: 1000000),
                ModelRow(id: "fireworks-nexus/accounts/fireworks/routers/deepseek-v4p1-flash-1214", context: 1000000),
            ]
        case "scrolled":
            s.autoScroll = false
            s.lines = [
                Line(kind: .user, marker: "❯", text: "介绍一下这个项目"),
                Line(kind: .assistant, marker: " ", text: "好的，Candy 是一个基于 SwiftUI 的桌面客户端。"),
            ]
        case "attach", "todocollapsed", "panelsexpanded":
            s.attachments = [Attachment.make(path: "/tmp/screenshot.png"), Attachment.make(path: "/tmp/notes.md")]
            s.subagents = [
                SubagentRun(id: "sub-1", agent: "reviewer", prompt: "审查事件归约与测试覆盖", state: "running"),
                SubagentRun(id: "sub-2", agent: "quick", prompt: "定位版本号引用位置", state: "done", durationMs: 1240),
            ]
            s.todos = [
                TodoItem(text: "读取现有实现", status: "completed"),
                TodoItem(text: "实现图片与文件附件", status: "in_progress"),
                TodoItem(text: "补单元测试", status: "pending"),
            ]
            s.backgroundJobs = [
                BackgroundJob(pid: "82468", command: "swift build -c release", state: "running"),
                BackgroundJob(pid: "82111", command: "swift test", state: "done", exitCode: 0),
            ]
            s.input = "看看这张图和这个文件"
        case "autohl":
            s.running = false
            s.lines = [
                Line(kind: .user, marker: "❯", text: "给我看看各种格式和高亮"),
                Line(kind: .assistant, marker: " ", text: #"""
# 一级标题 MarkdownView.swift

## 二级标题 v0.0.57

### 三级标题 `CandyKit`

普通段落：**粗体**、*斜体*、***粗斜体***、[链接文字](https://example.com/docs)。

#### 自动高亮（无反引号）

路径：/Users/gepeng/Documents/coolweb/Candy 和 ~/Documents/coolweb/kiwi 以及 ./scripts/build-app.sh、../kiwi/build/kiwi、Sources/Candy/MarkdownView.swift、scripts/deploy-prod.sh、/Users/gepeng/博思/maven_resp。

文件名：MarkdownView.swift、CHANGELOG.md、package.blood、settings.json、agent.blood。

版本与哈希：0.0.57、v1.2.3、0.0.264-local.1、9df5d23、a1b2c3d4e5。

命令：git commit -m "x"、git branch --show-current、go test ./...、blood build kiwi.main -o build/kiwi、kiwi serve --stdio、swift build -c release、xcrun notarytool submit a.zip --keychain-profile justwrite-notary、npm run build、docker ps -a、brew list、python3 script.py、curl https://example.com/x。

快捷键：⌘K、⌥⌘I、Cmd+Shift+P、Ctrl+C。

URL：https://github.com/justdoswift/candy/releases

#### 反引号行内代码（各类颜色）

`CandyKit`、`tax-invoice`、`_bak`、`MarkdownView.swift`、`/Users/gepeng/x`、`go test ./...`、`blood build kiwi.main -o build/kiwi`、`1.2.3`、`9df5d23`、`https://example.com`、`⌘K`。

#### 不该被高亮的普通文字

plain English words、2026 年、29 个仓库、JDK 8 + Maven、12/25、and/or、go to the store、make sure、版本迭代。

#### 列表

- 无序项一：路径 /Users/gepeng/Documents/coolweb/Candy
  - 嵌套项：`inline code` 与 MarkdownView.swift
- 无序项二：**粗体** + `go test ./...`

1. 有序项一：0.0.57
2. 有序项二：git push origin main
3. 有序项三：普通文字

> 引用块：看下 `InlineCodeHighlight.swift` 和 scripts/build-app.sh

---

| 类型 | 示例 | 说明 |
|---|---|---|
| 路径 | /Users/gepeng/x | 自动绿色 |
| 文件名 | package.blood | 自动绿色 |
| 版本 | 0.0.264-local.1 | 自动紫色 |
| 命令 | kiwi serve --stdio | 自动青色 |

```swift
let app = CandyApp()
```

```json
{"version": "0.0.57", "ok": true}
```

```
没有语言标注的代码块
```

普通收尾段落：链接 https://example.com 和快捷键 ⌘K。
"""#),
            ]
        case "imagepreview":
            s.running = false
            s.lines = [
                Line(kind: .user, marker: "❯", text: "看下这张图", images: ["/tmp/candy-preview-demo.png"]),
                Line(kind: .assistant, marker: " ", text: #"""
图片预览测试：

[Image: /tmp/candy-preview-demo.png]

Markdown 图片语法：

![样例](/tmp/candy-preview-demo.png)

单独一行路径：

/tmp/candy-preview-demo.png

普通链接 https://example.com/x.png 保持文字。
"""#),
            ]
        default:
            break
        }
        return s
    }

    @MainActor
    static func run(to path: String) {
        let scenario = CommandLine.arguments.contains("--scenario")
            ? (CommandLine.arguments.drop(while: { $0 != "--scenario" }).dropFirst().first ?? "default")
            : "default"
        let state = demoState(scenario: scenario)
        // Offscreen rendering must never touch the real user data directory
        // (trace logs, settings.json): point every path at a throwaway dir.
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("candy-snapshot-\(UUID().uuidString)", isDirectory: true).path
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        var env = ProcessInfo.processInfo.environment
        env["CANDY_HOME"] = home
        env["HOME"] = home
        let client = KiwiClient(binary: "/usr/bin/false", env: env)
        let store = AppStore(client: client, env: env)
        store.state = state
        if scenario == "resources" {
            store.resourceSnapshot = ResourceSnapshot(
                totalMemoryBytes: 218 * 1024 * 1024,
                totalCPUPercent: 3.4,
                rows: [
                    ResourceRow(id: "app", name: "Candy", role: "APP", pid: 73415, memoryBytes: 142 * 1024 * 1024, cpuPercent: 1.8),
                    ResourceRow(id: "kiwi", name: "kiwi", role: "CLI", pid: 73420, memoryBytes: 76 * 1024 * 1024, cpuPercent: 1.6),
                ]
            )
        }
        if scenario == "update" || scenario == "updateconfirm" {
            let info = UpdateInfo(version: "0.0.5", downloadURL: URL(string: "https://example.com/Candy-0.0.5.zip")!, notes: "资源占用面板、设置页玻璃重做与更新检查。", assetName: "Candy-0.0.5.zip")
            store.updateStatus = .ready(info, URL(fileURLWithPath: "/tmp/Candy.app"))
        }
        func argValue(_ name: String) -> CGFloat? {
            guard let i = CommandLine.arguments.firstIndex(of: name), i + 1 < CommandLine.arguments.count else { return nil }
            return CGFloat(Double(CommandLine.arguments[i + 1]) ?? 0)
        }
        let width = argValue("--width") ?? 1080
        let height = argValue("--height") ?? 720
        var themeID = scenario == "themedark" ? "abyssal-trench" : (scenario == "candydark" ? ThemeController.candyDarkThemeID : ThemeController.candyThemeID)
        if let ti = CommandLine.arguments.firstIndex(of: "--theme"), ti + 1 < CommandLine.arguments.count {
            themeID = CommandLine.arguments[ti + 1]
        }
        let themes = ThemeController(env: ["CANDY_HOME": "/tmp/candy-snapshot-none"], overrideID: themeID)
        if let fs = argValue("--font-size") { themes.setFontSize(fs) }
        SnapshotContext.isRendering = true
        SnapshotContext.todoExpanded = scenario == "panelsexpanded"
        SnapshotContext.subagentExpanded = scenario == "panelsexpanded"
        SnapshotContext.backgroundExpanded = scenario == "panelsexpanded"
        let view = RootView(store: store, themes: themes)
            .frame(width: width, height: height)
            .environment(\.colorScheme, themes.current.dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = renderer.nsImage
        SnapshotContext.isRendering = false
        guard let image,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            fputs("snapshot: render failed\n", stderr)
            return
        }
        let dir = (path as NSString).deletingLastPathComponent
        if !dir.isEmpty { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("snapshot: \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
        } catch {
            fputs("snapshot: write failed: \(error)\n", stderr)
        }
    }
}
