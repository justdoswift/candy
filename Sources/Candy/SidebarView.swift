import SwiftUI
import CandyKit

struct SidebarView: View {
    @ObservedObject var store: AppStore
    @State private var hoverProject: String = ""

    private var listContent: some View {
        VStack(spacing: 6) {
            ForEach(store.state.projects) { pr in
                ProjectRowView(store: store, project: pr, hoverProject: $hoverProject)
                if store.state.isExpanded(pr.path) {
                    ForEach(store.state.sessions(in: pr.path)) { row in
                        SessionRowView(store: store, row: row, indent: 38, idle: false)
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
        .padding(.top, 2)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if SnapshotContext.isRendering { Color.clear } else { WindowDragHandle() }
            }
            .frame(height: 42)
            if SnapshotContext.isRendering {
                listContent
            } else {
                ScrollView { listContent }
            }
            HStack(spacing: 6) {
                IconButton(symbol: "arrow.clockwise", help: "刷新") { store.refreshList() }
                Spacer()
                IconButton(symbol: "gearshape", help: "设置") { store.openSettings(.models) }
                if store.state.running {
                    IconButton(symbol: "square", help: "停止") { store.stop() }
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.top, 4)
            .padding(.bottom, 12)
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
        HStack(spacing: 8) {
            Button { store.toggleProject(project.path) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "折叠项目" : "展开项目")
            Text(project.name)
                .font(.system(size: 13))
                .foregroundStyle(active ? Theme.ink : Theme.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if hovered {
                MiniButton(symbol: "plus", help: "在此项目新建会话") { store.newSessionInProject(project.path) }
                MiniButton(symbol: "xmark", help: "移除项目") { store.closeProject(project.path) }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(
            Capsule().fill(active ? Color.white.opacity(0.82) : (hovered ? Color(hex: 0x17171A, alpha: 0.08) : .clear))
        )
        .contentShape(Capsule())
        .onTapGesture {
            store.selectProject(project.path)
            if !expanded { store.toggleProject(project.path) }
        }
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
                .frame(width: 22, height: 22)
                .background(Circle().fill(hover ? Color(hex: 0x17171A, alpha: 0.12) : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

struct SessionRowView: View {
    @ObservedObject var store: AppStore
    let row: SessionRow
    var indent: CGFloat = 28
    var idle: Bool = false
    @State private var hover = false

    private var selected: Bool { !idle && row.id == store.state.current }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(selected ? Color(hex: 0x201F1C, alpha: 0.93) : Color.white.opacity(0.78))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? Color.white.opacity(0.38) : Color(hex: 0x787264, alpha: 0.2), lineWidth: 1))
                Image(systemName: "terminal")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(selected ? Theme.panel : Theme.muted)
            }
            .frame(width: 18, height: 18)
            .opacity(idle ? 0.55 : 1)
            Text(row.title.isEmpty ? "新会话" : row.title)
                .font(.system(size: 13))
                .foregroundStyle(selected ? Theme.ink : (idle ? Theme.muted : Theme.ink2))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if hover {
                if idle {
                    MiniButton(symbol: "archivebox", help: "归档") { store.archiveSession(row.id) }
                } else {
                    MiniButton(symbol: "moon.zzz", help: "闲置") { store.putSessionIdle(row.id) }
                    MiniButton(symbol: "archivebox", help: "归档") { store.archiveSession(row.id) }
                }
            }
        }
        .padding(.leading, indent)
        .padding(.trailing, 8)
        .frame(height: 32)
        .background(
            Capsule().fill(selected ? Color.white.opacity(0.93) : (hover ? Color.white.opacity(0.77) : .clear))
        )
        .overlay(
            Capsule().stroke(selected ? Color.white.opacity(0.92) : .clear, lineWidth: 1)
        )
        .shadow(color: selected ? Color(red: 60/255, green: 56/255, blue: 48/255, opacity: 26/255) : .clear, radius: 4, x: 0, y: 2)
        .contentShape(Capsule())
        .onTapGesture {
            if idle { store.restoreSession(row.id) } else { store.open(row.id) }
        }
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
                store.state.idleExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(store.state.idleExpanded ? 90 : 0))
                        .frame(width: 12)
                    Text("闲置")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                    Text("\(store.state.idleSessions.count)")
                        .font(.system(size: 11))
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
