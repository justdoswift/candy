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
            .frame(width: 760, height: 560)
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
        case .archive: "归档"
        case .about: "关于"
        }
    }

    private var pageSubtitle: String {
        switch store.state.settingsTab {
        case .theme: "Rex 主题，选中立即应用；默认跟随系统浅色/深色"
        case .archive: "已归档的会话，可恢复或删除"
        case .about: "版本与运行环境"
        }
    }

    @State private var themeQuery = ""

    @ViewBuilder private var themePage: some View {
        let q = themeQuery.trimmingCharacters(in: .whitespaces).lowercased()
        let light = themes.themes.filter { !$0.dark && (q.isEmpty || $0.name.lowercased().contains(q)) }
        let dark = themes.themes.filter { $0.dark && (q.isEmpty || $0.name.lowercased().contains(q)) }
        let list = VStack(alignment: .leading, spacing: 14) {
            searchField
            followSystemRow
            fontSizeRow
            if !light.isEmpty {
                themeSection("浅色模式", themes: light, inUse: !themes.current.dark)
            }
            if !dark.isEmpty {
                themeSection("深色模式", themes: dark, inUse: themes.current.dark)
            }
            if light.isEmpty && dark.isEmpty {
                Text("没有匹配的主题")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 30)
            }
        }
        .padding(.horizontal, 2)
        if SnapshotContext.isRendering { list } else { ScrollView { list }.padding(.horizontal, -2) }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
            if SnapshotContext.isRendering {
                Text(themeQuery.isEmpty ? "搜索主题" : themeQuery)
                    .font(.system(size: 12))
                    .foregroundStyle(themeQuery.isEmpty ? Theme.placeholder : Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("", text: $themeQuery, prompt: Text("搜索主题").foregroundStyle(Theme.placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ink)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Theme.ink.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hair, lineWidth: 1))
        )
    }

    private var followSystemRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("跟随系统外观")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink2)
                Text(themes.followSystem ? "当前系统：\(themes.systemDark ? "深色" : "浅色")，自动切换 Candy 浅色 / 深色主题" : "关闭时使用下方选中的主题")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            Button {
                withAnimation(.easeOut(duration: 0.16)) { themes.setFollowSystem(!themes.followSystem) }
            } label: {
                ZStack(alignment: themes.followSystem ? .trailing : .leading) {
                    Capsule()
                        .fill(themes.followSystem ? Theme.accent : Theme.ink.opacity(0.16))
                        .frame(width: 36, height: 20)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .shadow(color: Color.black.opacity(0.18), radius: 1.5, x: 0, y: 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fastTooltip(themes.followSystem ? "关闭跟随系统" : "跟随系统外观")
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.ink.opacity(0.03)))
    }

    private var fontSizeRow: some View {
        HStack(spacing: 8) {
            Text("字体大小")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.ink2)
            Spacer()
            Button { themes.setFontSize(themes.fontSize - 1) } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(themes.fontSize <= 12 ? Theme.muted.opacity(0.4) : Theme.ink2)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.ink.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .disabled(themes.fontSize <= 12)
            Text("\(Int(themes.fontSize)) pt")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .frame(width: 44)
            Button { themes.setFontSize(themes.fontSize + 1) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(themes.fontSize >= 20 ? Theme.muted.opacity(0.4) : Theme.ink2)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.ink.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .disabled(themes.fontSize >= 20)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.ink.opacity(0.03)))
    }

    private func themeSection(_ title: String, themes list: [RexTheme], inUse: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                if inUse {
                    Text("使用中")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
            }
            let columns = 3
            let rowCount = (list.count + columns - 1) / columns
            // Lazy rows: only the cards actually on screen are built (41 cards
            // with a dozen swatches each made opening/scrolling the page janky).
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(0..<rowCount, id: \.self) { r in
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(0..<columns, id: \.self) { c in
                            let i = r * columns + c
                            if i < list.count {
                                ThemeCardView(theme: list[i], selected: list[i].id == themes.current.id, onSelect: { themes.select(list[i].id) })
                            } else {
                                Color.clear.frame(maxWidth: .infinity, minHeight: 1)
                            }
                        }
                    }
                }
            }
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
                        Button("删除") { store.deleteArchivedSession(row.id) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.err)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .modifier(GlassPill(radius: 12))
                            .contentShape(Capsule())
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
                SweetLogo(size: 34)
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


/// One theme preview card. Hover state is local to the card so moving the
/// pointer over the grid re-renders only that card, and the lift shadow is
/// only created while hovered (41 cards each carrying a shadow layer made the
/// theme page open and scroll slowly).
private struct ThemeCardView: View {
    let theme: RexTheme
    let selected: Bool
    let onSelect: () -> Void
    @State private var hovered = false

    var body: some View {
        let c = theme.chrome
        return Button {
            withAnimation(.easeOut(duration: 0.18)) { onSelect() }
        } label: {
            VStack(spacing: 5) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(Color(hexString: c.background))
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .center, spacing: 6) {
                            Text("Aa")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color(hexString: c.text))
                            Spacer()
                            Text("~/")
                                .font(.system(size: 8, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color(hexString: c.accent))
                                .frame(width: 18, height: 18)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Color(hexString: c.sidebar)))
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(Color(hexString: c.accent))
                                .frame(width: 4, height: 18)
                        }
                        Spacer()
                        HStack(spacing: 3) {
                            ForEach(0..<16, id: \.self) { i in
                                Circle()
                                    .fill(Color(hexString: theme.terminal.palette.indices.contains(i) ? theme.terminal.palette[i] : c.text))
                                    .frame(width: 4, height: 4)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 78)
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(selected ? Color(hex: 0x2F6FEB) : Color(hexString: c.border), lineWidth: selected ? 2 : 1)
                )
                .modifier(ThemeCardLift(active: hovered && !selected))
                Text(theme.name)
                    .font(.system(size: 11, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? Theme.ink : Theme.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hovered = inside }
        }
    }
}

private struct ThemeCardLift: ViewModifier {
    let active: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if active {
            content
                .shadow(color: Color.black.opacity(0.10), radius: 6, x: 0, y: 2)
                .scaleEffect(1.02)
        } else {
            content
        }
    }
}
