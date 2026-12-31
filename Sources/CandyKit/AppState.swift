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
    public var running: Bool = false
    public var status: RunStatus = .ready
    /// Short live activity shown in the composer placeholder while a run is in
    /// flight: 思考中 / 正在运行 codemode / 正在思考下一步 …
    public var activity: String = ""
    public var runStartedAt: Date? = nil
    public var pending: Pending = .none
    public var queuedPrompt: String = ""
    public var toolRow: Int = -1
    public var models: [ModelRow] = []
    public var model: String = ""
    public var modelMenu: Bool = false
    public var repo: String = ""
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

    public var canSend: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
