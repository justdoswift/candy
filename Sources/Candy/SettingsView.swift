import SwiftUI
import CandyKit

/// Glass surface for a settings row/tab: regular glass with accent tint when
/// selected, clear light glass on hover, nothing otherwise.
struct SettingsItemSurface: ViewModifier {
    let selected: Bool
    let hovered: Bool
    var radius: CGFloat = 9

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering {
            if selected {
                content.glassEffect(.regular.tint(Theme.accent.opacity(0.05)).interactive(), in: RoundedRectangle(cornerRadius: radius))
            } else {
                // Hover stays a quiet tinted fill, never competing with the selected glass.
                content.background(
                    RoundedRectangle(cornerRadius: radius)
                        .fill(hovered ? Theme.ink.opacity(0.05) : .clear)
                )
            }
        } else {
            content.background(
                RoundedRectangle(cornerRadius: radius)
                    .fill(
                        selected ? Theme.accent.opacity(0.06)
                        : (hovered ? Theme.ink.opacity(0.04) : .clear)
                    )
            )
        }
    }
}

struct SettingsOverlay: View {
    @ObservedObject var store: AppStore
    @EnvironmentObject private var themes: ThemeController
    @State private var hoverTab: SettingsTab?
    @State private var hoveredModel: String?
    @State private var hoveredArchive: String?
    @State private var hoveredTheme: String?

    var body: some View {
        ZStack {
            Color.black.opacity(Theme.isDark ? 0.45 : 0.18)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.16)) { store.state.settingsOpen = false }
                }
            HStack(spacing: 0) {
                sidebar
                Rectangle().fill(Theme.hair).frame(width: 1)
                contentColumn
            }
            .frame(width: 640, height: 440)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .modifier(GlassSurface(radius: 18))
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("设置")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 10)

            ForEach(SettingsTab.allCases, id: \.self) { tab in
                let sel = store.state.settingsTab == tab
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { store.state.settingsTab = tab }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(sel ? Theme.ink : Theme.muted)
                            .frame(width: 16)
                        Text(tab.title)
                            .font(.system(size: 12.5, weight: sel ? .medium : .regular))
                            .foregroundStyle(sel ? Theme.ink : Theme.ink2)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .modifier(SettingsItemSurface(selected: sel, hovered: hoverTab == tab, radius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hoverTab = tab }
                    else if hoverTab == tab { hoverTab = nil }
                }
                .fastTooltip(tab.title)
                .padding(.horizontal, 8)
            }
            Spacer()
            Text("Candy \(CandyVersion.version)")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.muted.opacity(0.8))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
        .frame(width: 150)
        .background(Theme.bg.opacity(0.38))
    }

    @ViewBuilder private var contentColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pageTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(pageSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                MiniButton(symbol: "xmark", help: "关闭") {
                    withAnimation(.easeOut(duration: 0.16)) { store.state.settingsOpen = false }
                }
            }
            switch store.state.settingsTab {
            case .theme: themePage
            case .models: modelsPage
            case .archive: archivePage
            case .about: aboutPage
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.15), value: store.state.settingsTab)
    }

    private var pageTitle: String {
        switch store.state.settingsTab {
        case .theme: "主题"
        case .models: "模型"
        case .archive: "归档"
        case .about: "关于"
        }
    }

    private var pageSubtitle: String {
        switch store.state.settingsTab {
        case .theme: "Rex 主题，选中立即应用"
        case .models: "选择对话使用的模型"
        case .archive: "已归档的会话，可恢复或删除"
        case .about: "版本与运行环境"
        }
    }

    @ViewBuilder private var themePage: some View {
        let light = themes.themes.filter { !$0.dark }
        let dark = themes.themes.filter { $0.dark }
        let list = VStack(alignment: .leading, spacing: 4) {
            sectionHeader("浅色")
            ForEach(light) { t in themeRow(t) }
            sectionHeader("深色").padding(.top, 8)
            ForEach(dark) { t in themeRow(t) }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        if SnapshotContext.isRendering { list } else { ScrollView { list }.padding(.horizontal, -5) }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 8)
            .padding(.top, 4)
    }

    private func themeRow(_ t: RexTheme) -> some View {
        let selected = t.id == themes.themeID
        return Button {
            withAnimation(.easeOut(duration: 0.18)) { themes.select(t.id) }
        } label: {
            HStack(spacing: 10) {
                ThemeSwatch(theme: t)
                Text(t.name)
                    .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? Theme.ink : Theme.ink2)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .modifier(SettingsItemSurface(selected: selected, hovered: hoveredTheme == t.id, radius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredTheme = t.id }
            else if hoveredTheme == t.id { hoveredTheme = nil }
        }
        .fastTooltip(t.name)
    }

    @ViewBuilder private var modelsPage: some View {
        if store.state.models.isEmpty {
            emptyState(symbol: "cpu", title: "暂无可用模型", detail: "检查 KIWI_BASE_URL 后重试")
        } else {
            let list = VStack(spacing: 3) {
                ForEach(store.state.models) { m in
                    let sel = m.id == store.state.model
                    Button { store.selectModel(m.id) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(sel ? Theme.accent : .clear)
                                .frame(width: 12)
                            Text(m.id)
                                .font(.system(size: 12.5, weight: sel ? .medium : .regular))
                                .foregroundStyle(sel ? Theme.ink : Theme.ink2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            if m.context > 0 {
                                Text("\(m.context / 1000)k")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .modifier(SettingsItemSurface(selected: sel, hovered: hoveredModel == m.id, radius: 9))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hoveredModel = m.id }
                        else if hoveredModel == m.id { hoveredModel = nil }
                    }
                    .fastTooltip(m.id)
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            if SnapshotContext.isRendering { list } else { ScrollView { list }.padding(.horizontal, -5) }
        }
    }

    @ViewBuilder private var archivePage: some View {
        if store.state.archivedSessions.isEmpty {
            emptyState(symbol: "archivebox", title: "暂无归档会话", detail: "在侧栏会话上悬停或右键可归档")
        } else {
            let list = VStack(spacing: 4) {
                ForEach(store.state.archivedSessions) { row in
                    HStack(spacing: 8) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title.isEmpty ? "新会话" : row.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text(row.id)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button("恢复") { store.restoreSession(row.id) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .modifier(GlassPill(radius: 12))
                            .contentShape(Capsule())
                            .fastTooltip("恢复会话")
                        Button("删除") { store.deleteArchivedSession(row.id) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.err)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .modifier(GlassPill(radius: 12))
                            .contentShape(Capsule())
                            .fastTooltip("删除会话")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .modifier(SettingsItemSurface(selected: false, hovered: hoveredArchive == row.id, radius: 10))
                    .onHover { inside in
                        if inside { hoveredArchive = row.id }
                        else if hoveredArchive == row.id { hoveredArchive = nil }
                    }
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            if SnapshotContext.isRendering { list } else { ScrollView { list }.padding(.horizontal, -5) }
        }
    }

    private var aboutPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(Theme.ink)
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.panel)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Candy")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text("版本 \(CandyVersion.version)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
            }
            .padding(.bottom, 4)
            Rectangle().fill(Theme.hair).frame(height: 1)
            aboutRow("Agent", store.binaryLabel)
            aboutRow("模型", store.state.model.isEmpty ? "—" : store.state.model)
            aboutRow("工作目录", store.state.repo.isEmpty ? "—" : store.state.repo)
            aboutRow("配置", "KIWI_BASE_URL / KIWI_API_KEY / KIWI_MODEL")
            Rectangle().fill(Theme.hair).frame(height: 1)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("更新")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                    Text(updateStatusText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if store.readyUpdate != nil {
                    Button("更新并重启") {
                        withAnimation(.easeOut(duration: 0.18)) { store.state.updateDialogOpen = true }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accentInk)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Theme.accent))
                    .contentShape(Capsule())
                } else {
                    Button(updateBusy ? "检查中…" : "检查更新") {
                        Task { await store.checkForUpdates(manual: true) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .modifier(GlassPill(radius: 13))
                    .contentShape(Capsule())
                    .disabled(updateBusy)
                }
            }
            Spacer()
        }
    }

    private var updateBusy: Bool {
        switch store.updateStatus {
        case .checking, .downloading: return true
        default: return false
        }
    }

    private var updateStatusText: String {
        switch store.updateStatus {
        case .idle: return "尚未检查"
        case .checking: return "正在检查更新…"
        case .upToDate: return "已是最新版本 \(CandyVersion.version)"
        case .downloading(let info): return "发现新版本 \(info.version)，正在下载…"
        case .ready(let info, _): return "新版本 \(info.version) 已下载，等待重启更新"
        case .failed(let msg): return "检查失败：\(msg)"
        }
    }

    private func aboutRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .frame(width: 64, alignment: .leading)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .fastTooltip(value)
        }
        .padding(.vertical, 3)
    }

    private func emptyState(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.muted.opacity(0.7))
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.ink2)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


/// Small preview of a theme: background, sidebar strip and accent dot.
struct ThemeSwatch: View {
    let theme: RexTheme

    var body: some View {
        let c = theme.chrome
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(hexString: c.background))
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(hexString: c.sidebar))
                .frame(width: 10)
            Circle()
                .fill(Color(hexString: c.accent))
                .frame(width: 6, height: 6)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 4)
        }
        .frame(width: 30, height: 20)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(hexString: c.border), lineWidth: 1))
    }
}
