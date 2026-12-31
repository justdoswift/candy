import SwiftUI
import CandyKit

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    init(hexString: String, fallback: UInt32 = 0x000000) {
        if let v = RexThemeCatalog.parseHex(hexString) {
            self.init(hex: v)
        } else {
            self.init(hex: fallback)
        }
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
    /// Reading font size for assistant markdown (12–20, default 15).
    nonisolated(unsafe) static var readingSize: CGFloat = 15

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
        if theme.id == ThemeController.candyThemeID {
            current = .candy
        } else {
            current = ThemePalette.from(theme)
        }
    }
}

@MainActor
final class ThemeController: ObservableObject {
    nonisolated static let candyThemeID = "candy"

    @Published private(set) var themeID: String
    @Published var fontSize: CGFloat
    let themes: [RexTheme]
    let env: [String: String]

    var current: RexTheme { themes.first { $0.id == themeID } ?? themes[0] }

    init(env: [String: String] = ProcessInfo.processInfo.environment, overrideID: String? = nil) {
        self.env = env
        var catalog: [RexTheme] = []
        if let url = FontRegistrar.bundledResourceURL("rex-themes", "json"),
           let data = try? Data(contentsOf: url) {
            catalog = RexThemeCatalog.decode(data)
        }
        catalog.insert(ThemeController.candyTheme, at: 0)
        self.themes = catalog
        let saved = overrideID ?? ThemeController.loadSavedID(env: env) ?? ""
        let id = catalog.contains { $0.id == saved } ? saved : ThemeController.candyThemeID
        self.themeID = id
        if let t = catalog.first(where: { $0.id == id }) { Theme.apply(t) }
        let savedSize = ThemeController.loadSavedFontSize(env: env) ?? 15
        self.fontSize = min(20, max(12, savedSize))
        Theme.readingSize = self.fontSize
    }

    func setFontSize(_ size: CGFloat) {
        let clamped = min(20, max(12, size))
        fontSize = clamped
        Theme.readingSize = clamped
        save()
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

    static func settingsFile(env: [String: String]) -> String {
        let d = TextUtil.projectsDir(env: env)
        return d.isEmpty ? "" : d + "/settings.json"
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
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: file), options: .atomic)
        }
    }
}
