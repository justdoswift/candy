import Foundation

/// Slash-command metadata for the composer's command span + argument dropdown.
/// Manual input is always allowed: dropdown options are suggestions only.
public enum SlashCommands {
    public static let argCommands: Set<String> = ["thinking", "model", "autocompact", "resume", "tree", "fork", "name", "image", "file", "compact"]
    public static let bareCommands: Set<String> = ["help", "new", "clear", "stats", "quit", "skills"]

    public struct Option: Identifiable, Equatable, Sendable {
        public let value: String
        public let label: String
        public let detail: String
        public var id: String { value }
        public init(value: String, label: String, detail: String = "") {
            self.value = value
            self.label = label
            self.detail = detail
        }
    }

    /// Splits "/cmd args" into the command span and its argument text.
    /// Returns nil while the command name is incomplete or unknown.
    public static func parse(_ text: String) -> (cmd: String, arg: String)? {
        guard text.hasPrefix("/") else { return nil }
        if text.hasPrefix("/skill:") {
            let rest = String(text.dropFirst(7))
            if rest.contains("\n") { return nil }
            if let sp = rest.firstIndex(of: " ") {
                let name = String(rest[..<sp])
                let arg = String(rest[rest.index(after: sp)...])
                if name.isEmpty { return ("skill:", arg) }
                return ("skill:" + name, arg)
            }
            return ("skill:" + rest, "")
        }
        let body = String(text.dropFirst())
        if let sp = body.firstIndex(where: { $0 == " " || $0 == "\n" }) {
            let name = String(body[..<sp]).lowercased()
            let rest = String(body[body.index(after: sp)...])
            if argCommands.contains(name) { return (name, rest) }
            return nil
        }
        let name = body.lowercased()
        if argCommands.contains(name) || bareCommands.contains(name) { return (name, "") }
        return nil
    }

    /// Suggestion list for a command, filtered by what the user typed.
    public static func options(cmd: String, state: AppState) -> [Option] {
        let isSkill = cmd == "skill:" || cmd.hasPrefix("skill:")
        let query: String
        if isSkill {
            // While picking a skill name, filter by what follows "/skill:".
            if cmd == "skill:", state.input.hasPrefix("/skill:") {
                query = String(state.input.dropFirst(7)).trimmingCharacters(in: .whitespaces).lowercased()
            } else {
                query = ""
            }
        } else {
            query = (parse(state.input)?.arg ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        }
        let all: [Option]
        switch cmd {
        case "thinking":
            all = [
                Option(value: "none", label: "none", detail: "关闭思考"),
                Option(value: "low", label: "low"),
                Option(value: "medium", label: "medium"),
                Option(value: "high", label: "high"),
                Option(value: "max", label: "max"),
            ]
        case "model":
            all = state.models.map { Option(value: $0.id, label: $0.id) }
        case "autocompact":
            all = [
                Option(value: "off", label: "off", detail: "关闭"),
                Option(value: "50", label: "50", detail: "上下文用到 50% 时压缩"),
                Option(value: "70", label: "70", detail: "70%"),
                Option(value: "80", label: "80", detail: "80%"),
                Option(value: "90", label: "90", detail: "90%"),
            ]
        case "resume":
            all = state.sessions.filter { state.place(of: $0.id) == .active }.prefix(20).map {
                Option(value: $0.id, label: $0.title.isEmpty ? $0.id : $0.title, detail: $0.id)
            }
        case let c where c == "skill:" || c.hasPrefix("skill:"):
            all = state.skills.prefix(80).map { Option(value: $0.id, label: $0.id, detail: $0.description) }
        default:
            all = []
        }
        let filtered: [Option]
        if query.isEmpty {
            filtered = all
        } else {
            // Match the first token for skill:/resume (value), else substring of value or label.
            let q = query.split(separator: " ").first.map(String.init) ?? query
            filtered = all.filter { $0.value.lowercased().contains(q) || $0.label.lowercased().contains(q) }
        }
        return Array(filtered.prefix(8))
    }

    /// Input text produced by picking an option. Commands that need only the
    /// value execute right away; /skill: keeps the composer open for the request.
    public static func pick(cmd: String, value: String) -> (text: String, execute: Bool) {
        if cmd == "skill:" || cmd.hasPrefix("skill:") { return ("/skill:\(value) ", false) }
        if ["thinking", "model", "autocompact", "resume", "tree", "fork"].contains(cmd) {
            return ("/\(cmd) \(value)", true)
        }
        return ("/\(cmd) \(value) ", false)
    }

    public static func argPrompt(_ cmd: String) -> String {
        switch cmd {
        case "thinking": return "选择或输入 level（none/low/medium/high/max）"
        case "model": return "选择或输入模型 id"
        case "autocompact": return "选择或输入 1-99，或 off"
        case "resume": return "选择或输入会话 ID"
        case "tree", "fork": return "选择或输入序号"
        case "name": return "输入会话名称"
        case "image", "file": return "输入文件路径"
        case "compact": return "可选：压缩要求"
        case "skill:": return "选择或输入 skill 名称"
        case let c where c.hasPrefix("skill:"): return "输入要求（可选）"
        default: return ""
        }
    }
}
