import SwiftUI
import CandyKit

struct TranscriptView: View {
    @ObservedObject var store: AppStore

    @ViewBuilder private var content: some View {
        if store.state.lines.isEmpty {
            Color.clear.frame(maxWidth: .infinity, minHeight: 1)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(store.state.lines.enumerated()), id: \.element.id) { idx, ln in
                    LineRowView(line: ln, prevKind: idx > 0 ? store.state.lines[idx - 1].kind : nil, idx: idx, fresh: idx == store.state.newest && ln.kind != .meta && !ln.text.isEmpty)
                        .id(ln.id)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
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
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        content
                    }
                }
                .onChange(of: store.state.lines.count) { _, _ in
                    if let last = store.state.lines.last {
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
    }
}

struct LineRowView: View {
    let line: Line
    let prevKind: LineKind?
    let idx: Int
    let fresh: Bool
    @State private var highlight: Bool = true

    private var padTop: CGFloat {
        switch line.kind {
        case .user: return idx > 0 ? 26 : 0
        case .assistant:
            if prevKind == .user { return 10 }
            if let p = prevKind, [.tool, .toolActive, .nested, .output, .meta, .hint, .error].contains(p) { return 16 }
            return 0
        case .tool, .toolActive:
            if let p = prevKind, [.assistant, .user, .output, .nested, .hint].contains(p) { return 12 }
            return 0
        case .output:
            if let p = prevKind, [.tool, .toolActive, .nested].contains(p) { return 4 }
            return 0
        case .meta: return 20
        case .hint: return 4
        case .error: return 12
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
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(fresh && highlight ? Color(red: 112/255, green: 104/255, blue: 88/255, opacity: 34/255) : .clear)
            )
            .padding(.top, padTop)
            .onAppear {
                guard fresh else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation(.easeOut(duration: 0.35)) { highlight = false }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 6) {
                Text(line.marker)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(markerColor)
                    .frame(width: 18, alignment: .leading)
                content
            }
            .padding(.top, padTop)
            .padding(.leading, line.kind == .nested ? 14 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(fresh && highlight ? Color(red: 112/255, green: 104/255, blue: 88/255, opacity: 34/255) : .clear)
            )
            .onAppear {
                guard fresh else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation(.easeOut(duration: 0.35)) { highlight = false }
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if line.kind == .assistant {
            MarkdownTextView(text: line.text)
        } else if line.kind == .tool || line.kind == .toolActive || line.kind == .nested {
            let (main, dur) = TextUtil.splitDuration(line.text)
            let (name, args) = TextUtil.splitCall(main)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(name)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(line.kind == .toolActive ? Theme.run : (line.kind == .tool ? Theme.ink : Theme.ink2))
                if !args.isEmpty || !dur.isEmpty {
                    Text(dur.isEmpty ? args : "\(args) · \(dur)")
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(line.kind == .nested ? Theme.muted : Theme.ink2)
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
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
