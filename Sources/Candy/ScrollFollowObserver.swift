import SwiftUI
import AppKit

/// Watches the enclosing NSScrollView of a SwiftUI ScrollView and reports when
/// the user scrolls up (away from the bottom) or returns to the bottom.
struct ScrollFollowObserver: NSViewRepresentable {
    let onAwayFromBottom: () -> Void
    let onAtBottom: () -> Void
    /// Increment to request an AppKit-level scroll to the bottom. More
    /// reliable than ScrollViewProxy for very long LazyVStack histories whose
    /// bottom anchor may not be materialized yet.
    var bottomTick: Int = 0
    var autoScroll: Bool = true

    func makeNSView(context: Context) -> ObserverView {
        let v = ObserverView()
        v.onAwayFromBottom = onAwayFromBottom
        v.onAtBottom = onAtBottom
        v.bottomTick = bottomTick
        v.lastBottomTick = bottomTick
        v.autoScroll = autoScroll
        return v
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onAwayFromBottom = onAwayFromBottom
        nsView.onAtBottom = onAtBottom
        nsView.autoScroll = autoScroll
        nsView.attach()
        if nsView.bottomTick != bottomTick {
            nsView.bottomTick = bottomTick
            nsView.scrollToBottomSoon()
        }
    }

    final class ObserverView: NSView {
        var onAwayFromBottom: (() -> Void)?
        var onAtBottom: (() -> Void)?
        var bottomTick: Int = 0
        var lastBottomTick: Int = 0
        var autoScroll: Bool = true
        private weak var scrollView: NSScrollView?
        nonisolated(unsafe) private var token: NSObjectProtocol?
        nonisolated(unsafe) private var docToken: NSObjectProtocol?
        nonisolated(unsafe) private var clipToken: NSObjectProtocol?
        nonisolated(unsafe) private var gestureMonitor: Any?
        private var lastOriginY: CGFloat?
        /// Timestamp of the last real user scroll gesture (wheel/drag). While
        /// this is recent the user "owns" the scroll position: programmatic
        /// follow-scrolls must not run or they fight the hand (the trackpad
        /// momentum keeps delivering wheel events after the fingers lift).
        private var lastUserGestureAt: CFTimeInterval = 0
        private var lastProgrammaticScrollAt: CFTimeInterval = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.attach() }
            installGestureMonitor()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        deinit {
            if let m = gestureMonitor { NSEvent.removeMonitor(m) }
            if let t = token { NotificationCenter.default.removeObserver(t) }
            if let t = docToken { NotificationCenter.default.removeObserver(t) }
            if let t = clipToken { NotificationCenter.default.removeObserver(t) }
        }

        /// Local monitor for scroll wheel and drag: unlike NSApp.currentEvent
        /// inside a bounds notification, this reliably fires for every real
        /// user gesture, including trackpad momentum scrolling.
        private func installGestureMonitor() {
            guard gestureMonitor == nil else { return }
            gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDragged]) { [weak self] ev in
                guard let self, let win = self.window, ev.window === win else { return ev }
                self.noteUserGesture()
                return ev
            }
        }

        private func noteUserGesture() {
            lastUserGestureAt = CACurrentMediaTime()
        }

        private var userIsScrolling: Bool {
            CACurrentMediaTime() - lastUserGestureAt < 0.35
        }

        func scrollToBottomSoon() {
            // LazyVStack reports estimated heights first and settles a few
            // frames later; re-pin over that window so a switch/load never
            // lands mid-history. Each attempt re-checks autoScroll and the
            // user-gesture guard.
            for delay in [0.0, 0.05, 0.15, 0.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.scrollToBottomNow() }
            }
        }

        private func scrollToBottomNow() {
            guard autoScroll else { return }
            // Never yank the content while the user is actively scrolling or
            // the momentum is still coasting.
            guard !userIsScrolling else { return }
            attach()
            guard let sv = scrollView, let doc = sv.documentView else { return }
            let clip = sv.contentView
            let maxY = max(0, doc.frame.height - clip.bounds.height)
            lastProgrammaticScrollAt = CACurrentMediaTime()
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: maxY))
            sv.reflectScrolledClipView(clip)
        }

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
            lastOriginY = sv.contentView.bounds.origin.y
            token = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: sv.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleBoundsChange() }
            }
            // Content height (a newly loaded page, an older page prepended
            // above, streaming text) and viewport height change during layout.
            // Re-pin inside that same layout pass so no frame ever shows the
            // top of the transcript (or a shifted position) before snapping
            // back to the bottom.
            if let d = sv.documentView {
                docToken = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: d,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.handleContentResize() }
                }
            }
            clipToken = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: sv.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleContentResize() }
            }
        }

        /// Keeps a bottom-following transcript glued to the bottom when its
        /// content or viewport height changes, synchronously, so the wrong
        /// scroll position is never drawn.
        private func handleContentResize() {
            guard autoScroll, !userIsScrolling else { return }
            guard let sv = scrollView, let doc = sv.documentView else { return }
            let clip = sv.contentView
            let maxY = max(0, doc.frame.height - clip.bounds.height)
            if abs(clip.bounds.origin.y - maxY) < 0.5 { return }
            lastProgrammaticScrollAt = CACurrentMediaTime()
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: maxY))
            sv.reflectScrolledClipView(clip)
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
                // Only a real user gesture re-arms auto-follow; a programmatic
                // scroll landing at the bottom must not override an explicit
                // scroll-up by the user.
                if userIsScrolling { onAtBottom?() }
                return
            }
            // Scrolling up moves the visible origin toward the top (y decreases).
            // A recent wheel/drag gesture (or a drag in progress) means the user
            // moved it; programmatic scrolls and layout shifts never count.
            let dragging = NSApp.currentEvent?.type == .leftMouseDragged
            let movedByUser = userIsScrolling || dragging
            let notProgrammatic = CACurrentMediaTime() - lastProgrammaticScrollAt > 0.05
            if movedByUser, notProgrammatic, let last = lastOriginY, y < last - 0.5 {
                onAwayFromBottom?()
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                if let m = gestureMonitor { NSEvent.removeMonitor(m); gestureMonitor = nil }
                if let token { NotificationCenter.default.removeObserver(token); self.token = nil }
                if let t = docToken { NotificationCenter.default.removeObserver(t); self.docToken = nil }
                if let t = clipToken { NotificationCenter.default.removeObserver(t); self.clipToken = nil }
                scrollView = nil
                lastOriginY = nil
            }
        }
    }
}
