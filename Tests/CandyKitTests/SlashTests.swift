import XCTest
@testable import CandyKit

final class SlashTests: XCTestCase {
    func testSlashCommandParseAndOptions() {
        XCTAssertNil(SlashCommands.parse("/thi"))
        XCTAssertNil(SlashCommands.parse("hello"))
        let t = SlashCommands.parse("/thinking")
        XCTAssertEqual(t?.cmd, "thinking")
        XCTAssertEqual(t?.arg, "")
        let h = SlashCommands.parse("/thinking high")
        XCTAssertEqual(h?.cmd, "thinking")
        XCTAssertEqual(h?.arg, "high")
        let sk = SlashCommands.parse("/skill:demo do it")
        XCTAssertEqual(sk?.cmd, "skill:demo")
        XCTAssertEqual(sk?.arg, "do it")
        XCTAssertEqual(SlashCommands.parse("/skill:demo")?.cmd, "skill:demo")
        XCTAssertEqual(SlashCommands.parse("/skill:demo")?.arg, "")
        XCTAssertEqual(SlashCommands.parse("/skill:")?.cmd, "skill:")
        XCTAssertEqual(SlashCommands.parse("/help")?.cmd, "help")

        var st = AppState()
        st.input = "/thinking"
        let think = SlashCommands.options(cmd: "thinking", state: st)
        XCTAssertEqual(think.map(\.value), ["none", "low", "medium", "high", "max"])
        st.input = "/thinking hi"
        XCTAssertEqual(SlashCommands.options(cmd: "thinking", state: st).map(\.value), ["high"])
        st.input = "/autocompact 7"
        XCTAssertEqual(SlashCommands.options(cmd: "autocompact", state: st).map(\.value), ["70"])
        st.models = [ModelRow(id: "a/one", context: 1), ModelRow(id: "b/two", context: 2)]
        st.input = "/model "
        XCTAssertEqual(SlashCommands.options(cmd: "model", state: st).map(\.value), ["a/one", "b/two"])
        st.skills = [SkillRow(name: "bosskill", description: "work"), SkillRow(name: "other", description: "x")]
        st.input = "/skill:bo"
        XCTAssertEqual(SlashCommands.options(cmd: "skill:", state: st).map(\.value), ["bosskill"])
        // Manual values not in the dropdown still pass through untouched.
        let picked = SlashCommands.pick(cmd: "thinking", value: "high")
        XCTAssertEqual(picked.text, "/thinking high")
        XCTAssertTrue(picked.execute)
        let sp = SlashCommands.pick(cmd: "skill:", value: "bosskill")
        XCTAssertEqual(sp.text, "/skill:bosskill ")
        XCTAssertFalse(sp.execute)
        let manual = SlashCommands.pick(cmd: "model", value: "custom/not-listed")
        XCTAssertEqual(manual.text, "/model custom/not-listed")
        XCTAssertTrue(manual.execute)
    }

    private func makeStub(_ dir: URL) throws -> String {
        let stub = dir.appendingPathComponent("stub-kiwi")
        let py = [
            "import sys, json",
            "print(json.dumps({\"type\":\"ready\",\"version\":\"0.0.13\"}), flush=True)",
            "for line in sys.stdin:",
            "    req = json.loads(line)",
            "    mid = req.get(\"id\", 0)",
            "    m = req.get(\"method\", \"\")",
            "    if m == \"session.compact\":",
            "        r = {\"summary\": \"SUMMARY_TEXT\", \"before\": 4, \"after\": 2}",
            "    elif m == \"session.name\":",
            "        r = {\"name\": req.get(\"name\", \"\")}",
            "    elif m == \"autocompact.set\":",
            "        r = {\"pct\": req.get(\"pct\", 0)}",
            "    elif m == \"autocompact.get\":",
            "        r = {\"pct\": 0}",
            "    elif m == \"session.turns\":",
            "        r = [{\"n\": 1, \"preview\": \"第一条\"}, {\"n\": 2, \"preview\": \"第二条\"}]",
            "    elif m == \"skills.list\":",
            "        r = [{\"name\": \"demo\", \"description\": \"Demo skill\", \"path\": \"/tmp/SKILL.md\", \"schedule\": \"\", \"disable_model\": False}]",
            "    elif m == \"session.send\":",
            "        print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{\"session\":req.get(\"session\",\"\"),\"text\":\"ok\"}}), flush=True)",
            "        continue",
            "    else:",
            "        r = \"pong\"",
            "    print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":r}, ensure_ascii=False), flush=True)",
        ].joined(separator: "\n")
        try ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return stub.path
    }

    @MainActor
    private func waitUntil(_ timeout: TimeInterval = 5, _ cond: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return cond()
    }

    @MainActor
    func testLocalSlashCommands() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-slash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "/help"
        store.send()
        XCTAssertFalse(store.state.running)
        XCTAssertTrue(store.state.lines.contains { $0.text.contains("/thinking") && $0.text.contains("/compact") })
        XCTAssertEqual(store.state.input, "")
        store.state.input = "/thinking high"
        store.send()
        XCTAssertEqual(store.state.thinkingLevel, "high")
        XCTAssertTrue(store.state.lines.contains { $0.text.contains("思考强度已设为：high") })
        store.state.input = "/thinking bogus"
        store.send()
        XCTAssertEqual(store.state.thinkingLevel, "high")
        store.state.input = "/model test-model"
        store.send()
        XCTAssertEqual(store.state.model, "test-model")
        store.state.input = "/stats"
        store.send()
        XCTAssertTrue(store.state.lines.contains { $0.text.contains("思考强度 high") && $0.text.contains("test-model") })
        store.state.input = "/unknown-cmd"
        store.send()
        XCTAssertTrue(store.state.lines.contains { $0.text.contains("未知命令：/unknown-cmd") })
        store.state.input = "/clear"
        store.send()
        XCTAssertTrue(store.state.lines.isEmpty)
        client.shutdown()
    }

    @MainActor
    func testExistingAbsolutePathIsNotACommand() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-slash-path-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir)
        let img = dir.appendingPathComponent("shot.png")
        try Data([1, 2, 3]).write(to: img)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.input = img.path
        XCTAssertFalse(store.handleSlashIfNeeded())
        XCTAssertEqual(store.state.input, img.path)
        // Unknown commands keep the user's original casing in the error.
        store.state.input = "/Unknown-Cmd"
        XCTAssertTrue(store.handleSlashIfNeeded())
        XCTAssertTrue(store.state.lines.contains { $0.text.contains("未知命令：/Unknown-Cmd") })
        XCTAssertFalse(store.state.lines.contains { $0.text.contains("unknown-cmd") })
        client.shutdown()
    }

    @MainActor
    func testRpcSlashCommands() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-slash2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.current = "s1"
        store.state.model = "m"
        store.state.sessions = [SessionRow(id: "s1", title: "旧标题", messages: 2)]
        store.state.input = "/compact 保留重点"
        store.send()
        let compacted = await waitUntil { store.state.lines.contains { $0.text.contains("上下文已压缩") } }
        XCTAssertTrue(compacted, "\(store.state.lines.map(\.text))")
        // The summary is model-facing context, not transcript content.
        XCTAssertFalse(store.state.lines.contains { $0.text.contains("SUMMARY_TEXT") })
        store.state.input = "/name 我的会话"
        store.send()
        XCTAssertEqual(store.state.sessions.first?.title, "我的会话")
        let named = await waitUntil { store.state.lines.contains { $0.text.contains("会话已重命名为 我的会话") } }
        XCTAssertTrue(named)
        store.state.input = "/autocompact 75"
        store.send()
        XCTAssertEqual(store.state.autocompactPct, 75)
        store.state.input = "/tree"
        store.send()
        let turns = await waitUntil { store.state.lines.contains { $0.text.contains("第一条") && $0.text.contains("第二条") } }
        XCTAssertTrue(turns, "\(store.state.lines.map(\.text))")
        store.state.input = "/skills"
        store.send()
        let skills = await waitUntil { store.state.lines.contains { $0.text.contains("demo") && $0.text.contains("Demo skill") } }
        XCTAssertTrue(skills, "\(store.state.lines.map(\.text))")
        // /skill: passes through to kiwi (expanded server-side)
        store.state.input = "/skill:demo 做事"
        store.send()
        let ran = await waitUntil { store.state.lines.contains { $0.kind == .user && $0.text.contains("/skill:demo") } }
        XCTAssertTrue(ran)
        _ = await waitUntil { !store.state.running }
        client.shutdown()
    }

    @MainActor
    func testBackgroundFinishMarksUnreadAndClearsOnOpen() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-unread-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stub-kiwi")
        let py = [
            "import sys, json, time",
            "print(json.dumps({\"type\":\"ready\",\"version\":\"0.0.14\"}), flush=True)",
            "for line in sys.stdin:",
            "    req = json.loads(line)",
            "    mid = req.get(\"id\", 0)",
            "    m = req.get(\"method\", \"\")",
            "    if m == \"session.send\":",
            "        time.sleep(0.3)",
            "        print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{\"session\":req.get(\"session\",\"\"),\"text\":\"done\"}}), flush=True)",
            "        continue",
            "    if m == \"session.load\":",
            "        print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{\"session\":req.get(\"session\",\"\"),\"messages\":[]}}), flush=True)",
            "        continue",
            "    print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{}}), flush=True)",
        ].joined(separator: "\n")
        try ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.current = "s1"
        store.state.model = "m"
        store.state.sessions = [SessionRow(id: "s1", title: "One", messages: 0), SessionRow(id: "s2", title: "Two", messages: 0)]
        var counts: [Int] = []
        store.onUnreadChanged = { counts.append($0) }
        store.state.input = "hello"
        store.send()
        store.state.current = "s2"
        let marked = await waitUntil(3) { store.state.unread.contains("s1") }
        XCTAssertTrue(marked, "unread=\(store.state.unread) counts=\(counts) running=\(store.state.running)")
        XCTAssertEqual(counts, [1])
        store.open("s1")
        XCTAssertFalse(store.state.unread.contains("s1"))
        XCTAssertEqual(counts, [1, 0])
        client.shutdown()
    }

    @MainActor
    func testAutocompactTriggersAfterRunWhenThresholdReached() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-auto-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stub-kiwi")
        let py = [
            "import sys, json",
            "print(json.dumps({\"type\":\"ready\",\"version\":\"0.0.14\"}), flush=True)",
            "for line in sys.stdin:",
            "    req = json.loads(line)",
            "    mid = req.get(\"id\", 0)",
            "    m = req.get(\"method\", \"\")",
            "    if m == \"session.send\":",
            "        sid = req.get(\"session\", \"\")",
            "        print(json.dumps({\"type\":\"text.delta\",\"text\":\"ok\"}), flush=True)",
            "        print(json.dumps({\"type\":\"turn.end\",\"turn\":1,\"depth\":0,\"prompt_tokens\":600000,\"completion_tokens\":100,\"duration_ms\":500,\"ttft_ms\":100,\"reasoning_tokens\":0,\"first_reason_ms\":0,\"first_text_ms\":0,\"flow_ms\":0}), flush=True)",
            "        print(json.dumps({\"type\":\"run.end\",\"turns\":1,\"elapsed_ms\":500,\"prompt_tokens\":600000,\"completion_tokens\":100,\"tool_calls\":0,\"error\":\"\"}), flush=True)",
            "        print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{\"session\":sid,\"text\":\"ok\"}}), flush=True)",
            "        continue",
            "    if m == \"session.compact\":",
            "        print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{\"summary\":\"SUMMARY_AUTO\",\"before\":4,\"after\":2}}), flush=True)",
            "        continue",
            "    print(json.dumps({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{}}), flush=True)",
        ].joined(separator: "\n")
        try ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.current = "s1"
        store.state.model = "m"
        store.state.sessions = [SessionRow(id: "s1", title: "One", messages: 0)]
        store.state.ctxWindow = 1000000
        store.state.autocompactPct = 50
        store.state.input = "hello"
        store.send()
        let compacted = await waitUntil(3) { store.state.lines.contains { $0.text.contains("自动压缩：上下文已压缩") } }
        XCTAssertTrue(compacted, "lines=\(store.state.lines.map(\.text)) ctx=\(store.state.ctxTokens)")
        XCTAssertFalse(store.state.lines.contains { $0.text.contains("SUMMARY_AUTO") })
        XCTAssertEqual(store.state.ctxTokens, 0)
        // Below threshold must NOT auto compact.
        let store2 = AppStore(client: KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment), env: ["CANDY_HOME": dir.path])
        store2.state.current = "s2"
        store2.state.model = "m"
        store2.state.sessions = [SessionRow(id: "s2", title: "Two", messages: 0)]
        store2.state.ctxWindow = 1000000
        store2.state.autocompactPct = 90
        store2.state.input = "hello"
        store2.send()
        _ = await waitUntil(2) { !store2.state.running }
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(store2.state.lines.contains { $0.text.contains("自动压缩") }, "lines=\(store2.state.lines.map(\.text))")
        client.shutdown()
        store2.client.shutdown()
    }
}