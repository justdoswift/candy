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
    /// Auto-follow the bottom while streaming; cleared when the user scrolls up.
    public var autoScroll: Bool = true
    /// Bumped to ask the transcript to scroll to the bottom now.
    public var scrollTick: Int = 0
    public var input: String = ""
    /// Images and files picked for the next prompt.
    public var attachments: [Attachment] = []
    /// Latest checklist from the codemode checklist tool.
    public var todos: [TodoItem] = []
    /// Bumped by the ⌘O menu command to open the attach panel.
    public var attachRequest: Int = 0
    public var running: Bool = false
    public var status: RunStatus = .ready
    /// Short live activity shown in the composer placeholder while a run is in
    /// flight: 思考中 / 正在运行 codemode / 正在思考下一步 …
    public var activity: String = ""
    public var runStartedAt: Date? = nil
    public var pending: Pending = .none
    public var queuedPrompt: String = ""
    /// Live thinking token estimate (CJK chars count 1, other chars /4), shown
    /// next to the status like Sweet's composer.
    public var thinkingTokens: Int = 0
    public var thinkCJK: Int = 0
    public var thinkOther: Int = 0
    /// Name of the currently running top-level tool (for the status label).
    public var toolName: String = ""
    /// Per-turn tool tally (drives the running-tool status label).
    public var toolCounts: ToolCounts = ToolCounts()
    /// True when the current run invoked any tool (decides the final-answer divider).
    public var runHadTools: Bool = false
    /// Set after a tool call so the next text delta opens a new assistant line
    /// instead of being appended to the previous turn's answer.
    public var newAssistantLine: Bool = false
    /// True once bootstrap finished loading the first session (hides the
    /// initial layout pass so nothing flashes on launch).
    public var bootstrapped: Bool = false
    public var models: [ModelRow] = []
    public var model: String = ""
    public var modelMenu: Bool = false
    public var resourceOpen: Bool = false
    public var repo: String = ""
    /// Current git branch of cwd (shown in the header chip).
    public var branch: String = ""
    public var cwd: String = ""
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
    public var updateDialogOpen: Bool = false
    public var settingsTab: SettingsTab = .theme
    public var sessionMeta: [String: SessionMeta] = [:]
    public var collapsedProjects: Set<String> = []
    public var idleExpanded: Bool = false

    public init() {}

    public func place(of id: String) -> SessionPlace {
        sessionMeta[id]?.place ?? .active
    }

    public func project(of id: String) -> String? {
        sessionMeta[id]?.project
    }

    public func isExpanded(_ project: String) -> Bool {
        !collapsedProjects.contains(project)
    }

    /// Active sessions belonging to a project, in list order.
    public func sessions(in project: String) -> [SessionRow] {
        sessions.filter { place(of: $0.id) == .active && self.project(of: $0.id) == project }
    }

    /// Active sessions with no project (or whose project was removed).
    public var ungroupedSessions: [SessionRow] {
        let paths = Set(projects.map(\.path))
        return sessions.filter {
            place(of: $0.id) == .active && !(project(of: $0.id).map { paths.contains($0) } ?? false)
        }
    }

    public var idleSessions: [SessionRow] {
        sessions.filter { place(of: $0.id) == .idle }
    }

    public var archivedSessions: [SessionRow] {
        sessions.filter { place(of: $0.id) == .archived }
    }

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

    public var canSend: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }
}


/// Per-turn tool tally backing the Sweet-style summary line (运行了 1 个命令).
public struct ToolCounts: Sendable, Equatable {
    public var cmds = 0
    public var reads = 0
    public var edits = 0
    public var searches = 0
    public var other = 0
    public var failed = 0
    public var running = 0
    public init() {}
}
