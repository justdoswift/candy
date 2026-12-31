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
                .task {
                    await store.bootstrap()
                    store.startUpdatePolling()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新会话") { store.newSession() }
                    .keyboardShortcut("n", modifiers: .command)
            }
        }
    }
}
