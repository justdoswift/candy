import XCTest
import Darwin
@testable import CandyKit

/// End-to-end coverage: real kiwi binary driven by AppStore against a local
/// mock OpenAI-compatible streaming server.
final class FullFlowTests: XCTestCase {
    static let mockPy = #"""
import http.server, json, sys, time, threading
PORT = int(sys.argv[1])
LOG = sys.argv[2]
lock = threading.Lock()
def record(body):
    try:
        with lock:
            with open(LOG, "a") as f:
                f.write(json.dumps(body, ensure_ascii=False) + "\n")
    except Exception:
        pass
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a):
        pass
    def sse(self, chunks):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        for c in chunks:
            b = ("data: " + json.dumps(c, ensure_ascii=False) + "\n\n").encode()
            self.wfile.write(b"%x\r\n" % len(b) + b + b"\r\n")
            self.wfile.flush()
        self.wfile.write(b"0\r\n\r\n")
        self.wfile.flush()
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0) or 0)
        raw = self.rfile.read(n)
        try:
            body = json.loads(raw)
        except Exception:
            body = {}
        record(body)
        msgs = body.get("messages", [])
        last_user = ""
        tool_since_user = False
        for m in reversed(msgs):
            r = m.get("role")
            if r == "user":
                c = m.get("content", "")
                if isinstance(c, list):
                    c = " ".join(x.get("text", "") for x in c if isinstance(x, dict))
                last_user = str(c)
                break
            if r == "tool":
                tool_since_user = True
        sys_prompt = ""
        for m in msgs:
            if m.get("role") == "system":
                c = m.get("content", "")
                if isinstance(c, list):
                    c = " ".join(x.get("text", "") for x in c if isinstance(x, dict))
                sys_prompt += str(c)
        if "compacts a coding-agent conversation" in sys_prompt:
            self.sse([
                {"choices": [{"delta": {"content": "SUMMARY: 测试摘要内容"}}]},
                {"choices": [{"delta": {}, "finish_reason": "stop"}], "usage": {"prompt_tokens": 100, "completion_tokens": 5, "total_tokens": 105}},
            ])
            return
        if "ERR401" in last_user:
            payload = b'{"error":{"message":"unauthorized test"}}'
            self.send_response(401)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            self.wfile.flush()
            return
        if "TOOL" in last_user and not tool_since_user:
            code = 'const r = await tools.bash({ command: "echo TOOL_OUT" }); text(r.output);'
            self.sse([
                {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "call_1", "type": "function", "function": {"name": "codemode", "arguments": json.dumps({"code": code})}}]}}]},
                {"choices": [{"delta": {}, "finish_reason": "tool_calls"}], "usage": {"prompt_tokens": 50, "completion_tokens": 20, "total_tokens": 70}},
            ])
            return
        if "CHECK" in last_user:
            if not tool_since_user:
                code = 'const r = await tools.checklist({todos:[{text:"done",status:"completed"},{text:"left",status:"pending"}]}); text("ok");'
                self.sse([
                    {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "call_1", "type": "function", "function": {"name": "codemode", "arguments": json.dumps({"code": code})}}]}}]},
                    {"choices": [{"delta": {}, "finish_reason": "tool_calls"}], "usage": {"prompt_tokens": 50, "completion_tokens": 20, "total_tokens": 70}},
                ])
                return
            if "TRUNC" in last_user:
                self.sse([
                    {"choices": [{"delta": {"content": "partial answer"}}]},
                    {"choices": [{"delta": {}, "finish_reason": "length"}], "usage": {"prompt_tokens": 50, "completion_tokens": 20, "total_tokens": 70}},
                ])
                return
        if "SLOW" in last_user:
            time.sleep(2.0)
            text = "慢回答"
        elif "REASON" in last_user:
            text = "有推理的回答"
        else:
            text = "你好，这是回答"
        chunks = []
        if "REASON" in last_user:
            chunks.append({"choices": [{"delta": {"reasoning_content": "思考中"}}]})
        step = max(1, len(text) // 3)
        for i in range(0, len(text), step):
            chunks.append({"choices": [{"delta": {"content": text[i:i+step]}}]})
        chunks.append({"choices": [{"delta": {}, "finish_reason": "stop"}], "usage": {"prompt_tokens": 60, "completion_tokens": 12, "total_tokens": 72}})
        self.sse(chunks)
http.server.ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
"""#

    static func kiwiBinary() -> String? {
        let candidates = [
            ProcessInfo.processInfo.environment["KIWI_TEST_BIN"],
            "/Users/gepeng/Documents/coolweb/kiwi/build/kiwi",
            NSHomeDirectory() + "/.local/bin/kiwi",
            "/Applications/Candy.app/Contents/Resources/bin/kiwi",
        ].compactMap { $0 }
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) { return c }
        return nil
    }

    static func freePort() -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                _ = Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                _ = getsockname(fd, sa, &len)
            }
        }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    struct Harness {
        let dir: URL
        let project: URL
        let port: Int
        let server: Process
        let requestsLog: String
        let store: AppStore
        let client: KiwiClient
        var env: [String: String]
    }

    @MainActor
    func startHarness() throws -> Harness {
        guard let kiwi = Self.kiwiBinary() else {
            throw XCTSkip("kiwi binary not found")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-flow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let project = dir.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let mockFile = dir.appendingPathComponent("mock_llm.py")
        try Self.mockPy.write(to: mockFile, atomically: true, encoding: .utf8)
        let requestsLog = dir.appendingPathComponent("requests.jsonl").path
        let port = Self.freePort()
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", mockFile.path, String(port), requestsLog]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try server.run()
        // Wait for the port to accept connections.
        let deadline = Date().addingTimeInterval(5)
        var ready = false
        while Date() < deadline {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            addr.sin_port = UInt16(port).bigEndian
            let rc = withUnsafePointer(to: &addr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            close(fd)
            if rc == 0 { ready = true; break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(ready, "mock LLM server did not start")
        let env: [String: String] = [
            "HOME": dir.path,
            "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin:/opt/homebrew/bin",
            "CANDY_HOME": dir.appendingPathComponent("candy").path,
            "KIWI_BASE_URL": "http://127.0.0.1:\(port)/v1",
            "KIWI_API_KEY": "test-key",
            "KIWI_MODEL": "m",
            "KIWI_SESSION_DIR": dir.appendingPathComponent("sessions").path,
            "KIWI_LOG_DIR": dir.appendingPathComponent("logs").path,
            "KIWI_SKILLS_DIR": dir.appendingPathComponent("skills").path,
        ]
        try? FileManager.default.createDirectory(atPath: env["CANDY_HOME"]!, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: env["KIWI_SESSION_DIR"]!, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: env["KIWI_SKILLS_DIR"]!, withIntermediateDirectories: true)
        try (project.path + "\n").write(toFile: env["CANDY_HOME"]! + "/projects.txt", atomically: true, encoding: .utf8)
        let client = KiwiClient(binary: kiwi, env: env)
        let store = AppStore(client: client, env: env)
        return Harness(dir: dir, project: project, port: port, server: server, requestsLog: requestsLog, store: store, client: client, env: env)
    }

    @MainActor
    func stopHarness(_ h: Harness) {
        h.store.client.shutdown()
        h.server.terminate()
        try? FileManager.default.removeItem(at: h.dir)
    }

    @MainActor
    func waitUntil(_ timeout: TimeInterval = 15, _ cond: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return cond()
    }

    func readRequests(_ log: String) -> [[String: Any]] {
        guard let text = try? String(contentsOfFile: log, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
        }
    }

    func messagesText(_ req: [String: Any]) -> String {
        guard let msgs = req["messages"] as? [[String: Any]] else { return "" }
        return msgs.map { m -> String in
            if let c = m["content"] as? String { return "\(m["role"] ?? "")|\(c)" }
            if let c = m["content"] as? [[String: Any]] {
                return "\(m["role"] ?? "")|" + c.map { "\($0["text"] ?? $0["type"] ?? "")" }.joined(separator: " ")
            }
            return "\(m["role"] ?? "")|"
        }.joined(separator: "\n")
    }

    // MARK: - Tests

    @MainActor
    func testBootstrapAndSendStreamsAnswer() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        XCTAssertTrue(h.store.state.bootstrapped)
        XCTAssertEqual(h.store.state.model, "m")
        XCTAssertEqual(h.store.state.models.first?.id, "m")
        XCTAssertEqual(h.store.state.activeProject, h.project.path)
        // Send a message into a fresh session (newForSend path).
        h.store.state.current = ""
        h.store.state.input = "你好"
        h.store.send()
        let done = await waitUntil(10) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("你好，这是回答") } }
        XCTAssertTrue(done, "lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
        let reqs = readRequests(h.requestsLog)
        XCTAssertFalse(reqs.isEmpty, "no request reached mock LLM")
        XCTAssertTrue(messagesText(reqs[0]).contains("你好"))
        XCTAssertEqual(reqs[0]["model"] as? String, "m")
        XCTAssertTrue(h.store.state.lines.contains { $0.kind == .meta && $0.text.contains("1 轮") })
    }

    @MainActor
    func testToolCallFlowShowsToolLinesAndFinalAnswer() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "TOOL please"
        h.store.send()
        let done = await waitUntil(15) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("你好，这是回答") } }
        XCTAssertTrue(done, "lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
        // Candy intentionally adds no transcript rows for tool calls; it keeps
        // the tool tally instead (toolCounts.cmds for the nested bash call).
        XCTAssertEqual(h.store.state.toolCounts.cmds, 1, "tool counts=\(h.store.state.toolCounts)")
        XCTAssertEqual(h.store.state.toolCounts.running, 0)
        XCTAssertEqual(h.store.state.toolName, "")
        let reqs = readRequests(h.requestsLog)
        XCTAssertGreaterThanOrEqual(reqs.count, 2, "tool call should produce a second request")
        XCTAssertTrue(messagesText(reqs[1]).contains("TOOL_OUT"))
    }

    @MainActor
    func testSteerDuringRunIsDelivered() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "SLOW 开始"
        h.store.send()
        let running = await waitUntil(8) { h.store.state.running }
        XCTAssertTrue(running)
        try await Task.sleep(nanoseconds: 400_000_000)
        h.store.state.input = "插队内容"
        h.store.steer()
        // Steering must not clear the running status line above the composer.
        XCTAssertTrue(h.store.state.running)
        XCTAssertFalse(h.store.state.activity.isEmpty, "activity cleared after steer")
        let done = await waitUntil(20) { !h.store.state.running }
        XCTAssertTrue(done, "still running; lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
        let reqs = readRequests(h.requestsLog)
        let sawSteer = reqs.contains { self.messagesText($0).contains("插队内容") }
        XCTAssertTrue(sawSteer, "steered message never reached model; requests=\(reqs.count)")
        XCTAssertTrue(h.store.state.lines.contains { $0.kind == .user && $0.text.contains("插队内容") })
    }

    @MainActor
    func testStopCancelsSlowRun() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "SLOW 停止测试"
        h.store.send()
        let running = await waitUntil(8) { h.store.state.running }
        XCTAssertTrue(running)
        try await Task.sleep(nanoseconds: 300_000_000)
        h.store.stop()
        let stopped = await waitUntil(10) { !h.store.state.running }
        XCTAssertTrue(stopped, "stop did not end run; status=\(h.store.state.status)")
    }

    @MainActor
    func testImageAttachmentReachesModel() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        // 1x1 png
        let pngB64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let png = Data(base64Encoded: pngB64)!
        let imgPath = h.dir.appendingPathComponent("dot.png").path
        try png.write(to: URL(fileURLWithPath: imgPath))
        h.store.state.current = ""
        h.store.addAttachment(path: imgPath)
        h.store.state.input = "看看这张图"
        h.store.send()
        let done = await waitUntil(15) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        XCTAssertTrue(done, "lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
        let reqs = readRequests(h.requestsLog)
        let raw = try JSONSerialization.data(withJSONObject: reqs, options: [.withoutEscapingSlashes])
        let s = String(data: raw, encoding: .utf8) ?? ""
        XCTAssertTrue(s.contains("image_url") && s.contains("data:image/png;base64"), "image not in request")
    }

    @MainActor
    func testLongPromptOver64KB() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        let big = String(repeating: "长", count: 30000) // 90KB UTF-8
        h.store.state.input = big
        h.store.send()
        let done = await waitUntil(15) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("你好，这是回答") } }
        XCTAssertTrue(done, "long prompt failed; lines=\(h.store.state.lines.suffix(3).map { "\($0.kind):\($0.text.prefix(80))" })")
        let reqs = readRequests(h.requestsLog)
        XCTAssertTrue(messagesText(reqs.first ?? [:]).contains("长长长"))
    }

    @MainActor
    func testSlashCommandsEndToEnd() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        // skill fixture
        let skDir = h.env["KIWI_SKILLS_DIR"]! + "/demo"
        try FileManager.default.createDirectory(atPath: skDir, withIntermediateDirectories: true)
        try "---\nname: demo\ndescription: Demo skill.\n---\n\nSKILL_BODY_MARKER\n".write(toFile: skDir + "/SKILL.md", atomically: true, encoding: .utf8)
        h.store.state.current = ""
        h.store.state.input = "/thinking high"
        h.store.send()
        XCTAssertEqual(h.store.state.thinkingLevel, "high")
        h.store.state.input = "你好"
        h.store.send()
        var done = await waitUntil(10) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("你好，这是回答") } }
        XCTAssertTrue(done)
        var reqs = readRequests(h.requestsLog)
        XCTAssertEqual(reqs.first?["reasoning_effort"] as? String, "high")
        let sid = h.store.state.current
        XCTAssertFalse(sid.isEmpty)
        // /name
        h.store.state.input = "/name 我的会话"
        h.store.send()
        let named = await waitUntil(5) { h.store.state.sessions.contains { $0.id == sid && $0.title == "我的会话" } }
        XCTAssertTrue(named, "name not applied; sessions=\(h.store.state.sessions)")
        // /autocompact
        h.store.state.input = "/autocompact 50"
        h.store.send()
        XCTAssertEqual(h.store.state.autocompactPct, 50)
        // /skills
        h.store.state.input = "/skills"
        h.store.send()
        let skills = await waitUntil(5) { h.store.state.lines.contains { $0.text.contains("demo") } }
        XCTAssertTrue(skills, "skills list missing demo; lines=\(h.store.state.lines.map(\.text).suffix(3))")
        // /skill:demo
        h.store.state.input = "/skill:demo 做点事"
        h.store.send()
        done = await waitUntil(10) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("你好，这是回答") } }
        XCTAssertTrue(done)
        reqs = readRequests(h.requestsLog)
        XCTAssertTrue(messagesText(reqs.last ?? [:]).contains("SKILL_BODY_MARKER"), "skill body not sent")
        // /tree lists turns
        h.store.state.input = "/tree"
        h.store.send()
        let tree = await waitUntil(5) { h.store.state.lines.contains { $0.text.contains("会话树") || $0.text.contains("1.") } }
        XCTAssertTrue(tree, "tree list missing; lines=\(h.store.state.lines.map(\.text).suffix(3))")
        // /compact
        h.store.state.input = "/compact 保留重点"
        h.store.send()
        let compacted = await waitUntil(10) { h.store.state.lines.contains { $0.text.contains("上下文已压缩") } }
        XCTAssertTrue(compacted, "compact failed; lines=\(h.store.state.lines.map(\.text).suffix(3))")
    }

    @MainActor
    func testAutocompactTriggersAfterRun() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.ctxWindow = 100
        h.store.state.autocompactPct = 50
        h.store.state.current = ""
        h.store.state.input = "你好"
        h.store.send()
        let done = await waitUntil(15) { h.store.state.lines.contains { $0.text.contains("自动压缩：上下文已压缩") } }
        XCTAssertTrue(done, "autocompact did not trigger; lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
        // The model-facing summary must not be dumped into the transcript.
        XCTAssertFalse(h.store.state.lines.contains { $0.text.contains("摘要：") })
        // Compaction folds the visible transcript into the one-line marker,
        // matching what reopening the session shows.
        XCTAssertEqual(h.store.state.lines.count, 1, "lines=\(h.store.state.lines.map(\.text))")
        XCTAssertFalse(h.store.state.lines.contains { $0.kind == .user && $0.text.contains("你好") })
    }

    @MainActor
    func testError401ShowsError() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "ERR401"
        h.store.send()
        let done = await waitUntil(15) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .error } }
        XCTAssertTrue(done, "lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
        XCTAssertTrue(h.store.state.lines.contains { $0.kind == .error && $0.text.contains("凭据无效") })
    }

    @MainActor
    func testReasoningDeltasBecomeAnswer() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "REASON 想一下"
        h.store.send()
        let done = await waitUntil(10) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("有推理的回答") } }
        XCTAssertTrue(done, "lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
    }

    @MainActor
    func testBackgroundSessionFinishMarksUnread() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "SLOW 后台"
        h.store.send()
        let started = await waitUntil(8) { h.store.state.running && !h.store.state.current.isEmpty }
        XCTAssertTrue(started)
        let sidA = h.store.state.current
        // Create a second session and switch to it.
        h.store.newSession()
        let made = await waitUntil(8) { !h.store.state.current.isEmpty && h.store.state.current != sidA }
        XCTAssertTrue(made, "second session not created")
        let finished = await waitUntil(20) { !h.store.state.isRunning(sidA) && h.store.state.lines.count >= 0 }
        XCTAssertTrue(finished)
        let unread = await waitUntil(5) { h.store.state.unread.contains(sidA) }
        XCTAssertTrue(unread, "unread=\(h.store.state.unread) sidA=\(sidA) cur=\(h.store.state.current)")
        h.store.open(sidA)
        XCTAssertFalse(h.store.state.unread.contains(sidA))
    }

    @MainActor
    func testChecklistPendingItemCompletedOnNormalFinish() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "CHECK 待办收尾"
        h.store.send()
        let done = await waitUntil(20) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("你好，这是回答") } }
        XCTAssertTrue(done, "lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
        XCTAssertEqual(h.store.state.todos.map(\.text), ["done", "left"])
        XCTAssertTrue(h.store.state.todos.allSatisfy { $0.status == "completed" }, "todos=\(h.store.state.todos)")
        let reqs = readRequests(h.requestsLog)
        XCTAssertGreaterThanOrEqual(reqs.count, 2, "tool call should produce a second request")
    }

    @MainActor
    func testChecklistPendingItemKeptOnTruncatedFinish() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "CHECKTRUNC 截断收尾"
        h.store.send()
        let done = await waitUntil(20) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("partial answer") } }
        XCTAssertTrue(done, "lines=\(h.store.state.lines.map { "\($0.kind):\($0.text)" })")
        XCTAssertEqual(h.store.state.todos.map(\.text), ["done", "left"])
        XCTAssertEqual(h.store.state.todos.map(\.status), ["completed", "pending"])
    }
}
