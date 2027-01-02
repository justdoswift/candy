import XCTest
@testable import CandyKit

/// Regression tests for the silent-interruption bug: a 30-minute wall-clock
/// timeout in KiwiClient used to SIGTERM a healthy kiwi mid-run and hand the
/// UI a plain {"type":"cancelled"} line — indistinguishable from a user stop
/// and with nothing written anywhere. Every interruption must now leave a
/// trace on disk and be distinguishable from a user cancel.
final class KiwiInterruptTraceTests: XCTestCase {
    private func makeDir(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeStub(_ dir: URL, _ body: String) throws -> String {
        let stub = dir.appendingPathComponent("stub-kiwi")
        try ("#!/usr/bin/env python3\n" + body).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return stub.path
    }

    private func traceEvents(_ dir: URL, _ name: String) -> [[String: Any]] {
        KiwiTrace.readAll(dir: dir.path + "/logs").filter { ($0["event"] as? String) == name }
    }

    /// A request that hits the deadline must produce an explicit timeout
    /// event, a trace record, and must never look like a user cancel.
    func testTimeoutIsTracedAndNotReportedAsCancel() async throws {
        let dir = try makeDir("timeout")
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir, """
        import sys, time, json
        print(json.dumps({"type":"ready","version":"0.0.9"}), flush=True)
        for line in sys.stdin:
            req = json.loads(line)
            print(json.dumps({"type":"turn.start","turn":1,"depth":0}), flush=True)
            time.sleep(60)
        """)
        let env = ["CANDY_HOME": dir.path, "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]
        let client = KiwiClient(binary: stub, env: env)
        let started = Date()
        let lines = await client.sendStreaming("{\"id\":7,\"method\":\"session.send\"}", timeout: 1.0) { _ in }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        XCTAssertTrue(lines.contains { $0.contains("\"type\":\"timeout\"") }, "lines=\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("\"type\":\"cancelled\"") }, "timeout must not be reported as user cancel: \(lines)")

        let trace = KiwiTrace.readAll(dir: dir.path + "/logs")
        XCTAssertFalse(trace.isEmpty, "trace file must exist and have events")
        XCTAssertEqual(traceEvents(dir, "request_timeout").count, 1, "trace=\(trace)")
        let term = traceEvents(dir, "terminate").first
        XCTAssertEqual(term?["reason"] as? String, "timeout")
        let end = traceEvents(dir, "request_end").first
        XCTAssertEqual(end?["outcome"] as? String, "timeout")
        let to = traceEvents(dir, "request_timeout").first
        XCTAssertEqual(to?["last_event"] as? String, "turn.start")
        XCTAssertNotNil(to?["since_last_event_s"])
        let begin = traceEvents(dir, "request_begin").first
        XCTAssertEqual(begin?["method"] as? String, "session.send")
        XCTAssertEqual(begin?["id"] as? Int, 7)
    }

    /// A long agent run (session.send) must not be killed by a wall-clock
    /// deadline: AppStore passes timeout 0 for sends, so the client waits for
    /// the real response however long it takes.
    @MainActor
    func testLongRunningSendIsNotKilledByDeadline() async throws {
        let dir = try makeDir("longsend")
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir, """
        import sys, time, json
        print(json.dumps({"type":"ready","version":"0.0.9"}), flush=True)
        for line in sys.stdin:
            req = json.loads(line)
            mid = req.get("id", 0)
            if req.get("method") == "session.send":
                print(json.dumps({"type":"turn.start","turn":1,"depth":0}), flush=True)
                time.sleep(1.5)
                print(json.dumps({"type":"text.delta","text":"done"}), flush=True)
                print(json.dumps({"type":"response","id":mid,"ok":True,"result":""}), flush=True)
            else:
                print(json.dumps({"type":"response","id":mid,"ok":True,"result":[]}), flush=True)
        """)
        let env = ["CANDY_HOME": dir.path, "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]
        let client = KiwiClient(binary: stub, env: env)
        let store = AppStore(client: client, env: env)
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "hi"
        store.send()
        for _ in 0..<120 {
            if !store.state.running && store.state.status == .ready { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(store.state.status, .ready, "run must finish normally")
        XCTAssertTrue(store.state.lines.contains { $0.text.contains("done") }, "lines=\(store.state.lines.map(\.text))")
        let begin = traceEvents(dir, "request_begin").first
        XCTAssertEqual(begin?["method"] as? String, "session.send")
        XCTAssertEqual(begin?["timeout_s"] as? Double ?? -1, 0, "sends must have no wall-clock deadline")
        XCTAssertTrue(traceEvents(dir, "request_timeout").isEmpty)
        let end = traceEvents(dir, "request_end").first
        XCTAssertEqual(end?["outcome"] as? String, "response")
    }

    /// A kiwi that dies mid-request (crash / kill) must leave an eof trace with
    /// stderr, and the UI must show an interruption error.
    @MainActor
    func testUnexpectedExitLeavesTraceAndShowsError() async throws {
        let dir = try makeDir("crash")
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir, """
        import sys, json
        print(json.dumps({"type":"ready","version":"0.0.9"}), flush=True)
        for line in sys.stdin:
            req = json.loads(line)
            mid = req.get("id", 0)
            if req.get("method") == "session.send":
                print(json.dumps({"type":"turn.start","turn":1,"depth":0}), flush=True)
                sys.stderr.write("fatal: simulated kiwi crash\\n")
                sys.stderr.flush()
                sys.exit(3)
            else:
                print(json.dumps({"type":"response","id":mid,"ok":True,"result":[]}), flush=True)
        """)
        let env = ["CANDY_HOME": dir.path, "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]
        let client = KiwiClient(binary: stub, env: env)
        let store = AppStore(client: client, env: env)
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "hi"
        store.send()
        for _ in 0..<120 {
            if !store.state.running { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(store.state.running)
        XCTAssertTrue(store.state.lines.contains { $0.kind == .error && $0.text.contains("连接中断") },
                      "lines=\(store.state.lines.map(\.text))")
        let trace = KiwiTrace.readAll(dir: dir.path + "/logs")
        let eof = traceEvents(dir, "eof").first
        XCTAssertNotNil(eof, "eof must be traced: \(trace)")
        XCTAssertGreaterThan(eof?["pending_id"] as? Int ?? -1, 0)
        XCTAssertEqual(eof?["last_event"] as? String, "turn.start")
        let stderr = traceEvents(dir, "kiwi_stderr").map { $0["text"] as? String ?? "" }
        XCTAssertTrue(stderr.contains { $0.contains("simulated kiwi crash") }, "stderr=\(stderr)")
        XCTAssertTrue(traceEvents(dir, "run_interrupted").count >= 1, "trace=\(trace)")
    }

    /// A user stop stays a stop (no error), but is still traced.
    func testUserCancelIsTracedAndStillReportsCancelled() async throws {
        let dir = try makeDir("cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir, """
        import sys, time, json
        print(json.dumps({"type":"ready","version":"0.0.9"}), flush=True)
        for line in sys.stdin:
            print(json.dumps({"type":"turn.start","turn":1,"depth":0}), flush=True)
            time.sleep(60)
        """)
        let env = ["CANDY_HOME": dir.path, "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]
        let client = KiwiClient(binary: stub, env: env)
        let task = Task { await client.sendStreaming("{\"id\":3,\"method\":\"session.send\"}", timeout: 60) { _ in } }
        try await Task.sleep(nanoseconds: 500_000_000)
        client.cancel()
        let lines = await task.value
        XCTAssertTrue(lines.contains { $0.contains("\"type\":\"cancelled\"") }, "lines=\(lines)")
        let end = traceEvents(dir, "request_end").first
        XCTAssertEqual(end?["outcome"] as? String, "cancelled")
        XCTAssertTrue(traceEvents(dir, "cancel_requested").count >= 1)
    }

    /// End-to-end with the REAL kiwi binary and a slow mock LLM gateway:
    /// a long-running session.send must complete normally (no deadline kill)
    /// and leave a full spawn → request_begin → request_end trace.
    @MainActor
    func testRealKiwiLongSendEndToEnd() async throws {
        guard let kiwi = ProcessInfo.processInfo.environment["KIWI_E2E_BIN"], !kiwi.isEmpty,
              let base = ProcessInfo.processInfo.environment["KIWI_E2E_BASE"], !base.isEmpty else {
            throw XCTSkip("set KIWI_E2E_BIN and KIWI_E2E_BASE to run the real-kiwi e2e")
        }
        let dir = try makeDir("real")
        defer { try? FileManager.default.removeItem(at: dir) }
        let sessions = dir.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        var env = ProcessInfo.processInfo.environment
        env["CANDY_HOME"] = dir.path
        env["KIWI_SESSION_DIR"] = sessions.path
        env["KIWI_BASE_URL"] = base
        env["KIWI_MODEL"] = "mock-model"
        env["KIWI_LOG_DIR"] = dir.path + "/kiwi-logs"
        let client = KiwiClient(binary: kiwi, env: env)
        let store = AppStore(client: client, env: env)
        store.state.current = "s-e2e"
        store.state.model = "mock-model"
        store.state.input = "say hi"
        let started = Date()
        store.send()
        for _ in 0..<200 {
            if !store.state.running { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 25, "long send must finish without a deadline kill")
        XCTAssertEqual(store.state.status, .ready, "lines=" + store.state.lines.map(\.text).joined(separator: " | "))
        XCTAssertTrue(store.state.lines.contains { $0.text.contains("from-mock") },
                      "lines=" + store.state.lines.map(\.text).joined(separator: " | "))
        let begin = traceEvents(dir, "request_begin").first
        XCTAssertEqual(begin?["method"] as? String, "session.send")
        XCTAssertEqual(begin?["timeout_s"] as? Double ?? -1, 0)
        XCTAssertTrue(traceEvents(dir, "request_timeout").isEmpty)
        let end = traceEvents(dir, "request_end").first
        XCTAssertEqual(end?["outcome"] as? String, "response")
        let spawn = traceEvents(dir, "spawn").first
        XCTAssertNotNil(spawn?["kiwi_pid"] as? Int)
        XCTAssertTrue(traceEvents(dir, "eof").isEmpty, "kiwi must not be terminated mid-run")
    }
}

