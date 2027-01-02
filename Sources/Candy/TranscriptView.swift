import SwiftUI
import CandyKit

struct TranscriptView: View {
    @ObservedObject var store: AppStore
    var bottomInset: CGFloat = 0
    @EnvironmentObject private var themes: ThemeController
    @State private var bottomTick: Int = 0

    @ViewBuilder private var rows: some View {
        let lines = store.state.lines
        if lines.isEmpty {
            if store.state.pending == .load {
                ArcSpinner(size: 18)
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
            } else {
                Color.clear.frame(maxWidth: .infinity, minHeight: 1)
            }
        } else {
            let lastAssistant = lines.lastIndex(where: { $0.kind == .assistant })
            // Top sentinel: only materialized once the user scrolls up to it,
            // which is what asks for the next older page (never on open).
            if store.state.historyHasMore || store.state.historyLoading {
                HistoryTopLoader(loading: store.state.historyLoading)
            }
            // A freshly loaded page is revealed from the bottom in small
            // chunks (see revealCount): building ~19 visible rows in one frame
            // cost ~50ms and made opening a long session hitch.
            let all = Array(lines.enumerated())
            let start = store.state.revealCount >= all.count ? 0 : max(0, all.count - store.state.revealCount)
            // Stable per-message identity: index ids let a reloaded/switched
            // session reuse the previous rows' views and cached heights, which
            // rendered new text over old positions.
            ForEach(Array(all[start...]), id: \.element.id) { idx, ln in
                // The empty assistant placeholder only marks where the reply
                // will stream in; rendering it would leave a blank block
                // between the user's message and the loading dots.
                if !(ln.kind == .assistant && ln.text.isEmpty) {
                    LineRowView(line: ln, prevKind: Self.previousKind(in: lines, before: idx), idx: idx, fresh: idx == store.state.newest && ln.kind != .meta && !ln.text.isEmpty, streaming: store.state.running && ln.kind == .assistant && idx == lastAssistant, revealPaused: !store.state.autoScroll, themeID: themes.renderToken)
                        .equatable()
                }
            }
        }
        if store.state.running {
            // Text column starts at 24pt (18pt marker + 6pt spacing).
            LoadingIndicator()
                .padding(.top, 12)
                .padding(.leading, 23)
        }
    }

    /// Offscreen snapshot rendering: a plain VStack so ImageRenderer lays out
    /// every line.
    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            rows
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 28)
        .padding(.bottom, 16 + bottomInset)
    }

    var body: some View {
        if SnapshotContext.isRendering {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                content
            }
        } else {
            // The ScrollView stays mounted while a session opens: swapping it
            // out for a spinner and recreating it when the lines arrive cost
            // ~45ms of NSScrollView setup right when the content appeared.
            ScrollView {
                // Lazy so a long history only materializes the visible lines.
                // It must stay the scroll view's own content: wrapped in a
                // VStack the stack asks for the full height and every row is
                // built at once (opening a long session stalled ~90ms).
                ZStack(alignment: .topLeading) {
                    // A plain VStack (not Lazy): the transcript is paged, so only the
                    // loaded window is ever laid out, and every row has its exact height
                    // up front. LazyVStack estimated the heights of off-screen rows and
                    // corrected them while scrolling up, which shifted the visible text
                    // by tens to hundreds of points each time an older row materialized.
                    VStack(alignment: .leading, spacing: 2) {
                        rows
                        // Bottom padding inside the lazy content, then the scroll
                        // anchor at the very end so scrolling to bottom clears
                        // the floating composer.
                        Color.clear.frame(height: 16 + bottomInset)
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottomAnchorID)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Must be a real child INSIDE the scroll content (a
                    // background on the ScrollView lives outside the
                    // NSScrollView hierarchy) AND outside the LazyVStack: as a
                    // lazy row it was recycled once the user scrolled far up,
                    // so the observer detached and never reported reaching the
                    // top again (older history stopped loading).
                    ScrollFollowObserver(
                        onAwayFromBottom: { if store.state.autoScroll { store.state.autoScroll = false } },
                        onAtBottom: { if !store.state.autoScroll { store.state.autoScroll = true } },
                        onNearTop: { store.loadOlderHistory() },
                        onScrollingChange: { store.state.userScrolling = $0 },
                        bottomTick: bottomTick,
                        autoScroll: store.state.autoScroll,
                        prependTick: store.state.prependTick
                    )
                    .frame(width: 1, height: 1)
                }
                .padding(.top, 28)
            }
            // Start a freshly created scroll view at the bottom: otherwise it
            // lays out the top rows first and only then jumps down, building
            // the history twice when a session opens.
            .defaultScrollAnchor(.bottom)
            // Reveal a freshly loaded page chunk by chunk so no single frame
            // has to build every visible row at once.
            .task(id: store.state.revealTick) {
                let sid = store.state.current
                let total = store.state.lines.count
                if store.state.revealCount >= total { return }
                while !Task.isCancelled {
                    let cur = store.state.revealCount
                    if cur >= total { break }
                    try? await Task.sleep(nanoseconds: 16_000_000)
                    guard !Task.isCancelled, store.state.current == sid else { return }
                    let now = store.state.revealCount
                    if now >= total { break }
                    store.state.revealCount = min(total, now + 2)
                }
                if !Task.isCancelled, store.state.current == sid { store.state.revealCount = Int.max }
            }
            .opacity(store.state.bootstrapped && store.state.pending != .load ? 1 : 0)
            .overlay {
                if store.state.pending == .load {
                    // Opening a session: a centered rotating-circle loading in
                    // the whole panel while the history is fetched (kept up at
                    // least one spinner turn). No text.
                    ArcSpinner(size: 18)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .opacity(store.state.bootstrapped ? 1 : 0)
                }
            }
            // One scroll path only (the AppKit-backed observer below): it
            // checks autoScroll and skips while a user gesture is in flight,
            // so it never fights the trackpad.
            .onChange(of: store.state.lines.last?.text.count ?? 0) { _, _ in
                if store.state.autoScroll, store.state.running { bottomTick &+= 1 }
            }
            .onChange(of: store.state.lines.count) { _, _ in
                if store.state.autoScroll { bottomTick &+= 1 }
            }
            .onChange(of: store.state.bootstrapped) { _, _ in
                if store.state.bootstrapped { bottomTick &+= 1 }
            }
            .onChange(of: store.state.scrollTick) { _, _ in
                bottomTick &+= 1
            }
            // Older history was prepended above the visible rows: stay pinned
            // to the bottom only while following the tail; never yank a user
            // who has scrolled up to read.
            .onChange(of: store.state.prependTick) { _, _ in
                if store.state.autoScroll { bottomTick &+= 1 }
            }
            // When the composer height is measured/updated, the bottom
            // padding changes: keep the view pinned to the bottom so the
            // last message stays above the floating composer.
            .onChange(of: bottomInset) { _, _ in
                if store.state.autoScroll { bottomTick &+= 1 }
            }
            .onChange(of: store.state.current) { _, _ in
                store.state.autoScroll = true
                bottomTick &+= 1
            }
            .onAppear {
                store.state.autoScroll = true
                bottomTick &+= 1
            }
        }
    }

    /// Previous visible row kind for spacing. Loaded history inserts
    /// zero-height `.gap` rows after assistant messages; they must not count
    /// as the previous block or progress messages would lose their gap.
    private static func previousKind(in lines: [Line], before idx: Int) -> LineKind? {
        var j = idx - 1
        while j >= 0 {
            if lines[j].kind != .gap { return lines[j].kind }
            j -= 1
        }
        return nil
    }

    static let bottomAnchorID = "transcript-bottom"
}

/// Liquid Glass bar marking a user message (neutral fallback when glass is
/// unavailable or rendering offscreen snapshots).
private struct UserMessageMarker: View {
    var body: some View {
        Group {
            if #available(macOS 26.0, *), !SnapshotContext.isRendering {
                Color.clear
                    .frame(width: 3)
                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 1.5))
            } else {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.ink.opacity(0.22))
                    .frame(width: 3)
            }
        }
        .frame(width: 3)
    }
}

struct LineRowView: View, Equatable {
    let line: Line
    let prevKind: LineKind?
    let idx: Int
    let fresh: Bool
    var streaming: Bool = false
    /// User is reading scrolled-up history: pause the streaming typewriter.
    var revealPaused: Bool = false
    var themeID: String = ""
    @State private var highlight: Bool = true

    nonisolated static func == (lhs: LineRowView, rhs: LineRowView) -> Bool {
        lhs.line == rhs.line && lhs.prevKind == rhs.prevKind && lhs.idx == rhs.idx
            && lhs.fresh == rhs.fresh && lhs.streaming == rhs.streaming
            && lhs.revealPaused == rhs.revealPaused
            && lhs.themeID == rhs.themeID
    }

    /// Neighbouring blocks keep the compact Candy spacing; assistant replies
    /// and progress messages (including the first one after a user message)
    /// share the same roomy one-blank-row gap.
    private var padTop: CGFloat {
        switch line.kind {
        case .user: return idx > 0 ? 12 : 0
        case .assistant:
            if prevKind == .user { return 31 }
            // AI progress messages: one blank row plus a little extra between
            // them (base line height 19 + padTop 37 + spacing 2 = 58pt pitch).
            if prevKind == .assistant { return 37 }
            if let p = prevKind, [.tool, .toolActive, .nested, .output, .meta, .hint, .error].contains(p) { return 37 }
            return 0
        case .tool, .toolActive:
            if let p = prevKind, [.assistant, .user, .output, .nested, .hint].contains(p) { return 6 }
            return 0
        case .output:
            if let p = prevKind, [.tool, .toolActive, .nested].contains(p) { return 2 }
            return 0
        case .meta: return 10
        case .hint: return 2
        case .error: return 6
        default: return 0
        }
    }

    private var fontSize: CGFloat {
        switch line.kind {
        case .meta: return 12
        case .output, .nested: return 13
        case .hint: return 12.5
        default: return 16
        }
    }

    private var contentColor: Color {
        switch line.kind {
        case .user, .assistant: return Theme.ink
        case .tool: return Theme.ink2
        case .toolActive: return Theme.run
        case .error: return Theme.err
        case .output: return Theme.muted
        case .hint: return Theme.ink2
        default: return Theme.muted
        }
    }

    private var markerColor: Color {
        switch line.kind {
        case .user: return Theme.accent
        case .toolActive: return Theme.run
        case .error: return Theme.err
        case .tool: return Theme.ink2
        default: return Theme.muted
        }
    }

    var body: some View {
        if line.kind == .gap {
            EmptyView()
        } else if line.kind == .user {
            HStack(alignment: .top, spacing: 8) {
                UserMessageMarker()
                VStack(alignment: .leading, spacing: 6) {
                    if !line.text.isEmpty {
                        Text(line.text)
                            .font(.system(size: Theme.readingSize))
                            .foregroundStyle(Theme.ink)
                            .lineSpacing(7)
                            .textSelection(.enabled)
                    }
                    if !line.images.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(Array(line.images.enumerated()), id: \.offset) { _, p in
                                UserImageThumbnail(path: p)
                            }
                        }
                    }
                }
                .padding(.leading, 13)
                .padding(.trailing, 10)
                .padding(.vertical, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(fresh && highlight ? Theme.accent.opacity(0.18) : .clear)
                    .padding(.horizontal, -4)
                    .padding(.vertical, -2)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, padTop)
            .onAppear { runHighlight() }
            .onChange(of: fresh) { _, _ in runHighlight() }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if line.dividerBefore {
                    Rectangle()
                        .fill(Theme.hair)
                        .frame(height: 1)
                        .padding(.top, 7)
                        .padding(.bottom, 6)
                }
                HStack(alignment: .top, spacing: 6) {
                    Text(line.marker)
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(markerColor)
                        .frame(width: 18, alignment: .leading)
                    if line.kind == .assistant {
                        content
                    } else {
                        content
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(fresh && highlight ? Theme.accent.opacity(0.18) : .clear)
                                    .padding(.horizontal, -6)
                                    .padding(.vertical, -2)
                            )
                    }
                }
                .padding(.top, line.dividerBefore ? 0 : padTop)
                .padding(.leading, line.kind == .nested ? 14 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear { runHighlight() }
            .onChange(of: fresh) { _, _ in runHighlight() }
        }
    }

    /// Runs the warm highlight only for the freshly arrived row; old rows that
    /// scroll into view do no work (no per-row Task is created).
    private func runHighlight() {
        guard fresh else { return }
        highlight = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            withAnimation(.easeOut(duration: 0.35)) { highlight = false }
        }
    }

    @ViewBuilder private var content: some View {
        if line.kind == .assistant {
            MarkdownTextView(text: line.text, themeID: themeID, streaming: streaming, highlight: fresh && highlight, revealPaused: revealPaused)
        } else if line.kind == .tool || line.kind == .toolActive {
            // Sweet-style one-line tool summary (运行了 1 个命令，查看了 2 个文件 …).
            Text(line.text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(line.kind == .toolActive ? Theme.run : Theme.ink2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if line.kind == .nested {
            let (main, dur) = TextUtil.splitDuration(line.text)
            let (name, args) = TextUtil.splitCall(main)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(name)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(Theme.ink2)
                if !args.isEmpty || !dur.isEmpty {
                    Text(dur.isEmpty ? args : "\(args) · \(dur)")
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .textSelection(.enabled)
        } else {
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: fontSize, design: .monospaced))
                .foregroundStyle(contentColor)
                .textSelection(.enabled)
        }
    }
}

/// Left-aligned loading icon shown at the bottom of the transcript while a
/// turn is running (no text).
struct LoadingIndicator: View {
    var size: CGFloat = 14
    /// Eclipse-style: two dots breathing in opposite phase, one small and
    /// muted, one larger and bright (~1.1s cycle).
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = (sin(t * 2 * Double.pi / 1.1) + 1) / 2
            let small = 0.55 + 0.45 * (1 - phase)
            let big = 0.55 + 0.45 * phase
            HStack(spacing: size * 0.2) {
                Circle()
                    .fill(Theme.muted.opacity(0.6))
                    .frame(width: size * 0.56, height: size * 0.56)
                    .scaleEffect(small)
                Circle()
                    .fill(Theme.ink2)
                    .frame(width: size * 0.84, height: size * 0.84)
                    .scaleEffect(big)
            }
            .frame(width: size * 1.8, height: size)
        }
        .frame(width: size * 1.8, height: size)
        .accessibilityLabel("加载中")
    }
}

/// Fixed-height row above the transcript that asks for the next older page
/// when it scrolls into view. Reserving its height means the spinner appearing
/// never shifts the rows the user is reading.
private struct HistoryTopLoader: View {
    var loading: Bool
    var body: some View {
        HStack(spacing: 0) {
            if loading {
                ArcSpinner(size: 12)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .center)
    }
}

/// Rotating arc. One full turn takes LoadingTiming.spinnerTurnSeconds, and the
/// rotation starts at 0 on appear so a loading shown for one turn reads as a
/// complete circle.
struct ArcSpinner: View {
    var size: CGFloat = 14
    @State private var startedAt: Date = Date()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(startedAt))
            let angle = (elapsed / LoadingTiming.spinnerTurnSeconds * 360).truncatingRemainder(dividingBy: 360)
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: max(1.8, size * 0.16), lineCap: .round))
                .frame(width: size, height: size)
                .rotationEffect(.degrees(angle))
        }
        .frame(width: size + 2, height: size + 2)
        .accessibilityLabel("加载中")
        .onAppear { startedAt = Date() }
    }
}
