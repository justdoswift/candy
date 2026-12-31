import Foundation
import AppKit

/// Owns the app state and the kiwi serve subprocess. All blocking work runs off the main thread.
@MainActor
public final class AppStore: ObservableObject {
    @Published public var state: AppState
    public let client: KiwiClient
    public let env: [String: String]
    public let binaryLabel: String

    public init(client: KiwiClient, env: [String: String] = ProcessInfo.processInfo.environment) {
        self.client = client
        self.env = env
        self.state = AppState()
        self.binaryLabel = client.versionLabel
    }

    public func bootstrap() async {
        let r1 = await client.call(Wire.requestList(id: 1))
        let r3 = await client.call(Wire.encode(["id": 3, "method": "workspace"]))
        let r4 = await client.call(Wire.encode(["id": 4, "method": "models"]))
        if let obj = Wire.parse(r1) { state.sessions = Wire.sessions(fromResponse: obj) }
        if let obj = Wire.parse(r3) { state.repo = Wire.resultString(obj, key: "repo") }
        if let obj = Wire.parse(r4) {
            state.models = Wire.models(fromResponse: obj)
            state.model = Wire.resultString(obj, key: "current")
            if let m = state.models.first(where: { $0.id == state.model }) { state.ctxWindow = m.context }
        }
        if let first = state.sessions.first {
            state.current = first.id
            let r2 = await client.call(Wire.requestLoad(id: 2, session: first.id))
            if let obj = Wire.parse(r2) { state.lines = Wire.messages(fromResponse: obj) }
        }
        state.projects = ProjectStore.load(file: TextUtil.projectsFile(env: env))
        state.status = .ready
    }

    public func send() {
        guard !state.running else { return }
        let prompt = state.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        state.input = ""
        state.lines.append(Line(kind: .user, marker: "❯", text: prompt))
        state.lines.append(Line(kind: .assistant, marker: " ", text: ""))
        state.running = true
        state.status = .running
        state.toolRow = -1
        state.speedTPS = 0
        if state.current.isEmpty {
            state.pending = .newForSend
            state.queuedPrompt = prompt
            let req = Wire.requestNew(id: client.nextID())
            let box = self
            Task.detached { await box.run(req) }
        } else {
            state.pending = .send
            let req = Wire.requestSend(id: client.nextID(), session: state.current, prompt: prompt, maxTurns: 12, model: state.model)
            let box = self
            Task.detached { await box.run(req) }
        }
    }

    public func newSession() {
        guard !state.running else { return }
        state.pending = .new
        let req = Wire.requestNew(id: client.nextID())
        let box = self
        Task.detached { await box.run(req) }
    }

    public func refreshList() {
        guard !state.running else { return }
        state.pending = .list
        let req = Wire.requestList(id: client.nextID())
        let box = self
        Task.detached { await box.run(req) }
    }

    public func open(_ id: String) {
        guard !state.running, id != state.current else { return }
        state.current = id
        state.lines = []
        state.newest = -1
        state.pending = .load
        let req = Wire.requestLoad(id: client.nextID(), session: id)
        let box = self
        Task.detached { await box.run(req) }
    }

    public func stop() {
        guard state.running else { return }
        state.status = .stopping
        client.cancel()
    }

    public func selectModel(_ id: String) {
        state.model = id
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
        if !path.isEmpty { state.repo = TextUtil.pathBase(path) }
        client.cwd = path
    }

    public func newSessionInProject(_ path: String) {
        state.activeProject = path
        state.repo = TextUtil.pathBase(path)
        client.cwd = path
        newSession()
    }

    public func closeProject(_ path: String) {
        state.projects.removeAll { $0.path == path }
        if state.hoverProject == path { state.hoverProject = "" }
        if state.activeProject == path { state.activeProject = "" }
        ProjectStore.save(state.projects, file: TextUtil.projectsFile(env: env))
    }

    private func run(_ request: String) async {
        let lines = await client.send(request)
        for raw in lines { handleLine(raw) }
    }

    private func handleLine(_ raw: String) {
        guard let obj = Wire.parse(raw) else { return }
        let ty = Wire.string(obj["type"])
        if ty == "response" {
            let ok = Wire.bool(obj["ok"], fallback: false)
            let p = state.pending
            state.pending = .none
            switch p {
            case .list:
                if ok { state.sessions = Wire.sessions(fromResponse: obj) }
            case .new:
                if ok {
                    let sid = Wire.resultString(obj)
                    if !sid.isEmpty {
                        state.current = sid
                        state.lines = []
                        state.newest = -1
                    }
                }
                state.pending = .list
                let req = Wire.requestList(id: client.nextID())
                let box = self
                Task.detached { await box.run(req) }
            case .newForSend:
                let sid = Wire.resultString(obj)
                if ok && !sid.isEmpty {
                    state.current = sid
                    let q = state.queuedPrompt
                    state.queuedPrompt = ""
                    state.pending = .send
                    state.running = true
                    state.status = .running
                    let req = Wire.requestSend(id: client.nextID(), session: sid, prompt: q, maxTurns: 12, model: state.model)
                    let box = self
                    Task.detached { await box.run(req) }
                } else {
                    state.running = false
                    state.status = .error
                    let emsg = Wire.string(obj["error"])
                    state.lines.append(Line(kind: .error, marker: "!", text: "无法创建会话：\(TextUtil.clipPreview(emsg, max: 120))"))
                }
            case .load:
                if ok { state.lines = Wire.messages(fromResponse: obj); state.newest = -1 }
            case .send:
                state.running = false
                state.status = ok ? .ready : .error
                if !ok { EventReducer.pushError(&state, Wire.string(obj["error"])) }
                state.pending = .list
                let req = Wire.requestList(id: client.nextID())
                let box = self
                Task.detached { await box.run(req) }
            case .none:
                break
            }
            return
        }
        if ty == "ready" { return }
        let n0 = state.lines.count
        EventReducer.applyEvent(&state, obj)
        if state.lines.count > n0 {
            var k = state.lines.count - 1
            while k >= n0 {
                if !state.lines[k].text.isEmpty { state.newest = k; break }
                k -= 1
            }
        }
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
