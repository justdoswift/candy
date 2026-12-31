import SwiftUI
import CandyKit
import AppKit

struct RootView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var themes: ThemeController
    @StateObject private var tooltip = TooltipModel()
    @State private var hoveredModelRow: String?
    @State private var modelChipFrame: CGRect = .zero
    @State private var modelMenuSize: CGSize = .zero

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
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
            if store.state.updateDialogOpen, let ready = store.readyUpdate {
                UpdateConfirmDialog(store: store, info: ready.info)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
            if store.state.modelMenu {
                // Click-away catcher; sits under the menu so rows stay clickable.
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { store.state.modelMenu = false }
                    .zIndex(3)
                let snap = SnapshotContext.isRendering
                let rows = CGFloat(max(1, store.state.models.count))
                let menuH = snap ? 12 + rows * 26 + (rows - 1) * 2 : modelMenuSize.height
                let chipX = snap ? 264 : modelChipFrame.minX
                let chipY = snap ? 662 : modelChipFrame.minY
                ComposerView.modelMenu(store, hoveredModelRow: $hoveredModelRow)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { g in
                            Color.clear.preference(key: ModelMenuSizeKey.self, value: g.size)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .offset(x: max(8, chipX - 6), y: max(8, chipY - 8 - menuH))
                    .opacity(snap || modelMenuSize.height > 0 ? 1 : 0)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
                    .zIndex(4)
            }
            TooltipOverlay()
                .environmentObject(tooltip)
        }
        .animation(.easeOut(duration: 0.18), value: store.state.settingsOpen)
        .animation(.easeOut(duration: 0.18), value: store.state.updateDialogOpen)
        .animation(.easeOut(duration: 0.14), value: store.state.modelMenu)
        .animation(.easeInOut(duration: 0.22), value: themes.themeID)
        .environment(\.colorScheme, themes.current.dark ? .dark : .light)
        .ignoresSafeArea(.container, edges: .all)
        .coordinateSpace(name: "root")
        .onPreferenceChange(ModelChipFrameKey.self) { modelChipFrame = $0 }
        .onPreferenceChange(ModelMenuSizeKey.self) { modelMenuSize = $0 }
        .background(WindowConfigurator(background: NSColor(Theme.bg), isDark: themes.current.dark))
        .environmentObject(tooltip)
        .environmentObject(themes)
        .animation(.easeOut(duration: 0.2), value: store.state.sideCollapsed)
        .onKeyPress(.escape) { store.stop(); return .handled }
    }
}

/// Makes the window a full-size-content transparent-titlebar window and keeps the
/// native traffic lights on the same 16pt center line as the chrome buttons and
/// the panel header.
struct WindowConfigurator: NSViewRepresentable {
    var background: NSColor = NSColor(srgbRed: 0xFA/255, green: 0xF9/255, blue: 0xF6/255, alpha: 1)
    var isDark: Bool = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { context.coordinator.attach(view.window, background: background, isDark: isDark) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { context.coordinator.attach(nsView.window, background: background, isDark: isDark) }
    }

    @MainActor
    final class Coordinator {
        private weak var window: NSWindow?
        private var observer: NSObjectProtocol?

        func attach(_ w: NSWindow?, background: NSColor, isDark: Bool) {
            guard let w else { return }
            w.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            w.backgroundColor = background
            if window === w { align(w); return }
            window = w
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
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

/// Interactive Liquid Glass disc shown behind a hovered icon button.
struct HoverGlassCircle: ViewModifier {
    let hovered: Bool
    let diameter: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering, hovered {
            content
                .frame(width: diameter, height: diameter)
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(hovered ? Theme.ink.opacity(0.08) : .clear))
        }
    }
}

/// Interactive Liquid Glass rounded rect behind a hovered toolbar button.
struct HoverGlassRect: ViewModifier {
    let hovered: Bool
    let radius: CGFloat
    let height: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering, hovered {
            content
                .frame(height: height)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: radius))
        } else {
            content
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: radius).fill(hovered ? Theme.ink.opacity(0.08) : .clear))
        }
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
                .modifier(HoverGlassCircle(hovered: hover, diameter: 26))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .fastTooltip(help)
    }
}
