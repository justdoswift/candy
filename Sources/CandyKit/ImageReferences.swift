import Foundation

public enum MarkdownImagePiece: Equatable, Sendable {
    case text(String)
    case image(String)
}

/// Finds local image references in assistant markdown: kiwi's `[Image: /path]`
/// note, Markdown image syntax `![alt](/path)`, or a paragraph/line that is
/// itself a local image path. Remote URLs are left as text.
public enum MarkdownImageRef {
    public static let imageExts: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "heic", "heif",
    ]

    nonisolated(unsafe) private static let inlineRegex = try! NSRegularExpression(
        pattern: #"\[Image:\s*([^\]\n]+)\]|!\[[^\]]*\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)"#)

    /// Normalizes a local image path (strips file://, expands ~, checks the
    /// extension). Returns nil for URLs and non-image paths.
    public static func localImagePath(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("<"), s.hasSuffix(">") { s = String(s.dropFirst().dropLast()) }
        if s.hasPrefix("file://") {
            s = String(s.dropFirst("file://".count))
            s = s.removingPercentEncoding ?? s
        }
        if s.hasPrefix("~/") { s = (s as NSString).expandingTildeInPath }
        guard s.hasPrefix("/") else { return nil }
        guard !s.contains("\n"), !s.contains("\t") else { return nil }
        let ext = (s as NSString).pathExtension.lowercased()
        guard imageExts.contains(ext) else { return nil }
        return s
    }

    /// Splits a paragraph into text chunks and local image paths, in order.
    public static func split(_ text: String) -> [MarkdownImagePiece] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var pieces: [MarkdownImagePiece] = []
        var cursor = 0
        var found = false

        func appendText(_ s: String) {
            guard !s.isEmpty else { return }
            if case .text(let last)? = pieces.last {
                pieces[pieces.count - 1] = .text(last + s)
            } else {
                pieces.append(.text(s))
            }
        }

        for m in inlineRegex.matches(in: text, options: [], range: full) {
            let r1 = m.range(at: 1)
            let r2 = m.range(at: 2)
            let candidate: String
            if r1.location != NSNotFound { candidate = ns.substring(with: r1) }
            else if r2.location != NSNotFound { candidate = ns.substring(with: r2) }
            else { continue }
            guard let path = localImagePath(candidate) else { continue }
            if m.range.location > cursor {
                appendText(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            pieces.append(.image(path))
            cursor = m.range.location + m.range.length
            found = true
        }
        if found {
            if cursor < ns.length { appendText(ns.substring(from: cursor)) }
            return pieces
        }

        // No inline reference: a paragraph made only of local image path lines.
        let lines = text.components(separatedBy: "\n")
        var linePieces: [MarkdownImagePiece] = []
        var hasImage = false
        for line in lines {
            if let p = localImagePath(line) {
                linePieces.append(.image(p))
                hasImage = true
            } else {
                linePieces.append(.text(line + "\n"))
            }
        }
        if hasImage {
            // Trim surrounding blank text lines.
            var trimmed: [MarkdownImagePiece] = []
            for (i, p) in linePieces.enumerated() {
                if case .text(let s) = p {
                    let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if clean.isEmpty && (i == 0 || i == linePieces.count - 1) { continue }
                    trimmed.append(.text(clean + (i == linePieces.count - 1 ? "" : "\n")))
                } else {
                    trimmed.append(p)
                }
            }
            return trimmed
        }
        return [.text(text)]
    }
}
