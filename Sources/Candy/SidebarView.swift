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
                IconButton(symbol: "gearshape", help: "设置") { store.openSettings(.models) }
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
                IconButton(symbol: "gauge.with.dots.needle.33percent", help: "资源占用") {
                    withAnimation(.easeOut(duration: 0.18)) { store.toggleResources() }
                }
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
                    .foregroundStyle(active ? Theme.ink : Theme.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fastTooltip(project.path)

            if hovered {
                MiniButton(symbol: "plus", help: "在此项目新建会话") { store.newSessionInProject(project.path) }
                MiniButton(symbol: "xmark", help: "移除项目") { store.closeProject(project.path) }
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: 32)
        .background(
            Capsule().fill(active ? Theme.selected.opacity(0.88) : (hovered ? Theme.hover.opacity(0.85) : .clear))
        )
        .contentShape(Capsule())
        .onHover { h in localHover = h; hoverProject = h ? project.path : (hoverProject == project.path ? "" : hoverProject) }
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
    private var title: String { row.title.isEmpty ? "新会话" : row.title }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    if idle { store.restoreSession(row.id) } else { store.open(row.id) }
                }
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(selected ? Theme.ink : Theme.raised.opacity(0.75))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? Theme.panel.opacity(0.35) : Theme.borderStrong.opacity(0.5), lineWidth: 1))
                        Image(systemName: "terminal")
                            .font(.system(size: 6.5, weight: .medium))
                            .foregroundStyle(selected ? Theme.panel : Theme.muted)
                    }
                    .frame(width: 12, height: 12)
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
            .fastTooltip(idle ? "恢复并打开：\(title)" : title)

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
        .background(
            Capsule().fill(selected ? Theme.selected.opacity(0.95) : (hover ? Theme.hover.opacity(0.8) : .clear))
        )
        .overlay(
            Capsule().stroke(selected ? Theme.raised.opacity(0.5) : .clear, lineWidth: 1)
        )
        .shadow(color: selected ? Color.black.opacity(Theme.isDark ? 0.25 : 0.10) : .clear, radius: 4, x: 0, y: 2)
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
            .fastTooltip(store.state.idleExpanded ? "折叠闲置会话" : "展开闲置会话")
            if store.state.idleExpanded {
                ForEach(store.state.idleSessions) { row in
                    SessionRowView(store: store, row: row, indent: 28, idle: true)
                }
            }
        }
        .padding(.top, 8)
    }
}
