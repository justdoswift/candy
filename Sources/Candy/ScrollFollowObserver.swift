import SwiftUI
import AppKit

/// Watches the enclosing NSScrollView of a SwiftUI ScrollView and reports when
/// the user scrolls up (away from the bottom) or returns to the bottom.
struct ScrollFollowObserver: NSViewRepresentable {
    let onAwayFromBottom: () -> Void
    let onAtBottom: () -> Void
    /// The user scrolled up to the very top: ask for the next older page.
    var onNearTop: () -> Void = {}
    /// Reports when the user's scroll gesture / inertia starts and settles.
    var onScrollingChange: (Bool) -> Void = { _ in }
    /// Increment to request an AppKit-level scroll to the bottom. More
    /// reliable than ScrollViewProxy for very long LazyVStack histories whose
    /// bottom anchor may not be materialized yet.
    var bottomTick: Int = 0
    var autoScroll: Bool = true
    /// Bumped when an older history page was prepended above the visible rows:
    /// while the user is reading scrolled-up content, keep what they see in
    /// place instead of letting the new rows push it down.
    var prependTick: Int = 0

    func makeNSView(context: Context) -> ObserverView {
        let v = ObserverView()
        v.onAwayFromBottom = onAwayFromBottom
        v.onAtBottom = onAtBottom
        v.onNearTop = onNearTop
        v.onScrollingChange = onScrollingChange
        v.bottomTick = bottomTick
        v.lastBottomTick = bottomTick
        v.autoScroll = autoScroll
        v.prependTick = prependTick
        return v
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onAwayFromBottom = onAwayFromBottom
        nsView.onAtBottom = onAtBottom
        nsView.onNearTop = onNearTop
        nsView.onScrollingChange = onScrollingChange
        nsView.autoScroll = autoScroll
        nsView.attach()
        if nsView.prependTick != prependTick {
            nsView.prependTick = prependTick
            nsView.pendingPrepend = true
            nsView.prependCompensateUntil = CACurrentMediaTime() + 0.6
        }
        if nsView.bottomTick != bottomTick {
            nsView.bottomTick = bottomTick
            nsView.scrollToBottomSoon()
        }
    }

    final class ObserverView: NSView {
        var onAwayFromBottom: (() -> Void)?
        var onAtBottom: (() -> Void)?
        var onNearTop: (() -> Void)?
        var onScrollingChange: ((Bool) -> Void)?
        private var scrollActive = false
        private var scrollSettle: DispatchWorkItem?
        var bottomTick: Int = 0
        var lastBottomTick: Int = 0
        var autoScroll: Bool = true
        var prependTick: Int = 0
        /// Set when a prepended page is about to grow the document above the
        /// visible rows; consumed by the next height change.
        var pendingPrepend: Bool = false
        /// While a prepended page's LazyVStack heights settle over the next
        /// frames, keep compensating every height change so the reading
        /// position does not drift.
        var prependCompensateUntil: CFTimeInterval = 0
        private var lastDocHeight: CGFloat = 0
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
        /// Cooldown for reaching the top: one deliberate scroll-up loads one
        /// page, a burst of wheel events at the top does not queue more.
        private var lastNearTopAt: CFTimeInterval = 0
        /// After an older page is inserted and the offset is corrected, any
        /// leftover trackpad inertia would keep scrolling from the new offset
        /// and carry the view into the freshly loaded rows. Swallow the rest
        /// of that momentum stream (direct finger drags still work).
        private var dropMomentum = false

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
                if ev.type == .scrollWheel, self.dropMomentum {
                    if ev.momentumPhase != [] { return nil }
                    // Momentum ended (or a new finger gesture began).
                    self.dropMomentum = false
                }
                self.noteUserGesture()
                return ev
            }
        }

        private func noteUserGesture() {
            lastUserGestureAt = CACurrentMediaTime()
            if !scrollActive {
                scrollActive = true
                onScrollingChange?(true)
            }
            scrollSettle?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.scrollActive = false
                self.onScrollingChange?(false)
            }
            scrollSettle = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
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
            lastDocHeight = sv.documentView?.frame.height ?? 0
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

        /// Keeps the transcript stable when its content or viewport height
        /// changes: pinned to the bottom while following the tail, or holding
        /// the reading position when an older page is prepended above it.
        private func handleContentResize() {
            guard let sv = scrollView, let doc = sv.documentView else { return }
            let clip = sv.contentView
            let h = doc.frame.height
            let prev = lastDocHeight
            lastDocHeight = h
            if abs(h - prev) > 0.5 {
            }
            if autoScroll, !userIsScrolling {
                pendingPrepend = false
                let maxY = max(0, h - clip.bounds.height)
                if abs(clip.bounds.origin.y - maxY) < 0.5 { return }
                lastProgrammaticScrollAt = CACurrentMediaTime()
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: maxY))
                sv.reflectScrolledClipView(clip)
                return
            }
            // An older page was inserted above the visible rows: shift the
            // scroll offset by the same amount so what the user is reading
            // stays exactly where it is (the new rows appear silently above).
            // Do this even while a gesture/momentum is still coasting —
            // skipping it left the view at offset 0, i.e. jumped to the top of
            // the freshly loaded page.
            let settling = pendingPrepend || CACurrentMediaTime() < prependCompensateUntil
            if settling, prev > 0, abs(h - prev) > 0.5 {
                pendingPrepend = false
                let y = max(0, clip.bounds.origin.y + (h - prev))
                lastProgrammaticScrollAt = CACurrentMediaTime()
                let beforeY = clip.bounds.origin.y
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
                sv.reflectScrolledClipView(clip)
                if userIsScrolling { dropMomentum = true }
                // Never chain another page here: the loaded page moved the
                // reading position down, and only a new scroll-up to the top
                // may ask for more history.
            }
        }

        private func handleBoundsChange() {
            guard let sv = scrollView else { return }
            let clip = sv.contentView
            let visible = clip.documentVisibleRect
            let docHeight = sv.documentView?.frame.height ?? 0
            let distance = max(0, docHeight - visible.maxY)
            let y = visible.origin.y
            if let last = lastOriginY, abs(y - last) > 1 {
            }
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
            // Reaching the top asks for older history: either by a real
            // gesture, or while scrolled away from the bottom (autoScroll is
            // only cleared by a user scroll-up), which also covers a gesture
            // whose momentum stopped right at the top. A programmatic scroll
            // or the initial layout at offset 0 never triggers it.
            if y <= 40, movedByUser || !autoScroll {
                let now = CACurrentMediaTime()
                if now - lastNearTopAt >= 0.45 {
                    lastNearTopAt = now
                    onNearTop?()
                }
            }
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
