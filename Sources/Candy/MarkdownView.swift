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
    /// System reading font (the original Candy look): SF Pro for Latin and
    /// PingFang for Chinese, monospaced only for code.
    static func latin(size: CGFloat, weight: Font.Weight = .regular, italic: Bool = false, mono: Bool = false) -> Font {
        var font: Font = mono
            ? .system(size: size, weight: weight, design: .monospaced)
            : .system(size: size, weight: weight)
        if italic { font = font.italic() }
        return font
    }

    static func chinese(size: CGFloat, weight: Font.Weight = .regular, italic: Bool = false) -> Font {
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
            // One attribute run per parsed run. The Latin and Chinese reading
            // fonts are both the system font, so splitting every CJK/Latin
            // boundary into separate runs only multiplied attribute runs and
            // made Text measurement (the scroll hot spot) far slower.
            if isCode {
                var piece = AttributedString(text)
                piece.font = .system(size: max(11, size - 1.5), design: .monospaced)
                piece.foregroundColor = CodeSyntax.inlineColor(text)
                out.append(piece)
                continue
            }
            let baseFont = ReadingFont.latin(size: size, weight: effWeight, italic: isItalic)
            // Conservative auto highlight: colour code-like tokens that were
            // written without backticks (paths, file names, versions, hashes,
            // commands, shortcuts, URLs). Plain words/numbers stay body text.
            if link == nil, Theme.autoHighlight {
                let spans = InlineCodeClassifier.autoSpans(in: text)
                if !spans.isEmpty {
                    let ns = text as NSString
                    var cursor = 0
                    for sp in spans {
                        if sp.location > cursor {
                            var plain = AttributedString(ns.substring(with: NSRange(location: cursor, length: sp.location - cursor)))
                            plain.font = baseFont
                            plain.foregroundColor = color
                            out.append(plain)
                        }
                        var piece = AttributedString(ns.substring(with: NSRange(location: sp.location, length: sp.length)))
                        piece.font = baseFont
                        piece.foregroundColor = CodeSyntax.inlineColor(sp.kind)
                        out.append(piece)
                        cursor = sp.location + sp.length
                    }
                    if cursor < ns.length {
                        var plain = AttributedString(ns.substring(from: cursor))
                        plain.font = baseFont
                        plain.foregroundColor = color
                        out.append(plain)
                    }
                    continue
                }
            }
            var piece = AttributedString(text)
            piece.font = baseFont
            piece.foregroundColor = link != nil ? accent : color
            if let link { piece.link = link }
            out.append(piece)
        }
        return out
    }

    // Keys hold the source string by reference (COW) instead of building a
    // concatenated key that copied every long message on each body evaluation.
    private struct RenderKey: Hashable { let token: String; let size: CGFloat; let source: String }
    private struct InlineKey: Hashable { let token: String; let size: CGFloat; let weightKey: String; let colorKey: String; let source: String }
    private struct PreparedKey: Hashable { let token: String; let size: CGFloat; let source: String }

    nonisolated(unsafe) private static var cache: [RenderKey: AttributedString] = [:]
    nonisolated(unsafe) private static var renderOrder: [RenderKey] = []
    private static let cacheLock = NSLock()

    nonisolated(unsafe) private static var inlineCache: [InlineKey: AttributedString] = [:]
    nonisolated(unsafe) private static var inlineOrder: [InlineKey] = []

    /// Cached inline markdown render (table cells call this repeatedly while
    /// SwiftUI re-measures layout; parsing markdown every time was the main
    /// history-load slowdown).
    static func inlineCached(_ source: String, size: CGFloat, weight: Font.Weight = .regular, color: Color, colorKey: String) -> AttributedString {
        let weightKey = weight == .semibold ? "s" : "r"
        let key = InlineKey(token: Theme.cacheToken, size: size, weightKey: weightKey, colorKey: colorKey, source: source)
        cacheLock.lock()
        if let hit = inlineCache[key] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let value = inline(source, size: size, weight: weight, color: color)
        cacheLock.lock()
        if inlineCache.count >= 1500 {
            let drop = inlineOrder.prefix(400)
            for k in drop { inlineCache.removeValue(forKey: k) }
            inlineOrder.removeFirst(min(drop.count, inlineOrder.count))
        }
        if inlineCache[key] == nil { inlineOrder.append(key) }
        inlineCache[key] = value
        cacheLock.unlock()
        return value
    }

    static func renderCached(_ source: String) -> AttributedString {
        let key = RenderKey(token: Theme.cacheToken, size: Theme.readingSize, source: source)
        cacheLock.lock()
        if let hit = cache[key] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let value = render(source)
        cacheLock.lock()
        if cache.count >= 300 {
            let drop = renderOrder.prefix(80)
            for k in drop { cache.removeValue(forKey: k) }
            renderOrder.removeFirst(min(drop.count, renderOrder.count))
        }
        if cache[key] == nil { renderOrder.append(key) }
        cache[key] = value
        cacheLock.unlock()
        return value
    }

    static func render(_ source: String) -> AttributedString {
        renderBlocks(MarkdownParser.parse(source))
    }

    /// One rendered piece of an assistant message: either a run of inline text
    /// blocks or a real table view (drawn with borders and measured columns).
    enum Segment {
        case text(AttributedString)
        case table(headers: [String], rows: [[String]])
        case image(path: String)

        var charCount: Int {
            switch self {
            case .text(let a): return a.characters.count
            case .image: return 1
            case .table(let h, let r):
                var n = h.reduce(0) { $0 + $1.count }
                for row in r { n += row.reduce(0) { $0 + $1.count } }
                return n
            }
        }
    }

    /// Precomputed segments plus their character counts, so body evaluations
    /// don't recount AttributedString characters every time.
    struct Prepared {
        let segments: [Segment]
        let counts: [Int]
        let total: Int
    }

    nonisolated(unsafe) private static var segCache: [PreparedKey: Prepared] = [:]
    nonisolated(unsafe) private static var segOrder: [PreparedKey] = []

    static func preparedCached(_ source: String) -> Prepared {
        let key = PreparedKey(token: Theme.cacheToken, size: Theme.readingSize, source: source)
        cacheLock.lock()
        if let hit = segCache[key] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let segs = segments(source)
        var counts: [Int] = []
        counts.reserveCapacity(segs.count)
        var total = 0
        for seg in segs {
            let n = seg.charCount
            counts.append(n)
            total += n
        }
        let value = Prepared(segments: segs, counts: counts, total: total)
        cacheLock.lock()
        if segCache.count >= 400 {
            let drop = segOrder.prefix(100)
            for k in drop { segCache.removeValue(forKey: k) }
            segOrder.removeFirst(min(drop.count, segOrder.count))
        }
        if segCache[key] == nil { segOrder.append(key) }
        segCache[key] = value
        cacheLock.unlock()
        return value
    }

    static func segmentsCached(_ source: String) -> [Segment] {
        preparedCached(source).segments
    }

    static func segments(_ source: String) -> [Segment] {
        let blocks = MarkdownParser.parse(source)
        var out: [Segment] = []
        var textBlocks: [MarkdownBlock] = []
        func flush() {
            guard !textBlocks.isEmpty else { return }
            let a = trimTrailingNewlines(renderBlocks(textBlocks))
            if a.characters.count > 0 { out.append(.text(a)) }
            textBlocks.removeAll()
        }
        for b in blocks {
            if case .table(let headers, let rows) = b {
                flush()
                out.append(.table(headers: headers, rows: rows))
            } else if case .paragraph(let t) = b,
                      MarkdownImageRef.split(t).contains(where: {
                          if case .image = $0 { return true } else { return false }
                      }) {
                // Paragraph with local image references: emit thumbnails in
                // place, keeping surrounding text as normal markdown.
                flush()
                for piece in MarkdownImageRef.split(t) {
                    switch piece {
                    case .image(let path):
                        out.append(.image(path: path))
                    case .text(let s):
                        let a = trimTrailingNewlines(renderBlocks([.paragraph(s)]))
                        if a.characters.count > 0 { out.append(.text(a)) }
                    }
                }
            } else {
                textBlocks.append(b)
            }
        }
        flush()
        return out
    }

    private static func trimTrailingNewlines(_ a: AttributedString) -> AttributedString {
        var end = a.endIndex
        while end > a.startIndex {
            let prev = a.characters.index(before: end)
            if a.characters[prev] == "\n" { end = prev } else { break }
        }
        return AttributedString(a[a.startIndex..<end])
    }

    static func renderBlocks(_ blocks: [MarkdownBlock]) -> AttributedString {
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
                        out.append(piece)
                    }
                    appendText(i == lines.count - 1 ? "\n\n" : "\n", font: ReadingFont.latin(size: codeSize, mono: true), color: ink2)
                }
            case .table(let headers, let rows):
                for (i, row) in ([headers] + rows).enumerated() {
                    appendText(row.joined(separator: "  |  ") + "\n", font: ReadingFont.latin(size: codeSize, mono: true), color: ink2)
                    if i == 0 && rows.count > 0 {
                        appendText(String(repeating: "-", count: 8) + "\n", font: ReadingFont.latin(size: codeSize, mono: true), color: muted)
                    }
                }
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
    enum Kind { case plain, keyword, string, comment, number, type, command, flag, variable }

    /// Semantic color for inline code, following Sweet TUI's One Dark rules:
    /// plain identifiers orange, paths green, commands/shortcuts cyan,
    /// versions/hashes purple, URLs link blue. The taxonomy lives in CandyKit
    /// (`InlineCodeClassifier`) so the auto-highlight scanner and tests share it.
    typealias InlineKind = InlineCodeKind

    static func inlineKind(_ raw: String) -> InlineKind {
        InlineCodeClassifier.kind(of: raw)
    }

    static func inlineColor(_ code: String) -> Color {
        inlineColor(inlineKind(code))
    }

    static func inlineColor(_ kind: InlineCodeKind) -> Color {
        switch kind {
        case .plain:
            return Theme.isDark ? Color(hex: 0xD19A66) : Color(hex: 0xA15A0A)
        case .path:
            return Theme.isDark ? Color(hex: 0x98C379) : Color(hex: 0x1E7A3A)
        case .command:
            return Theme.isDark ? Color(hex: 0x56B6C2) : Color(hex: 0x0B7285)
        case .version:
            return Theme.isDark ? Color(hex: 0xC678DD) : Color(hex: 0x7B3FB8)
        case .link:
            return Theme.accent
        }
    }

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
            // One Dark palette (same as Sweet TUI's code blocks).
            switch kind {
            case .keyword: return Color(hex: 0xC678DD)
            case .string: return Color(hex: 0x98C379)
            case .comment: return Color(hex: 0x8B949E)
            case .number: return Color(hex: 0xD19A66)
            case .type: return Color(hex: 0xE5C07B)
            case .command: return Color(hex: 0x61AFEF)
            case .flag: return Color(hex: 0x56B6C2)
            case .variable: return Color(hex: 0xFFA657)
            case .plain: return Theme.ink2
            }
        }
        switch kind {
        case .keyword: return Color(hex: 0x9B3FB5)
        case .string: return Color(hex: 0x1E7A3A)
        case .comment: return Color(hex: 0x6E7781)
        case .number: return Color(hex: 0xA15A0A)
        case .type: return Color(hex: 0x1F5FA8)
        case .command: return Color(hex: 0x0B7285)
        case .flag: return Color(hex: 0x0B7285)
        case .variable: return Color(hex: 0x9A3E1A)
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
        let isShell = lang == "sh"
        var atCmd = true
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
                i = end; prevWord = ""; atCmd = false; continue
            }
            if c.isNumber {
                var j = i
                while j < chars.count, chars[j].isNumber || chars[j].isLetter || chars[j] == "." || chars[j] == "_" { j += 1 }
                emit(String(chars[i..<j]), .number)
                i = j; prevWord = ""; atCmd = false; continue
            }
            if c.isLetter || c == "_" {
                var j = i
                while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" { j += 1 }
                let word = String(chars[i..<j])
                let kind: Kind
                if kw.contains(word) { kind = .keyword }
                else if isShell && atCmd { kind = .command }
                else if ["func", "def", "function", "class", "struct", "enum", "protocol", "type", "interface", "fn"].contains(prevWord) { kind = .type }
                else if let f = word.first, f.isUppercase { kind = .type }
                else { kind = .plain }
                if kind == .plain { plain += word } else { emit(word, kind) }
                prevWord = word; i = j; atCmd = false; continue
            }
            if isShell && c == "$" {
                var j = i + 1
                if j < chars.count, chars[j] == "{" {
                    while j < chars.count, chars[j] != "}" { j += 1 }
                    if j < chars.count { j += 1 }
                } else {
                    while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" { j += 1 }
                }
                if j > i + 1 { emit(String(chars[i..<j]), .variable); i = j; atCmd = false; continue }
            }
            if isShell && c == "-" && i + 1 < chars.count && (chars[i + 1].isLetter || chars[i + 1] == "-") {
                var j = i + 1
                while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "-" || chars[j] == "_" { j += 1 }
                emit(String(chars[i..<j]), .flag); i = j; atCmd = false; continue
            }
            if isShell && (c == "|" || c == "&" || c == ";" || c == "(") {
                plain.append(c); i += 1; atCmd = true; continue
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
    /// Theme identity: colours are baked into the cached AttributedString, so
    /// without this input a theme switch left the old ink on screen.
    var themeID: String = ""
    /// True while the assistant is still streaming this message. Once reveal
    /// starts it keeps catching up on its own even after the run ends, so a
    /// burst of deltas that all arrive at once still reads as streaming.
    var streaming: Bool = false
    /// Warm highlight behind a freshly arrived message; hugs the text bounds.
    var highlight: Bool = false
    /// True while the user is reading scrolled-up history: stop the typewriter
    /// animation (it re-slices and re-lays out the text every 33ms) and show
    /// the whole message; new deltas resume revealing from here.
    var revealPaused: Bool = false
    @State private var revealed: Int = Int.max
    @State private var revealTask: Task<Void, Never>?

    var body: some View {
        let prepared = MarkdownRenderer.preparedCached(text)
        let segments = prepared.segments
        let total = prepared.total
        let visibleCount = (SnapshotContext.isRendering || revealPaused) ? total : min(max(0, revealed), total)
        Group {
            if segments.count == 1, case .text(let full) = segments[0] {
                if visibleCount >= total { Text(full) } else { Text(slice(full, visibleCount)) }
            } else if visibleCount >= total {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                        segmentView(seg, visible: -1)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(visibleParts(prepared, visibleCount).enumerated()), id: \.offset) { _, part in
                        segmentView(part.segment, visible: part.visible)
                    }
                }
            }
        }
        .lineSpacing(7)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(highlight ? Theme.accent.opacity(0.18) : .clear)
                .padding(.horizontal, -6)
                .padding(.vertical, -2)
        )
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
        .onChange(of: revealPaused) { _, paused in
            if paused {
                revealTask?.cancel()
                revealTask = nil
                revealed = MarkdownRenderer.preparedCached(text).total
            } else if streaming || revealed != Int.max {
                startReveal()
            }
        }
        .onChange(of: text) { _, _ in
            // New deltas arrived: keep revealing toward the new length.
            if revealPaused {
                revealed = MarkdownRenderer.preparedCached(text).total
                return
            }
            if streaming || revealed != Int.max {
                startReveal()
            }
        }
        .onDisappear { revealTask?.cancel() }
    }

    @ViewBuilder
    private func segmentView(_ seg: MarkdownRenderer.Segment, visible: Int) -> some View {
        switch seg {
        case .text(let a):
            if visible < 0 {
                Text(a).lineSpacing(7)
            } else {
                Text(slice(a, visible)).lineSpacing(7)
            }
        case .table(let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows, themeID: themeID)
                .padding(.vertical, 32)
        case .image(let path):
            if visible < 0 || visible >= 1 {
                UserImageThumbnail(path: path)
                    .padding(.vertical, 8)
            }
        }
    }

    private func slice(_ a: AttributedString, _ count: Int) -> AttributedString {
        let total = a.characters.count
        if count >= total { return a }
        let cut = a.characters.index(a.startIndex, offsetBy: max(0, count))
        return AttributedString(a[..<cut])
    }

    private struct VisiblePart {
        let segment: MarkdownRenderer.Segment
        let visible: Int
    }

    private func visibleParts(_ prepared: MarkdownRenderer.Prepared, _ visibleCount: Int) -> [VisiblePart] {
        var remaining = visibleCount
        var out: [VisiblePart] = []
        for (i, seg) in prepared.segments.enumerated() {
            let n = prepared.counts[i]
            if remaining <= 0 && n > 0 { break }
            let take = min(n, remaining)
            out.append(VisiblePart(segment: seg, visible: take))
            remaining -= take
        }
        return out
    }

    /// Types out the pending characters at a steady pace, accelerating when
    /// a large backlog is waiting (≈0.8s to catch up), ~30fps.
    private func startReveal() {
        revealTask?.cancel()
        let target = MarkdownRenderer.preparedCached(text).total
        if revealPaused {
            revealed = target
            revealTask = nil
            return
        }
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