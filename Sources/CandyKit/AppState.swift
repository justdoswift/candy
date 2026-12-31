import Foundation

public enum Pending: Equatable, Sendable {
    case none
    case list
    case new
    case newForSend
    case load
    case send
}

public struct AppState: Sendable {
    public var sessions: [SessionRow] = []
    public var current: String = ""
    public var lines: [Line] = []
    public var input: String = ""
    public var running: Bool = false
    public var status: RunStatus = .ready
    public var pending: Pending = .none
    public var queuedPrompt: String = ""
    public var toolRow: Int = -1
    public var models: [ModelRow] = []
    public var model: String = ""
    public var modelMenu: Bool = false
    public var repo: String = ""
    public var ctxTokens: Int = 0
    public var ctxWindow: Int = 0
    public var speedTPS: Int = 0
    public var newest: Int = -1
    public var sideCollapsed: Bool = false
    public var projects: [ProjectRow] = []
    public var hoverProject: String = ""
    public var activeProject: String = ""
    public var infoOpen: Bool = false
    public var settingsOpen: Bool = false

    public init() {}

    public var currentTitle: String {
        if current.isEmpty { return "新会话" }
        for r in sessions where r.id == current {
            return r.title.isEmpty ? "新会话" : r.title
        }
        return "新会话"
    }

    public var panelTitle: String {
        if !current.isEmpty, currentTitle != "新会话" { return currentTitle }
        return "未命名"
    }

    public var canSend: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
