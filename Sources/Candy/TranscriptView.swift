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
                VStack(spacing: 10) {
                    LoadingIndicator()
                    Text("正在加载历史消息…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
            } else {
                Color.clear.frame(maxWidth: .infinity, minHeight: 1)
            }
        } else {
            let lastAssistant = lines.lastIndex(where: { $0.kind == .assistant })
            // Integer ids diff far cheaper than UUIDs for a 1000+ row transcript.
            ForEach(0..<lines.count, id: \.self) { idx in
                let ln = lines[idx]
                LineRowView(line: ln, prevKind: idx > 0 ? lines[idx - 1].kind : nil, idx: idx, fresh: idx == store.state.newest && ln.kind != .meta && !ln.text.isEmpty, streaming: store.state.running && ln.kind == .assistant && idx == lastAssistant, themeID: themes.themeID)
                    .equatable()
            }
        }
        if store.state.running {
            // Text column starts at 24pt (18pt marker + 6pt spacing); the
            // indicator's 16pt frame insets the 14pt circle by 1pt.
            LoadingIndicator()
                .padding(.top, 8)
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
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        // Lazy so a long history only materializes the visible
                        // lines: a plain VStack created hundreds of selectable text
                        // views (hundreds of MB of CoreAnimation backing stores).
                        LazyVStack(alignment: .leading, spacing: 2) {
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
                        .padding(.top, 28)
                        // Must be a real child INSIDE the scroll content: a
                        // background on the ScrollView (or on a LazyVStack row)
                        // lives outside the NSScrollView hierarchy, so walking
                        // superviews never finds it and the observer silently
                        // never attaches.
                        ScrollFollowObserver(
                            onAwayFromBottom: { if store.state.autoScroll { store.state.autoScroll = false } },
                            onAtBottom: { if !store.state.autoScroll { store.state.autoScroll = true } },
                            bottomTick: bottomTick,
                            autoScroll: store.state.autoScroll
                        )
                        .frame(width: 1, height: 1)
                    }
                }
                .defaultScrollAnchor(.bottom)
                .opacity(store.state.bootstrapped ? 1 : 0)
                // Follow the streaming message as its text grows, without a
                // whole-content GeometryReader preference firing every layout.
                .onChange(of: store.state.lines.last?.text.count ?? 0) { _, _ in
                    if store.state.autoScroll, store.state.running { followBottom(proxy) }
                }
                .onChange(of: store.state.lines.count) { _, _ in
                    if store.state.autoScroll { bottomTick &+= 1; pinToBottom(proxy, settle: true) }
                }
                .onChange(of: store.state.bootstrapped) { _, _ in
                    if store.state.bootstrapped { bottomTick &+= 1; pinToBottom(proxy, settle: true) }
                }
                .onChange(of: store.state.scrollTick) { _, _ in
                    bottomTick &+= 1; pinToBottom(proxy)
                }
                // When the composer height is measured/updated, the bottom
                // padding changes: keep the view pinned to the bottom so the
                // last message stays above the floating composer.
                .onChange(of: bottomInset) { _, _ in
                    if store.state.autoScroll { bottomTick &+= 1; followBottom(proxy) }
                }
                .onChange(of: store.state.current) { _, _ in
                    store.state.autoScroll = true
                    bottomTick &+= 1
                    pinToBottom(proxy, settle: true)
                }
                .onAppear {
                    store.state.autoScroll = true
                    bottomTick &+= 1
                    pinToBottom(proxy, settle: true)
                }
            }
        }
    }

    static let bottomAnchorID = "transcript-bottom"

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !store.state.lines.isEmpty else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom) }
        } else {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) { proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom) }
        }
    }

    /// Scrolls after the LazyVStack has actually laid out the new rows (an
    /// immediate scrollTo right after a history load targets an unrealized
    /// anchor and silently does nothing), with one follow-up after layout
    /// settles for very long histories.
    /// One deferred follow scroll per height change, cancelled by the
    /// autoScroll guard if the user scrolled up before it ran.
    private func followBottom(_ proxy: ScrollViewProxy) {
        let box = store
        DispatchQueue.main.async {
            guard box.state.autoScroll else { return }
            scrollToBottom(proxy, animated: false)
        }
    }

    private func pinToBottom(_ proxy: ScrollViewProxy, settle: Bool = false) {
        let box = store
        DispatchQueue.main.async {
            // The user may have scrolled up while this was queued; never yank
            // them back to the bottom in that case.
            guard box.state.autoScroll else { return }
            scrollToBottom(proxy, animated: false)
            if settle {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    guard box.state.autoScroll else { return }
                    scrollToBottom(proxy, animated: false)
                }
            }
        }
    }
}

struct LineRowView: View, Equatable {
    let line: Line
    let prevKind: LineKind?
    let idx: Int
    let fresh: Bool
    var streaming: Bool = false
    var themeID: String = ""
    @State private var highlight: Bool = true

    nonisolated static func == (lhs: LineRowView, rhs: LineRowView) -> Bool {
        lhs.line == rhs.line && lhs.prevKind == rhs.prevKind && lhs.idx == rhs.idx
            && lhs.fresh == rhs.fresh && lhs.streaming == rhs.streaming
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
            // AI progress messages: Sweet's one blank row between them
            // (base line height 19 + padTop 31 + spacing 2 = 52pt pitch).
            if prevKind == .assistant { return 31 }
            if let p = prevKind, [.tool, .toolActive, .nested, .output, .meta, .hint, .error].contains(p) { return 31 }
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
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.accent)
                    .frame(width: 3)
                Text(line.text)
                    .font(.system(size: Theme.readingSize))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(7)
                    .textSelection(.enabled)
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
            MarkdownTextView(text: line.text, streaming: streaming, highlight: fresh && highlight)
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
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = (t * 300).truncatingRemainder(dividingBy: 360)
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: max(1.8, size * 0.16), lineCap: .round))
                .frame(width: size, height: size)
                .rotationEffect(.degrees(angle))
        }
        .frame(width: size + 2, height: size + 2)
        .accessibilityLabel("加载中")
    }
}
