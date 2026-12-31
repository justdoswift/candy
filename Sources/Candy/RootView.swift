import SwiftUI
import CandyKit
import AppKit

struct RootView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.bg.ignoresSafeArea()
            HStack(spacing: 8) {
                if !store.state.sideCollapsed {
                    SidebarView(store: store)
                        .frame(width: 216)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                MainPanel(store: store)
            }
            .padding(.top, 8)
            .padding(.trailing, 8)
            .padding(.bottom, 8)
            .padding(.leading, store.state.sideCollapsed ? 8 : 0)

            TopChrome(store: store)
                .padding(.leading, 78)
                .padding(.top, 8)

            if store.state.settingsOpen {
                SettingsOverlay(store: store)
            }
        }
        .ignoresSafeArea(.container, edges: .all)
        .background(WindowConfigurator())
        .animation(.easeOut(duration: 0.2), value: store.state.sideCollapsed)
        .onKeyPress(.escape) { store.stop(); return .handled }
    }
}

/// Makes the window a full-size-content transparent-titlebar window and keeps the
/// native traffic lights on the same 16pt center line as the chrome buttons and
/// the panel header.
struct WindowConfigurator: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { context.coordinator.attach(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { context.coordinator.attach(nsView.window) }
    }

    @MainActor
    final class Coordinator {
        private weak var window: NSWindow?
        private var observer: NSObjectProtocol?

        func attach(_ w: NSWindow?) {
            guard let w else { return }
            if window === w { align(w); return }
            window = w
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            w.backgroundColor = NSColor(srgbRed: 0xFA/255, green: 0xF9/255, blue: 0xF6/255, alpha: 1)
            if observer == nil {
                observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.align(w) }
                }
            }
            align(w)
        }

        private func align(_ w: NSWindow) {
            let centerFromTop: CGFloat = 21
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = w.standardWindowButton(type) else { continue }
                let inWindow = button.convert(button.bounds, to: nil)
                let current = w.frame.height - inWindow.midY
                let delta = current - centerFromTop
                var f = button.frame
                // Unflipped window coordinates: moving up means increasing y.
                f.origin.y += delta
                button.frame = f
            }
        }
    }
}

/// Native drag/double-click-zoom handle used behind custom header chrome.
struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

struct TopChrome: View {
    @ObservedObject var store: AppStore
    var body: some View {
        HStack(spacing: 4) {
            IconButton(symbol: "sidebar.left", help: "侧栏") {
                store.state.sideCollapsed.toggle()
            }
            IconButton(symbol: "plus", help: "添加项目") {
                Task { await store.addProject() }
            }
        }
        .frame(height: 26)
    }
}

struct IconButton: View {
    let symbol: String
    var help: String = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Theme.ink2)
                .frame(width: 26, height: 26)
                .background(Circle().fill(hover ? Color(hex: 0x17171A, alpha: 0.12) : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}
