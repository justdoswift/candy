import Foundation

/// Shared loading timing: the spinner does exactly one turn in this time, and
/// every loading indicator stays up at least one full turn.
public enum LoadingTiming {
    public static let spinnerTurnSeconds: TimeInterval = 0.5
}

public enum Pending: Equatable, Sendable {
    case none
    case list
    case new
    case newForSend
    case load
    case send
}

/// Everything that belongs to one conversation: its transcript, live run
/// status, composer draft and per-turn counters. Kept per session so several
/// sessions can run in parallel and switching is instant.
/// A steer message sent mid-stream: shown above the composer until kiwi
/// injects it at the next turn boundary (user.steer event).
public struct PendingSteer: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var display: String
    public var prompt: String
    public var images: [String]
    public init(display: String, prompt: String, images: [String]) {
        self.id = UUID()
        self.display = display
        self.prompt = prompt
        self.images = images
    }
}

public struct SessionRuntime: Sendable, Equatable {
    public var lines: [Line] = []
    /// Auto-follow the bottom while streaming; cleared when the user scrolls up.
    public var autoScroll: Bool = true
    /// Bumped to ask the transcript to scroll to the bottom now.
    public var scrollTick: Int = 0
    /// Bumped when an older history page was prepended above the visible rows.
    public var prependTick: Int = 0
    /// True while the user's scroll gesture / inertia is still active: older
    /// pages wait for it to settle before being inserted above the viewport.
    public var userScrolling: Bool = false
    /// Bumped when a freshly loaded page replaced the transcript (session
    /// open): the view reveals it in small chunks so no single frame has to
    /// build every visible row at once.
    public var revealTick: Int = 0
    /// How many trailing rows are shown right now while a freshly loaded page
    /// is revealed chunk by chunk (Int.max = show everything).
    public var revealCount: Int = Int.max
    /// Older history is still available above the loaded page; scrolling to
    /// the top asks for the next page.
    public var historyHasMore: Bool = false
    /// An older-history page request is in flight (top loading row).
    public var historyLoading: Bool = false
    public var input: String = ""
    /// Images and files picked for the next prompt.
    public var attachments: [Attachment] = []
    /// Latest checklist from the codemode checklist tool.
    public var todos: [TodoItem] = []
    /// Background bash jobs started by the agent (shown like the todo list).
    public var backgroundJobs: [BackgroundJob] = []
    /// Subagents the agent delegated to (shown above the composer).
    public var subagents: [SubagentRun] = []
    public var running: Bool = false
    public var status: RunStatus = .ready
    /// Short live activity shown in the composer placeholder while a run is in
    /// flight: 正在思考 / 正在运行 codemode / 正在思考下一步 …
    public var activity: String = ""
    public var runStartedAt: Date? = nil
    public var pending: Pending = .none
    public var queuedPrompt: String = ""
    public var queuedImages: [String] = []
    /// Steer messages the user sent while a run is streaming: shown above the
    /// composer as pending until kiwi actually injects them (user.steer event).
    public var pendingSteers: [PendingSteer] = []
    public var stopRequested: Bool = false
    /// Live thinking token estimate (CJK chars count 1, other chars /4).
    public var thinkingTokens: Int = 0
    public var thinkCJK: Int = 0
    public var thinkOther: Int = 0
    /// Name of the currently running top-level tool (for the status label).
    public var toolName: String = ""
    /// Name of the innermost tools.* call running inside a codemode script,
    /// reported live by kiwi's tool bridge ("" when none is running).
    public var nestedTool: String = ""
    /// How many nested tools.* calls are in flight right now.
    public var nestedRunning: Int = 0
    /// Per-turn tool tally (drives the running-tool status label).
    public var toolCounts: ToolCounts = ToolCounts()
    /// True when the current run invoked any tool (decides the final-answer divider).
    public var runHadTools: Bool = false
    /// Set after a tool call so the next text delta opens a new assistant line
    /// instead of being appended to the previous turn's answer.
    public var newAssistantLine: Bool = false
    public var newest: Int = -1
    public var ctxTokens: Int = 0
    /// Measured reply speed in tenths of tokens/sec (0 = unknown).
    public var speedRate10: Int = 0

    public init() {}
}

public struct AppState: Sendable {
    public var sessions: [SessionRow] = []
    public var current: String = ""
    /// Per-session runtimes keyed by session id ("" is the unsaved draft).
    public var runtimes: [String: SessionRuntime] = [:]

    /// The runtime of the session currently shown.
    public var runtime: SessionRuntime {
        get { runtimes[current] ?? SessionRuntime() }
        set { runtimes[current] = newValue }
    }

    public var lines: [Line] {
        get { runtimes[current]?.lines ?? [] }
        set { runtimes[current, default: SessionRuntime()].lines = newValue }
    }
    /// Auto-follow the bottom while streaming; cleared when the user scrolls up.
    public var autoScroll: Bool {
        get { runtimes[current]?.autoScroll ?? true }
        set { runtimes[current, default: SessionRuntime()].autoScroll = newValue }
    }
    /// Bumped to ask the transcript to scroll to the bottom now.
    public var scrollTick: Int {
        get { runtimes[current]?.scrollTick ?? 0 }
        set { runtimes[current, default: SessionRuntime()].scrollTick = newValue }
    }
    public var prependTick: Int {
        get { runtimes[current]?.prependTick ?? 0 }
        set { runtimes[current, default: SessionRuntime()].prependTick = newValue }
    }
    public var userScrolling: Bool {
        get { runtimes[current]?.userScrolling ?? false }
        set { runtimes[current, default: SessionRuntime()].userScrolling = newValue }
    }
    public var revealTick: Int {
        get { runtimes[current]?.revealTick ?? 0 }
        set { runtimes[current, default: SessionRuntime()].revealTick = newValue }
    }
    public var revealCount: Int {
        get { runtimes[current]?.revealCount ?? Int.max }
        set { runtimes[current, default: SessionRuntime()].revealCount = newValue }
    }
    public var historyHasMore: Bool {
        get { runtimes[current]?.historyHasMore ?? false }
        set { runtimes[current, default: SessionRuntime()].historyHasMore = newValue }
    }
    public var historyLoading: Bool {
        get { runtimes[current]?.historyLoading ?? false }
        set { runtimes[current, default: SessionRuntime()].historyLoading = newValue }
    }
    public var input: String {
        get { runtimes[current]?.input ?? "" }
        set { runtimes[current, default: SessionRuntime()].input = newValue }
    }
    /// Images and files picked for the next prompt.
    public var attachments: [Attachment] {
        get { runtimes[current]?.attachments ?? [] }
        set { runtimes[current, default: SessionRuntime()].attachments = newValue }
    }
    /// Latest checklist from the codemode checklist tool.
    public var todos: [TodoItem] {
        get { runtimes[current]?.todos ?? [] }
        set { runtimes[current, default: SessionRuntime()].todos = newValue }
    }
    /// Background bash jobs started by the agent (shown like the todo list).
    public var backgroundJobs: [BackgroundJob] {
        get { runtimes[current]?.backgroundJobs ?? [] }
        set { runtimes[current, default: SessionRuntime()].backgroundJobs = newValue }
    }
    /// Subagents the agent delegated to (shown above the composer).
    public var subagents: [SubagentRun] {
        get { runtimes[current]?.subagents ?? [] }
        set { runtimes[current, default: SessionRuntime()].subagents = newValue }
    }
    /// Bumped by the ⌘O menu command to open the attach panel.
    public var attachRequest: Int = 0
    public var running: Bool {
        get { runtimes[current]?.running ?? false }
        set { runtimes[current, default: SessionRuntime()].running = newValue }
    }
    public var status: RunStatus {
        get { runtimes[current]?.status ?? .ready }
        set { runtimes[current, default: SessionRuntime()].status = newValue }
    }
    public var activity: String {
        get { runtimes[current]?.activity ?? "" }
        set { runtimes[current, default: SessionRuntime()].activity = newValue }
    }
    public var runStartedAt: Date? {
        get { runtimes[current]?.runStartedAt }
        set { runtimes[current, default: SessionRuntime()].runStartedAt = newValue }
    }
    public var pending: Pending {
        get { runtimes[current]?.pending ?? .none }
        set { runtimes[current, default: SessionRuntime()].pending = newValue }
    }
    public var queuedPrompt: String {
        get { runtimes[current]?.queuedPrompt ?? "" }
        set { runtimes[current, default: SessionRuntime()].queuedPrompt = newValue }
    }
    public var queuedImages: [String] {
        get { runtimes[current]?.queuedImages ?? [] }
        set { runtimes[current, default: SessionRuntime()].queuedImages = newValue }
    }
    public var pendingSteers: [PendingSteer] {
        get { runtimes[current]?.pendingSteers ?? [] }
        set { runtimes[current, default: SessionRuntime()].pendingSteers = newValue }
    }
    public var stopRequested: Bool {
        get { runtimes[current]?.stopRequested ?? false }
        set { runtimes[current, default: SessionRuntime()].stopRequested = newValue }
    }
    public var thinkingTokens: Int {
        get { runtimes[current]?.thinkingTokens ?? 0 }
        set { runtimes[current, default: SessionRuntime()].thinkingTokens = newValue }
    }
    public var thinkCJK: Int {
        get { runtimes[current]?.thinkCJK ?? 0 }
        set { runtimes[current, default: SessionRuntime()].thinkCJK = newValue }
    }
    public var thinkOther: Int {
        get { runtimes[current]?.thinkOther ?? 0 }
        set { runtimes[current, default: SessionRuntime()].thinkOther = newValue }
    }
    public var toolName: String {
        get { runtimes[current]?.toolName ?? "" }
        set { runtimes[current, default: SessionRuntime()].toolName = newValue }
    }
    public var toolCounts: ToolCounts {
        get { runtimes[current]?.toolCounts ?? ToolCounts() }
        set { runtimes[current, default: SessionRuntime()].toolCounts = newValue }
    }
    public var runHadTools: Bool {
        get { runtimes[current]?.runHadTools ?? false }
        set { runtimes[current, default: SessionRuntime()].runHadTools = newValue }
    }
    public var newAssistantLine: Bool {
        get { runtimes[current]?.newAssistantLine ?? false }
        set { runtimes[current, default: SessionRuntime()].newAssistantLine = newValue }
    }
    public var newest: Int {
        get { runtimes[current]?.newest ?? -1 }
        set { runtimes[current, default: SessionRuntime()].newest = newValue }
    }
    public var ctxTokens: Int {
        get { runtimes[current]?.ctxTokens ?? 0 }
        set { runtimes[current, default: SessionRuntime()].ctxTokens = newValue }
    }
    public var speedRate10: Int {
        get { runtimes[current]?.speedRate10 ?? 0 }
        set { runtimes[current, default: SessionRuntime()].speedRate10 = newValue }
    }

    /// True once bootstrap finished loading the first session (hides the
    /// initial layout pass so nothing flashes on launch).
    public var bootstrapped: Bool = false
    public var models: [ModelRow] = []
    public var model: String = ""
    public var skills: [SkillRow] = []
    /// Sessions whose run finished while the user was not looking at them.
    public var unread: Set<String> = []
    public var thinkingLevel: String = ""
    public var autocompactPct: Int = 0
    public var modelMenu: Bool = false
    public var resourceOpen: Bool = false
    public var repo: String = ""
    /// Current git branch of cwd (shown in the header chip).
    public var branch: String = ""
    public var cwd: String = ""
    public var ctxWindow: Int = 0
    public var sideCollapsed: Bool = false
    public var projects: [ProjectRow] = []
    public var hoverProject: String = ""
    public var activeProject: String = ""
    public var infoOpen: Bool = false
    public var settingsOpen: Bool = false
    public var updateDialogOpen: Bool = false
    public var settingsTab: SettingsTab = .general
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

    /// Whether the session with this id has a run in flight (sidebar indicator).
    public func isRunning(_ id: String) -> Bool {
        runtimes[id]?.running ?? false
    }

    /// Whether the session finished while unread (sidebar unread dot).
    public func isUnread(_ id: String) -> Bool {
        unread.contains(id)
    }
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
