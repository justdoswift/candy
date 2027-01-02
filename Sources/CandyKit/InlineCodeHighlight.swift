import Foundation

/// Colour category for inline code and auto-detected code-like tokens.
public enum InlineCodeKind: String, Sendable {
    case plain, path, command, version, link
}

/// Classifies backticked inline code and finds code-like tokens in plain prose
/// (conservative mode: paths, file names with a known extension, version
/// numbers / git hashes, commands, keyboard shortcuts and URLs only — never
/// bare English words or numbers).
public enum InlineCodeClassifier {
    public struct Span: Equatable, Sendable {
        public let location: Int
        public let length: Int
        public let kind: InlineCodeKind
        public init(location: Int, length: Int, kind: InlineCodeKind) {
            self.location = location
            self.length = length
            self.kind = kind
        }
    }

    public static let fileExt: Set<String> = [
        "go", "md", "json", "jsonl", "yaml", "yml", "toml", "txt", "sh", "bash", "zsh",
        "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "css", "html", "rs", "java", "kt",
        "swift", "rb", "php", "sql", "xml", "png", "jpg", "jpeg", "gif", "svg", "pdf",
        "lock", "log", "ini", "cfg", "conf", "env", "mod", "sum", "blood",
    ]

    public static let commandPrefixes: [String] = [
        "go ", "git ", "gh ", "npm ", "pnpm ", "yarn ", "bun ", "node ", "python", "pip ",
        "pip3 ", "make ", "cargo ", "docker ", "kubectl ", "brew ", "ls ", "cat ", "cd ",
        "cp ", "mv ", "rm ", "mkdir ", "grep ", "rg ", "sed ", "awk ", "curl ", "wget ",
        "ssh ", "scp ", "tar ", "zip ", "unzip ", "open ", "defaults ", "plutil ",
        "codesign ", "xcrun ", "spctl ", "hdiutil ", "swift ", "xcodebuild ", "gofmt ",
        "sh ", "bash ", "zsh ", "env ", "sudo ", "chmod ", "kill ", "ps ", "lsof ", "df ",
        "du ", "scripts/", "blood ", "kiwi ",
    ]

    /// Classifies a backticked inline code string (also reused for auto-detected
    /// tokens so both paths share one colour taxonomy).
    public static func kind(of raw: String) -> InlineCodeKind {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return .plain }
        if s.hasPrefix("http://") || s.hasPrefix("https://") || s.hasPrefix("ftp://") { return .link }
        // Version like v1.2 / 0.0.5 or a git hash.
        let versionLike = s.range(of: #"^v?\d+\.\d+(\.\d+)?([-+][0-9A-Za-z.-]+)?$"#, options: .regularExpression) != nil
        if versionLike { return .version }
        let hexHash = s.range(of: #"^[0-9a-fA-F]{7,40}$"#, options: .regularExpression) != nil
            && s.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefABCDEF")) != nil
        if hexHash { return .version }
        if s.hasPrefix("⌘") || s.hasPrefix("⌥") || s.hasPrefix("⇧") || s.hasPrefix("⌃") { return .command }
        for mod in ["Ctrl+", "Cmd+", "Command+", "Alt+", "Option+", "Shift+", "Meta+"] where s.hasPrefix(mod) { return .command }
        // Paths: slash-prefixed, relative, or a bare ascii path / file name with an extension.
        if s.contains("/"), !s.contains("\n"), !s.contains("\t") {
            if s.hasPrefix("/") || s.hasPrefix("./") || s.hasPrefix("../") || s.hasPrefix("~/") {
                let trimmed = s.drop { $0 == "." || $0 == "~" || $0 == "/" }
                if let f = trimmed.first, f.isASCII, f != " " { return .path }
            }
            if !s.contains(" ") && !s.hasPrefix("/") && !s.hasSuffix("/") {
                let ascii = s.unicodeScalars.allSatisfy { $0.value < 128 && $0.value > 32 }
                if ascii && s.contains(where: { $0.isLetter }) { return .path }
            }
        }
        let ext = (s as NSString).pathExtension.lowercased()
        if !ext.isEmpty && fileExt.contains(ext) { return .path }
        if s.contains(" ") || s.contains("\t") {
            for prefix in commandPrefixes where s.hasPrefix(prefix) { return .command }
        }
        return .plain
    }

    // MARK: - Conservative auto highlight

    nonisolated(unsafe) private static let urlRegex = try! NSRegularExpression(
        pattern: #"https?://[A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%\-]+"#)
    nonisolated(unsafe) private static let shortcutRegex = try! NSRegularExpression(
        pattern: #"(?:⌘|⌥|⇧|⌃)[A-Za-z0-9+⌘⌥⇧⌃]{1,12}"#)
    nonisolated(unsafe) private static let wordShortcutRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_])(?:Ctrl|Cmd|Command|Alt|Option|Shift|Meta)\+[A-Za-z0-9+]{1,12}"#)
    nonisolated(unsafe) private static let absPathRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9._/~\-])(?:~|\.\.?)?/(?:[\p{L}\p{N}._@+\-]+/)*[\p{L}\p{N}._@+\-]+"#)
    nonisolated(unsafe) private static let relPathRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9._/~\-])(?:[\p{L}\p{N}._@+\-]+/)+[\p{L}\p{N}._@+\-]*"#)
    nonisolated(unsafe) private static let fileRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9._/\-])[A-Za-z0-9_][A-Za-z0-9_.\-]*\.[A-Za-z0-9]+(?![A-Za-z0-9_])"#)
    nonisolated(unsafe) private static let versionRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_.\-])v?\d+\.\d+(?:\.\d+)?(?:[-+][0-9A-Za-z.\-]+)?(?![A-Za-z0-9_])"#)
    nonisolated(unsafe) private static let hashRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_])[0-9a-f]{7,40}(?![A-Za-z0-9_])"#)
    nonisolated(unsafe) private static let commandRegex: NSRegularExpression = {
        let names = (unambiguousCommands + ambiguousCommands)
            .sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        let pattern = #"(?<![A-Za-z0-9._/\-])(?:"# + names + #")(?:[ \t]+[A-Za-z0-9_./~:=$@%+=\-]+)+"#
        return try! NSRegularExpression(pattern: pattern)
    }()

    private static let unambiguousCommands: [String] = [
        "git", "gh", "npm", "pnpm", "yarn", "cargo", "docker", "kubectl", "brew", "xcrun",
        "codesign", "plutil", "spctl", "hdiutil", "xcodebuild", "gofmt", "defaults",
        "blood", "kiwi",
    ]
    private static let ambiguousCommands: [String] = [
        "go", "swift", "python", "python3", "node", "sh", "bash", "zsh", "make", "cat",
        "ls", "cd", "cp", "mv", "rm", "mkdir", "grep", "rg", "sed", "awk", "curl", "wget",
        "ssh", "scp", "tar", "zip", "unzip", "open", "env", "sudo", "chmod", "kill", "ps",
        "lsof", "df", "du", "pip", "pip3", "bun",
    ]
    private static let goSubcommands: Set<String> = [
        "build", "test", "run", "vet", "mod", "get", "install", "fmt", "env", "version",
        "work", "doc", "generate", "list",
    ]
    private static let swiftSubcommands: Set<String> = ["build", "test", "run", "package"]
    private static let knownDirs: Set<String> = [
        "sources", "scripts", "build", "src", "tests", "test", "docs", "lib", "app", "bin",
        "resources", ".github", "contents", "tools", "assets",
    ]

    /// Code-like spans in plain prose, left-to-right, non-overlapping.
    public static func autoSpans(in text: String) -> [Span] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        struct Candidate { let range: NSRange; let priority: Int }
        var candidates: [Candidate] = []

        func collect(_ re: NSRegularExpression, _ priority: Int, filter: (String) -> Bool = { _ in true }) {
            for m in re.matches(in: text, options: [], range: full) {
                var r = m.range
                guard r.location != NSNotFound, r.length > 0 else { continue }
                // Trim sentence punctuation that the token classes may swallow.
                while r.length > 1 {
                    let last = ns.character(at: r.location + r.length - 1)
                    if last == 46 { // '.' — keep "..." (go test ./...), trim sentence periods
                        let prev = ns.character(at: r.location + r.length - 2)
                        if prev == 46 { break }
                        r.length -= 1
                    } else if last == 44 || last == 59 || last == 58 { // , ; :
                        r.length -= 1
                    } else { break }
                }
                let s = ns.substring(with: r)
                if filter(s) { candidates.append(Candidate(range: r, priority: priority)) }
            }
        }

        collect(urlRegex, 0)
        collect(shortcutRegex, 1)
        collect(wordShortcutRegex, 1)
        collect(absPathRegex, 2)
        collect(relPathRegex, 2, filter: acceptRelativePath)
        collect(fileRegex, 3, filter: { fileExt.contains(($0 as NSString).pathExtension.lowercased()) })
        collect(versionRegex, 4)
        collect(hashRegex, 5, filter: isHashLike)
        collect(commandRegex, 6, filter: acceptCommand)

        candidates.sort { a, b in
            if a.range.location != b.range.location { return a.range.location < b.range.location }
            if a.priority != b.priority { return a.priority < b.priority }
            return a.range.length > b.range.length
        }

        var out: [Span] = []
        var end = 0
        for c in candidates {
            if c.range.location < end { continue }
            let token = ns.substring(with: c.range)
            let k = kind(of: token)
            if k == .plain { continue }
            out.append(Span(location: c.range.location, length: c.range.length, kind: k))
            end = c.range.location + c.range.length
        }
        return out
    }

    private static func acceptRelativePath(_ s: String) -> Bool {
        guard s.contains(where: { $0.isLetter }) else { return false }
        let parts = s.split(separator: "/", omittingEmptySubsequences: true)
        if parts.count >= 3 { return true }
        guard parts.count == 2 else { return false }
        let last = parts[1]
        if last.contains(".") && !last.hasPrefix(".") && last.count > 1 { return true }
        return knownDirs.contains(parts[0].lowercased())
    }

    private static func isHashLike(_ s: String) -> Bool {
        guard s.count >= 7, s.count <= 40 else { return false }
        var hasLetter = false
        var hasDigit = false
        for ch in s {
            if ch.isNumber { hasDigit = true }
            else if ch.isLetter { hasLetter = true }
            else { return false }
        }
        return hasLetter && hasDigit
    }

    private static func acceptCommand(_ s: String) -> Bool {
        let parts = s.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard parts.count >= 2 else { return false }
        let cmd = String(parts[0])
        let arg = String(parts[1])
        if unambiguousCommands.contains(cmd) { return true }
        guard ambiguousCommands.contains(cmd) else { return false }
        if arg.hasPrefix("-") || arg.hasPrefix(".") || arg.hasPrefix("/")
            || arg.hasPrefix("~") || arg.hasPrefix("$") || arg.hasPrefix("*") { return true }
        if arg.contains("/") || arg.contains(".") { return true }
        if cmd == "go" && goSubcommands.contains(arg) { return true }
        if cmd == "swift" && swiftSubcommands.contains(arg) { return true }
        return false
    }
}
