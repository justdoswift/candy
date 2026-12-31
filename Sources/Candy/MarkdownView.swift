import SwiftUI
import AppKit
import CoreText
import CandyKit

enum FontRegistrar {
    static let jetBrainsMono = "JetBrains Mono Nerd Font Mono"
    static let jetBrainsFamily = "JetBrains Mono Nerd Font Mono"
    static let jetBrainsBoldFamily = "JetBrains Mono Nerd Font Mono Bold"
    static let chineseFamily = "TsangerJinKai02"

    nonisolated(unsafe) private static var registered = false

    static func registerBundledFonts() {
        guard !registered else { return }
        registered = true
        for name in ["JetBrainsMonoNerdFontMono-Regular", "JetBrainsMonoNerdFontMono-Bold"] {
            if let url = bundledResourceURL(name, "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    /// Finds the bundled font without touching Bundle.module (which traps when a
    /// hand-assembled .app is missing the SwiftPM resource bundle).
    static func bundledFontURL() -> URL? {
        bundledResourceURL("JetBrainsMonoNerdFontMono-Regular", "ttf")
    }

    /// Looks up a resource inside Candy_Candy.bundle without Bundle.module.
    static func bundledResourceURL(_ name: String, _ ext: String) -> URL? {
        let relatives = [
            "Candy_Candy.bundle/Contents/Resources/" + name + "." + ext,
            "Candy_Candy.bundle/" + name + "." + ext,
        ]
        var bases: [URL] = []
        if let r = Bundle.main.resourceURL { bases.append(r) }
        bases.append(Bundle.main.bundleURL)
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() { bases.append(exe) }
        if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            bases.append(exeDir.deletingLastPathComponent().appendingPathComponent("Resources"))
        }
        for base in bases {
            for relative in relatives {
                let candidate = base.appendingPathComponent(relative)
                if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            }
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
            let bold = weight == .bold || weight == .semibold
            font = .custom(bold ? FontRegistrar.jetBrainsBoldFamily : FontRegistrar.jetBrainsFamily, size: size)
        } else {
            font = .system(size: size, weight: weight, design: .monospaced)
        }
        if italic { font = font.italic() }
        return font
    }

    static func chinese(size: CGFloat, weight: Font.Weight = .regular, italic: Bool = false) -> Font {
        // TsangerJinKai02 ships a single regular face; bold Chinese falls back
        // to PingFang SC Semibold (the same fallback Gexi uses for emphasis).
        if weight == .regular || weight == .medium {
            var font: Font = FontRegistrar.hasChineseFont
                ? .custom(FontRegistrar.chineseFamily, size: size)
                : .system(size: size)
            if weight == .medium { font = font.weight(.medium) }
            if italic { font = font.italic() }
            return font
        }
        var font: Font = .system(size: size, weight: weight)
        if italic { font = font.italic() }
        return font
    }
}

enum MarkdownRenderer {
    private static var ink: Color { Theme.ink }
    private static var ink2: Color { Theme.ink2 }
    private static var muted: Color { Theme.muted }
    private static var accent: Color { Theme.accent }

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
                    piece.backgroundColor = Theme.ink.opacity(0.09)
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

    nonisolated(unsafe) private static var cache: [String: AttributedString] = [:]
    private static let cacheLock = NSLock()

    static func renderCached(_ source: String) -> AttributedString {
        let key = "\(Theme.readingSize)|\(source)"
        cacheLock.lock()
        if let hit = cache[key] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let value = render(source)
        cacheLock.lock()
        if cache.count > 200 { cache.removeAll() }
        cache[key] = value
        cacheLock.unlock()
        return value
    }

    static func render(_ source: String) -> AttributedString {
        let blocks = MarkdownParser.parse(source)
        let base = Theme.readingSize
        let codeSize = base * 0.9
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
                let size: CGFloat = level == 1 ? base * 1.4 : (level == 2 ? base * 1.27 : (level == 3 ? base * 1.13 : base))
                out.append(inline(t, size: size, weight: .semibold, color: ink))
                appendText("\n\n", font: ReadingFont.latin(size: base), color: ink)
            case .paragraph(let t):
                out.append(inline(t, size: base, weight: .regular, color: ink))
                appendText(idx == blocks.count - 1 ? "" : "\n\n", font: ReadingFont.latin(size: base), color: ink)
            case .bullet(let indent, let t):
                let pad = String(repeating: "  ", count: max(0, indent / 2))
                appendText(pad + "• ", font: ReadingFont.latin(size: base), color: muted)
                out.append(inline(t, size: base, weight: .regular, color: ink))
                appendText("\n", font: ReadingFont.latin(size: base), color: ink)
            case .numbered(let indent, let number, let t):
                let pad = String(repeating: "  ", count: max(0, indent / 2))
                appendText(pad + number + ". ", font: ReadingFont.latin(size: base), color: muted)
                out.append(inline(t, size: base, weight: .regular, color: ink))
                appendText("\n", font: ReadingFont.latin(size: base), color: ink)
            case .quote(let t):
                appendText("│ ", font: ReadingFont.latin(size: base), color: muted)
                out.append(inline(t, size: base, weight: .regular, color: ink2))
                appendText("\n\n", font: ReadingFont.latin(size: base), color: ink)
            case .code(let language, let code):
                if !language.isEmpty {
                    appendText(language + "\n", font: ReadingFont.latin(size: 11), color: muted)
                }
                let lines = code.components(separatedBy: "\n")
                for (i, line) in lines.enumerated() {
                    for seg in CodeSyntax.segments(line: line, language: language) {
                        var piece = AttributedString(seg.text)
                        piece.font = ReadingFont.latin(size: codeSize, mono: true)
                        piece.foregroundColor = CodeSyntax.color(seg.kind)
                        piece.backgroundColor = Theme.ink.opacity(0.07)
                        out.append(piece)
                    }
                    appendText(i == lines.count - 1 ? "\n\n" : "\n", font: ReadingFont.latin(size: codeSize, mono: true), color: ink2)
                }
            case .table(let headers, let rows):
                let cols = max(headers.count, rows.map(\.count).max() ?? 0)
                func cells(_ t: String) -> Int {
                    t.unicodeScalars.reduce(0) { $0 + (isCJK($1) ? 2 : 1) }
                }
                var widths = [Int](repeating: 0, count: cols)
                for (i, h) in headers.enumerated() where i < cols { widths[i] = max(widths[i], cells(h)) }
                for row in rows {
                    for (i, c) in row.enumerated() where i < cols { widths[i] = max(widths[i], cells(c)) }
                }
                func pad(_ t: String, _ w: Int) -> String {
                    t + String(repeating: " ", count: max(0, w - cells(t)))
                }
                func appendRow(_ values: [String], header: Bool) {
                    for i in 0..<cols {
                        let cell = i < values.count ? values[i] : ""
                        let padded = pad(cell, widths[i]) + (i < cols - 1 ? "  " : "")
                        if header {
                            var piece = AttributedString(padded)
                            piece.font = ReadingFont.latin(size: codeSize, weight: .semibold, mono: true)
                            piece.foregroundColor = ink
                            out.append(piece)
                        } else {
                            out.append(inline(padded, size: codeSize, color: ink2))
                        }
                    }
                    appendText("\n", font: ReadingFont.latin(size: codeSize, mono: true), color: ink2)
                }
                appendRow(headers, header: true)
                for row in rows { appendRow(row, header: false) }
                appendText("\n", font: ReadingFont.latin(size: codeSize, mono: true), color: ink2)
            case .rule:
                appendText("────────────────\n\n", font: ReadingFont.latin(size: 13), color: muted)
            }
        }
        return out
    }
}

/// Lightweight GitHub-light style syntax colouring for fenced code blocks
/// (Gexi uses chroma's github style on light surfaces).
enum CodeSyntax {
    enum Kind { case plain, keyword, string, comment, number, type }

    private static let keywords: [String: Set<String>] = [
        "swift": ["func", "let", "var", "if", "else", "guard", "return", "struct", "class", "enum", "protocol", "import", "public", "private", "internal", "fileprivate", "static", "async", "await", "try", "catch", "throw", "throws", "switch", "case", "default", "for", "in", "while", "break", "continue", "extension", "init", "self", "nil", "true", "false", "some", "any", "where", "defer", "mutating", "final", "override", "required", "convenience", "typealias", "associatedtype", "operator", "inout", "repeat"],
        "go": ["func", "package", "import", "var", "const", "type", "struct", "interface", "if", "else", "for", "range", "return", "go", "defer", "switch", "case", "default", "map", "chan", "select", "break", "continue", "fallthrough", "goto", "nil", "true", "false", "make", "new", "len", "cap", "append", "copy", "delete", "panic", "recover", "error", "string", "int", "int64", "uint", "uint64", "bool", "byte", "rune", "float64"],
        "js": ["function", "const", "let", "var", "if", "else", "return", "import", "export", "from", "default", "class", "new", "async", "await", "try", "catch", "throw", "switch", "case", "break", "continue", "for", "while", "of", "in", "typeof", "instanceof", "null", "undefined", "true", "false", "this", "extends", "super", "yield", "static"],
        "ts": ["function", "const", "let", "var", "if", "else", "return", "import", "export", "from", "default", "class", "new", "async", "await", "try", "catch", "throw", "switch", "case", "break", "continue", "for", "while", "of", "in", "typeof", "instanceof", "null", "undefined", "true", "false", "this", "extends", "super", "yield", "static", "interface", "type", "enum", "implements", "public", "private", "protected", "readonly", "as", "declare", "namespace"],
        "python": ["def", "class", "import", "from", "as", "if", "elif", "else", "for", "while", "return", "try", "except", "finally", "with", "lambda", "pass", "break", "continue", "True", "False", "None", "and", "or", "not", "in", "is", "raise", "yield", "async", "await", "global", "nonlocal", "assert", "del"],
        "sh": ["if", "then", "else", "elif", "fi", "for", "do", "done", "case", "esac", "while", "until", "function", "in", "return", "exit", "export", "local", "readonly", "echo", "cd", "set", "unset", "source"],
        "json": ["true", "false", "null"],
        "c": ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "struct", "enum", "union", "typedef", "const", "static", "void", "int", "char", "long", "short", "float", "double", "unsigned", "signed", "sizeof", "include", "define", "class", "public", "private", "protected", "namespace", "template", "using", "new", "delete", "true", "false", "nullptr"],
        "rust": ["fn", "let", "mut", "if", "else", "match", "for", "while", "loop", "return", "struct", "enum", "trait", "impl", "use", "mod", "pub", "const", "static", "async", "await", "move", "ref", "self", "Self", "super", "crate", "where", "type", "unsafe", "extern", "true", "false", "Some", "None", "Ok", "Err"],
    ]

    private static let hashComment: Set<String> = ["python", "sh", "yaml", "yml", "ruby", "rb"]
    private static let known: Set<String> = ["swift", "go", "js", "ts", "python", "sh", "json", "c", "rust", "html", "css", "sql", "md", "yaml"]

    static func color(_ kind: Kind) -> Color {
        if Theme.isDark {
            switch kind {
            case .keyword: return Color(hex: 0xFF7B72)
            case .string: return Color(hex: 0xA5D6FF)
            case .comment: return Color(hex: 0x8B949E)
            case .number: return Color(hex: 0x79C0FF)
            case .type: return Color(hex: 0xD2A8FF)
            case .plain: return Theme.ink2
            }
        }
        switch kind {
        case .keyword: return Color(hex: 0xCF222E)
        case .string: return Color(hex: 0x0A3069)
        case .comment: return Color(hex: 0x6E7781)
        case .number: return Color(hex: 0x0550AE)
        case .type: return Color(hex: 0x8250DF)
        case .plain: return Theme.ink2
        }
    }

    private static func canonical(_ language: String) -> String {
        switch language.lowercased().trimmingCharacters(in: .whitespaces) {
        case "golang": return "go"
        case "javascript", "jsx", "mjs", "cjs": return "js"
        case "typescript", "tsx": return "ts"
        case "py": return "python"
        case "bash", "zsh", "shell": return "sh"
        case "c++", "cpp", "h", "hpp": return "c"
        case "rs": return "rust"
        case "yml": return "yaml"
        default: return language.lowercased().trimmingCharacters(in: .whitespaces)
        }
    }

    static func segments(line: String, language: String) -> [(text: String, kind: Kind)] {
        let lang = canonical(language)
        guard known.contains(lang), !line.isEmpty else { return line.isEmpty ? [] : [(line, .plain)] }
        let chars = Array(line)
        let kw = keywords[lang] ?? []
        let hash = hashComment.contains(lang)
        var out: [(String, Kind)] = []
        var plain = ""
        var prevWord = ""
        func flush() { if !plain.isEmpty { out.append((plain, .plain)); plain = "" } }
        func emit(_ s: String, _ k: Kind) { flush(); out.append((s, k)) }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if hash && c == "#" {
                emit(String(chars[i...]), .comment); break
            }
            if !hash && c == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                emit(String(chars[i...]), .comment); break
            }
            if c == "\"" || c == "'" || c == "`" {
                let quote = c
                var j = i + 1
                while j < chars.count {
                    if chars[j] == "\\" { j += 2; continue }
                    if chars[j] == quote { j += 1; break }
                    j += 1
                }
                let end = min(j, chars.count)
                emit(String(chars[i..<end]), .string)
                i = end; prevWord = ""; continue
            }
            if c.isNumber {
                var j = i
                while j < chars.count, chars[j].isNumber || chars[j].isLetter || chars[j] == "." || chars[j] == "_" { j += 1 }
                emit(String(chars[i..<j]), .number)
                i = j; prevWord = ""; continue
            }
            if c.isLetter || c == "_" {
                var j = i
                while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" { j += 1 }
                let word = String(chars[i..<j])
                let kind: Kind
                if kw.contains(word) { kind = .keyword }
                else if ["func", "def", "function", "class", "struct", "enum", "protocol", "type", "interface", "fn"].contains(prevWord) { kind = .type }
                else if let f = word.first, f.isUppercase { kind = .type }
                else { kind = .plain }
                if kind == .plain { plain += word } else { emit(word, kind) }
                prevWord = word; i = j; continue
            }
            plain.append(c); i += 1
        }
        flush()
        return out
    }
}

/// Renders one assistant message as a single selectable AttributedString so a
/// drag selection flows across paragraphs, lists and code blocks.
struct MarkdownTextView: View {
    let text: String
    /// True while the assistant is still streaming this message. Once reveal
    /// starts it keeps catching up on its own even after the run ends, so a
    /// burst of deltas that all arrive at once still reads as streaming.
    var streaming: Bool = false
    @State private var revealed: Int = Int.max
    @State private var revealTask: Task<Void, Never>?

    var body: some View {
        let full = MarkdownRenderer.renderCached(text)
        let total = full.characters.count
        let visibleCount = SnapshotContext.isRendering ? total : min(max(0, revealed), total)
        Group {
            if visibleCount >= total {
                Text(full)
            } else {
                let cut = full.characters.index(full.startIndex, offsetBy: visibleCount)
                Text(AttributedString(full[..<cut]))
            }
        }
        .lineSpacing(7)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if streaming && !SnapshotContext.isRendering {
                revealed = 0
                startReveal()
            } else {
                revealed = Int.max
            }
        }
        .onChange(of: streaming) { _, isStreaming in
            if isStreaming {
                startReveal()
            } else if revealed != Int.max {
                // Run ended but characters are still pending: keep typing them out.
                startReveal()
            }
        }
        .onChange(of: text) { _, _ in
            // New deltas arrived: keep revealing toward the new length.
            if streaming || revealed != Int.max {
                startReveal()
            }
        }
        .onDisappear { revealTask?.cancel() }
    }

    /// Types out the pending characters at a steady pace, accelerating when
    /// a large backlog is waiting (≈0.8s to catch up), ~30fps.
    private func startReveal() {
        revealTask?.cancel()
        let target = MarkdownRenderer.renderCached(text).characters.count
        if revealed == Int.max || revealed > target { revealed = 0 }
        revealTask = Task { @MainActor in
            var guardCount = 0
            while !Task.isCancelled && revealed < target && guardCount < 1200 {
                guardCount += 1
                let remaining = target - revealed
                let step = max(2, remaining / 24)
                revealed = min(target, revealed + step)
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
            if !Task.isCancelled { revealed = target }
        }
    }
}