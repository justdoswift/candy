import XCTest
@testable import CandyKit

final class StopTests: XCTestCase {
    func testCancelEndsStuckProcessWithCancelledLine() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("slow-kiwi")
        // Ignores SIGTERM so only the escalation kill can stop it.
        try "#!/bin/sh\ntrap '' TERM\nexec sleep 30\n".write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let task = Task { await client.sendStreaming("{\"id\":1}", timeout: 60) { _ in } }
        try await Task.sleep(nanoseconds: 300_000_000)
        let started = Date()
        client.cancel()
        let lines = await task.value
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertTrue(lines.contains { $0.contains("cancelled") }, "lines=\(lines)")
        XCTAssertLessThan(elapsed, 6.0)
    }

    @MainActor
    func testStopResetsRunningStateEndToEnd() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stop2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stub-kiwi")
        let script = """
        #!/usr/bin/env python3
        import sys, time, signal, json
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        print(json.dumps({"type":"ready","version":"0.0.8"}), flush=True)
        for line in sys.stdin:
            req = json.loads(line)
            mid = req.get("id", 0)
            if req.get("method") == "session.send":
                print(json.dumps({"type":"turn.start","turn":1,"depth":0}), flush=True)
                print(json.dumps({"type":"tool.start","turn":1,"depth":0,"id":"c1","name":"codemode","args":"{}"}), flush=True)
                time.sleep(60)
                print(json.dumps({"type":"response","id":mid,"ok":True,"result":{}}), flush=True)
            else:
                print(json.dumps({"type":"response","id":mid,"ok":True,"result":[]}), flush=True)
        """
        try script.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "hi"
        store.send()
        for _ in 0..<100 {
            if store.state.running && store.state.activity == "正在运行 codemode" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(store.state.running)
        XCTAssertEqual(store.state.activity, "正在运行 codemode")
        store.stop()
        for _ in 0..<140 {
            if !store.state.running { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(store.state.running, "status=\(store.state.status) activity=\(store.state.activity)")
        XCTAssertEqual(store.state.status, .stopped)
        XCTAssertFalse(store.state.lines.contains { $0.text == "已停止" })
    }
}
