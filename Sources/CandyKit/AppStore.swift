import Foundation
import AppKit

/// Owns the app state and the kiwi serve subprocess. All blocking work runs off the main thread.
@MainActor
public final class AppStore: ObservableObject {
    @Published public var state: AppState
    public let client: KiwiClient
    public let env: [String: String]
    public let binaryLabel: String
    public let appVersion: String
    private var creatingProject: String = ""
    private var pendingNewModel: String = ""
    @Published public var resourceSnapshot: ResourceSnapshot = .empty
    private var resourceTask: Task<Void, Never>?
    /// One persistent kiwi process per session that has sent a prompt, so
    /// several sessions can stream in parallel.
    private var sessionClients: [String: KiwiClient] = [:]
    /// Pending request on the shared control-plane process (list/new/load).
    private enum ControlPending: Equatable {
        case none
        case list
        case new
        case newForSend
    }
    private var controlPending: ControlPending = .none
    @Published public var updateStatus: UpdateStatus = .idle
    /// Called when a run finishes with the session id, its title and the last
    /// assistant reply (used for the completion notification).
    public var onRunFinished: ((String, String, String) -> Void)?
    private var updatePollTask: Task<Void, Never>?

    public init(client: KiwiClient, env: [String: String] = ProcessInfo.processInfo.environment, appVersion: String = "0.0.4") {
        self.client = client
        self.env = env
        self.appVersion = appVersion
        self.state = AppState()
        self.binaryLabel = client.versionLabel
        // Seed the last known model so the first frame already shows it and
        // the chip does not jump when bootstrap answers.
        if let cached = AppStore.cachedModel(env: env) {
            self.state.model = cached
        }
    }

    static func settingsPath(env: [String: String]) -> String {
        let d = TextUtil.projectsDir(env: env)
        return d.isEmpty ? "" : d + "/settings.json"
    }

    static func cachedModel(env: [String: String]) -> String? {
        let file = settingsPath(env: env)
        guard !file.isEmpty, let data = FileManager.default.contents(atPath: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let model = obj["model"] as? String, !model.isEmpty else { return nil }
        return model
    }

    static func cacheModel(_ model: String, env: [String: String]) {
        let file = settingsPath(env: env)
        guard !file.isEmpty, !model.isEmpty else { return }
        let dir = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var obj: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: file),
           let existing = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            obj = existing
        }
        if (obj["model"] as? String) == model { return }
        obj["model"] = model
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: file), options: .atomic)
        }
    }

    public var readyUpdate: (info: UpdateInfo, app: URL)? {
        if case .ready(let info, let app) = updateStatus { return (info, app) }
        return nil
    }

    /// Starts the launch-time check and a periodic recheck (every 30 minutes).
    public func startUpdatePolling() {
        guard env["CANDY_DISABLE_UPDATE_CHECK"] != "1" else { return }
        guard updatePollTask == nil else { return }
        updatePollTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            while !Task.isCancelled {
                await self?.checkForUpdates(manual: false)
                try? await Task.sleep(nanoseconds: 1800_000_000_000)
            }
        }
    }

    /// Checks the feed; when a newer version exists it downloads and extracts
    /// it automatically, ending in .ready(info, appURL).
    public func checkForUpdates(manual: Bool = true) async {
        switch updateStatus {
        case .checking, .downloading: return
        case .ready: return
        default: break
        }
        updateStatus = .checking
        do {
            guard let info = try await UpdateChecker.check(currentVersion: appVersion) else {
                updateStatus = .upToDate
                return
            }
            updateStatus = .downloading(info)
            let archive = try await UpdateChecker.download(info)
            let app = try await UpdateChecker.extractApp(from: archive)
            updateStatus = .ready(info, app)
        } catch {
            if manual {
                updateStatus = .failed(error.localizedDescription)
            } else {
                updateStatus = .idle
            }
        }
    }

    /// Replaces the running bundle with the downloaded app and relaunches.
    public func installReadyUpdate() {
        guard let ready = readyUpdate else { return }
        let target = Bundle.main.bundleURL
        do {
            try UpdateChecker.installAndRelaunch(newApp: ready.app, target: target)
            NSApp.terminate(nil)
        } catch {
            updateStatus = .failed(error.localizedDescription)
        }
    }

    public func bootstrap() async {
        // Load the saved projects first so every kiwi call runs in a real
        // project directory (a Finder launch otherwise inherits "/").
        state.projects = ProjectStore.load(file: TextUtil.projectsFile(env: env))
        state.sessionMeta = SessionMetaStore.load(file: SessionMetaStore.file(env: env))
        if state.activeProject.isEmpty, let first = state.projects.first {
            state.activeProject = first.path
        }
        let workdir = state.activeProject
        if !workdir.isEmpty {
            client.cwd = workdir
            state.cwd = workdir
            state.repo = TextUtil.pathBase(workdir)
            state.branch = GitBranch.current(cwd: workdir)
        }
        let r1 = await controlCall(Wire.requestList(id: 1))
        let r3 = await controlCall(Wire.encode(["id": 3, "method": "workspace"]), workdir: workdir)
        let r4 = await controlCall(Wire.encode(["id": 4, "method": "models"]))
        if let obj = Wire.parse(r1) { state.sessions = Wire.sessions(fromResponse: obj) }
        state.sessions = mergeLocalSessions(rows: state.sessions)
        if let obj = Wire.parse(r3) {
            let repo = Wire.resultString(obj, key: "repo")
            let cwd = Wire.resultString(obj, key: "cwd")
            if !workdir.isEmpty {
                state.repo = repo.isEmpty ? TextUtil.pathBase(workdir) : repo
                state.cwd = cwd.isEmpty || cwd == "/" ? workdir : cwd
            } else {
                state.repo = repo
                state.cwd = cwd == "/" ? "" : cwd
            }
            state.branch = GitBranch.current(cwd: state.cwd)
        }
        if let obj = Wire.parse(r4) {
            state.models = Wire.models(fromResponse: obj)
            let resolved = Wire.resultString(obj, key: "current")
            if !resolved.isEmpty {
                state.model = resolved
                AppStore.cacheModel(resolved, env: env)
            }
            if let m = state.models.first(where: { $0.id == state.model }) { state.ctxWindow = m.context }
        }
        // Only an active session may become the visible one: kiwi's session.list
        // also returns archived/idle sessions (and may list them first).
        let active = state.sessions.filter { state.place(of: $0.id) == .active }
        if let first = active.first {
            state.current = first.id
            applyProject(for: first.id)
            let sc = sessionClient(first.id)
            let r2 = await sc.call(Wire.requestLoad(id: 2, session: first.id))
            if let obj = Wire.parse(r2) {
                state.lines = Wire.messages(fromResponse: obj)
                state.newAssistantLine = false
            }
        }
        adoptOrphanSessions()
        state.status = .ready
        state.bootstrapped = true
    }

    /// Sessions without a project (or whose project was removed) are filed under the
    /// active project, else the first project, so they collapse with their project.
    public func adoptOrphanSessions() {
        let fallback = state.activeProject.isEmpty ? (state.projects.first?.path ?? "") : state.activeProject
        guard !fallback.isEmpty else { return }
        let paths = Set(state.projects.map(\.path))
        var changed = false
        for row in state.sessions {
            var meta = state.sessionMeta[row.id] ?? SessionMeta()
            guard meta.place == .active else { continue }
            if meta.project == nil || !(meta.project.map { paths.contains($0) } ?? false) {
                meta.project = fallback
                state.sessionMeta[row.id] = meta
                changed = true
            }
        }
        if changed { saveMeta() }
    }

    /// Merges kiwi's persisted sessions with locally-created empty sessions that
    /// kiwi has not written a file for yet (they still show as 新会话 in the sidebar).
    func mergeLocalSessions(rows: [SessionRow]) -> [SessionRow] {
        let known = Set(rows.map(\.id))
        let localOnly = state.sessionMeta.keys.filter { !known.contains($0) }.sorted(by: >)
        guard !localOnly.isEmpty else { return rows }
        let placeholders = localOnly.map { SessionRow(id: $0, title: "", messages: 0) }
        return placeholders + rows
    }

    private func defaultProject() -> String {
        state.activeProject.isEmpty ? (state.projects.first?.path ?? "") : state.activeProject
    }

    public func send() {
        guard !state.running else { return }
        let raw = state.input.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = state.attachments
        guard !raw.isEmpty || !atts.isEmpty else { return }
        let payload = AttachmentBuilder.build(prompt: raw, attachments: atts)
        state.input = ""
        state.attachments = []
        state.todos = []
        state.stopRequested = false
        state.lines.append(Line(kind: .user, marker: "❯", text: payload.display))
        state.lines.append(Line(kind: .assistant, marker: " ", text: ""))
        state.newest = state.lines.count - 2
        state.running = true
        state.status = .running
        state.toolCounts = ToolCounts()
        state.toolName = ""
        state.thinkingTokens = 0
        state.thinkCJK = 0
        state.thinkOther = 0
        state.speedTPS = 0
        state.runStartedAt = Date()
        state.activity = "正在发送"
        if state.current.isEmpty {
            state.pending = .newForSend
            state.queuedPrompt = payload.prompt
            state.queuedImages = payload.images
            pendingNewModel = state.model
            creatingProject = defaultProject()
            controlPending = .newForSend
            let req = Wire.requestNew(id: client.nextID())
            let box = self
            Task.detached { await box.run(req) }
        } else {
            state.pending = .send
            let sid = state.current
            let c = sessionClient(sid)
            // 0 = unlimited turns (kiwi guards by time budget, like Sweet).
            let req = Wire.requestSend(id: c.nextID(), session: sid, prompt: payload.prompt, maxTurns: 0, model: state.model, images: payload.images)
            let box = self
            Task.detached { await box.runSession(req, session: sid, client: c) }
        }
    }

    /// Sends a message into the run that is currently in flight (插队). The
    /// message is shown immediately; kiwi injects it at the next turn boundary.
    public func steer() {
        guard state.running else { send(); return }
        let raw = state.input.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = state.attachments
        guard !raw.isEmpty || !atts.isEmpty else { return }
        let sid = state.current
        guard !sid.isEmpty else { return }
        let payload = AttachmentBuilder.build(prompt: raw, attachments: atts)
        state.input = ""
        state.attachments = []
        state.lines.append(Line(kind: .user, marker: "❯", text: payload.display))
        state.newest = state.lines.count - 1
        let c = sessionClient(sid)
        let req = Wire.requestSteer(id: c.nextID(), session: sid, prompt: payload.prompt, images: payload.images)
        if !c.steer(req) {
            state.lines.append(Line(kind: .error, marker: "!", text: "插队发送失败：会话进程未运行"))
        }
    }

    /// Adds a picked or dropped file to the composer's attachment strip.
    public func addAttachment(path: String) {
        guard !path.isEmpty else { return }
        guard !state.attachments.contains(where: { $0.path == path }) else { return }
        state.attachments.append(Attachment.make(path: path))
    }

    public func removeAttachment(_ id: UUID) {
        state.attachments.removeAll { $0.id == id }
    }

    public func newSession() {
        state.pending = .new
        creatingProject = defaultProject()
        controlPending = .new
        let req = Wire.requestNew(id: client.nextID())
        let box = self
        Task.detached { await box.run(req) }
    }

    public func refreshList() {
        controlPending = .list
        let req = Wire.requestList(id: client.nextID())
        let box = self
        Task.detached { await box.run(req) }
    }

    private func applyProject(for sessionID: String) {
        guard let path = state.project(of: sessionID), !path.isEmpty else { return }
        guard state.projects.contains(where: { $0.path == path }) else { return }
        state.activeProject = path
        state.cwd = path
        state.repo = TextUtil.pathBase(path)
        state.branch = GitBranch.current(cwd: path)
        client.cwd = path
    }

    /// Switches the visible session. Runs keep streaming in their own runtime
    /// and process, so switching never blocks on a running session. Opening a
    /// session also spawns its own kiwi process (visible in the resource panel).
    public func open(_ id: String) {
        guard id != state.current else { return }
        state.current = id
        applyProject(for: id)
        state.autoScroll = true
        let c = sessionClient(id)
        if !state.running {
            state.pending = .load
            let req = Wire.requestLoad(id: c.nextID(), session: id)
            let box = self
            Task.detached { await box.runSession(req, session: id, client: c, kind: .load) }
        }
    }

    public func stop() {
        guard state.running else { return }
        state.status = .stopping
        state.stopRequested = true
        if let c = sessionClients[state.current] {
            c.cancel()
        } else {
            client.cancel()
        }
    }

    /// Maps live kiwi PIDs to readable labels: the session title, or 控制 for
    /// the shared control-plane process.
    private func resourceLabels() -> [Int32: String] {
        var out: [Int32: String] = [:]
        for (sid, c) in sessionClients {
            if let p = c.pid { out[p] = title(for: sid) }
        }
        return out
    }

    public func toggleResources() {
        state.resourceOpen.toggle()
        state.settingsOpen = false
        state.modelMenu = false
        state.infoOpen = false
        if state.resourceOpen {
            resourceTask?.cancel()
            resourceTask = Task { [weak self] in
                while !Task.isCancelled {
                    let labels = self?.resourceLabels() ?? [:]
                    let snap = await ResourceSampler.sample(labels: labels)
                    guard let self, !Task.isCancelled else { break }
                    self.resourceSnapshot = snap
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        } else {
            resourceTask?.cancel()
            resourceTask = nil
        }
    }

    public func openSettings(_ tab: SettingsTab = .theme) {
        state.resourceOpen = false
        resourceTask?.cancel()
        resourceTask = nil
        state.settingsOpen = true
        state.settingsTab = tab
        state.modelMenu = false
        state.infoOpen = false
    }

    public func toggleProject(_ path: String) {
        if state.collapsedProjects.contains(path) {
            state.collapsedProjects.remove(path)
        } else {
            state.collapsedProjects.insert(path)
        }
    }

    /// Moves a session into the sidebar's idle fold (out of the active list).
    public func putSessionIdle(_ id: String) {
        guard !(state.running && state.current == id) else { return }
        var meta = state.sessionMeta[id] ?? SessionMeta()
        meta.place = .idle
        state.sessionMeta[id] = meta
        if state.current == id {
            state.current = ""
            state.runtimes.removeValue(forKey: id)
        }
        sessionClients[id]?.shutdown()
        sessionClients.removeValue(forKey: id)
        state.idleExpanded = true
        saveMeta()
    }

    /// Moves an active or idle session into Settings › Archive.
    public func archiveSession(_ id: String) {
        guard !(state.running && state.current == id) else { return }
        var meta = state.sessionMeta[id] ?? SessionMeta()
        meta.place = .archived
        state.sessionMeta[id] = meta
        if state.current == id {
            state.current = ""
            state.runtimes.removeValue(forKey: id)
        }
        sessionClients[id]?.shutdown()
        sessionClients.removeValue(forKey: id)
        saveMeta()
    }

    /// Brings an idle or archived session back to the active list and opens it.
    public func restoreSession(_ id: String) {
        guard !state.isRunning(id) else { return }
        var meta = state.sessionMeta[id] ?? SessionMeta()
        meta.place = .active
        state.sessionMeta[id] = meta
        saveMeta()
        state.settingsOpen = false
        state.current = ""
        open(id)
    }

    /// Permanently removes an archived session (metadata + kiwi session file).
    public func deleteArchivedSession(_ id: String) {
        guard state.place(of: id) == .archived else { return }
        state.sessionMeta.removeValue(forKey: id)
        state.sessions.removeAll { $0.id == id }
        if state.current == id {
            state.current = ""
            state.runtimes.removeValue(forKey: id)
        }
        SessionFiles.delete(id: id, env: env)
        sessionClients[id]?.cancel()
        sessionClients.removeValue(forKey: id)
        state.runtimes.removeValue(forKey: id)
        saveMeta()
    }

    private func saveMeta() {
        SessionMetaStore.save(state.sessionMeta, file: SessionMetaStore.file(env: env))
    }

    public func selectModel(_ id: String) {
        state.model = id
        AppStore.cacheModel(id, env: env)
        state.modelMenu = false
        state.infoOpen = false
        if let m = state.models.first(where: { $0.id == id }) { state.ctxWindow = m.context }
    }

    public func addProject() async {
        guard let path = await ProjectPicker.pick() else { return }
        let p = TextUtil.trimSlash(path)
        guard !p.isEmpty else { return }
        if !state.projects.contains(where: { $0.path == p }) {
            state.projects.append(ProjectRow(name: TextUtil.pathBase(p), path: p))
            ProjectStore.save(state.projects, file: TextUtil.projectsFile(env: env))
        }
    }

    public func selectProject(_ path: String) {
        state.activeProject = path
        if !path.isEmpty {
            state.repo = TextUtil.pathBase(path)
            state.cwd = path
            state.branch = GitBranch.current(cwd: path)
        }
        client.cwd = path
    }

    public func newSessionInProject(_ path: String) {
        state.activeProject = path
        state.collapsedProjects.remove(path)
        state.repo = TextUtil.pathBase(path)
        state.cwd = path
        state.branch = GitBranch.current(cwd: path)
        client.cwd = path
        newSession()
    }

    public func closeProject(_ path: String) {
        state.projects.removeAll { $0.path == path }
        if state.hoverProject == path { state.hoverProject = "" }
        if state.activeProject == path { state.activeProject = "" }
        ProjectStore.save(state.projects, file: TextUtil.projectsFile(env: env))
    }

    /// An existing session process that is not currently running a turn, so a
    /// control-plane request can ride on it instead of spawning an extra kiwi
    /// (keeping the kiwi process count equal to the number of open sessions).
    private func idleSessionClient() -> KiwiClient? {
        for (sid, c) in sessionClients {
            let rt = state.runtimes[sid]
            if (rt?.running ?? false) { continue }
            if let p = rt?.pending, p != .none { continue }
            return c
        }
        return nil
    }

    /// Control-plane request (list / new / workspace / models). Reuses an idle
    /// session process when one exists; only spawns a short-lived kiwi when
    /// every session process is busy or none exists yet (startup).
    private func controlCall(_ request: String, workdir: String = "") async -> String {
        if workdir.isEmpty, let c = idleSessionClient() {
            let lines = await c.sendStreaming(request) { _ in }
            return lines.last ?? ""
        }
        let c = KiwiClient(binary: client.binary, env: client.env, versionLabel: client.versionLabel)
        c.cwd = workdir.isEmpty ? client.cwd : workdir
        let lines = await c.sendStreaming(request) { _ in }
        c.shutdown()
        return lines.last ?? ""
    }

    /// Control-plane requests (list / new) ride on an idle session process when
    /// possible, else a short-lived one.
    private func run(_ request: String) async {
        let reused = idleSessionClient()
        let c: KiwiClient
        if let reused {
            c = reused
        } else {
            c = KiwiClient(binary: client.binary, env: client.env, versionLabel: client.versionLabel)
            c.cwd = client.cwd
        }
        let buffer = LineBuffer()
        let flusher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 33_000_000)
                let lines = buffer.drain()
                guard let self else { return }
                for raw in lines { self.handleLine(raw) }
            }
        }
        _ = await c.sendStreaming(request) { raw in
            buffer.append(raw)
        }
        flusher.cancel()
        for raw in buffer.drain() { handleLine(raw) }
        if reused == nil { c.shutdown() }
    }

    /// A session run on its own kiwi process, so runs in different sessions
    /// stream in parallel.
    private func runSession(_ request: String, session sid: String, client c: KiwiClient, kind: Pending = .send) async {
        let buffer = LineBuffer()
        let flusher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 33_000_000)
                let lines = buffer.drain()
                guard let self else { return }
                for raw in lines { self.handleSessionLine(raw, session: sid, kind: kind) }
            }
        }
        _ = await c.sendStreaming(request) { raw in
            buffer.append(raw)
        }
        flusher.cancel()
        for raw in buffer.drain() { handleSessionLine(raw, session: sid, kind: kind) }
    }

    /// Lazily creates the persistent kiwi process for a session.
    private func sessionClient(_ sid: String) -> KiwiClient {
        if let c = sessionClients[sid] { return c }
        let c = KiwiClient(binary: client.binary, env: client.env, versionLabel: client.versionLabel)
        c.cwd = projectPath(for: sid)
        sessionClients[sid] = c
        return c
    }

    private func projectPath(for sid: String) -> String {
        if let p = state.project(of: sid), state.projects.contains(where: { $0.path == p }) { return p }
        if !state.activeProject.isEmpty { return state.activeProject }
        return state.cwd
    }

    private func title(for sid: String) -> String {
        for r in state.sessions where r.id == sid { return r.title.isEmpty ? "新会话" : r.title }
        return "新会话"
    }

    private func handleLine(_ raw: String) {
        guard let obj = Wire.parse(raw) else { return }
        guard Wire.string(obj["type"]) == "response" else { return }
        let ok = Wire.bool(obj["ok"], fallback: false)
        let p = controlPending
        controlPending = .none
        switch p {
        case .list:
            if ok { state.sessions = mergeLocalSessions(rows: Wire.sessions(fromResponse: obj)) }
        case .new:
            if ok {
                let sid = Wire.resultString(obj)
                if !sid.isEmpty {
                    state.runtimes[sid] = SessionRuntime()
                    state.runtimes.removeValue(forKey: "")
                    state.current = sid
                    registerNewSession(sid)
                    _ = sessionClient(sid)
                }
            }
            controlPending = .list
            let req = Wire.requestList(id: client.nextID())
            let box = self
            Task.detached { await box.run(req) }
        case .newForSend:
            handleNewForSend(obj, ok: ok)
        case .none:
            break
        }
    }

    private func handleNewForSend(_ obj: [String: Any], ok: Bool) {
        let sid = Wire.resultString(obj)
        guard ok && !sid.isEmpty else {
            var draft = state.runtimes[""] ?? SessionRuntime()
            draft.running = false
            draft.status = .error
            draft.activity = ""
            draft.runStartedAt = nil
            draft.stopRequested = false
            draft.pending = .none
            let emsg = Wire.string(obj["error"])
            draft.lines.append(Line(kind: .error, marker: "!", text: "无法创建会话：\(TextUtil.clipPreview(emsg, max: 120))"))
            state.runtimes[""] = draft
            return
        }
        var draft = state.runtimes[""] ?? SessionRuntime()
        state.runtimes.removeValue(forKey: "")
        let adopt = state.current.isEmpty
        let q = draft.queuedPrompt
        let imgs = draft.queuedImages
        draft.queuedPrompt = ""
        draft.queuedImages = []
        draft.pending = .send
        draft.running = true
        draft.status = .running
        state.runtimes[sid] = draft
        if adopt { state.current = sid }
        registerNewSession(sid)
        if draft.stopRequested {
            var rt = state.runtimes[sid] ?? SessionRuntime()
            rt.running = false
            rt.status = .stopped
            rt.activity = ""
            rt.runStartedAt = nil
            rt.stopRequested = false
            rt.pending = .none
            state.runtimes[sid] = rt
            return
        }
        let model = pendingNewModel.isEmpty ? state.model : pendingNewModel
        let c = sessionClient(sid)
        let req = Wire.requestSend(id: c.nextID(), session: sid, prompt: q, maxTurns: 0, model: model, images: imgs)
        let box = self
        Task.detached { await box.runSession(req, session: sid, client: c) }
    }

    /// Applies one streaming line to a session's runtime (and therefore to the
    /// visible state when that session is the current one).
    private func handleSessionLine(_ raw: String, session sid: String, kind: Pending = .send) {
        guard let obj = Wire.parse(raw) else { return }
        let ty = Wire.string(obj["type"])
        var rt = state.runtimes[sid] ?? SessionRuntime()
        if ty == "cancelled" {
            rt.running = false
            rt.status = .stopped
            rt.activity = ""
            rt.runStartedAt = nil
            rt.pending = .none
            rt.toolCounts = ToolCounts()
            rt.toolName = ""
            rt.thinkingTokens = 0
            rt.thinkCJK = 0
            rt.thinkOther = 0
            rt.stopRequested = false
            state.runtimes[sid] = rt
            return
        }
        if ty == "response" {
            let ok = Wire.bool(obj["ok"], fallback: false)
            if kind == .load {
                if rt.pending == .load { rt.pending = .none }
                if ok, !rt.running {
                    rt.lines = Wire.messages(fromResponse: obj)
                    rt.newest = -1
                    rt.newAssistantLine = false
                }
                state.runtimes[sid] = rt
                return
            }
            rt.running = false
            rt.status = ok ? .ready : .error
            rt.activity = ""
            rt.runStartedAt = nil
            rt.pending = .none
            rt.stopRequested = false
            if !ok { EventReducer.pushError(&rt, Wire.string(obj["error"])) }
            state.runtimes[sid] = rt
            if ok {
                let reply = rt.lines.last(where: { $0.kind == .assistant })?.text ?? ""
                onRunFinished?(sid, title(for: sid), reply)
            }
            controlPending = .list
            let req = Wire.requestList(id: client.nextID())
            let box = self
            Task.detached { await box.run(req) }
            return
        }
        if ty == "ready" { return }
        let n0 = rt.lines.count
        let hadEmptyAssistant = rt.lines.last?.kind == .assistant && rt.lines.last?.text.isEmpty == true
        EventReducer.applyEvent(&rt, obj)
        switch ty {
        case "turn.start":
            rt.activity = "正在等待模型响应"
        case "thinking.delta":
            rt.activity = "正在思考"
        case "text.delta":
            rt.activity = "正在回答"
        case "tool.start":
            let name = rt.toolName
            rt.activity = name.isEmpty ? "正在运行工具" : "正在运行 \(name)"
        case "tool.end":
            if rt.toolCounts.running > 0 {
                let name = rt.toolName
                rt.activity = name.isEmpty ? "正在运行工具" : "正在运行 \(name)"
            } else {
                rt.activity = "正在思考下一步"
            }
        case "retry":
            let att = Wire.int(obj["attempt"])
            rt.activity = att > 0 ? "正在重试（第 \(att) 次）" : "正在重试"
        case "run.end", "error":
            rt.activity = ""
        default:
            break
        }
        if rt.lines.count > n0 {
            var k = rt.lines.count - 1
            while k >= n0 {
                if !rt.lines[k].text.isEmpty { rt.newest = k; break }
                k -= 1
            }
        } else if hadEmptyAssistant, let last = rt.lines.last, last.kind == .assistant, !last.text.isEmpty {
            rt.newest = rt.lines.count - 1
        }
        state.runtimes[sid] = rt
    }

    /// Commits and pushes the working directory's changes (the header's 发布 button).
    public func publish() async -> GitPublisher.Result {
        let dir = state.cwd.isEmpty ? state.activeProject : state.cwd
        return await GitPublisher.publish(cwd: dir)
    }

    /// Files a freshly created session (even with no messages yet) into the
    /// sidebar and persists its metadata so it survives refresh and relaunch.
    func registerNewSession(_ sid: String) {
        if !state.sessions.contains(where: { $0.id == sid }) {
            state.sessions.insert(SessionRow(id: sid, title: "", messages: 0), at: 0)
        }
        var meta = state.sessionMeta[sid] ?? SessionMeta()
        meta.place = .active
        if !creatingProject.isEmpty {
            meta.project = creatingProject
            creatingProject = ""
        } else if meta.project == nil {
            meta.project = defaultProject()
        }
        state.sessionMeta[sid] = meta
        saveMeta()
    }

    public func workError(_ why: String) {
        state.running = false
        state.status = .error
        state.pending = .none
        state.lines.append(Line(kind: .error, marker: "!", text: why))
        state.lines.append(Line(kind: .hint, marker: " ", text: "确认 kiwi 已安装，或用 KIWI_BIN 指定可执行文件路径。"))
    }
}

public enum ProjectStore {
    public static func load(file: String) -> [ProjectRow] {
        guard !file.isEmpty, let text = try? String(contentsOfFile: file, encoding: .utf8) else { return [] }
        var out: [ProjectRow] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let p = TextUtil.trimSlash(String(raw).trimmingCharacters(in: .whitespacesAndNewlines))
            if !p.isEmpty { out.append(ProjectRow(name: TextUtil.pathBase(p), path: p)) }
        }
        return out
    }

    public static func save(_ projects: [ProjectRow], file: String) {
        guard !file.isEmpty else { return }
        let dir = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let body = projects.map(\.path).joined(separator: "\n") + (projects.isEmpty ? "" : "\n")
        try? body.write(toFile: file, atomically: true, encoding: .utf8)
    }
}

public enum SessionMetaStore {
    public static func file(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let d = TextUtil.projectsDir(env: env)
        return d.isEmpty ? "" : d + "/sessions.json"
    }

    public static func load(file: String) -> [String: SessionMeta] {
        guard !file.isEmpty, let data = FileManager.default.contents(atPath: file) else { return [:] }
        return (try? JSONDecoder().decode([String: SessionMeta].self, from: data)) ?? [:]
    }

    public static func save(_ meta: [String: SessionMeta], file: String) {
        guard !file.isEmpty else { return }
        let dir = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(meta) { try? data.write(to: URL(fileURLWithPath: file), options: .atomic) }
    }
}

public enum GitPublisher {
    public struct Result: Sendable, Equatable {
        public let ok: Bool
        public let message: String
        public init(ok: Bool, message: String) { self.ok = ok; self.message = message }
    }

    public static func publish(cwd: String) async -> Result {
        guard !cwd.isEmpty else { return Result(ok: false, message: "没有工作目录") }
        let dir = URL(fileURLWithPath: cwd)
        guard FileManager.default.fileExists(atPath: dir.path) else {
            return Result(ok: false, message: "目录不存在")
        }
        let status = await runGit(["status", "--porcelain"], cwd: dir)
        guard status.code == 0 else { return Result(ok: false, message: "不是 git 仓库") }
        if status.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Result(ok: true, message: "没有可发布的改动")
        }
        let add = await runGit(["add", "-A"], cwd: dir)
        guard add.code == 0 else { return Result(ok: false, message: add.err.isEmpty ? "暂存失败" : add.err) }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let commit = await runGit(["commit", "-m", "发布 \(stamp)"], cwd: dir)
        guard commit.code == 0 else { return Result(ok: false, message: commit.err.isEmpty ? "提交失败" : commit.err) }
        let push = await runGit(["push"], cwd: dir)
        guard push.code == 0 else { return Result(ok: false, message: push.err.isEmpty ? "推送失败" : push.err) }
        return Result(ok: true, message: "已发布")
    }

    private static func runGit(_ args: [String], cwd: URL) async -> (code: Int32, out: String, err: String) {
        await withCheckedContinuation { (cont: CheckedContinuation<(code: Int32, out: String, err: String), Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                p.arguments = args
                p.currentDirectoryURL = cwd
                let outPipe = Pipe(); let errPipe = Pipe()
                p.standardOutput = outPipe; p.standardError = errPipe
                do { try p.run() } catch {
                    cont.resume(returning: (-1, "", "无法运行 git"))
                    return
                }
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let out = String(data: outData, encoding: .utf8) ?? ""
                let err = String(data: errData, encoding: .utf8) ?? ""
                cont.resume(returning: (p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines), err.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
    }
}

public enum SessionFiles {
    public static func directory(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let d = env["KIWI_SESSION_DIR"], !d.isEmpty { return d }
        if let h = env["HOME"], !h.isEmpty { return h + "/.local/share/kiwi/sessions" }
        return ""
    }

    public static func delete(id: String, env: [String: String] = ProcessInfo.processInfo.environment) {
        // Only accept the ids kiwi generates (letters, digits, underscore, dash).
        let allowed = id.unicodeScalars.allSatisfy { c in
            (c >= "0" && c <= "9") || (c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || c == "_" || c == "-"
        }
        guard allowed, !id.isEmpty else { return }
        let dir = directory(env: env)
        guard !dir.isEmpty else { return }
        try? FileManager.default.removeItem(atPath: dir + "/" + id + ".jsonl")
    }
}

public enum ProjectPicker {
    @MainActor
    public static func pick() async -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "添加项目"
        panel.message = "选择项目文件夹"
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            panel.begin { resp in
                if resp == .OK, let url = panel.url { cont.resume(returning: url.path) }
                else { cont.resume(returning: nil) }
            }
        }
    }
}

/// Lock-protected buffer of protocol lines handed from the reader thread to
/// the main actor.
final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.lock(); lines.append(line); lock.unlock()
    }

    func drain() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let out = lines
        lines.removeAll(keepingCapacity: true)
        return out
    }
}
