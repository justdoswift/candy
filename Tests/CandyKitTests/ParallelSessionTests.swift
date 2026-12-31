import XCTest
@testable import CandyKit

@MainActor
final class ParallelSessionTests: XCTestCase {
    private func makeStub(_ dir: URL) throws -> String {
        let stub = dir.appendingPathComponent("stub-kiwi")
        let py = [
            "import sys, os, json, time, threading",
            "print(json.dumps({'type':'ready','version':'0.0.9'}), flush=True)",
            "def handle(req):",
            "    mid = req.get('id', 0)",
            "    m = req.get('method', '')",
            "    if m == 'session.send':",
            "        sid = req.get('session', '')",
            "        prompt = req.get('prompt', '')",
            "        print(json.dumps({'type':'turn.start','turn':1,'depth':0}), flush=True)",
            "        for i in range(6):",
            "            time.sleep(0.12)",
            "            print(json.dumps({'type':'text.delta','text': sid + ':' + str(i) + ' '}), flush=True)",
            "        print(json.dumps({'type':'run.end','turns':1,'elapsed_ms':800,'prompt_tokens':10,'completion_tokens':5,'tool_calls':0,'error':''}), flush=True)",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':{'session':sid,'text':'done'}}), flush=True)",
            "    elif m == 'session.load':",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':[]}), flush=True)",
            "    elif m == 'session.list':",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':[{'id':'s1','messages':1,'title':'A'},{'id':'s2','messages':1,'title':'B'}]}), flush=True)",
            "    else:",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':''}), flush=True)",
            "for line in sys.stdin:",
            "    line = line.strip()",
            "    if not line: continue",
            "    handle(json.loads(line))",
        ].joined(separator: "\n")
        try ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return stub.path
    }

    func testTwoSessionsRunInParallelAndSwitchWhileRunning() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-par-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "A", messages: 1), SessionRow(id: "s2", title: "B", messages: 1)]
        store.state.sessionMeta = [
            "s1": SessionMeta(project: dir.path, place: .active),
            "s2": SessionMeta(project: dir.path, place: .active),
        ]
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "hello one"
        store.send()
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertTrue(store.state.isRunning("s1"))
        // Switch while s1 is still streaming.
        store.open("s2")
        XCTAssertEqual(store.state.current, "s2")
        XCTAssertFalse(store.state.running, "s2 has no run of its own yet")
        store.state.input = "hello two"
        store.send()
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertTrue(store.state.isRunning("s1"), "s1 keeps running in background")
        XCTAssertTrue(store.state.isRunning("s2"), "s2 runs concurrently")
        // Wait for both to finish.
        for _ in 0..<60 {
            if !store.state.isRunning("s1") && !store.state.isRunning("s2") { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(store.state.isRunning("s1"))
        XCTAssertFalse(store.state.isRunning("s2"))
        let text1 = store.state.runtimes["s1"]?.lines.filter { $0.kind == .assistant }.map(\.text).joined() ?? ""
        let text2 = store.state.runtimes["s2"]?.lines.filter { $0.kind == .assistant }.map(\.text).joined() ?? ""
        XCTAssertTrue(text1.contains("s1:5"), text1)
        XCTAssertTrue(text2.contains("s2:5"), text2)
        XCTAssertFalse(text1.contains("s2:"), "outputs must not cross sessions")
        XCTAssertFalse(text2.contains("s1:"), "outputs must not cross sessions")
        // Switching back shows s1's transcript.
        store.open("s1")
        XCTAssertEqual(store.state.current, "s1")
        XCTAssertTrue(store.state.lines.contains { $0.kind == .assistant && $0.text.contains("s1:5") })
    }

    func testStoppingOneSessionLeavesTheOtherRunning() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-par2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "A", messages: 1), SessionRow(id: "s2", title: "B", messages: 1)]
        store.state.sessionMeta = [
            "s1": SessionMeta(project: dir.path, place: .active),
            "s2": SessionMeta(project: dir.path, place: .active),
        ]
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "one"
        store.send()
        store.open("s2")
        store.state.input = "two"
        store.send()
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertTrue(store.state.isRunning("s1"))
        XCTAssertTrue(store.state.isRunning("s2"))
        store.stop()
        for _ in 0..<50 {
            if !store.state.isRunning("s2") { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(store.state.isRunning("s2"), "stopped session stops")
        XCTAssertEqual(store.state.status, .stopped)
        for _ in 0..<60 {
            if !store.state.isRunning("s1") { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(store.state.isRunning("s1"))
        let text1 = store.state.runtimes["s1"]?.lines.filter { $0.kind == .assistant }.map(\.text).joined() ?? ""
        XCTAssertTrue(text1.contains("s1:5"), "the other session finished normally: \(text1)")
    }
}
