import SwiftUI
import AppKit
import CandyKit

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    init(hexString: String, fallback: UInt32 = 0x000000) {
        if let v = Color.parsedHex(hexString) {
            self.init(hex: v)
        } else {
            self.init(hex: fallback)
        }
    }

    /// Theme cards resolve dozens of hex strings per body evaluation; parsing
    /// them once keeps scrolling the theme grid cheap.
    nonisolated(unsafe) private static var hexCache: [String: UInt32?] = [:]
    private static let hexLock = NSLock()

    private static func parsedHex(_ s: String) -> UInt32? {
        hexLock.lock()
        if let hit = hexCache[s] { hexLock.unlock(); return hit }
        hexLock.unlock()
        let v = RexThemeCatalog.parseHex(s)
        hexLock.lock()
        if hexCache.count > 4096 { hexCache.removeAll(keepingCapacity: true) }
        hexCache[s] = v
        hexLock.unlock()
        return v
    }
}

struct ThemePalette: Equatable {
    var isDark: Bool
    var ink: Color
    var ink2: Color
    var muted: Color
    var placeholder: Color
    var hair: Color
    var accent: Color
    var accentHover: Color
    var accentInk: Color
    var run: Color
    var warn: Color
    var err: Color
    var bg: Color
    var panel: Color
    var white: Color
    var raised: Color
    var borderStrong: Color
    var hover: Color
    var selected: Color
    var control: Color
    var success: Color
    var selection: Color

    static let candyDark = ThemePalette(
        isDark: true,
        ink: Color(hex: 0xECEAE4),
        ink2: Color(hex: 0xB9B5AC),
        muted: Color(hex: 0x8E8A82),
        placeholder: Color(hex: 0x8E8A82),
        hair: Color(hex: 0x2E2C29),
        accent: Color(hex: 0xC8B08A),
        accentHover: Color(hex: 0xD6C09C),
        accentInk: Color(hex: 0x1A1917),
        run: Color(hex: 0x7FA8D4),
        warn: Color(hex: 0xD6A15C),
        err: Color(hex: 0xE07A68),
        bg: Color(hex: 0x1B1A18),
        panel: Color(hex: 0x201F1C),
        white: Color(hex: 0x2A2825),
        raised: Color(hex: 0x2A2825),
        borderStrong: Color(hex: 0x4A4741),
        hover: Color(hex: 0x2C2A26),
        selected: Color(hex: 0x33302B),
        control: Color(hex: 0x4A4741),
        success: Color(hex: 0x4CC38A),
        selection: Color(hex: 0x3A4A5C)
    )

    static let candy = ThemePalette(
        isDark: false,
        ink: Color(hex: 0x1F1E1C),
        ink2: Color(hex: 0x56544F),
        muted: Color(hex: 0x73706A),
        placeholder: Color(hex: 0x6E6B64),
        hair: Color(hex: 0xE9E6DF),
        accent: Color(hex: 0x7A6A52),
        accentHover: Color(hex: 0x8C7B61),
        accentInk: Color.white,
        run: Color(hex: 0x46688A),
        warn: Color(hex: 0x7A6A52),
        err: Color(hex: 0xA24E3E),
        bg: Color(hex: 0xFAF9F6),
        panel: Color(hex: 0xF7F5F0),
        white: Color.white,
        raised: Color.white,
        borderStrong: Color(hex: 0xD8D4CB),
        hover: Color(hex: 0xF0EEE9),
        selected: Color.white,
        control: Color(hex: 0xD8D4CB),
        success: Color(hex: 0x15803D),
        selection: Color(hex: 0xD6E6F7)
    )

    static func from(_ theme: RexTheme) -> ThemePalette {
        let c = theme.chrome
        let text = Color(hexString: c.text)
        let secondary = Color(hexString: c.textSecondary)
        let accent = Color(hexString: c.accent)
        return ThemePalette(
            isDark: theme.dark,
            ink: text,
            ink2: secondary,
            muted: secondary.opacity(0.82),
            placeholder: secondary,
            hair: Color(hexString: c.border),
            accent: accent,
            accentHover: accent,
            accentInk: theme.dark ? Color(hex: 0x0B0B0C) : Color.white,
            run: accent,
            warn: Color(hexString: c.warning),
            err: Color(hexString: c.danger),
            bg: Color(hexString: c.sidebar),
            panel: Color(hexString: c.background),
            white: Color(hexString: c.raised),
            raised: Color(hexString: c.raised),
            borderStrong: Color(hexString: c.borderStrong),
            hover: Color(hexString: c.hover),
            selected: Color(hexString: c.selected),
            control: Color(hexString: c.control),
            success: Color(hexString: c.success),
            selection: Color(hexString: theme.terminal.selection)
        )
    }
}

enum Theme {
    nonisolated(unsafe) static var current: ThemePalette = .candy
    /// Theme identity for render caches that bake colors in (Markdown
    /// AttributedStrings): switching theme must not reuse another theme's ink.
    nonisolated(unsafe) static var cacheToken: String = "candy"
    /// Reading font size for assistant markdown (12–20, default 15).
    nonisolated(unsafe) static var readingSize: CGFloat = 15
    /// Conservative auto highlight of code-like tokens written without backticks.
    nonisolated(unsafe) static var autoHighlight: Bool = true

    static var isDark: Bool { current.isDark }
    static var ink: Color { current.ink }
    static var ink2: Color { current.ink2 }
    static var muted: Color { current.muted }
    static var placeholder: Color { current.placeholder }
    static var hair: Color { current.hair }
    static var accent: Color { current.accent }
    static var accentHover: Color { current.accentHover }
    static var accentInk: Color { current.accentInk }
    static var run: Color { current.run }
    static var warn: Color { current.warn }
    static var err: Color { current.err }
    static var bg: Color { current.bg }
    static var panel: Color { current.panel }
    static var white: Color { current.white }
    static var raised: Color { current.raised }
    static var borderStrong: Color { current.borderStrong }
    static var hover: Color { current.hover }
    static var selected: Color { current.selected }
    static var control: Color { current.control }
    static var success: Color { current.success }
    static var selection: Color { current.selection }

    static let mono = Font.system(size: 13, design: .monospaced)
    static let sans = Font.system(size: 13)

    static func apply(_ theme: RexTheme) {
        cacheToken = theme.id + (autoHighlight ? "+ah1" : "")
        if theme.id == ThemeController.candyThemeID {
            current = .candy
        } else if theme.id == ThemeController.candyDarkThemeID {
            current = .candyDark
        } else {
            current = ThemePalette.from(theme)
        }
    }
}

@MainActor
final class ThemeController: ObservableObject {
    nonisolated static let candyThemeID = "candy"
    nonisolated static let candyDarkThemeID = "candy-dark"

    @Published private(set) var themeID: String
    @Published var fontSize: CGFloat
    /// Conservative auto highlight of code-like tokens written without backticks.
    @Published private(set) var autoHighlight: Bool
    /// Follow the macOS appearance and switch between Candy light/dark.
    @Published private(set) var followSystem: Bool
    @Published private(set) var systemDark: Bool
    let themes: [RexTheme]
    let env: [String: String]
    nonisolated(unsafe) private var appearanceObservers: [NSObjectProtocol] = []

    var current: RexTheme {
        if followSystem { return systemDark ? ThemeController.candyDarkTheme : ThemeController.candyTheme }
        return themes.first { $0.id == themeID } ?? themes[0]
    }

    static func systemIsDark() -> Bool {
        let app = NSApplication.shared
        let name = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return name == .darkAqua
    }

    init(env: [String: String] = ProcessInfo.processInfo.environment, overrideID: String? = nil) {
        self.env = env
        var catalog: [RexTheme] = []
        if let url = FontRegistrar.bundledResourceURL("rex-themes", "json"),
           let data = try? Data(contentsOf: url) {
            catalog = RexThemeCatalog.decode(data)
        }
        catalog.insert(ThemeController.candyTheme, at: 0)
        catalog.insert(ThemeController.candyDarkTheme, at: 1)
        self.themes = catalog
        let savedRaw = overrideID ?? ThemeController.loadSavedID(env: env)
        let saved = savedRaw ?? ""
        let id = catalog.contains { $0.id == saved } ? saved : ThemeController.candyThemeID
        self.themeID = id
        let savedFollow = overrideID == nil ? ThemeController.loadSavedFollow(env: env) : nil
        let follow = overrideID == nil ? (savedFollow ?? (savedRaw == nil || savedRaw == ThemeController.candyThemeID)) : false
        let sysDark = ThemeController.systemIsDark()
        self.followSystem = follow
        self.systemDark = sysDark
        let initial = follow ? (sysDark ? ThemeController.candyDarkTheme : ThemeController.candyTheme) : (catalog.first(where: { $0.id == id }) ?? catalog[0])
        let savedAuto = overrideID == nil ? ThemeController.loadSavedAutoHighlight(env: env) : nil
        let auto = savedAuto ?? true
        self.autoHighlight = auto
        Theme.autoHighlight = auto
        Theme.apply(initial)
        let savedSize = ThemeController.loadSavedFontSize(env: env) ?? 15
        self.fontSize = min(20, max(12, savedSize))
        Theme.readingSize = self.fontSize
        if overrideID == nil {
            let c = NotificationCenter.default
            let o1 = c.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSystemAppearance() }
            }
            let o2 = c.addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSystemAppearance() }
            }
            self.appearanceObservers = [o1, o2]
        }
    }

    deinit {
        for o in appearanceObservers { NotificationCenter.default.removeObserver(o) }
    }

    func refreshSystemAppearance() {
        let dark = ThemeController.systemIsDark()
        if dark != systemDark { systemDark = dark }
        if followSystem { Theme.apply(current) }
    }

    func setFollowSystem(_ on: Bool) {
        followSystem = on
        if on {
            systemDark = ThemeController.systemIsDark()
            Theme.apply(current)
        } else {
            if let t = themes.first(where: { $0.id == themeID }) { Theme.apply(t) }
        }
        save()
    }

    func setFontSize(_ size: CGFloat) {
        let clamped = min(20, max(12, size))
        fontSize = clamped
        Theme.readingSize = clamped
        save()
    }

    func setAutoHighlight(_ on: Bool) {
        autoHighlight = on
        Theme.autoHighlight = on
        // Refresh the render cache token so markdown is re-rendered with the
        // new rule (and the old palette is re-applied unchanged).
        Theme.apply(current)
        save()
    }

    /// Identity of the rendered look: theme + auto-highlight rule + reading
    /// size. Row views compare this to decide whether a cached row must be
    /// redrawn, so a font-size change has to be part of the token.
    var renderToken: String { current.id + (autoHighlight ? "+ah1" : "") + "+s\(Int(fontSize))" }

    static func loadSavedAutoHighlight(env: [String: String]) -> Bool? {
        let file = settingsFile(env: env)
        guard !file.isEmpty, let data = FileManager.default.contents(atPath: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let v = obj["autoHighlight"] as? Bool else { return nil }
        return v
    }

    static func loadSavedFontSize(env: [String: String]) -> CGFloat? {
        let file = settingsFile(env: env)
        guard !file.isEmpty, let data = FileManager.default.contents(atPath: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let n = obj["fontSize"] as? Double else { return nil }
        return CGFloat(n)
    }

    func select(_ id: String) {
        guard let t = themes.first(where: { $0.id == id }) else { return }
        followSystem = false
        Theme.apply(t)
        themeID = id
        save()
    }

    static let candyTheme: RexTheme = RexTheme(
        id: candyThemeID,
        name: "Candy",
        dark: false,
        terminal: RexTerminalPalette(
            background: "#F7F5F0", foreground: "#1F1E1C", cursor: "#7A6A52", cursorText: "#FFFFFF",
            selection: "#D6E6F7", selectionText: "#1F1E1C",
            palette: ["#1F1E1C", "#A24E3E", "#15803D", "#7A6A52", "#46688A", "#7A6A52", "#46688A", "#D8D4CB",
                      "#73706A", "#C2685A", "#2E9B55", "#8C7B61", "#5C80A3", "#94856D", "#5C80A3", "#FFFFFF"]
        ),
        chrome: RexChrome(
            background: "#F7F5F0", sidebar: "#FAF9F6", raised: "#FFFFFF", border: "#E9E6DF", borderStrong: "#D8D4CB",
            hover: "#F0EEE9", selected: "#FFFFFF", control: "#D8D4CB", text: "#1F1E1C", textSecondary: "#73706A",
            accent: "#7A6A52", successRaw: "#15803D", warning: "#7A6A52", danger: "#A24E3E"
        )
    )

    static let candyDarkTheme: RexTheme = RexTheme(
        id: candyDarkThemeID,
        name: "Candy 深色",
        dark: true,
        terminal: RexTerminalPalette(
            background: "#201F1C", foreground: "#ECEAE4", cursor: "#C8B08A", cursorText: "#1A1917",
            selection: "#3A4A5C", selectionText: "#ECEAE4",
            palette: ["#1B1A18", "#E07A68", "#4CC38A", "#D6A15C", "#7FA8D4", "#C8B08A", "#7FA8D4", "#4A4741",
                      "#8E8A82", "#E88B7A", "#5FD39B", "#D6C09C", "#94B8DF", "#B9A88C", "#94B8DF", "#2A2825"]
        ),
        chrome: RexChrome(
            background: "#201F1C", sidebar: "#1B1A18", raised: "#2A2825", border: "#2E2C29", borderStrong: "#4A4741",
            hover: "#2C2A26", selected: "#33302B", control: "#4A4741", text: "#ECEAE4", textSecondary: "#8E8A82",
            accent: "#C8B08A", successRaw: "#4CC38A", warning: "#D6A15C", danger: "#E07A68"
        )
    )

    static func settingsFile(env: [String: String]) -> String {
        let d = TextUtil.projectsDir(env: env)
        return d.isEmpty ? "" : d + "/settings.json"
    }

    static func loadSavedFollow(env: [String: String]) -> Bool? {
        let file = settingsFile(env: env)
        guard !file.isEmpty, let data = FileManager.default.contents(atPath: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let v = obj["followSystem"] as? Bool else { return nil }
        return v
    }

    static func loadSavedID(env: [String: String]) -> String? {
        let file = settingsFile(env: env)
        guard !file.isEmpty, let data = FileManager.default.contents(atPath: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = obj["theme"] as? String else { return nil }
        return id
    }

    private func save() {
        let file = ThemeController.settingsFile(env: env)
        guard !file.isEmpty else { return }
        let dir = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var obj: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: file),
           let existing = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            obj = existing
        }
        obj["theme"] = themeID
        obj["fontSize"] = Double(fontSize)
        obj["followSystem"] = followSystem
        obj["autoHighlight"] = autoHighlight
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: file), options: .atomic)
        }
    }
}
