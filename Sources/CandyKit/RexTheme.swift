import Foundation

public struct RexTerminalPalette: Codable, Sendable, Equatable {
    public let background: String
    public let foreground: String
    public let cursor: String
    public let cursorText: String
    public let selection: String
    public let selectionText: String
    public let palette: [String]

    public init(background: String, foreground: String, cursor: String, cursorText: String, selection: String, selectionText: String, palette: [String]) {
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.cursorText = cursorText
        self.selection = selection
        self.selectionText = selectionText
        self.palette = palette
    }
}

public struct RexChrome: Codable, Sendable, Equatable {
    public let background: String
    public let sidebar: String
    public let raised: String
    public let border: String
    public let borderStrong: String
    public let hover: String
    public let selected: String
    public let control: String
    public let text: String
    public let textSecondary: String
    public let accent: String
    public let successRaw: String?
    public let warning: String
    public let danger: String

    private enum CodingKeys: String, CodingKey {
        case background, sidebar, raised, border, borderStrong, hover, selected, control, text, textSecondary, accent, warning, danger
        case successRaw = "success"
    }

    public var success: String { successRaw ?? accent }

    public init(background: String, sidebar: String, raised: String, border: String, borderStrong: String, hover: String, selected: String, control: String, text: String, textSecondary: String, accent: String, successRaw: String?, warning: String, danger: String) {
        self.background = background
        self.sidebar = sidebar
        self.raised = raised
        self.border = border
        self.borderStrong = borderStrong
        self.hover = hover
        self.selected = selected
        self.control = control
        self.text = text
        self.textSecondary = textSecondary
        self.accent = accent
        self.successRaw = successRaw
        self.warning = warning
        self.danger = danger
    }
}

public struct RexTheme: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let dark: Bool
    public let terminal: RexTerminalPalette
    public let chrome: RexChrome

    public init(id: String, name: String, dark: Bool, terminal: RexTerminalPalette, chrome: RexChrome) {
        self.id = id
        self.name = name
        self.dark = dark
        self.terminal = terminal
        self.chrome = chrome
    }
}

public enum RexThemeCatalog {
    public static func decode(_ data: Data) -> [RexTheme] {
        (try? JSONDecoder().decode([RexTheme].self, from: data)) ?? []
    }

    public static func parseHex(_ s: String) -> UInt32? {
        var h = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6 || h.count == 8, let v = UInt32(h, radix: 16) else { return nil }
        if h.count == 8 { return v & 0x00FFFFFF }
        return v
    }
}
