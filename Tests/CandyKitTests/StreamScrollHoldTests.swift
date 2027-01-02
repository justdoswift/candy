import XCTest
@testable import CandyKit

/// While the user reads scrolled-up history (autoScroll off), streaming deltas
/// must be held back instead of relaying out the transcript on every flush;
/// they are applied when the user returns to the bottom or when the run ends.
final class StreamScrollHoldTests: XCTestCase {
    private func makeStub(_ dir: URL, body: String) throws -> String {
        let stub = dir.appendingPathComponent("stub-kiwi")
        try ("#!/usr/bin/env python3\n" + body).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return stub.path
    }

    private func stubBody(secondAt: Double, finishAt: Double) -> String {
        [
            "import sys, json, time, threading",
            "print(json.dumps({'type':'ready','version':'0.0.29'}), flush=True)",
            "lock = threading.Lock()",
            "def emit(o):",
            "    with lock: print(json.dumps(o, ensure_ascii=False), flush=True)",
            "def reader():",
            "    for line in sys.stdin:",
            "        req = json.loads(line)",
            "        mid = req.get('id', 0)",
            "        if req.get('method') == 'session.send':",
            "            def run(mid=mid, sid=req.get('session','')):",
            "                emit({'type':'turn.start','turn':1,'depth':0})",
            "                emit({'type':'text.delta','text':'第一段'})",
            "                time.sleep(\(secondAt))",
            "                emit({'type':'text.delta','text':'第二段'})",
            "                time.sleep(\(finishAt) - \(secondAt))",
            "                emit({'type':'response','id':mid,'ok':True,'result':{'session':sid,'text':'完成'}})",
            "            threading.Thread(target=run, daemon=True).start()",
            "threading.Thread(target=reader, daemon=True).start()",
            "while True: time.sleep(1)",
        ].joined(separator: "\n")
    }

    func testHeldWhileScrolledUpThenFlushedAtBottom() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-hold-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir, body: stubBody(secondAt: 0.8, finishAt: 3.0))
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = await MainActor.run { AppStore(client: client, env: ["CANDY_HOME": dir.path]) }
        await MainActor.run {
            store.state.current = "s1"
            store.state.model = "m"
            store.state.input = "开始"
            store.send()
        }
        for _ in 0..<60 {
            let first = await MainActor.run { store.state.lines.contains { $0.text.contains("第一段") } }
            if first { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        await MainActor.run {
            XCTAssertTrue(store.state.running)
            store.state.autoScroll = false   // user scrolled up to read history
        }
        // The second delta arrives at ~0.8s while scrolled up; it must stay
        // buffered, not update the transcript.
        try await Task.sleep(nanoseconds: 1_200_000_000)
        let heldText = await MainActor.run { store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined() }
        XCTAssertTrue(heldText.contains("第一段"), heldText)
        XCTAssertFalse(heldText.contains("第二段"), "streaming must be held while scrolled up: \(heldText)")
        let stillRunning = await MainActor.run { store.state.running }
        XCTAssertTrue(stillRunning, "run must still be in flight")

        // Back at the bottom: the buffered delta is flushed on the next tick.
        await MainActor.run { store.state.autoScroll = true }
        var flushed = false
        for _ in 0..<20 {
            let t = await MainActor.run { store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined() }
            if t.contains("第二段") { flushed = true; break }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTAssertTrue(flushed, "returning to the bottom must flush held deltas")
        for _ in 0..<100 {
            let done = await MainActor.run { !store.state.running }
            if done { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let finalText = await MainActor.run { store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined() }
        XCTAssertTrue(finalText.contains("第二段"), finalText)
        client.cancel()
    }

    func testHeldDeltasFlushedWhenRunEnds() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-hold-end-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir, body: stubBody(secondAt: 0.4, finishAt: 1.0))
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = await MainActor.run { AppStore(client: client, env: ["CANDY_HOME": dir.path]) }
        await MainActor.run {
            store.state.current = "s1"
            store.state.model = "m"
            store.state.input = "开始"
            store.send()
        }
        for _ in 0..<60 {
            let first = await MainActor.run { store.state.lines.contains { $0.text.contains("第一段") } }
            if first { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        await MainActor.run { store.state.autoScroll = false }
        // Stay scrolled up through the end of the run.
        for _ in 0..<120 {
            let done = await MainActor.run { !store.state.running }
            if done { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let finalText = await MainActor.run { store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined() }
        XCTAssertTrue(finalText.contains("第一段"), finalText)
        XCTAssertTrue(finalText.contains("第二段"), "run end must flush held deltas: \(finalText)")
        client.cancel()
    }
}
