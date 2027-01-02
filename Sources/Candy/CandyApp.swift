import SwiftUI
import CandyKit

@main
struct CandyApp: App {
    @StateObject private var store: AppStore
    @StateObject private var themes: ThemeController

    init() {
        FontRegistrar.registerBundledFonts()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            SnapshotRunner.run(to: args[i + 1])
            exit(0)
        }
        if args.contains("--perf") {
            PerfRunner.run()
            exit(0)
        }
        if args.contains("--scrollprobe") {
            ScrollProbe.run()
            exit(0)
        }
        if args.contains("--sendprobe") {
            SendProbe.run()
            exit(0)
        }
        let env = ProcessInfo.processInfo.environment
        let exe = args.first ?? ""
        let binary = KiwiLocator.resolve(env: env, executable: exe)
        let client = KiwiClient(binary: binary, env: env)
        _store = StateObject(wrappedValue: AppStore(client: client, env: env, appVersion: CandyVersion.version))
        _themes = StateObject(wrappedValue: ThemeController(env: env))
    }

    var body: some Scene {
        WindowGroup {
            RootView(store: store, themes: themes)
                .frame(minWidth: 760, minHeight: 520)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    store.checkForUpdatesIfStale()
                    store.clearUnreadForCurrent()
                    DockBadge.set(store.state.unread.count)
                }
                .task {
                    // Hook the dock badge before the slow bootstrap so an
                    // unread mark arriving right after launch is never lost.
                    store.onUnreadChanged = { count in DockBadge.set(count) }
                    DockBadge.install()
                    DockBadge.set(store.state.unread.count)
                    await store.bootstrap()
                    store.startUpdatePolling()
                    Notifier.shared.setup()
                    store.onRunFinished = { sid, title, reply in
                        // Notify when the app is in the background, or when a
                        // background session finished while you look elsewhere.
                        if NSApp.isActive && store.state.current == sid { return }
                        Notifier.shared.notifyFinished(sessionID: sid, title: title, body: Notifier.firstLine(reply))
                    }
                    Notifier.shared.onOpenSession = { sid in
                        store.restoreSession(sid)
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新会话") { store.newSession() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("添加图片或文件…") { store.state.attachRequest += 1 }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { store.openSettings(.general) }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("会话") {
                Button("切换侧栏") { store.state.sideCollapsed.toggle() }
                    .keyboardShortcut("b", modifiers: .command)
                Button("刷新列表") { store.refreshList() }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                ForEach(1...9, id: \.self) { n in
                    Button("切换到会话 \(n)") {
                        let rows = store.state.sessions.filter { store.state.place(of: $0.id) == .active }
                        if rows.indices.contains(n - 1) { store.open(rows[n - 1].id) }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
                }
            }
            CommandGroup(replacing: .help) {
                Button("检查更新") { Task { await store.checkForUpdates(manual: true) } }
            }
        }
    }
}
