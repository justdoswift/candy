import XCTest
import Darwin
@testable import CandyKit

/// Extreme-scenario stress coverage: real kiwi + local mock LLM.
final class StressTests: XCTestCase {
    static let mockPy = #"""
import http.server, json, sys, time, threading
PORT = int(sys.argv[1])
lock = threading.Lock()
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a):
        pass
    def sse(self, chunks):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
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
        msgs = body.get("messages", [])
        last_user = ""
        tool_count = 0
        for m in reversed(msgs):
            r = m.get("role")
            if r == "user":
                c = m.get("content", "")
                if isinstance(c, list):
                    c = " ".join(x.get("text", "") for x in c if isinstance(x, dict))
                last_user = str(c)
                break
            if r == "tool":
                tool_count += 1
        if "SLOW" in last_user:
            time.sleep(2.0)
        if "LOOP" in last_user and tool_count < 10:
            code = 'text("step")'
            self.sse([
                {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "call_%d" % tool_count, "type": "function", "function": {"name": "codemode", "arguments": json.dumps({"code": code})}}]}}]},
                {"choices": [{"delta": {}, "finish_reason": "tool_calls"}], "usage": {"prompt_tokens": 50, "completion_tokens": 10, "total_tokens": 60}},
            ])
            return
        if "BIGOUT" in last_user and tool_count == 0:
            code = 'const s = "x".repeat(200000); text(s.length);'
            self.sse([
                {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "call_big", "type": "function", "function": {"name": "codemode", "arguments": json.dumps({"code": code})}}]}}]},
                {"choices": [{"delta": {}, "finish_reason": "tool_calls"}], "usage": {"prompt_tokens": 50, "completion_tokens": 10, "total_tokens": 60}},
            ])
            return
        text = "LOOP_DONE" if "LOOP" in last_user else ("BIG_DONE" if "BIGOUT" in last_user else "你好，这是回答")
        chunks = [{"choices": [{"delta": {"content": text}}]}]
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
        let server: Process
        let store: AppStore
        let env: [String: String]
    }

    @MainActor
    func startHarness() throws -> Harness {
        guard let kiwi = Self.kiwiBinary() else { throw XCTSkip("kiwi binary not found") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let project = dir.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let mockFile = dir.appendingPathComponent("mock.py")
        try Self.mockPy.write(to: mockFile, atomically: true, encoding: .utf8)
        let port = Self.freePort()
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", mockFile.path, String(port)]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try server.run()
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
        XCTAssertTrue(ready)
        let env: [String: String] = [
            "HOME": dir.path,
            "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin:/opt/homebrew/bin",
            "CANDY_HOME": dir.appendingPathComponent("candy").path,
            "KIWI_BASE_URL": "http://127.0.0.1:\(port)/v1",
            "KIWI_API_KEY": "k",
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
        return Harness(dir: dir, project: project, server: server, store: store, env: env)
    }

    @MainActor
    func stopHarness(_ h: Harness) {
        h.store.shutdownAllSessionClients()
        h.store.client.shutdown()
        h.server.terminate()
        try? FileManager.default.removeItem(at: h.dir)
    }

    @MainActor
    func waitUntil(_ timeout: TimeInterval, _ cond: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return cond()
    }

    @MainActor
    func testExtremeLongPromptAndBoundaries() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        for size in [65534, 65535, 65536, 65537, 200_000, 1_000_000] {
            h.store.state.current = ""
            h.store.state.lines = []
            h.store.state.input = String(repeating: "A", count: size)
            h.store.send()
            let done = await waitUntil(20) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("你好，这是回答") } }
            XCTAssertTrue(done, "prompt size \(size) failed; lines=\(h.store.state.lines.suffix(2).map { "\($0.kind):\($0.text.prefix(60))" })")
        }
    }

    @MainActor
    func testManyParallelSessions() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        var ids: [String] = []
        for i in 0..<6 {
            h.store.state.current = ""
            h.store.state.input = "SLOW 会话\(i)"
            h.store.send()
            let started = await waitUntil(10) { h.store.state.running && !h.store.state.current.isEmpty && !ids.contains(h.store.state.current) }
            XCTAssertTrue(started, "session \(i) did not start")
            ids.append(h.store.state.current)
        }
        XCTAssertEqual(Set(ids).count, 6)
        let allDone = await waitUntil(40) { ids.allSatisfy { !h.store.state.isRunning($0) } }
        XCTAssertTrue(allDone, "running: \(ids.filter { h.store.state.isRunning($0) })")
    }

    @MainActor
    func testRapidSteerBurst() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "SLOW 开始"
        h.store.send()
        let running = await waitUntil(8) { h.store.state.running }
        XCTAssertTrue(running)
        for i in 0..<8 {
            h.store.state.input = "插队\(i)"
            h.store.steer()
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        let done = await waitUntil(40) { !h.store.state.running }
        XCTAssertTrue(done, "still running after steer burst")
        let userTexts = h.store.state.lines.filter { $0.kind == .user }.map(\.text)
        for i in 0..<8 {
            XCTAssertTrue(userTexts.contains { $0.contains("插队\(i)") }, "missing 插队\(i); users=\(userTexts)")
        }
    }

    @MainActor
    func testStopStartCycles() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        for i in 0..<5 {
            h.store.state.current = ""
            h.store.state.input = "SLOW 循环\(i)"
            h.store.send()
            let running = await waitUntil(10) { h.store.state.running }
            XCTAssertTrue(running, "cycle \(i) not running")
            try await Task.sleep(nanoseconds: 200_000_000)
            h.store.stop()
            let stopped = await waitUntil(10) { !h.store.state.running }
            XCTAssertTrue(stopped, "cycle \(i) stop failed")
        }
    }

    @MainActor
    func testTenTurnToolLoop() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "LOOP 测试"
        h.store.send()
        let done = await waitUntil(60) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("LOOP_DONE") } }
        XCTAssertTrue(done, "tool loop failed; lines=\(h.store.state.lines.suffix(3).map { "\($0.kind):\($0.text.prefix(60))" })")
    }

    @MainActor
    func testHugeToolOutput() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        h.store.state.current = ""
        h.store.state.input = "BIGOUT 测试"
        h.store.send()
        let done = await waitUntil(60) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && $0.text.contains("BIG_DONE") } }
        XCTAssertTrue(done, "big output failed; lines=\(h.store.state.lines.suffix(3).map { "\($0.kind):\($0.text.prefix(60))" })")
    }

    @MainActor
    func testMalformedRequestsDoNotCrash() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        let c = h.store.client
        let bad: [String] = [
            "{}",
            "not json",
            "{\"id\":99,\"method\":\"no.such.method\"}",
            "{\"id\":98,\"method\":\"session.send\",\"session\":\"../evil\",\"prompt\":\"hi\"}",
            "{\"id\":97,\"method\":\"session.send\",\"session\":\"s-1\",\"prompt\":\"\"}",
            "{\"id\":96,\"method\":\"session.load\",\"session\":\"../evil\"}",
            "{\"id\":95,\"method\":\"session.compact\",\"session\":\"s-1\"}",
            "{\"id\":94,\"method\":\"session.name\",\"session\":\"s-1\",\"name\":\"\"}",
        ]
        for req in bad {
            let lines = await c.send(req, timeout: 10)
            XCTAssertFalse(lines.isEmpty, "no response for \(req)")
        }
        // The process must still answer a ping afterwards.
        let pong = await c.send("{\"id\":100,\"method\":\"ping\"}", timeout: 10)
        XCTAssertTrue(pong.contains { $0.contains("pong") }, "process dead after malformed requests: \(pong)")
    }

    @MainActor
    func testHugeImageAttachmentSkippedGracefully() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        // 9 MB png exceeds kiwi's 8 MB image limit -> should be skipped, prompt still sent.
        let imgPath = h.dir.appendingPathComponent("huge.png").path
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        data.append(Data(repeating: 0, count: 9 * 1024 * 1024))
        try data.write(to: URL(fileURLWithPath: imgPath))
        h.store.state.current = ""
        h.store.addAttachment(path: imgPath)
        h.store.state.input = "大图测试"
        h.store.send()
        let done = await waitUntil(20) { !h.store.state.running && h.store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        XCTAssertTrue(done, "huge image crashed flow; lines=\(h.store.state.lines.suffix(2).map { "\($0.kind):\($0.text.prefix(60))" })")
    }

    @MainActor
    func testRapidSessionSwitching() async throws {
        let h = try startHarness()
        defer { stopHarness(h) }
        await h.store.bootstrap()
        var ids: [String] = []
        for i in 0..<3 {
            h.store.state.current = ""
            h.store.state.input = "SLOW 切换\(i)"
            h.store.send()
            let started = await waitUntil(10) { h.store.state.running && !h.store.state.current.isEmpty && !ids.contains(h.store.state.current) }
            XCTAssertTrue(started)
            ids.append(h.store.state.current)
        }
        for round in 0..<10 {
            h.store.open(ids[round % ids.count])
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        let allDone = await waitUntil(40) { ids.allSatisfy { !h.store.state.isRunning($0) } }
        XCTAssertTrue(allDone)
    }
}
