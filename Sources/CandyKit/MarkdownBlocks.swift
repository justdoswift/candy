import Foundation

public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(indent: Int, text: String)
    case numbered(indent: Int, number: String, text: String)
    case quote(String)
    case code(language: String, text: String)
    case rule
}

public enum MarkdownParser {
    public static func parse(_ input: String) -> [MarkdownBlock] {
        let text = input.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var inCode = false
        var codeLang = ""
        var codeLines: [String] = []

        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph.removeAll()
            }
        }
        func flushQuote() {
            if !quote.isEmpty {
                blocks.append(.quote(quote.joined(separator: "\n")))
                quote.removeAll()
            }
        }
        func flushCode() {
            if inCode {
                blocks.append(.code(language: codeLang, text: codeLines.joined(separator: "\n")))
                inCode = false
                codeLang = ""
                codeLines.removeAll()
            }
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if inCode {
                if trimmed.hasPrefix("```") {
                    flushCode()
                } else {
                    codeLines.append(rawLine)
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                flushParagraph(); flushQuote()
                inCode = true
                codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                codeLines.removeAll()
                continue
            }
            if trimmed.isEmpty {
                flushParagraph(); flushQuote()
                continue
            }
            // Horizontal rule
            let ruleChars = trimmed.filter { !$0.isWhitespace }
            if ruleChars.count >= 3, ruleChars.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }), Set(ruleChars).count == 1 {
                flushParagraph(); flushQuote()
                blocks.append(.rule)
                continue
            }
            // Heading
            if trimmed.hasPrefix("#") {
                var level = 0
                for ch in trimmed { if ch == "#" { level += 1 } else { break } }
                let rest = trimmed.dropFirst(level)
                if level >= 1, level <= 6, rest.hasPrefix(" ") || rest.isEmpty {
                    flushParagraph(); flushQuote()
                    blocks.append(.heading(level: level, text: String(rest).trimmingCharacters(in: .whitespaces)))
                    continue
                }
            }
            // Blockquote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let content = trimmed.dropFirst()
                quote.append(String(content).hasPrefix(" ") ? String(String(content).dropFirst()) : String(content))
                continue
            }
            flushQuote()
            let indent = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            // Bullet list
            if let m = trimmed.range(of: "^-\\s+", options: .regularExpression) ?? trimmed.range(of: "^[*+]\\s+", options: .regularExpression) {
                flushParagraph()
                let content = String(trimmed[m.upperBound...])
                blocks.append(.bullet(indent: indent, text: content))
                continue
            }
            // Numbered list
            if let m = trimmed.range(of: "^\\d+[.)]\\s+", options: .regularExpression) {
                flushParagraph()
                let token = String(trimmed[m])
                let number = token.trimmingCharacters(in: CharacterSet(charactersIn: ".) "))
                let content = String(trimmed[m.upperBound...])
                blocks.append(.numbered(indent: indent, number: number, text: content))
                continue
            }
            paragraph.append(rawLine)
        }
        flushCode()
        flushParagraph()
        flushQuote()
        return blocks
    }
}
