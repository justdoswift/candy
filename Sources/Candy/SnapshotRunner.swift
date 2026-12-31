import SwiftUI
import AppKit
import CandyKit

/// Offscreen renderer used by `Candy --snapshot <png>`: builds a deterministic fake state,
/// never spawns kiwi and never reads real user data.
enum SnapshotContext {
    nonisolated(unsafe) static var isRendering = false
    nonisolated(unsafe) static var debugTooltip: (text: String, rect: CGRect)?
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
        s.repo = "dark-willow"
        s.cwd = "/Users/gepeng/Documents/coolweb/Candy"
        s.model = "openkodo/deepseek-v4.1-flash-1214"
        s.models = [ModelRow(id: "openkodo/deepseek-v4.1-flash-1214", context: 1000000)]
        s.ctxTokens = 4450
        s.ctxWindow = 1000000
        s.speedTPS = 423
        s.sessionMeta = [
            "s-1": SessionMeta(project: "/tmp/Candy", place: .active),
            "s-2": SessionMeta(project: "/tmp/Candy", place: .active),
            "s-3": SessionMeta(project: "/tmp/Candy", place: .idle),
        ]
        s.lines = [
            Line(kind: .user, marker: "❯", text: "把客户端重写成 SwiftUI，先搭核心再补界面"),
            Line(kind: .assistant, marker: " ", text: "好的，我先看现有实现和后端协议，再清空目录重建。\n\n### 要点\n- 核心逻辑 `CandyKit`\n- 界面 **SwiftUI**\n\n```swift\nlet app = CandyApp()\n```"),
            Line(kind: .tool, marker: "●", text: "bash(ls Sources)  12ms ✓"),
            Line(kind: .nested, marker: "└", text: "read(Package.swift)  3ms ✓"),
            Line(kind: .output, marker: "|", text: "CandyKit  AppStore.swift  Protocol.swift"),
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
        case "streaming":
            s.running = true
            s.status = .running
            s.lines = [
                Line(kind: .user, marker: "❯", text: "介绍一下这个项目"),
                Line(kind: .assistant, marker: " ", text: "好的，Candy 是一个基于 SwiftUI 的桌面客户端，\n\n- 核心逻辑在 **CandyKit**\n- 界面在 Candy target\n- 通过 kiwi serve 通信"),
            ]
        case "thinking":
            s.running = true
            s.status = .running
            s.lines = [
                Line(kind: .user, marker: "❯", text: "把客户端重写成 SwiftUI，先搭核心再补界面"),
                Line(kind: .assistant, marker: " ", text: ""),
            ]
        case "settings":
            s.settingsOpen = true
            s.settingsTab = .models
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
        case "resources":
            s.resourceOpen = true
        case "updateconfirm":
            s.updateDialogOpen = true
        case "theme", "themedark":
            s.settingsOpen = true
            s.settingsTab = .theme
        case "tooltip":
            SnapshotContext.debugTooltip = ("选择模型", CGRect(x: 264, y: 662, width: 176.5, height: 24))
        case "menu":
            s.modelMenu = true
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
        let client = KiwiClient(binary: "/usr/bin/false")
        let store = AppStore(client: client)
        store.state = state
        if scenario == "update" || scenario == "updateconfirm" {
            let info = UpdateInfo(version: "0.0.5", downloadURL: URL(string: "https://example.com/Candy-0.0.5.zip")!, notes: "资源占用面板、设置页玻璃重做与更新检查。", assetName: "Candy-0.0.5.zip")
            store.updateStatus = .ready(info, URL(fileURLWithPath: "/tmp/Candy.app"))
        }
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
        func argValue(_ name: String) -> CGFloat? {
            guard let i = CommandLine.arguments.firstIndex(of: name), i + 1 < CommandLine.arguments.count else { return nil }
            return CGFloat(Double(CommandLine.arguments[i + 1]) ?? 0)
        }
        let width = argValue("--width") ?? 1080
        let height = argValue("--height") ?? 720
        let themeID = scenario == "themedark" ? "abyssal-trench" : ThemeController.candyThemeID
        let themes = ThemeController(env: ["CANDY_HOME": "/tmp/candy-snapshot-none"], overrideID: themeID)
        SnapshotContext.isRendering = true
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
