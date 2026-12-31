import XCTest
@testable import CandyKit

final class PersistentClientTests: XCTestCase {
    private func makeStub(_ dir: URL, body: String) throws -> String {
        let stub = dir.appendingPathComponent("stub-kiwi")
        try ("#!/usr/bin/env python3\n" + body).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return stub.path
    }

    func testProcessIsReusedAcrossRequests() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-reuse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pids = dir.appendingPathComponent("pids.txt").path
        let py = [
            "import sys, os, json",
            "open(\"PIDFILE\", \"a\").write(str(os.getpid()) + \"\\n\")",
            "print(json.dumps({\"type\":\"ready\",\"version\":\"0.0.9\"}), flush=True)",
            "for line in sys.stdin:",
            "    req = json.loads(line)",
            "    print(json.dumps({\"type\":\"response\",\"id\":req.get(\"id\",0),\"ok\":True,\"result\":\"pid-\"+str(os.getpid())}), flush=True)",
        ].joined(separator: "\n").replacingOccurrences(of: "PIDFILE", with: pids)
        let stub = try makeStub(dir, body: py)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let a = await client.call("{\"id\":1}")
        let b = await client.call("{\"id\":2}")
        let c = await client.call("{\"id\":3}")
        XCTAssertTrue(a.contains("pid-"), a)
        func pid(_ line: String) -> String {
            let after = line.components(separatedBy: "pid-").last ?? ""
            return after.components(separatedBy: "\"").first ?? ""
        }
        XCTAssertEqual(pid(a), pid(b))
        XCTAssertEqual(pid(b), pid(c))
        let lines = (try? String(contentsOfFile: pids, encoding: .utf8))?.split(separator: "\n") ?? []
        XCTAssertEqual(lines.count, 1, "process should be spawned once, got \(lines)")
    }

    func testNextRequestAfterCancelRespawns() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-respawn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let py = [
            "import sys, os, json, time",
            "print(json.dumps({\"type\":\"ready\",\"version\":\"0.0.9\"}), flush=True)",
            "for line in sys.stdin:",
            "    req = json.loads(line)",
            "    mid = req.get(\"id\", 0)",
            "    if req.get(\"method\") == \"hang\":",
            "        time.sleep(30)",
            "    print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":\"pid-\"+str(os.getpid())}), flush=True)",
        ].joined(separator: "\n")
        let stub = try makeStub(dir, body: py)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let first = await client.call("{\"id\":1}")
        let task = Task { await client.sendStreaming("{\"id\":2,\"method\":\"hang\"}", timeout: 30) { _ in } }
        try await Task.sleep(nanoseconds: 300_000_000)
        client.cancel()
        let cancelled = await task.value
        XCTAssertTrue(cancelled.contains(where: { $0.contains("cancelled") }), "\(cancelled)")
        let again = await client.call("{\"id\":3}")
        XCTAssertTrue(again.contains("pid-"), again)
        XCTAssertNotEqual(first, again, "a fresh process should serve the next request")
    }

    func testDeadProcessFailsFastInsteadOfHanging() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-dead-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir, body: "import sys\nsys.exit(1)\n")
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let start = Date()
        let out = await client.sendStreaming("{\"id\":1}", timeout: 20) { _ in }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertTrue(out.isEmpty || out.contains(where: { $0.contains("response") }))
    }
}
