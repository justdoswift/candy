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
    /// Steer messages queued while a brand-new session is still being created
    /// (state.current is empty until kiwi answers session.new).
    private var pendingSteers: [(display: String, prompt: String, images: [String])] = []
    private var pendingNewModel: String = ""
    private var pendingNewThinking: String = ""
    private var compactingSessions: Set<String> = []
    /// Generation of the history paging loop per session; bumping it cancels
    /// any in-flight paging (session switched, new message sent, reload).
    private var historyGen: [String: Int] = [:]
    private let historyTailSize = 24
    private let historyOlderSize = 60
    /// Opening a session always shows the centered loading for at least one
    /// full turn of the spinner, so a fast local read still reads as "loading"
    /// instead of a flash.
    private let historyOpenMinShow: TimeInterval = LoadingTiming.spinnerTurnSeconds

    private struct HistoryPage {
        let lines: [Line]
        let count: Int
        let total: Int
    }

    private func bumpHistoryGen(_ sid: String) -> Int {
        let gen = (historyGen[sid] ?? 0) + 1
        historyGen[sid] = gen
        return gen
    }

    /// Requests one page of display history counted from the end. Falls back to
    /// a full session.load when the kiwi binary has no session.page method.
    private func fetchHistoryPage(_ sid: String, offset: Int, limit: Int, attempt: Int = 0) async -> HistoryPage? {
        let c = sessionClient(sid)
        let req = Wire.requestPage(id: c.nextID(), session: sid, offset: offset, limit: limit)
        let raw = await c.send(req)
        if let last = raw.last, let obj = Wire.parse(last), Wire.bool(obj["ok"], fallback: false),
           let res = obj["result"] as? [String: Any] {
            let arr = res["lines"] as? [[String: Any]] ?? []
            return HistoryPage(lines: Wire.messages(fromArray: arr), count: Wire.int(res["count"]), total: Wire.int(res["total"]))
        }
        if offset == 0 {
            // Older kiwi: full load (also the retry path when the process
            // exited before answering).
            let full = await c.send(Wire.requestLoad(id: c.nextID(), session: sid))
            if let lastF = full.last, let objF = Wire.parse(lastF), Wire.bool(objF["ok"], fallback: false) {
                let lines = Wire.messages(fromResponse: objF)
                return HistoryPage(lines: lines, count: lines.count, total: lines.count)
            }
            if attempt < 1 && raw.isEmpty {
                return await fetchHistoryPage(sid, offset: offset, limit: limit, attempt: attempt + 1)
            }
        }
        return nil
    }

    /// Shows the newest page of a session right away (so the latest messages
    /// are on screen immediately), then pages older history in behind it.
    private func loadHistoryTail(_ sid: String, gen: Int, started: Date = Date()) async {
        let page = await fetchHistoryPage(sid, offset: 0, limit: historyTailSize)
        // A send or another load may have started while the page was in
        // flight: never overwrite those lines with a stale page.
        guard state.current == sid, historyGen[sid] == gen, !(state.runtimes[sid]?.running ?? false) else { return }
        guard let page else {
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < historyOpenMinShow {
                try? await Task.sleep(nanoseconds: UInt64((historyOpenMinShow - elapsed) * 1_000_000_000))
            }
            guard state.current == sid, historyGen[sid] == gen else { return }
            var rt = state.runtimes[sid] ?? SessionRuntime()
            rt.pending = .none
            EventReducer.pushError(&rt, "加载历史消息失败，请重试")
            state.runtimes[sid] = rt
            return
        }
        // Put the lines in place right away but keep the centered loading on
        // top: the hidden transcript then builds its rows chunk by chunk
        // during the loading beat, so revealing it costs no extra frame.
        var rt = state.runtimes[sid] ?? SessionRuntime()
        rt.lines = page.lines
        rt.newest = -1
        rt.newAssistantLine = false
        rt.autoScroll = true
        rt.historyHasMore = page.count > 0 && page.count < page.total
        rt.historyLoading = false
        rt.revealCount = 2
        rt.revealTick &+= 1
        rt.scrollTick &+= 1
        rt.pending = .load
        state.runtimes[sid] = rt
        // Keep the centered loading up for at least one spinner turn even
        // when the local read answered instantly.
        let elapsed = Date().timeIntervalSince(started)
        if elapsed < historyOpenMinShow {
            try? await Task.sleep(nanoseconds: UInt64((historyOpenMinShow - elapsed) * 1_000_000_000))
        }
        guard state.current == sid, historyGen[sid] == gen else { return }
        var cur = state.runtimes[sid] ?? SessionRuntime()
        cur.pending = .none
        cur.autoScroll = true
        cur.scrollTick &+= 1
        state.runtimes[sid] = cur
    }

    /// Number of display rows currently in memory (user/assistant/hint rows,
    /// matching what kiwi's session.page counts from the end of the file).
    private static func displayLineCount(_ lines: [Line]) -> Int {
        var n = 0
        for l in lines {
            switch l.kind {
            case .user, .hint: n += 1
            case .assistant: if !l.text.isEmpty { n += 1 }
            default: break
            }
        }
        return n
    }

    /// Loads the next older page when the top of the transcript becomes
    /// visible. Called by the transcript's top row; does nothing when no older
    /// history exists or a request is already in flight.
    public func loadOlderHistory() {
        let sid = state.current
        guard !sid.isEmpty, var rt = state.runtimes[sid] else { return }
        guard rt.historyHasMore, !rt.historyLoading else { return }
        let gen = historyGen[sid] ?? 0
        let offset = AppStore.displayLineCount(rt.lines)
        rt.historyLoading = true
        state.runtimes[sid] = rt
        let box = self
        Task { @MainActor in
            let started = Date()
            let page = await box.fetchHistoryPage(sid, offset: offset, limit: box.historyOlderSize)
            // Local reads answer in a few milliseconds: keep the top loading
            // row on screen for one full turn of the spinner.
            let minShow: TimeInterval = LoadingTiming.spinnerTurnSeconds
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < minShow {
                try? await Task.sleep(nanoseconds: UInt64((minShow - elapsed) * 1_000_000_000))
            }
            // While the user is still scrolling (finger drag or trackpad
            // inertia), inserting rows above the viewport would let the
            // remaining scroll events carry them into the freshly loaded
            // rows. Wait for the gesture to settle first (bounded), so the
            // page lands silently above with the reading position intact.
            var waited = 0.0
            while box.state.runtimes[sid]?.userScrolling == true, waited < 1.2 {
                try? await Task.sleep(nanoseconds: 30_000_000)
                waited += 0.03
                guard box.historyGen[sid] == gen, box.state.current == sid else { break }
            }
            guard var cur = box.state.runtimes[sid] else { return }
            cur.historyLoading = false
            guard box.historyGen[sid] == gen, box.state.current == sid else {
                box.state.runtimes[sid] = cur
                return
            }
            if let page {
                if page.count > 0 {
                    cur.lines = page.lines + cur.lines
                    cur.historyHasMore = offset + page.count < page.total
                    cur.prependTick &+= 1
                } else {
                    cur.historyHasMore = false
                }
            }
            box.state.runtimes[sid] = cur
        }
    }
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
    /// Id of the in-flight control request. Responses are matched by id so a
    /// late session.list response cannot be mistaken for session.new (which
    /// surfaced as "无法创建会话：" when send() raced a list refresh).
    private var controlPendingID: Int?
    @Published public var updateStatus: UpdateStatus = .idle
    /// Called when a run finishes with the session id, its title and the last
    /// assistant reply (used for the completion notification).
    public var onRunFinished: ((String, String, String) -> Void)?
    /// Called with the number of unread sessions whenever it changes (dock badge).
    public var onUnreadChanged: ((Int) -> Void)?
    private var updatePollTask: Task<Void, Never>?
    private var lastUpdateCheckAt: Date?
    /// When each finished background job was first seen finished, so the
    /// panel can show 完成/退出码 briefly and then close itself.
    private var backgroundFinishedAt: [String: Date] = [:]
    private var subagentFinishedAt: [String: Date] = [:]
    private var backgroundReconcileTask: Task<Void, Never>?

    public init(client: KiwiClient, env: [String: String] = ProcessInfo.processInfo.environment, appVersion: String = CandyVersion.version) {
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
        if let th = AppStore.cachedSetting("thinking", env: env) {
            self.state.thinkingLevel = th
        }
    }

    /// Shared trace file for every app-level event (the same file the kiwi
    /// subprocess writes to), so a crash report can be stitched together from
    /// one place.
    private var trace: KiwiTrace { client.trace }

    static func cachedSetting(_ key: String, env: [String: String]) -> String? {
        let file = settingsPath(env: env)
        guard !file.isEmpty, let data = FileManager.default.contents(atPath: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let v = obj[key] as? String, !v.isEmpty else { return nil }
        return v
    }

    static func cacheSetting(_ key: String, _ value: String, env: [String: String]) {
        let file = settingsPath(env: env)
        guard !file.isEmpty else { return }
        let dir = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var obj: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: file),
           let existing = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            obj = existing
        }
        if (obj[key] as? String) == value { return }
        obj[key] = value
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: file), options: .atomic)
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
                try? await Task.sleep(nanoseconds: 300_000_000_000)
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
        lastUpdateCheckAt = Date()
        updateStatus = .checking
        trace.emit("update_check", ["manual": manual, "current": appVersion])
        do {
            guard let info = try await UpdateChecker.check(currentVersion: appVersion, env: env) else {
                updateStatus = .upToDate
                trace.emit("update_check_end", ["manual": manual, "outcome": "up_to_date", "current": appVersion])
                return
            }
            updateStatus = .downloading(info)
            let archive = try await UpdateChecker.download(info)
            let app = try await UpdateChecker.extractApp(from: archive)
            updateStatus = .ready(info, app)
            trace.emit("update_check_end", ["manual": manual, "outcome": "ready", "version": info.version])
        } catch {
            trace.emit("update_check_end", ["manual": manual, "outcome": "failed", "error": String(describing: error)])
            if manual {
                updateStatus = .failed(error.localizedDescription)
            } else {
                updateStatus = .idle
            }
        }
    }

    /// Re-checks when the app returns to the foreground, throttled so quick
    /// app switches do not hammer the feed. Without this, a release published
    /// right after launch waited up to 30 minutes for the next poll.
    public func checkForUpdatesIfStale(minInterval: TimeInterval = 60) {
        if let last = lastUpdateCheckAt, Date().timeIntervalSince(last) < minInterval { return }
        Task { await checkForUpdates(manual: false) }
    }

    /// Replaces the running bundle with the downloaded app and relaunches.
    public func installReadyUpdate() {
        guard let ready = readyUpdate else { return }
        let target = Bundle.main.bundleURL
        trace.emit("update_install_begin", ["version": ready.info.version, "target": target.path])
        do {
            try UpdateChecker.installAndRelaunch(newApp: ready.app, target: target)
            NSApp.terminate(nil)
        } catch {
            trace.emit("update_install_failed", ["version": ready.info.version, "error": String(describing: error)])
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
        let r6 = await controlCall(Wire.requestSkills(id: 6))
        if let obj = Wire.parse(r6) { state.skills = Wire.skills(fromResponse: obj) }
        let r5 = await controlCall(Wire.requestAutocompactGet(id: 5))
        if let obj = Wire.parse(r5), let res = obj["result"] as? [String: Any] {
            state.autocompactPct = Wire.int(res["pct"])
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
        let remembered = AppStore.cachedSetting("lastSession", env: env) ?? ""
        let first = active.first(where: { $0.id == remembered }) ?? active.first
        if let first {
            state.current = first.id
            AppStore.cacheSetting("lastSession", first.id, env: env)
            applyProject(for: first.id)
            // Reveal the window with the loading state before awaiting the
            // history, so startup never shows a blank frame. Only the newest
            // page is awaited here; older pages stream in afterwards.
            state.pending = .load
            state.bootstrapped = true
            let gen = bumpHistoryGen(first.id)
            await loadHistoryTail(first.id, gen: gen, started: Date())
        }
        adoptOrphanSessions()
        state.status = .ready
        state.bootstrapped = true
        trace.emit("bootstrap_done", ["sessions": state.sessions.count, "projects": state.projects.count,
                                      "current": state.current, "binary": client.binary])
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

    // MARK: - Slash commands (kiwi-compatible)

    private func note(_ text: String) {
        state.lines.append(Line(kind: .hint, marker: " ", text: text))
        state.newest = state.lines.count - 1
    }

    private func resolvePath(_ raw: String) -> String {
        var p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.hasPrefix("~") { p = NSHomeDirectory() + p.dropFirst() }
        if !p.hasPrefix("/") {
            let base = state.cwd.isEmpty ? state.activeProject : state.cwd
            if !base.isEmpty { p = base + "/" + p }
        }
        return p
    }

    /// Intercepts a slash command in the composer. Returns true when the input
    /// was consumed as a command (never sent to the model). /skill:name passes
    /// through to kiwi, which expands it.
    public func handleSlashIfNeeded() -> Bool {
        let raw = state.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.hasPrefix("/"), !raw.hasPrefix("/skill:") else { return false }
        // An absolute path to an existing file (for example a pasted image
        // path) is message text, not a slash command. Directories such as
        // "/" still fall through to the normal command handling.
        var isDir: ObjCBool = false
        if !raw.contains("\n"), FileManager.default.fileExists(atPath: raw, isDirectory: &isDir), !isDir.boolValue {
            return false
        }
        state.input = ""
        handleSlash(raw)
        return true
    }

    private func handleSlash(_ text: String) {
        let body = String(text.dropFirst())
        var name = body
        var args = ""
        if let sp = body.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "\n" }) {
            name = String(body[..<sp])
            args = String(body[sp...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let displayName = name
        name = name.lowercased()
        trace.emit("slash", ["cmd": name, "args_chars": args.count])
        if name.isEmpty { note("输入 / 选择命令，或输入 /help 查看命令列表。"); return }
        switch name {
        case "help":
            note("命令：/help · /model [provider/model] · /thinking [level] · /image <路径> · /file <路径> · /new · /resume [ID] · /compact [说明] · /autocompact [1-99|off] · /tree [序号] · /fork [序号] · /name <名称> · /skills · /skill:<名称> [要求] · /clear · /stats · /quit")
        case "model":
            if args.isEmpty { note("当前模型：\(state.model)（输入 /model <provider/model> 切换）") }
            else {
                state.model = args
                AppStore.cacheModel(args, env: env)
                if let m = state.models.first(where: { $0.id == args }) { state.ctxWindow = m.context }
                note("模型已切换：\(args)")
            }
        case "thinking":
            let arg = args.lowercased()
            if arg.isEmpty {
                let shown = state.thinkingLevel.isEmpty ? "未设置" : state.thinkingLevel
                note("当前思考强度：\(shown)（用法：/thinking <none|low|medium|high|max>）")
            } else {
                let lvl = arg == "off" ? "none" : arg
                if !["none", "low", "medium", "high", "max"].contains(lvl) {
                    note("用法：/thinking <none|low|medium|high|max>")
                } else {
                    state.thinkingLevel = lvl
                    AppStore.cacheSetting("thinking", lvl, env: env)
                    note("思考强度已设为：\(lvl)")
                }
            }
        case "image", "file":
            if args.isEmpty { note("用法：/\(name) <路径>") }
            else {
                let path = resolvePath(args)
                if !FileManager.default.fileExists(atPath: path) { note("找不到文件：\(args)") }
                else {
                    let kind: AttachmentKind = name == "image" ? .image : .file
                    let a = Attachment(kind: kind, path: path, name: (path as NSString).lastPathComponent)
                    if !state.attachments.contains(where: { $0.path == path }) { state.attachments.append(a) }
                    note("已附加：\(a.name)")
                }
            }
        case "new":
            if state.running { note("请等待当前回合结束后再新建会话"); return }
            newSession()
            note("已开始新会话")
        case "resume":
            let active = state.sessions.filter { state.place(of: $0.id) == .active }
            if args.isEmpty {
                if active.isEmpty { note("没有可恢复的会话") }
                else {
                    var out = "历史会话（/resume <序号> 或 /resume <ID> 恢复）："
                    for (i, r) in active.prefix(12).enumerated() { out += "\n\(i + 1). \(r.title) · \(r.id)" }
                    note(out)
                }
            } else {
                var target = ""
                if let n = Int(args), n >= 1, n <= active.count { target = active[n - 1].id }
                else if state.sessions.contains(where: { $0.id == args }) { target = args }
                else if let hit = state.sessions.first(where: { $0.id.hasPrefix(args) }) { target = hit.id }
                if target.isEmpty { note("找不到会话：\(args)") }
                else if target == state.current { note("已在会话：\(target)") }
                else { open(target); note("已恢复会话：\(target)") }
            }
        case "compact":
            if state.running { note("请等待当前回合结束后再压缩"); return }
            if state.current.isEmpty { note("当前会话没有可压缩的内容"); return }
            let sid = state.current
            note("正在压缩上下文…")
            let box = self
            Task { await box.compactSession(sid, instructions: args, auto: false) }
        case "autocompact":
            let arg = args.lowercased()
            if arg.isEmpty {
                let cur = state.autocompactPct
                note(cur > 0 ? "自动压缩阈值：\(cur)%" : "自动压缩阈值：关闭 · 用法：/autocompact <1-99> | off")
                return
            }
            var pct = 0
            if arg == "off" || arg == "0" { pct = 0 }
            else if let n = Int(arg), n >= 1, n <= 99 { pct = n }
            else { note("用法：/autocompact <1-99> | off"); return }
            state.autocompactPct = pct
            note(pct == 0 ? "自动压缩：已关闭" : "自动压缩阈值：\(pct)%")
            let box = self
            Task { _ = await box.controlCall(Wire.requestAutocompactSet(id: 9101, pct: pct)) }
        case "tree", "fork":
            if state.running { note("请等待当前回合结束后再\(name == "fork" ? "创建分支" : "查看会话树")"); return }
            if state.current.isEmpty { note("当前会话还没有可用的用户消息"); return }
            let sid = state.current
            let box = self
            if args.isEmpty {
                Task { await box.listTurns(sid, forFork: name == "fork") }
            } else if let n = Int(args), n >= 1 {
                Task { await box.gotoOrFork(sid, n: n, fork: name == "fork") }
            } else { note("用法：/\(name) <序号>") }
        case "name":
            if state.current.isEmpty { note("用法：/name <名称>"); return }
            let sid = state.current
            if args.isEmpty {
                let cur = state.sessions.first(where: { $0.id == sid })?.title ?? ""
                note(cur.isEmpty || cur == "新会话" ? "用法：/name <名称>" : "当前会话名称：\(cur)（用法：/name <名称>）")
            } else {
                if let i = state.sessions.firstIndex(where: { $0.id == sid }) {
                    var rows = state.sessions
                    rows[i].title = args
                    state.sessions = rows
                }
                note("会话已重命名为 \(args)")
                let box = self
                Task { _ = await box.sessionRPC(sid, Wire.requestName(id: 0, session: sid, name: args)) }
            }
        case "clear":
            state.lines = []
            state.newest = -1
        case "stats":
            let sid = state.current.isEmpty ? "(未保存)" : state.current
            let nm = state.currentTitle
            let ctxs = state.ctxWindow > 0 ? "\(state.ctxTokens)/\(state.ctxWindow)" : "-"
            let th = state.thinkingLevel.isEmpty ? "未设置" : state.thinkingLevel
            let ac = state.autocompactPct > 0 ? "\(state.autocompactPct)%" : "关闭"
            note("会话 \(sid)\n名称 \(nm)\n模型 \(state.model) · 思考强度 \(th)\n上下文 \(ctxs) · 速度 \(TextUtil.fmtSpeed(state.speedRate10)) · 自动压缩 \(ac)")
        case "skills":
            let box = self
            Task { await box.showSkills() }
        case "quit":
            NSApp.terminate(nil)
        default:
            note("未知命令：/\(displayName)（输入 /help 查看命令列表）")
        }
    }

    private func sessionRPC(_ sid: String, _ request: String) async -> [String: Any]? {
        let c = sessionClient(sid)
        let lines = await c.send(request)
        guard let last = lines.last, let obj = Wire.parse(last) else { return nil }
        return obj
    }

    private func compactSession(_ sid: String, instructions: String, auto: Bool) async {
        guard !compactingSessions.contains(sid) else { return }
        compactingSessions.insert(sid)
        defer { compactingSessions.remove(sid) }
        let c = sessionClient(sid)
        let req = Wire.requestCompact(id: c.nextID(), session: sid, instructions: instructions, model: state.model)
        let lines = await c.send(req)
        guard let last = lines.last, let obj = Wire.parse(last), Wire.bool(obj["ok"], fallback: false) else {
            var rt = state.runtimes[sid] ?? SessionRuntime()
            rt.lines.append(Line(kind: .error, marker: "!", text: "压缩失败：模型未返回摘要，原上下文保留"))
            state.runtimes[sid] = rt
            return
        }
        let res = obj["result"] as? [String: Any] ?? [:]
        let before = Wire.int(res["before"])
        var rt = state.runtimes[sid] ?? SessionRuntime()
        // Compaction shrinks the model context only. The pre-compaction
        // messages stay in the transcript (kiwi archives them for the UI), with
        // one marker line appended where the summary takes over.
        rt.lines.append(Line(kind: .hint, marker: " ", text: "\(auto ? "自动压缩：" : "")上下文已压缩 · 原 \(before) 条消息", dividerBefore: true))
        rt.newest = rt.lines.count - 1
        rt.ctxTokens = 0
        rt.autoScroll = true
        rt.scrollTick &+= 1
        state.runtimes[sid] = rt
    }

    private func listTurns(_ sid: String, forFork: Bool) async {
        let c = sessionClient(sid)
        let lines = await c.send(Wire.requestTurns(id: c.nextID(), session: sid))
        guard let last = lines.last, let obj = Wire.parse(last), Wire.bool(obj["ok"], fallback: false) else { note("读取会话失败"); return }
        let arr = obj["result"] as? [[String: Any]] ?? []
        if arr.isEmpty { note("当前会话还没有可用的用户消息"); return }
        var out = forFork ? "从历史用户消息创建分支（/fork <序号>）：" : "会话树（/tree <序号> 切回该消息，/fork <序号> 创建分支）："
        for el in arr { out += "\n\(Wire.int(el["n"])). \(Wire.string(el["preview"]))" }
        note(out)
    }

    private func gotoOrFork(_ sid: String, n: Int, fork: Bool) async {
        let c = sessionClient(sid)
        let req = fork ? Wire.requestFork(id: c.nextID(), session: sid, n: n) : Wire.requestTree(id: c.nextID(), session: sid, n: n)
        let lines = await c.send(req)
        guard let last = lines.last, let obj = Wire.parse(last) else { note("操作失败"); return }
        if !Wire.bool(obj["ok"], fallback: false) {
            note("失败：\(Wire.string(obj["error"]))")
            return
        }
        let res = obj["result"] as? [String: Any] ?? [:]
        let target = Wire.string(res["session"])
        let prompt = Wire.string(res["prompt"])
        let branch = Wire.string(res["branch"])
        if fork {
            refreshList()
            registerNewSession(target)
            var meta = state.sessionMeta[target] ?? SessionMeta()
            meta.place = .active
            if meta.project == nil { meta.project = defaultProject() }
            state.sessionMeta[target] = meta
            saveMeta()
            state.current = target
            applyProject(for: target)
            state.lines = []
            state.input = prompt
            let cc = sessionClient(target)
            let loadReq = Wire.requestLoad(id: cc.nextID(), session: target)
            let box = self
            Task.detached { await box.runSession(loadReq, session: target, client: cc, kind: .load) }
            note("已创建分支 \(target)，选中的消息已放回输入框；原会话保留")
        } else {
            state.input = prompt
            let cc = sessionClient(target)
            let loadReq = Wire.requestLoad(id: cc.nextID(), session: target)
            let box = self
            Task.detached { await box.runSession(loadReq, session: target, client: cc, kind: .load) }
            note("已切回第 \(n) 条消息，原文已放回输入框" + (branch.isEmpty ? "" : "；原分支已保存为 \(branch)"))
        }
    }

    private func showSkills() async {
        let r = await controlCall(Wire.requestSkills(id: 9102))
        guard let obj = Wire.parse(r), let arr = obj["result"] as? [[String: Any]] else { note("读取 skill 列表失败"); return }
        if arr.isEmpty { note("没有找到 skill（扫描 ~/.agents/skills、~/.kiwi/agent/skills 与项目 .agents/skills）"); return }
        var out = "可用 skill（\(arr.count) 个，/skill:<名称> [要求] 调用）："
        for el in arr.prefix(40) {
            let nm = Wire.string(el["name"])
            let desc = TextUtil.clipPreview(Wire.string(el["description"]), max: 60)
            out += "\n\(nm) — \(desc)"
        }
        if arr.count > 40 { out += "\n… 共 \(arr.count) 个" }
        note(out)
    }

    public func send() {
        if handleSlashIfNeeded() { return }
        clearUnread(state.current)
        guard !state.running else { return }
        let raw = state.input.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = state.attachments
        guard !raw.isEmpty || !atts.isEmpty else { return }
        let payload = AttachmentBuilder.build(prompt: raw, attachments: atts)
        state.input = ""
        state.attachments = []
        state.todos = []
        state.backgroundJobs = []
        state.subagents = []
        state.stopRequested = false
        // A new turn appends to the session file: stop any older-history
        // paging so offsets from the end stay valid.
        _ = bumpHistoryGen(state.current)
        let userMsg = UserMessageDisplay.split(payload.display, images: payload.images)
        state.lines.append(Line(kind: .user, marker: "❯", text: userMsg.body, images: userMsg.images))
        state.lines.append(Line(kind: .assistant, marker: " ", text: ""))
        state.newest = state.lines.count - 2
        // Sending always jumps the transcript back to the bottom, even if the
        // user had scrolled up to read older messages.
        state.autoScroll = true
        state.scrollTick &+= 1
        state.running = true
        state.status = .running
        state.toolCounts = ToolCounts()
        state.toolName = ""
        state.thinkingTokens = 0
        state.thinkCJK = 0
        state.thinkOther = 0
        state.speedRate10 = 0
        state.runStartedAt = Date()
        state.activity = "正在发送"
        trace.emit("send", ["session": state.current, "prompt_chars": payload.prompt.count,
                            "images": payload.images.count, "model": state.model,
                            "new_session": state.current.isEmpty])
        if state.current.isEmpty {
            state.pending = .newForSend
            state.queuedPrompt = payload.prompt
            state.queuedImages = payload.images
            pendingNewModel = state.model
            pendingNewThinking = state.thinkingLevel
            creatingProject = defaultProject()
            let nid = client.nextID()
            controlPending = .newForSend
            controlPendingID = nid
            let req = Wire.requestNew(id: nid)
            let box = self
            Task.detached { await box.run(req) }
        } else {
            state.pending = .send
            let sid = state.current
            let c = sessionClient(sid)
            // 0 = unlimited turns (kiwi guards by time budget, like Sweet).
            let req = Wire.requestSend(id: c.nextID(), session: sid, prompt: payload.prompt, maxTurns: 0, model: state.model, images: payload.images, reasoningEffort: state.thinkingLevel)
            let box = self
            Task.detached { await box.runSession(req, session: sid, client: c) }
        }
    }

    /// Sends a message into the run that is currently in flight (插队). The
    /// message is shown immediately; kiwi injects it at the next turn boundary.
    public func steer() {
        if handleSlashIfNeeded() { return }
        clearUnread(state.current)
        guard state.running else { send(); return }
        let raw = state.input.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = state.attachments
        guard !raw.isEmpty || !atts.isEmpty else { return }
        let sid = state.current
        let payload = AttachmentBuilder.build(prompt: raw, attachments: atts)
        state.input = ""
        state.attachments = []
        // Show it above the composer as pending; it enters the transcript only
        // when kiwi injects it (user.steer event), so it never lands in the
        // middle of the answer that is still streaming.
        state.pendingSteers.append(PendingSteer(display: payload.display, prompt: payload.prompt, images: payload.images))
        if sid.isEmpty {
            // New session still being created: send the steer as soon as the
            // session id arrives (see handleNewForSend).
            pendingSteers.append((payload.display, payload.prompt, payload.images))
            return
        }
        let c = sessionClient(sid)
        let req = Wire.requestSteer(id: c.nextID(), session: sid, prompt: payload.prompt, images: payload.images)
        let ok = c.steer(req)
        trace.emit("steer", ["session": sid, "prompt_chars": payload.prompt.count, "ok": ok])
        if !ok {
            // Roll back the pending entry and give the text back to the input.
            if let i = state.pendingSteers.lastIndex(where: { $0.prompt == payload.prompt && $0.display == payload.display }) {
                state.pendingSteers.remove(at: i)
            }
            state.input = raw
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
        trace.emit("new_session", ["project": defaultProject()])
        state.pending = .new
        creatingProject = defaultProject()
        let nid = client.nextID()
        controlPending = .new
        controlPendingID = nid
        let req = Wire.requestNew(id: nid)
        let box = self
        Task.detached { await box.run(req) }
    }

    public func refreshList() {
        let lid = client.nextID()
        controlPending = .list
        controlPendingID = lid
        let req = Wire.requestList(id: lid)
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
        clearUnread(id)
        guard id != state.current else { return }
        trace.emit("session_open", ["session": id, "running": state.running])
        state.current = id
        state.modelMenu = false
        AppStore.cacheSetting("lastSession", id, env: env)
        applyProject(for: id)
        state.autoScroll = true
        if !state.running {
            // An empty session (nothing sent yet) has no history to fetch:
            // show the empty transcript right away instead of a loading beat.
            let emptyRow = state.sessions.first { $0.id == id }?.messages == 0
            if emptyRow, (state.runtimes[id]?.lines.isEmpty ?? true) {
                var rt = state.runtimes[id] ?? SessionRuntime()
                rt.pending = .none
                rt.historyHasMore = false
                rt.historyLoading = false
                rt.autoScroll = true
                rt.scrollTick &+= 1
                state.runtimes[id] = rt
                return
            }
            // Already loaded once in this session: show the in-memory
            // transcript right away. No loading beat and no chunked reveal
            // here — doing that on every switch made the cached transcript
            // re-grow and scroll repeatedly (visible flicker).
            if !(state.runtimes[id]?.lines.isEmpty ?? true) {
                var cached = state.runtimes[id] ?? SessionRuntime()
                cached.pending = .none
                cached.revealCount = Int.max
                cached.autoScroll = true
                cached.scrollTick &+= 1
                state.runtimes[id] = cached
                return
            }
            // Show the centered loading immediately while the history is
            // fetched asynchronously.
            state.pending = .load
            let started = Date()
            // The tail page request goes out on a later turn so switching
            // never blocks the first frame.
            let gen = bumpHistoryGen(id)
            let box = self
            Task { @MainActor in
                await Task.yield()
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard box.state.current == id, box.historyGen[id] == gen else { return }
                await box.loadHistoryTail(id, gen: gen, started: started)
            }
        }
    }

    /// Terminates every per-session kiwi process (used by tests and quit).
    public func shutdownAllSessionClients() {
        for (_, c) in sessionClients { c.shutdown() }
        sessionClients.removeAll()
    }

    public func stop() {
        guard state.running else { return }
        trace.emit("stop", ["session": state.current])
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

    /// Sets the auto-compaction threshold in percent (0 = off).
    public func setAutocompact(_ pct: Int) {
        let v = max(0, min(99, pct))
        state.autocompactPct = v
        let box = self
        Task.detached { _ = await box.controlCall(Wire.requestAutocompactSet(id: 9101, pct: v)) }
    }

    public func openSettings(_ tab: SettingsTab = .general) {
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
        trace.emit("session_idle", ["session": id])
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
        trace.emit("session_archive", ["session": id])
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
    private func markUnread(_ sid: String) {
        guard !sid.isEmpty, !state.unread.contains(sid) else { return }
        state.unread.insert(sid)
        onUnreadChanged?(state.unread.count)
    }

    private func clearUnread(_ sid: String) {
        guard state.unread.remove(sid) != nil else { return }
        onUnreadChanged?(state.unread.count)
    }

    /// Called when the app becomes active: the visible session is now read.
    public func clearUnreadForCurrent() {
        clearUnread(state.current)
    }

    public func restoreSession(_ id: String) {
        guard !state.isRunning(id) else { return }
        trace.emit("session_restore", ["session": id])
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
        trace.emit("session_delete", ["session": id])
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

    /// True while a streaming send should hold its events back: the user has
    /// scrolled up in the session on screen, so each delta's transcript
    /// relayout would fight the scroll. The buffer is flushed on the next tick
    /// after they return to the bottom, and unconditionally when the run ends.
    private func holdsStreamWhileScrolled(session sid: String, kind: Pending) -> Bool {
        kind == .send && state.current == sid && !state.autoScroll
    }

    /// A session run on its own kiwi process, so runs in different sessions
    /// stream in parallel.
    private func runSession(_ request: String, session sid: String, client c: KiwiClient, kind: Pending = .send, attempt: Int = 0) async {
        let buffer = LineBuffer()
        let flusher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 33_000_000)
                guard let self else { return }
                // While the user reads scrolled-up history of the session on
                // screen, keep events in the buffer: applying them relayouts
                // the whole transcript. Everything is flushed as soon as they
                // scroll back to the bottom (next tick) or the run ends.
                if self.holdsStreamWhileScrolled(session: sid, kind: kind) { continue }
                let lines = buffer.drain()
                for raw in lines { self.handleSessionLine(raw, session: sid, kind: kind) }
            }
        }
        // Agent runs can legitimately take hours (one session.send covers the
        // whole turn loop). A wall-clock deadline here used to kill kiwi at 30
        // minutes and surface it as a silent "stopped". Only loads get a
        // deadline; sends wait until a response, EOF or a user stop.
        let deadline: TimeInterval = kind == .send ? 0 : 1800
        let collected = await c.sendStreaming(request, timeout: deadline) { raw in
            buffer.append(raw)
        }
        flusher.cancel()
        for raw in buffer.drain() { handleSessionLine(raw, session: sid, kind: kind) }
        // If the process exited (idle exit / crash) before answering, the
        // request has no final response and the runtime would stay in
        // running/pending forever. Recover instead of leaving a blank session.
        let rid = Wire.parse(request).map { Wire.int($0["id"]) } ?? 0
        var gotFinal = false
        var wasCancelled = false
        var wasTimeout = false
        for raw in collected {
            if raw.contains("\"type\":\"cancelled\"") { wasCancelled = true }
            if raw.contains("\"type\":\"timeout\"") { wasTimeout = true }
            if let obj = Wire.parse(raw), Wire.string(obj["type"]) == "response", Wire.int(obj["id"]) == rid {
                gotFinal = true
            }
        }
        if gotFinal || wasCancelled || wasTimeout { return }
        // Unexpected end (EOF / process gone): leave a trace of what we were
        // waiting for so a later post-mortem can explain the interruption.
        c.trace.emit("run_interrupted", ["session": sid, "kind": kind == .load ? "load" : "send",
                                         "request_id": rid, "lines": collected.count])
        if kind == .load {
            if attempt < 1 {
                let c2 = sessionClient(sid)
                let retry = Wire.requestLoad(id: c2.nextID(), session: sid)
                await runSession(retry, session: sid, client: c2, kind: .load, attempt: attempt + 1)
            } else {
                var rt = state.runtimes[sid] ?? SessionRuntime()
                rt.pending = .none
                EventReducer.pushError(&rt, "加载历史消息失败，请重试")
                state.runtimes[sid] = rt
            }
            return
        }
        var rt = state.runtimes[sid] ?? SessionRuntime()
        rt.running = false
        rt.status = .error
        rt.activity = ""
        rt.runStartedAt = nil
        rt.pending = .none
        rt.stopRequested = false
        EventReducer.pushError(&rt, "连接中断，请重试")
        state.runtimes[sid] = rt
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
        let rid = Wire.int(obj["id"])
        if let expected = controlPendingID, rid != expected {
            // Stale response for a different control request. A session.list
            // result is still safe to apply; anything else is dropped.
            if controlPending != .list, let arr = obj["result"] as? [Any], arr.isEmpty || arr[0] is [String: Any] {
                if ok { state.sessions = mergeLocalSessions(rows: Wire.sessions(fromResponse: obj)) }
            }
            return
        }
        let p = controlPending
        controlPending = .none
        controlPendingID = nil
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
            let lid = client.nextID()
            controlPending = .list
            controlPendingID = lid
            let req = Wire.requestList(id: lid)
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
        if adopt {
            state.current = sid
            AppStore.cacheSetting("lastSession", sid, env: env)
        }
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
        let req = Wire.requestSend(id: c.nextID(), session: sid, prompt: q, maxTurns: 0, model: model, images: imgs, reasoningEffort: pendingNewThinking)
        // Flush steer messages that arrived while the session was being created.
        let queuedSteers = pendingSteers
        pendingSteers.removeAll()
        let box = self
        Task.detached {
            await box.runSession(req, session: sid, client: c)
        }
        for st in queuedSteers {
            let sreq = Wire.requestSteer(id: c.nextID(), session: sid, prompt: st.prompt, images: st.images)
            _ = c.steer(sreq)
        }
    }

    /// Applies one streaming line to a session's runtime (and therefore to the
    /// visible state when that session is the current one).
    private func handleSessionLine(_ raw: String, session sid: String, kind: Pending = .send) {
        guard let obj = Wire.parse(raw) else { return }
        let ty = Wire.string(obj["type"])
        var rt = state.runtimes[sid] ?? SessionRuntime()
        if ty == "timeout" {
            let secs = Wire.int(obj["seconds"])
            let last = Wire.string(obj["last_event"])
            trace.emit("session_timeout", ["session": sid, "seconds": secs, "last_event": last])
            rt.running = false
            rt.status = .error
            rt.activity = ""
            rt.runStartedAt = nil
            rt.pending = .none
            rt.stopRequested = false
            EventReducer.pushError(&rt, "等待超过 \(secs) 秒被中断" + (last.isEmpty ? "" : "（最后事件 \(last)）") + "，已记录日志")
            state.runtimes[sid] = rt
            return
        }
        if ty == "cancelled" {
            trace.emit("session_cancelled", ["session": sid])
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
            if !ok {
                trace.emit("session_error_response", ["session": sid, "kind": kind == .load ? "load" : "send",
                                                      "error": String(Wire.string(obj["error"]).suffix(500))])
            }
            if kind == .load {
                if rt.pending == .load { rt.pending = .none }
                if ok, !rt.running {
                    rt.lines = Wire.messages(fromResponse: obj)
                    rt.newest = -1
                    rt.newAssistantLine = false
                    // Switching sessions can trip the scroll observer into
                    // clearing autoScroll before the history arrives; pin to
                    // the bottom again and ask the transcript to scroll once.
                    rt.autoScroll = true
                    rt.scrollTick &+= 1
                } else if !ok {
                    EventReducer.pushError(&rt, "加载历史消息失败：\(Wire.string(obj["error"]))")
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
            // A steer that was never injected (run errored/cancelled) still
            // belongs in the transcript rather than lingering as pending.
            if !rt.pendingSteers.isEmpty {
                for st in rt.pendingSteers {
                    let parsed = UserMessageDisplay.split(st.display, images: st.images)
                    rt.lines.append(Line(kind: .user, marker: "❯", text: parsed.body, images: parsed.images))
                }
                rt.pendingSteers.removeAll()
            }
            if !ok { EventReducer.pushError(&rt, Wire.string(obj["error"])) }
            state.runtimes[sid] = rt
            if ok {
                let visible = state.current == sid && (NSApp?.isActive ?? true)
                if !visible { markUnread(sid) }
                let reply = rt.lines.last(where: { $0.kind == .assistant })?.text ?? ""
                onRunFinished?(sid, title(for: sid), reply)
                if state.autocompactPct >= 1, state.ctxWindow > 0, rt.ctxTokens > 0 {
                    let pctNow = (rt.ctxTokens * 100 + state.ctxWindow / 2) / state.ctxWindow
                    if pctNow >= state.autocompactPct {
                        let box = self
                        Task { await box.compactSession(sid, instructions: "", auto: true) }
                    }
                }
            }
            let lid = client.nextID()
            controlPending = .list
            controlPendingID = lid
            let req = Wire.requestList(id: lid)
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
            rt.activity = name.isEmpty ? "正在运行工具" : "正在运行 \(name == "subagent" ? "子代理" : name)"
        case "tool.nested.start":
            // kiwi's tool bridge reports each tools.* call inside codemode as it starts.
            let name = rt.nestedTool
            rt.activity = name.isEmpty ? "正在运行工具" : "正在运行 \(name)"
        case "tool.nested.end":
            if rt.nestedRunning > 0, !rt.nestedTool.isEmpty {
                rt.activity = "正在运行 \(rt.nestedTool)"
            } else if rt.toolCounts.running > 0 {
                let name = rt.toolName
                rt.activity = name.isEmpty ? "正在运行工具" : "正在运行 \(name == "subagent" ? "子代理" : name)"
            } else {
                rt.activity = "正在思考下一步"
            }
        case "tool.end":
            if rt.toolCounts.running > 0 {
                let name = rt.toolName
                rt.activity = name.isEmpty ? "正在运行工具" : "正在运行 \(name == "subagent" ? "子代理" : name)"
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
        if ty == "background.start" || ty == "background.update" || ty == "subagent.start" || ty == "subagent.end" {
            startBackgroundReconcile()
        }
    }

    /// Polls background jobs' status files (they are written by the job's
    /// runner, so a completion event is not guaranteed to arrive) and drops
    /// jobs that finished more than `grace` seconds ago. The panel closes
    /// itself once no job is left.
    public func reconcileBackgroundJobs(now: Date = Date(), grace: TimeInterval = 2.0) {
        let snapshot = state.runtimes
        var live: Set<String> = []
        var liveSubs: Set<String> = []
        for (sid, rt) in snapshot where !rt.backgroundJobs.isEmpty || !rt.subagents.isEmpty {
            var r = rt
            var changed = false
            if !rt.backgroundJobs.isEmpty {
                let kept = BackgroundJobReconciler.step(jobs: rt.backgroundJobs, finishedAt: &backgroundFinishedAt, now: now, grace: grace)
                for j in kept { live.insert(j.pid) }
                if kept != rt.backgroundJobs {
                    r.backgroundJobs = kept
                    changed = true
                }
            }
            if !rt.subagents.isEmpty {
                let kept = SubagentReconciler.step(runs: rt.subagents, finishedAt: &subagentFinishedAt, now: now, grace: grace)
                for s in kept { liveSubs.insert(s.id) }
                if kept != rt.subagents {
                    r.subagents = kept
                    changed = true
                }
            }
            if changed { state.runtimes[sid] = r }
        }
        // Forget timestamps of jobs that are gone (session switched/closed).
        backgroundFinishedAt = backgroundFinishedAt.filter { live.contains($0.key) }
        subagentFinishedAt = subagentFinishedAt.filter { liveSubs.contains($0.key) }
    }

    /// Starts the 0.5s reconcile loop when it is not already running.
    private func startBackgroundReconcile() {
        guard backgroundReconcileTask == nil else { return }
        backgroundReconcileTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self else { return }
                self.reconcileBackgroundJobs()
                let hasJobs = self.state.runtimes.values.contains { !$0.backgroundJobs.isEmpty || !$0.subagents.isEmpty }
                if !hasJobs {
                    self.backgroundReconcileTask = nil
                    return
                }
            }
        }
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
        trace.emit("work_error", ["reason": why])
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
                // Drain stdout and stderr concurrently: reading stdout to EOF
                // first deadlocks when git fills the stderr pipe (push progress
                // easily exceeds the 64KB kernel buffer).
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errBox.set(errPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()
                let errData = errBox.value()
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
        if let h = env["CANDY_HOME"], !h.isEmpty { return h + "/sessions" }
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

/// Lock-protected byte buffer filled from one queue and read from another.
final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
    func value() -> Data { lock.lock(); defer { lock.unlock() }; return data }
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
