import SwiftUI
import Combine
import CandyKit

/// Transparent AppKit view that owns the cursor over the settings overlay, so
/// cursor rects from selectable transcript text behind it cannot turn the
/// pointer into an I-beam.
private struct SettingsCursorArea: NSViewRepresentable {
    final class CursorView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .arrow)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> NSView { CursorView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

/// Liquid Glass surface for a settings row/tab: regular glass with accent tint
/// when selected, a quiet tinted fill on hover, nothing otherwise.
struct SettingsItemSurface: ViewModifier {
    let selected: Bool
    let hovered: Bool
    var radius: CGFloat = 10

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering {
            if selected {
                content.glassEffect(.regular.tint(Theme.accent.opacity(0.10)).interactive(), in: RoundedRectangle(cornerRadius: radius))
            } else {
                content.background(
                    RoundedRectangle(cornerRadius: radius)
                        .fill(hovered ? Theme.ink.opacity(0.05) : .clear)
                )
            }
        } else {
            content.background(
                RoundedRectangle(cornerRadius: radius)
                    .fill(selected ? Theme.accent.opacity(0.08) : (hovered ? Theme.ink.opacity(0.04) : .clear))
            )
        }
    }
}

/// Snapshot of the store fields the settings page actually shows. Published
/// only when one of them changes, so streaming replies and unread flags never
/// re-render the settings overlay.
private struct SettingsSnap: Equatable {
    var tab: SettingsTab = .general
    var archived: [SessionRow] = []
    var autocompact: Int = 0
    var binaryLabel: String = ""
    var repo: String = ""
    var updateStatusText: String = ""
    var updateBusy: Bool = false
    var readyVersion: String? = nil
}

@MainActor
private final class SettingsModel: ObservableObject {
    @Published var snap: SettingsSnap
    private var cancellable: AnyCancellable?

    init(store: AppStore) {
        snap = SettingsModel.makeSnap(store, state: store.state)
        // @Published emits in willSet, so store.state still holds the OLD
        // value inside the sink. Read the value handed to the closure instead
        // — reading store.state here left snap one update behind, so the
        // first click on a settings tab appeared to do nothing.
        cancellable = store.$state.sink { [weak self] newState in
            MainActor.assumeIsolated {
                guard let self else { return }
                let next = SettingsModel.makeSnap(store, state: newState)
                if next != self.snap { self.snap = next }
            }
        }
    }

    static func makeSnap(_ store: AppStore, state s: AppState) -> SettingsSnap {
        var snap = SettingsSnap()
        snap.tab = s.settingsTab
        snap.archived = s.archivedSessions
        snap.autocompact = s.autocompactPct
        snap.binaryLabel = store.binaryLabel
        snap.repo = s.repo
        switch store.updateStatus {
        case .idle: snap.updateStatusText = "尚未检查"
        case .checking:
            snap.updateStatusText = "正在检查更新…"
            snap.updateBusy = true
        case .upToDate: snap.updateStatusText = "已是最新版本 \(CandyVersion.version)"
        case .downloading(let info):
            snap.updateStatusText = "发现新版本 \(info.version)，正在下载…"
            snap.updateBusy = true
        case .ready(let info, _):
            snap.updateStatusText = "新版本 \(info.version) 已下载，等待重启更新"
            snap.readyVersion = info.version
        case .failed(let msg): snap.updateStatusText = "检查失败：\(msg)"
        }
        return snap
    }
}

struct SettingsOverlay: View, Equatable {
    let store: AppStore
    @EnvironmentObject private var themes: ThemeController
    @StateObject private var model: SettingsModel
    @State private var hoverTab: SettingsTab?

    init(store: AppStore) {
        self.store = store
        _model = StateObject(wrappedValue: SettingsModel(store: store))
    }

    nonisolated static func == (lhs: SettingsOverlay, rhs: SettingsOverlay) -> Bool {
        lhs.store === rhs.store
    }

    var body: some View {
        ZStack {
            Color.black.opacity(Theme.isDark ? 0.45 : 0.18)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.16)) { store.state.settingsOpen = false }
                }
            HStack(spacing: 0) {
                sidebar
                contentColumn
            }
            .frame(width: 780, height: 580)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .modifier(GlassSurface(radius: 22))
        }
        // The transcript underneath enables text selection, which installs
        // I-beam cursor rects that bleed through this overlay. Keep the
        // pointer an arrow while the settings window is up.
        .overlay(SettingsCursorArea().allowsHitTesting(false))
        .onContinuousHover { phase in
            if case .active = phase { NSCursor.arrow.set() }
        }
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("设置")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text("外观与偏好")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .padding(.bottom, 14)

            VStack(spacing: 2) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    let sel = model.snap.tab == tab
                    Button {
                        withAnimation(.easeOut(duration: 0.12)) { store.state.settingsTab = tab }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 12.5, weight: .medium))
                                .frame(width: 16)
                            Text(tab.title)
                                .font(.system(size: 13, weight: sel ? .medium : .regular))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(sel ? Theme.ink : Theme.ink2)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                        .modifier(SettingsItemSurface(selected: sel, hovered: hoverTab == tab, radius: 10))
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hoverTab = tab } else if hoverTab == tab { hoverTab = nil }
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 0)

            Text("Candy \(CandyVersion.version)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.muted.opacity(0.8))
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
        }
        .frame(width: 172)
        .background(
            LinearGradient(
                colors: [
                    Theme.ink.opacity(Theme.isDark ? 0.10 : 0.035),
                    Theme.ink.opacity(Theme.isDark ? 0.05 : 0.015),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: content column

    private var contentColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.snap.tab.title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                MiniButton(symbol: "xmark", help: "关闭") {
                    withAnimation(.easeOut(duration: 0.16)) { store.state.settingsOpen = false }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Rectangle().fill(Theme.hair).frame(height: 1).padding(.horizontal, 20)

            Group {
                switch model.snap.tab {
                case .general:
                    GeneralPageView(
                        fontSize: themes.fontSize,
                        followSystem: themes.followSystem,
                        systemDark: themes.systemDark,
                        autoHighlight: themes.autoHighlight,
                        autocompact: model.snap.autocompact,
                        onFontSize: { themes.setFontSize($0) },
                        onFollow: { themes.setFollowSystem($0) },
                        onAutoHighlight: { themes.setAutoHighlight($0) },
                        onAutocompact: { store.setAutocompact($0) }
                    )
                    .equatable()
                case .theme:
                    ThemePageView(
                        themes: themes,
                        all: themes.themes,
                        currentID: themes.current.id,
                        followSystem: themes.followSystem,
                        systemDark: themes.systemDark,
                        fontSize: themes.fontSize
                    )
                    .equatable()
                case .archive:
                    ArchivePageView(
                        rows: model.snap.archived,
                        restore: { store.restoreSession($0) },
                        delete: { store.deleteArchivedSession($0) }
                    )
                    .equatable()
                case .about:
                    AboutPageView(
                        binaryLabel: model.snap.binaryLabel,
                        repo: model.snap.repo,
                        updateStatus: model.snap.updateStatusText,
                        busy: model.snap.updateBusy,
                        readyVersion: model.snap.readyVersion,
                        check: { Task { await store.checkForUpdates(manual: true) } },
                        update: { withAnimation(.easeOut(duration: 0.18)) { store.state.updateDialogOpen = true } }
                    )
                    .equatable()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var subtitle: String {
        switch model.snap.tab {
        case .general: return "字号、外观与上下文"
        case .theme: return "选择配色与阅读字号"
        case .archive:
            let n = model.snap.archived.count
            return n == 0 ? "归档的会话可随时恢复" : "\(n) 个已归档会话"
        case .about: return "版本与更新"
        }
    }

}

// MARK: - Theme page

/// Master-detail theme picker: a compact list on the left (name + a few
/// palette dots) and one large live preview of the current theme on the
/// right, drawn as a miniature Candy window. Only one preview exists at a
/// time, so the page stays light while the old grid of 43 cards built dozens
/// of swatch views per row.
private struct ThemePageView: View, Equatable {
    let themes: ThemeController
    let all: [RexTheme]
    let currentID: String
    let followSystem: Bool
    let systemDark: Bool
    let fontSize: CGFloat
    @State private var query: String = ""
    @State private var hoveredID: String?

    nonisolated static func == (lhs: ThemePageView, rhs: ThemePageView) -> Bool {
        lhs.all == rhs.all && lhs.currentID == rhs.currentID
            && lhs.followSystem == rhs.followSystem && lhs.systemDark == rhs.systemDark
            && lhs.fontSize == rhs.fontSize
    }

    private var currentTheme: RexTheme? {
        all.first { $0.id == currentID }
    }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let light = all.filter { !$0.dark && (q.isEmpty || $0.name.lowercased().contains(q)) }
        let dark = all.filter { $0.dark && (q.isEmpty || $0.name.lowercased().contains(q)) }
        let preview = currentTheme ?? all.first
        VStack(alignment: .leading, spacing: 12) {
            controls
            if light.isEmpty && dark.isEmpty {
                Text("没有匹配的主题")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if SnapshotContext.isRendering {
                HStack(alignment: .top, spacing: 14) {
                    themeList(light, dark, scroll: false)
                    previewPane(preview)
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    themeList(light, dark, scroll: true)
                    previewPane(preview)
                }
            }
        }
    }

    private var controls: some View {
        searchField
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
            if SnapshotContext.isRendering {
                Text(query.isEmpty ? "搜索主题" : query)
                    .font(.system(size: 12))
                    .foregroundStyle(query.isEmpty ? Theme.placeholder : Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("", text: $query, prompt: Text("搜索主题").foregroundStyle(Theme.placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ink)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .modifier(GlassPill(radius: 15))
        .overlay(
            RoundedRectangle(cornerRadius: 15)
                .stroke(Theme.hair.opacity(Theme.isDark ? 0.6 : 0.9), lineWidth: 1)
        )
    }

    @ViewBuilder private func themeList(_ light: [RexTheme], _ dark: [RexTheme], scroll: Bool) -> some View {
        // ImageRenderer has no scroll viewport: show a short window of rows so
        // the snapshot matches what fits on screen.
        let shownLight = scroll ? light : Array(light.prefix(4))
        let shownDark = scroll ? dark : Array(dark.prefix(4))
        let rows = LazyVStack(alignment: .leading, spacing: 2) {
            if !shownLight.isEmpty {
                listHeader("浅色", light.count)
                ForEach(shownLight) { t in row(t) }
            }
            if !shownDark.isEmpty {
                listHeader("深色", dark.count)
                    .padding(.top, shownLight.isEmpty ? 0 : 8)
                ForEach(shownDark) { t in row(t) }
            }
        }
        if scroll {
            ScrollView { rows }.frame(width: 188)
        } else {
            rows.frame(width: 188)
        }
    }

    private func listHeader(_ title: String, _ count: Int) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.muted)
            Text("\(count)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.muted.opacity(0.7))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    private func row(_ t: RexTheme) -> some View {
        let sel = t.id == currentID
        let c = t.chrome
        return Button {
            withAnimation(.easeOut(duration: 0.12)) { themes.select(t.id) }
        } label: {
            HStack(spacing: 8) {
                Text(t.name)
                    .font(.system(size: 12, weight: sel ? .medium : .regular))
                    .foregroundStyle(sel ? Theme.ink : Theme.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    Circle().fill(Color(hexString: c.background)).frame(width: 5, height: 5)
                        .overlay(Circle().stroke(Theme.ink.opacity(0.12), lineWidth: 0.5))
                    Circle().fill(Color(hexString: c.accent)).frame(width: 5, height: 5)
                    Circle().fill(Color(hexString: c.text)).frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .contentShape(RoundedRectangle(cornerRadius: 9))
            .modifier(SettingsItemSurface(selected: sel, hovered: hoveredID == t.id, radius: 9))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredID = t.id } else if hoveredID == t.id { hoveredID = nil }
        }
    }

    // MARK: preview

    @ViewBuilder private func previewPane(_ theme: RexTheme?) -> some View {
        if let t = theme {
            let c = t.chrome
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12).fill(Color(hexString: c.background))
                    VStack(spacing: 0) {
                        // window bar
                        HStack(spacing: 4) {
                            ForEach(0..<3, id: \.self) { _ in
                                Circle().fill(Color(hexString: c.textSecondary).opacity(0.45)).frame(width: 5, height: 5)
                            }
                            Text("Candy")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color(hexString: c.text).opacity(0.75))
                                .padding(.leading, 4)
                            Spacer(minLength: 0)
                            Text("~/Documents/Candy")
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(Color(hexString: c.textSecondary).opacity(0.7))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(hexString: c.sidebar).opacity(0.55))
                        HStack(spacing: 0) {
                            // sidebar mock
                            VStack(alignment: .leading, spacing: 6) {
                                sideItem("会话一", active: true, c: c)
                                sideItem("会话二", active: false, c: c)
                                sideItem("会话三", active: false, c: c)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 9)
                            .frame(width: 84, alignment: .leading)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .background(Color(hexString: c.sidebar))
                            // transcript mock
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 1).fill(Color(hexString: c.accent)).frame(width: 2.5, height: 11)
                                    Text("帮我把设置页重构一下")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(Color(hexString: c.text))
                                        .lineLimit(1)
                                }
                                Text("好的，先看现有实现，再按新的层级重排。")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(Color(hexString: c.text))
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                // code block
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("let theme = Theme.current")
                                        .font(.system(size: 8.5, design: .monospaced))
                                        .foregroundStyle(Color(hexString: c.text))
                                    Text("view.glassEffect(.regular)")
                                        .font(.system(size: 8.5, design: .monospaced))
                                        .foregroundStyle(Color(hexString: c.accent))
                                }
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color(hexString: c.raised))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hexString: c.border).opacity(0.6), lineWidth: 1))
                                )
                                HStack(spacing: 5) {
                                    Circle().fill(Color(hexString: c.success)).frame(width: 4, height: 4)
                                    Text("运行了 1 个命令，查看了 2 个文件")
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(Color(hexString: c.textSecondary))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                // composer mock
                                HStack(spacing: 5) {
                                    Text("给 Candy 发消息…")
                                        .font(.system(size: 9))
                                        .foregroundStyle(Color(hexString: c.textSecondary).opacity(0.75))
                                    Spacer(minLength: 0)
                                    Circle().fill(Color(hexString: c.accent)).frame(width: 12, height: 12)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Color(hexString: c.raised))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hexString: c.border).opacity(0.7), lineWidth: 1))
                                )
                            }
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 9)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Theme.hair.opacity(Theme.isDark ? 0.8 : 1), lineWidth: 1)
                )

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(t.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(t.dark ? "深色" : "浅色")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.muted)
                    if t.id == currentID {
                        Text("使用中")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent.opacity(0.12)))
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 3) {
                        ForEach(0..<8, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(hexString: t.terminal.palette.indices.contains(i) ? t.terminal.palette[i] : c.accent))
                                .frame(width: 10, height: 10)
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func sideItem(_ title: String, active: Bool, c: RexChrome) -> some View {
        HStack(spacing: 4) {
            Circle().fill(Color(hexString: c.accent)).frame(width: 4, height: 4)
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(Color(hexString: c.text).opacity(active ? 1 : 0.6))
                .lineLimit(1)
        }
        .padding(.horizontal, 4)
        .frame(height: 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(active ? Color(hexString: c.selected) : .clear)
        )
    }
}

// MARK: - General page

private struct GeneralPageView: View, Equatable {
    let fontSize: CGFloat
    let followSystem: Bool
    let systemDark: Bool
    let autoHighlight: Bool
    let autocompact: Int
    let onFontSize: (CGFloat) -> Void
    let onFollow: (Bool) -> Void
    let onAutoHighlight: (Bool) -> Void
    let onAutocompact: (Int) -> Void

    nonisolated static func == (lhs: GeneralPageView, rhs: GeneralPageView) -> Bool {
        lhs.fontSize == rhs.fontSize && lhs.followSystem == rhs.followSystem
            && lhs.systemDark == rhs.systemDark && lhs.autoHighlight == rhs.autoHighlight
            && lhs.autocompact == rhs.autocompact
    }

    var body: some View {
        // Fits the panel without scrolling: a ScrollView here cost ~40ms of
        // NSScrollView setup every time the page opened.
        content
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
                group("阅读") {
                    row(
                        title: "字号",
                        detail: "对话正文的阅读大小（12–20 pt）",
                        control: AnyView(fontStepper)
                    )
                    Rectangle().fill(Theme.hair).frame(height: 1).padding(.vertical, 10)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Aa")
                            .font(.system(size: min(20, max(12, fontSize) + 3), weight: .medium))
                            .foregroundStyle(Theme.ink)
                        Text("预览：好的，先看现有实现，再按新的层级重排。")
                            .font(.system(size: fontSize))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                }
                group("外观") {
                    row(
                        title: "自动高亮",
                        detail: autoHighlight
                            ? "未加反引号的路径、文件名、版本号、命令与链接也会上色"
                            : "只高亮用反引号标注的行内代码",
                        control: AnyView(
                            Button { onAutoHighlight(!autoHighlight) } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(autoHighlight ? Theme.accent : Theme.muted.opacity(0.5))
                                        .frame(width: 6, height: 6)
                                    Text(autoHighlight ? "已开启" : "已关闭")
                                        .font(.system(size: 12, weight: autoHighlight ? .medium : .regular))
                                        .foregroundStyle(autoHighlight ? Theme.ink : Theme.ink2)
                                }
                                .padding(.horizontal, 11)
                                .frame(height: 28)
                                .contentShape(RoundedRectangle(cornerRadius: 14))
                                .modifier(SettingsItemSurface(selected: autoHighlight, hovered: false, radius: 14))
                            }
                            .buttonStyle(.plain)
                        )
                    )
                    Rectangle().fill(Theme.hair).frame(height: 1).padding(.vertical, 10)
                    row(
                        title: "跟随系统",
                        detail: followSystem ? "当前系统：\(systemDark ? "深色" : "浅色")，自动切换" : "自动跟随 macOS 浅色 / 深色外观",
                        control: AnyView(
                            Button { onFollow(!followSystem) } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(followSystem ? Theme.accent : Theme.muted.opacity(0.5))
                                        .frame(width: 6, height: 6)
                                    Text(followSystem ? "已开启" : "已关闭")
                                        .font(.system(size: 12, weight: followSystem ? .medium : .regular))
                                        .foregroundStyle(followSystem ? Theme.ink : Theme.ink2)
                                }
                                .padding(.horizontal, 11)
                                .frame(height: 28)
                                .contentShape(RoundedRectangle(cornerRadius: 14))
                                .modifier(SettingsItemSurface(selected: followSystem, hovered: false, radius: 14))
                            }
                            .buttonStyle(.plain)
                        )
                    )
                }
                group("上下文") {
                    row(
                        title: "自动压缩",
                        detail: autocompact == 0 ? "已关闭，上下文不会自动压缩为摘要" : "上下文用到约 \(autocompact)% 时自动压缩为摘要",
                        control: AnyView(autocompactStepper)
                    )
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fontStepper: some View {
        HStack(spacing: 2) {
            Button { onFontSize(fontSize - 1) } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(fontSize <= 12 ? Theme.muted.opacity(0.4) : Theme.ink2)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(fontSize <= 12)
            Text("\(Int(fontSize)) pt")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .frame(minWidth: 36)
            Button { onFontSize(fontSize + 1) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(fontSize >= 20 ? Theme.muted.opacity(0.4) : Theme.ink2)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(fontSize >= 20)
        }
        .padding(.horizontal, 4)
        .frame(height: 28)
        .modifier(GlassPill(radius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.hair.opacity(Theme.isDark ? 0.6 : 0.9), lineWidth: 1)
        )
    }

    private var autocompactStepper: some View {
        HStack(spacing: 2) {
            Button { onAutocompact(max(0, autocompact - 5)) } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(autocompact <= 0 ? Theme.muted.opacity(0.4) : Theme.ink2)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(autocompact <= 0)
            Text(autocompact == 0 ? "关闭" : "\(autocompact)%")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .frame(minWidth: 44)
            Button { onAutocompact(min(99, autocompact == 0 ? 70 : autocompact + 5)) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(autocompact >= 95 ? Theme.muted.opacity(0.4) : Theme.ink2)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(autocompact >= 95)
        }
        .padding(.horizontal, 4)
        .frame(height: 28)
        .modifier(GlassPill(radius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.hair.opacity(Theme.isDark ? 0.6 : 0.9), lineWidth: 1)
        )
    }

    private func row(title: String, detail: String, control: AnyView) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control
        }
    }

    @ViewBuilder private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.muted)
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Theme.ink.opacity(Theme.isDark ? 0.06 : 0.03))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Theme.hair.opacity(Theme.isDark ? 0.7 : 0.9), lineWidth: 1)
                    )
            )
        }
    }
}

// MARK: - Archive page

private struct ArchivePageView: View, Equatable {
    let rows: [SessionRow]
    let restore: (String) -> Void
    let delete: (String) -> Void

    nonisolated static func == (lhs: ArchivePageView, rhs: ArchivePageView) -> Bool {
        lhs.rows == rhs.rows
    }

    var body: some View {
        if rows.isEmpty {
            emptyState(symbol: "archivebox", title: "没有归档的会话", detail: "在会话上点归档，会话会收在这里")
        } else {
            let list = LazyVStack(spacing: 6) {
                ForEach(rows) { row in
                    HStack(spacing: 10) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.title.isEmpty ? "新会话" : row.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text(row.id)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button("恢复") { restore(row.id) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 11)
                            .frame(height: 24)
                            // A flat tint instead of interactive Liquid Glass:
                            // one glass material per row made scrolling the
                            // archive list re-composite dozens of blurs.
                            .background(Capsule().fill(Theme.accent.opacity(0.12)))
                            .contentShape(Capsule())
                        Button("删除") { delete(row.id) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .contentShape(Capsule())
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Theme.ink.opacity(Theme.isDark ? 0.05 : 0.025))
                    )
                }
            }
            if SnapshotContext.isRendering { list } else { ScrollView { list } }
        }
    }
}

// MARK: - About page

private struct AboutPageView: View, Equatable {
    let binaryLabel: String
    let repo: String
    let updateStatus: String
    let busy: Bool
    let readyVersion: String?
    let check: () -> Void
    let update: () -> Void

    nonisolated static func == (lhs: AboutPageView, rhs: AboutPageView) -> Bool {
        lhs.binaryLabel == rhs.binaryLabel && lhs.repo == rhs.repo
            && lhs.updateStatus == rhs.updateStatus && lhs.busy == rhs.busy
            && lhs.readyVersion == rhs.readyVersion
    }

    var body: some View {
        if SnapshotContext.isRendering {
            content
        } else {
            ScrollView { content }
        }
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    KiwiLogo(size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Candy")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        Text("版本 \(CandyVersion.version)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Theme.ink.opacity(Theme.isDark ? 0.06 : 0.03))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair.opacity(Theme.isDark ? 0.7 : 0.9), lineWidth: 1))
                )

                VStack(alignment: .leading, spacing: 0) {
                    aboutRow("Agent", binaryLabel)
                    Rectangle().fill(Theme.hair).frame(height: 1).padding(.vertical, 6)
                    aboutRow("工作目录", repo.isEmpty ? "—" : repo)
                    Rectangle().fill(Theme.hair).frame(height: 1).padding(.vertical, 6)
                    aboutRow("配置", "KIWI_BASE_URL / KIWI_API_KEY / KIWI_MODEL")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Theme.ink.opacity(Theme.isDark ? 0.06 : 0.03))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair.opacity(Theme.isDark ? 0.7 : 0.9), lineWidth: 1))
                )

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("更新")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.muted)
                        Text(updateStatus)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ink2)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if readyVersion != nil {
                        Button("更新并重启") { update() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.accentInk)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.accent))
                            .contentShape(Capsule())
                    } else {
                        Button(busy ? "检查中…" : "检查更新") { check() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .modifier(GlassPill(radius: 14))
                            .contentShape(Capsule())
                            .disabled(busy)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Theme.ink.opacity(Theme.isDark ? 0.06 : 0.03))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair.opacity(Theme.isDark ? 0.7 : 0.9), lineWidth: 1))
                )
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
