import SwiftUI
import AppKit
import CandyKit

/// Offscreen layout/scroll benchmark: `Candy --perf [messages] [width] [height]`.
/// Builds the real TranscriptView with a synthetic long history inside an
/// NSHostingView (no window is shown), forces layout and simulated scrolls,
/// and prints per-pass timings so jank can be measured and optimized.
@MainActor
enum PerfRunner {
    static func run() {
        let args = CommandLine.arguments
        func intArg(_ name: String, _ def: Int) -> Int {
            guard let i = args.firstIndex(of: name), i + 1 < args.count, let v = Int(args[i + 1]) else { return def }
            return v
        }
        // Clamp user-supplied counts: a negative value would trap in 0..<n
        // or divide by zero when averaging passes.
        let n = max(0, intArg("--messages", 400))
        let hold = max(0, intArg("--hold", 0))
        let width = CGFloat(max(1, intArg("--width", 900)))
        let height = CGFloat(max(1, intArg("--height", 700)))
        let passes = max(1, intArg("--passes", 30))

        SnapshotContext.isRendering = false
        var state = AppState()
        state.sessions = [SessionRow(id: "s-perf", title: "perf", messages: n)]
        state.current = "s-perf"
        state.projects = [ProjectRow(name: "Candy", path: "/tmp/Candy")]
        state.activeProject = "/tmp/Candy"
        state.repo = "Candy"
        state.cwd = "/tmp/Candy"
        state.model = "m"
        state.bootstrapped = true
        var lines: [Line] = []
        for i in 0..<n {
            if i % 3 == 0 {
                lines.append(Line(kind: .user, marker: "❯", text: "问题 \(i)：帮我看一下这个仓库里相关的实现，并解释为什么会出现这个问题，怎么改"))
            } else if i % 3 == 1 {
                lines.append(Line(kind: .assistant, marker: " ", text: "先看代码：`Sources/Candy/TranscriptView.swift` 里每一行都会创建视图。\n\n- 列表是 LazyVStack\n- 每行带 `textSelection`\n\n```swift\nstruct Row: View {\n    var body: some View { Text(\"hi\") }\n}\n```\n\n总结：主要是测量开销。"))
            } else {
                lines.append(Line(kind: .tool, marker: " ", text: "运行了 1 个命令，查看了 2 个文件"))
            }
        }
        var rt = SessionRuntime()
        rt.lines = lines
        state.runtimes["s-perf"] = rt
        // Never resolve real user data paths while benchmarking offscreen.
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("candy-perf-\(UUID().uuidString)", isDirectory: true).path
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        var env = ProcessInfo.processInfo.environment
        env["CANDY_HOME"] = home
        env["HOME"] = home
        let client = KiwiClient(binary: "/usr/bin/false", env: env)
        let store = AppStore(client: client, env: env)
        store.state = state
        let themes = ThemeController(env: ["CANDY_HOME": home], overrideID: ThemeController.candyThemeID)

        let root = TranscriptView(store: store)
            .environmentObject(themes)
            .frame(width: width, height: height)
            .background(Color.white)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        // Host in an off-screen window (never ordered front) so SwiftUI
        // builds its backing store and the NSScrollView hierarchy.
        let win = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        host.layoutSubtreeIfNeeded()

        // Find the NSScrollView SwiftUI created for the transcript.
        func findScroll(_ v: NSView) -> NSScrollView? {
            if let sv = v as? NSScrollView { return sv }
            for c in v.subviews { if let r = findScroll(c) { return r } }
            return nil
        }
        var scrollView: NSScrollView?
        for _ in 0..<20 {
            print("PERF find scroll try"); fflush(stdout)
            scrollView = findScroll(host)
            if scrollView != nil { break }
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        guard let sv = scrollView else {
            print("PERF no NSScrollView found")
            return
        }
        let doc = sv.documentView!
        let maxY = max(0, doc.frame.height - sv.contentView.bounds.height)
        print(String(format: "PERF messages=%d lines=%d docHeight=%.0f viewport=%.0f", n, lines.count, doc.frame.height, sv.contentView.bounds.height))

        func pass(_ label: String, _ body: () -> Void) -> Double {
            var times: [Double] = []
            for _ in 0..<passes {
                let t0 = CACurrentMediaTime()
                body()
                host.layoutSubtreeIfNeeded()
                times.append((CACurrentMediaTime() - t0) * 1000)
            }
            let avg = times.reduce(0, +) / Double(times.count)
            let maxT = times.max() ?? 0
            print(String(format: "PERF %@ avg=%.2fms max=%.2fms", label, avg, maxT))
            return avg
        }

        // Scroll around the middle of the document: each scroll materializes
        // new rows in the LazyVStack, which is the expensive part of dragging.
        _ = pass("idle-layout") { host.layoutSubtreeIfNeeded() }
        var y = maxY * 0.5
        _ = pass("scroll-100pt") {
            y = max(0, y - 100)
            sv.contentView.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(sv.contentView)
        }
        _ = pass("scroll-up100pt") {
            y = min(maxY, y + 100)
            sv.contentView.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(sv.contentView)
        }
        // Streaming: last line grows while the view follows the bottom.
        sv.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        sv.reflectScrolledClipView(sv.contentView)
        store.state.running = true
        let stream = String(repeating: "这是一段流式输出的内容，用来模拟助手持续回复。\n\n", count: 40)
        _ = pass("stream-append") {
            store.state.lines.append(Line(kind: .assistant, marker: " ", text: stream))
        }
        // Realistic streaming: small text chunks appended to the last reply.
        if let lastAssistant = store.state.lines.lastIndex(where: { $0.kind == .assistant }) {
            let chunk = "这是一段流式输出的内容，"
            _ = pass("stream-delta") {
                store.state.lines[lastAssistant].text += chunk
            }
        }
        if hold > 0 {
            // Keep the process alive for external sampling.
            let end = Date().addingTimeInterval(Double(hold))
            while Date() < end {
                _ = pass("hold-scroll", {
                    y = y > 200 ? y - 100 : maxY * 0.5
                    sv.contentView.scroll(to: NSPoint(x: 0, y: y))
                    sv.reflectScrolledClipView(sv.contentView)
                })
            }
        }
    }
}
