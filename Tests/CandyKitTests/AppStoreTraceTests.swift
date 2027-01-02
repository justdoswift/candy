import XCTest
@testable import CandyKit

/// Covers AppStore action tracing + state transitions that used to be silent:
/// send / stop / open / new session / archive / idle / restore / delete /
/// slash / workError, all asserted through the on-disk trace and the
/// user-visible state.
@MainActor
final class AppStoreTraceTests: XCTestCase {
    private func makeTempEnv() -> (env: [String: String], root: String) {
        let root = NSTemporaryDirectory() + "candy-store-trace-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: root + "/sessions", withIntermediateDirectories: true)
        return (["CANDY_HOME": root + "/home", "HOME": root, "KIWI_SESSION_DIR": root + "/sessions"], root)
    }

    private func trace(_ root: String) -> [[String: Any]] {
        KiwiTrace.readAll(dir: root + "/home/logs")
    }

    private func events(_ root: String, _ name: String) -> [[String: Any]] {
        trace(root).filter { ($0["event"] as? String) == name }
    }

    func testSlashCommandsEmitTraceAndKeepWorking() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "/help"
        store.send()
        store.state.input = "/thinking low"
        store.send()
        XCTAssertEqual(store.state.thinkingLevel, "low")
        store.state.input = "/model test/m1"
        store.send()
        XCTAssertEqual(store.state.model, "test/m1")
        store.state.sessions = [SessionRow(id: "s1", title: "", messages: 0)]
        store.state.input = "/name 新名字"
        store.send()
        XCTAssertEqual(store.state.sessions.first?.title, "新名字")
        store.state.input = "/autocompact 60"
        store.send()
        XCTAssertEqual(store.state.autocompactPct, 60)
        store.state.input = "/clear"
        store.send()
        XCTAssertTrue(store.state.lines.isEmpty)
        let slash = events(root, "slash").compactMap { $0["cmd"] as? String }
        XCTAssertEqual(slash, ["help", "thinking", "model", "name", "autocompact", "clear"])
    }

    func testSlashEdgeInputsDoNotCrash() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.current = "s1"
        for input in ["/", "/ ", "/unknown", "/model", "/thinking", "/thinking bogus", "/autocompact", "/autocompact x",
                      "/autocompact 0", "/autocompact 100", "/resume", "/resume 99", "/resume nope", "/name", "/stats",
                      "/image", "/image /nonexistent/file.png", "/file /nonexistent/file.txt", "/tree 0", "/fork x"] {
            store.state.input = input
            store.send()
        }
        // Nothing above may start a run or clear the app state unexpectedly.
        XCTAssertFalse(store.state.running)
        XCTAssertTrue(store.state.lines.contains { $0.kind == .hint || $0.kind == .error })
    }

    func testNewSessionOpenArchiveRestoreDeleteTraces() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.projects = [ProjectRow(name: "Candy", path: "/tmp/Candy")]
        store.state.activeProject = "/tmp/Candy"
        store.state.sessions = [SessionRow(id: "s1", title: "A", messages: 1),
                                SessionRow(id: "s2", title: "B", messages: 1)]
        store.state.current = "s1"
        store.open("s2")
        XCTAssertEqual(store.state.current, "s2")
        store.putSessionIdle("s2")
        XCTAssertEqual(store.state.place(of: "s2"), .idle)
        store.restoreSession("s2")
        XCTAssertEqual(store.state.place(of: "s2"), .active)
        store.archiveSession("s2")
        XCTAssertEqual(store.state.place(of: "s2"), .archived)
        store.deleteArchivedSession("s2")
        XCTAssertNil(store.state.sessionMeta["s2"])
        XCTAssertFalse(store.state.sessions.contains { $0.id == "s2" })
        store.newSession()
        XCTAssertNotNil(events(root, "new_session").first)
        XCTAssertEqual(events(root, "session_open").first?["session"] as? String, "s2")
        XCTAssertEqual(events(root, "session_idle").first?["session"] as? String, "s2")
        XCTAssertEqual(events(root, "session_restore").first?["session"] as? String, "s2")
        XCTAssertEqual(events(root, "session_archive").first?["session"] as? String, "s2")
        XCTAssertEqual(events(root, "session_delete").first?["session"] as? String, "s2")
    }

    func testWorkErrorEmitsTraceAndShowsHint() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.running = true
        store.workError("kiwi 启动失败")
        XCTAssertFalse(store.state.running)
        XCTAssertEqual(store.state.status, .error)
        XCTAssertTrue(store.state.lines.contains { $0.text == "kiwi 启动失败" })
        XCTAssertTrue(store.state.lines.contains { $0.kind == .hint && $0.text.contains("KIWI_BIN") })
        XCTAssertEqual(events(root, "work_error").first?["reason"] as? String, "kiwi 启动失败")
    }

    func testSendStopEmitsTraceWithStubKiwi() async throws {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let stub = root + "/stub-kiwi"
        let py = [
            "import sys, time, json",
            "print(json.dumps({\"type\":\"ready\",\"version\":\"0.0.9\"}), flush=True)",
            "for line in sys.stdin:",
            "    req = json.loads(line)",
            "    mid = req.get(\"id\", 0)",
            "    if req.get(\"method\") == \"session.send\":",
            "        print(json.dumps({\"type\":\"turn.start\",\"turn\":1,\"depth\":0}), flush=True)",
            "        print(json.dumps({\"type\":\"text.delta\",\"text\":\"hi\"}), flush=True)",
            "        time.sleep(30)",
            "    else:",
            "        print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":[]}), flush=True)",
        ].joined(separator: "\n")
        try ("#!/usr/bin/env python3\n" + py).write(toFile: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub)
        let client = KiwiClient(binary: stub, env: env)
        let store = AppStore(client: client, env: env)
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "hello"
        store.send()
        XCTAssertTrue(store.state.running)
        let sent = events(root, "send").first
        XCTAssertEqual(sent?["session"] as? String, "s1")
        XCTAssertEqual(sent?["prompt_chars"] as? Int, 5)
        XCTAssertEqual(sent?["model"] as? String, "m")
        // Wait for the first delta to arrive, then stop.
        for _ in 0..<100 where !store.state.lines.contains(where: { $0.text.contains("hi") }) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        store.stop()
        XCTAssertEqual(store.state.status, .stopping)
        for _ in 0..<100 where store.state.running {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(store.state.running)
        XCTAssertEqual(events(root, "stop").first?["session"] as? String, "s1")
        XCTAssertTrue(events(root, "cancel_requested").count >= 1)
        XCTAssertTrue(events(root, "session_cancelled").count >= 1)
        client.shutdown()
    }

    func testCheckForUpdatesFailureIsTracedAndReported() async {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        var e = env
        e["CANDY_UPDATE_FEED"] = "http://127.0.0.1:1/nonexistent"
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: e), env: e, appVersion: "0.0.50")
        await store.checkForUpdates(manual: true)
        guard case .failed = store.updateStatus else { return XCTFail("expected failed, got \(store.updateStatus)") }
        let begin = events(root, "update_check").first
        XCTAssertEqual(begin?["manual"] as? Bool, true)
        XCTAssertEqual(begin?["current"] as? String, "0.0.50")
        let end = events(root, "update_check_end").first
        XCTAssertEqual(end?["outcome"] as? String, "failed")
        // A manual failure is reported; a background failure is swallowed.
        let store2 = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: e), env: e, appVersion: "0.0.50")
        await store2.checkForUpdates(manual: false)
        XCTAssertEqual(store2.updateStatus, .idle)
        XCTAssertEqual(events(root, "update_check_end").last?["outcome"] as? String, "failed")
    }

    func testInstallReadyUpdateWithoutReadyDoesNothing() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.installReadyUpdate()
        XCTAssertTrue(events(root, "update_install_begin").isEmpty)
    }
}
