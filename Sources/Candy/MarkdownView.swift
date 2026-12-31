import SwiftUI
import AppKit
import CoreText
import CandyKit

enum FontRegistrar {
    static let jetBrainsMono = "JetBrains Mono Nerd Font Mono"
    static let jetBrainsFamily = "JetBrains Mono Nerd Font Mono"
    static let chineseFamily = "TsangerJinKai02"

    nonisolated(unsafe) private static var registered = false

    static func registerBundledFonts() {
        guard !registered else { return }
        registered = true
        guard let url = bundledFontURL() else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    /// Finds the bundled font without touching Bundle.module (which traps when a
    /// hand-assembled .app is missing the SwiftPM resource bundle).
    static func bundledFontURL() -> URL? {
        let relative = "Candy_Candy.bundle/JetBrainsMonoNerdFontMono-Regular.ttf"
        var bases: [URL] = []
        if let r = Bundle.main.resourceURL { bases.append(r) }
        bases.append(Bundle.main.bundleURL)
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() { bases.append(exe) }
        if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            bases.append(exeDir.deletingLastPathComponent().appendingPathComponent("Resources"))
        }
        for base in bases {
            let candidate = base.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    static var hasChineseFont: Bool {
        NSFont(name: chineseFamily, size: 15) != nil
    }

    static var hasMonoFont: Bool {
        NSFont(name: jetBrainsFamily, size: 15) != nil
    }
}

/// Gexi's reading typeface: JetBrains Mono for Latin, TsangerJinKai02 for
/// Chinese (PingFang SC when the licensed font is missing).
enum ReadingFont {
    static func latin(size: CGFloat, weight: Font.Weight = .regular, italic: Bool = false, mono: Bool = false) -> Font {
        var font: Font
        if !mono, FontRegistrar.hasMonoFont {
            font = .custom(FontRegistrar.jetBrainsFamily, size: size)
        } else {
            font = .system(size: size, design: .monospaced)
        }
        if weight != .regular { font = font.weight(weight) }
        if italic { font = font.italic() }
        return font
    }

    static func chinese(size: CGFloat, weight: Font.Weight = .regular, italic: Bool = false) -> Font {
        var font: Font
        if FontRegistrar.hasChineseFont {
            font = .custom(FontRegistrar.chineseFamily, size: size)
        } else {
            font = .system(size: size)
        }
        if weight != .regular { font = font.weight(weight) }
        if italic { font = font.italic() }
        return font
    }
}

enum MarkdownRenderer {
    private static let ink = Theme.ink
    private static let ink2 = Theme.ink2
    private static let muted = Theme.muted
    private static let accent = Theme.accent

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2E80...0x2FDF, 0x3000...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF,
             0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }

    /// Rebuilds an inline AttributedString with the reading typeface applied
    /// per script run, preserving bold/italic/links/inline code.
    static func inline(_ source: String, size: CGFloat, weight: Font.Weight = .regular, color: Color) -> AttributedString {
        let parsed = (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source)
        var out = AttributedString()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            guard !text.isEmpty else { continue }
            let intent = run.inlinePresentationIntent
            let isCode = intent?.contains(.code) ?? false
            let isBold = intent?.contains(.stronglyEmphasized) ?? false
            let isItalic = intent?.contains(.emphasized) ?? false
            let link = run.link
            let effWeight: Font.Weight = isBold ? .semibold : weight
            // Split by script so Latin keeps JetBrains Mono and Chinese gets Tsanger.
            var current = ""
            var currentCJK: Bool? = nil
            func flush() {
                guard !current.isEmpty else { return }
                var piece = AttributedString(current)
                if isCode {
                    piece.font = .system(size: max(11, size - 1.5), design: .monospaced)
                    piece.backgroundColor = Color(hex: 0x17171A, alpha: 14/255)
                    piece.foregroundColor = ink
                } else if currentCJK == true {
                    piece.font = ReadingFont.chinese(size: size, weight: effWeight, italic: isItalic)
                    piece.foregroundColor = link != nil ? accent : color
                } else {
                    piece.font = ReadingFont.latin(size: size, weight: effWeight, italic: isItalic)
                    piece.foregroundColor = link != nil ? accent : color
                }
                if let link { piece.link = link }
                out.append(piece)
                current = ""
            }
            for ch in text {
                let cjk = ch.unicodeScalars.contains(where: isCJK)
                if let cur = currentCJK, cur != cjk {
                    flush()
                }
                currentCJK = cjk
                current.append(ch)
            }
            flush()
        }
        return out
    }

    static func render(_ source: String) -> AttributedString {
        let blocks = MarkdownParser.parse(source)
        var out = AttributedString()
        func appendText(_ s: String, font: Font, color: Color) {
            var piece = AttributedString(s)
            piece.font = font
            piece.foregroundColor = color
            out.append(piece)
        }
        for (idx, block) in blocks.enumerated() {
            switch block {
            case .heading(let level, let t):
                let size: CGFloat = level == 1 ? 21 : (level == 2 ? 19 : (level == 3 ? 17 : 15))
                out.append(inline(t, size: size, weight: .semibold, color: ink))
                appendText("\n\n", font: ReadingFont.latin(size: 15), color: ink)
            case .paragraph(let t):
                out.append(inline(t, size: 15, weight: .regular, color: ink))
                appendText(idx == blocks.count - 1 ? "" : "\n\n", font: ReadingFont.latin(size: 15), color: ink)
            case .bullet(let indent, let t):
                let pad = String(repeating: "  ", count: max(0, indent / 2))
                appendText(pad + "• ", font: ReadingFont.latin(size: 15), color: muted)
                out.append(inline(t, size: 15, weight: .regular, color: ink))
                appendText("\n", font: ReadingFont.latin(size: 15), color: ink)
            case .numbered(let indent, let number, let t):
                let pad = String(repeating: "  ", count: max(0, indent / 2))
                appendText(pad + number + ". ", font: ReadingFont.latin(size: 15), color: muted)
                out.append(inline(t, size: 15, weight: .regular, color: ink))
                appendText("\n", font: ReadingFont.latin(size: 15), color: ink)
            case .quote(let t):
                appendText("│ ", font: ReadingFont.latin(size: 15), color: muted)
                out.append(inline(t, size: 15, weight: .regular, color: ink2))
                appendText("\n\n", font: ReadingFont.latin(size: 15), color: ink)
            case .code(let language, let code):
                if !language.isEmpty {
                    appendText(language + "\n", font: ReadingFont.latin(size: 11), color: muted)
                }
                let lines = code.components(separatedBy: "\n")
                for (i, line) in lines.enumerated() {
                    var piece = AttributedString(line)
                    piece.font = ReadingFont.latin(size: 13.5, mono: true)
                    piece.foregroundColor = ink2
                    piece.backgroundColor = Color(hex: 0x17171A, alpha: 10/255)
                    out.append(piece)
                    appendText(i == lines.count - 1 ? "\n\n" : "\n", font: ReadingFont.latin(size: 13.5, mono: true), color: ink2)
                }
            case .rule:
                appendText("────────────────\n\n", font: ReadingFont.latin(size: 13), color: muted)
            }
        }
        return out
    }
}

/// Renders one assistant message as a single selectable AttributedString so a
/// drag selection flows across paragraphs, lists and code blocks.
struct MarkdownTextView: View {
    let text: String

    var body: some View {
        Text(MarkdownRenderer.render(text))
            .lineSpacing(7)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
