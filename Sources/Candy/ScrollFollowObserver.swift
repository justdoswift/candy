import SwiftUI
import AppKit

/// Watches the enclosing NSScrollView of a SwiftUI ScrollView and reports when
/// the user scrolls up (away from the bottom) or returns to the bottom.
struct ScrollFollowObserver: NSViewRepresentable {
    let onAwayFromBottom: () -> Void
    let onAtBottom: () -> Void

    func makeNSView(context: Context) -> ObserverView {
        let v = ObserverView()
        v.onAwayFromBottom = onAwayFromBottom
        v.onAtBottom = onAtBottom
        return v
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onAwayFromBottom = onAwayFromBottom
        nsView.onAtBottom = onAtBottom
        nsView.attach()
    }

    final class ObserverView: NSView {
        var onAwayFromBottom: (() -> Void)?
        var onAtBottom: (() -> Void)?
        private weak var scrollView: NSScrollView?
        private var token: NSObjectProtocol?
        private var lastOriginY: CGFloat?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func attach() {
            if scrollView != nil, token != nil { return }
            var v: NSView? = superview
            while let cur = v {
                if let sv = cur as? NSScrollView { scrollView = sv; break }
                v = cur.superview
            }
            guard let sv = scrollView else { return }
            if let old = token { NotificationCenter.default.removeObserver(old) }
            sv.contentView.postsBoundsChangedNotifications = true
            // Seed the origin so the very first user scroll-up is recognized
            // as an upward move (without this, lastOriginY is nil and the
            // first scroll away from the bottom is ignored).
            lastOriginY = sv.contentView.bounds.origin.y
            token = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: sv.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleBoundsChange() }
            }
        }

        private func handleBoundsChange() {
            guard let sv = scrollView else { return }
            let clip = sv.contentView
            let visible = clip.documentVisibleRect
            let docHeight = sv.documentView?.frame.height ?? 0
            let distance = max(0, docHeight - visible.maxY)
            let y = visible.origin.y
            defer { lastOriginY = y }
            if distance <= 12 {
                onAtBottom?()
                return
            }
            // Scrolling up moves the visible origin toward the top (y decreases).
            // Only a real user gesture counts: programmatic scrolls and layout
            // adjustments also change y and must not disable auto-follow.
            let ev = NSApp.currentEvent
            let userDriven: Bool = {
                guard let ev else { return false }
                switch ev.type {
                case .scrollWheel, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .keyDown: return true
                default: return false
                }
            }()
            if userDriven, let last = lastOriginY, y < last - 0.5 {
                onAwayFromBottom?()
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil, let token {
                NotificationCenter.default.removeObserver(token)
                self.token = nil
                scrollView = nil
                lastOriginY = nil
            }
        }
    }
}
