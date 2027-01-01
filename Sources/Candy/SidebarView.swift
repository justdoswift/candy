import SwiftUI
import CandyKit

struct SidebarView: View {
    @ObservedObject var store: AppStore
    @State private var hoverProject: String = ""
    @State private var hoverUpdate = false

    private var listContent: some View {
        VStack(spacing: 4) {
            ForEach(store.state.projects) { pr in
                ProjectRowView(store: store, project: pr, hoverProject: $hoverProject)
                if store.state.isExpanded(pr.path) {
                    ForEach(store.state.sessions(in: pr.path)) { row in
                        SessionRowView(store: store, row: row, indent: 28, idle: false)
                    }
                }
            }
            if !store.state.projects.isEmpty && !store.state.ungroupedSessions.isEmpty {
                Color.clear.frame(height: 4)
            }
            ForEach(store.state.ungroupedSessions) { row in
                SessionRowView(store: store, row: row, indent: 28, idle: false)
            }
            if !store.state.idleSessions.isEmpty {
                IdleFoldView(store: store)
            }
        }
        .padding(.horizontal, 2)
        .padding(.top, 0)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if SnapshotContext.isRendering { Color.clear } else { WindowDragHandle() }
            }
            .frame(height: 36)
            if SnapshotContext.isRendering {
                listContent
            } else {
                ScrollView { listContent }
            }
            HStack(spacing: 6) {
                IconButton(symbol: "gearshape", help: "设置") { store.openSettings(.general) }
                IconButton(symbol: "gauge.with.dots.needle.33percent", help: "资源占用") {
                    withAnimation(.easeOut(duration: 0.18)) { store.toggleResources() }
                }
                if let ready = store.readyUpdate {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { store.state.updateDialogOpen = true }
                    } label: {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(Theme.accent)
                            .modifier(HoverGlassCircle(hovered: hoverUpdate, diameter: 26))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hoverUpdate = $0 }
                    .fastTooltip("新版本 \(ready.info.version) 已下载，点击更新")
                }
                Spacer()
            }
            .padding(.leading, 10)
            .padding(.trailing, 10)
            .padding(.top, 2)
            .padding(.bottom, 6)
        }
        .background(Theme.bg)
    }
}

struct ProjectRowView: View {
    @ObservedObject var store: AppStore
    let project: ProjectRow
    @Binding var hoverProject: String
    @State private var localHover = false

    private var hovered: Bool { localHover || hoverProject == project.path }
    private var active: Bool { store.state.activeProject == project.path }
    private var expanded: Bool { store.state.isExpanded(project.path) }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { store.toggleProject(project.path) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 20, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fastTooltip(expanded ? "折叠项目" : "展开项目")

            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    store.selectProject(project.path)
                    if !expanded { store.toggleProject(project.path) }
                }
            } label: {
                Text(project.name)
                    .font(.system(size: 11.5))
                    .foregroundStyle(hovered ? Theme.ink : Theme.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hovered {
                MiniButton(symbol: "plus", help: "在此项目新建会话") { store.newSessionInProject(project.path) }
                MiniButton(symbol: "xmark", help: "移除项目") { store.closeProject(project.path) }
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: 32)
        .background(
            Capsule().fill(hovered ? Theme.hover.opacity(0.85) : .clear)
        )
        .contentShape(Capsule())
        .onHover { h in localHover = h; hoverProject = h ? project.path : (hoverProject == project.path ? "" : hoverProject) }
    }
}

/// Selected sidebar row: Liquid Glass capsule on macOS 26+, quiet card fallback.
/// Hover stays a light tint so it never outshines the selection.
struct GlassRowSurface: ViewModifier {
    let selected: Bool
    let hovered: Bool

    func body(content: Content) -> some View {
        if selected {
            if #available(macOS 26.0, *), !SnapshotContext.isRendering {
                content.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                content.background(
                    Capsule().fill(Theme.selected.opacity(0.95))
                        .overlay(Capsule().stroke(Theme.raised.opacity(0.5), lineWidth: 1))
                        .shadow(color: Color.black.opacity(Theme.isDark ? 0.25 : 0.10), radius: 4, x: 0, y: 2)
                )
            }
        } else {
            content.background(Capsule().fill(hovered ? Theme.hover.opacity(0.8) : .clear))
        }
    }
}

struct MiniButton: View {
    let symbol: String
    var help: String = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.ink2)
                .modifier(HoverGlassCircle(hovered: hover, diameter: 22))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .fastTooltip(help)
    }
}

struct SessionRowView: View {
    @ObservedObject var store: AppStore
    let row: SessionRow
    var indent: CGFloat = 28
    var idle: Bool = false
    @State private var hover = false

    private var selected: Bool { !idle && row.id == store.state.current }
    private var running: Bool { store.state.isRunning(row.id) }
    private var title: String { row.title.isEmpty ? "新会话" : row.title }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if idle {
                    withAnimation(.easeOut(duration: 0.18)) { store.restoreSession(row.id) }
                } else {
                    store.open(row.id)
                }
            } label: {
                HStack(spacing: 8) {
                    if running {
                        // Running: the little unread dot breathes instead of
                        // swapping the session icon for a spinner.
                        RunningDot()
                    } else if store.state.isUnread(row.id) {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 6, height: 6)
                            .accessibilityLabel("未读")
                    } else {
                        Color.clear.frame(width: 6, height: 6)
                    }
                    KiwiLogo(size: 14)
                        .opacity(idle ? 0.55 : 1)
                    Text(title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(selected ? Theme.ink : (idle ? Theme.muted : Theme.ink2))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.leading, indent)
                .padding(.trailing, hover ? 0 : 8)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fastTooltip(title)

            if hover {
                if idle {
                    MiniButton(symbol: "archivebox", help: "归档") {
                        withAnimation(.easeOut(duration: 0.18)) { store.archiveSession(row.id) }
                    }
                } else {
                    MiniButton(symbol: "moon.zzz", help: "闲置") {
                        withAnimation(.easeOut(duration: 0.18)) { store.putSessionIdle(row.id) }
                    }
                    MiniButton(symbol: "archivebox", help: "归档") {
                        withAnimation(.easeOut(duration: 0.18)) { store.archiveSession(row.id) }
                    }
                }
            }
        }
        .padding(.trailing, 4)
        .frame(height: 32)
        .modifier(GlassRowSurface(selected: selected, hovered: hover))
        .contentShape(Capsule())
        .contextMenu {
            if idle {
                Button("恢复") { store.restoreSession(row.id) }
                Button("归档") { store.archiveSession(row.id) }
            } else {
                Button("闲置") { store.putSessionIdle(row.id) }
                Button("归档") { store.archiveSession(row.id) }
            }
        }
        .onHover { hover = $0 }
    }
}

/// Small breathing dot shown in place of the unread dot while a session is
/// running.
private struct RunningDot: View {
    @State private var on = false
    var body: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: 6, height: 6)
            .scaleEffect(on ? 1.25 : 0.7)
            .opacity(on ? 1 : 0.35)
            .accessibilityLabel("运行中")
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

struct IdleFoldView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { store.state.idleExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(store.state.idleExpanded ? 90 : 0))
                        .frame(width: 12)
                    Text("闲置")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                    Text("\(store.state.idleSessions.count)")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.muted)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if store.state.idleExpanded {
                ForEach(store.state.idleSessions) { row in
                    SessionRowView(store: store, row: row, indent: 28, idle: true)
                }
            }
        }
        .padding(.top, 8)
    }
}
