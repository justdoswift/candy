import XCTest
@testable import CandyKit

final class ProtocolTests: XCTestCase {
    func testEventStreamBuildsTranscriptAndStats() {
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"turn.start\",\"turn\":1,\"depth\":0}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"text.delta\",\"text\":\"Hi \"}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"text.delta\",\"text\":\"there\"}")!)
        XCTAssertEqual(s.lines.count, 1)
        XCTAssertEqual(s.lines[0].kind, .assistant)
        XCTAssertEqual(s.lines[0].text, "Hi there")

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"tool.start\",\"turn\":1,\"id\":\"c1\",\"name\":\"codemode\",\"args\":\"{\\\"code\\\":\\\"await tools.bash({command: echo hi})\\\"}\"}")!)
        // Tools add no transcript rows; only the status label reflects them.
        XCTAssertEqual(s.lines.count, 1)
        XCTAssertEqual(s.toolCounts.running, 1)
        XCTAssertEqual(s.toolName, "codemode")
        XCTAssertTrue(s.newAssistantLine)

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"tool.end\",\"turn\":1,\"id\":\"c1\",\"name\":\"codemode\",\"ok\":true,\"duration_ms\":12,\"output\":\"hi\",\"error\":\"\",\"nested\":[{\"tool\":\"bash\",\"ms\":3,\"ok\":true,\"out_len\":2,\"args\":\"echo hi\"}]}")!)
        XCTAssertEqual(s.lines.count, 1)
        XCTAssertEqual(s.toolCounts.running, 0)
        XCTAssertEqual(s.toolCounts.cmds, 1)
        XCTAssertEqual(s.toolName, "")
        XCTAssertTrue(s.newAssistantLine)

        // Text from the next turn opens a fresh assistant line.
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"text.delta\",\"text\":\"Done\"}")!)
        XCTAssertEqual(s.lines.count, 2)
        XCTAssertEqual(s.lines[1].kind, .assistant)
        XCTAssertEqual(s.lines[1].text, "Done")

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"run.end\",\"turns\":1,\"elapsed_ms\":500,\"prompt_tokens\":10,\"completion_tokens\":5,\"tool_calls\":1,\"error\":\"\"}")!)
        XCTAssertEqual(s.lines.last?.kind, .meta)
        XCTAssertEqual(s.lines.last?.text, "── 1 轮 · 1 秒 · 15 词元 ──")
    }

    func testTurnEndUpdatesContextAndSpeed() {
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"turn.end\",\"turn\":1,\"depth\":0,\"prompt_tokens\":7300,\"completion_tokens\":91,\"duration_ms\":1500,\"ttft_ms\":300}")!)
        XCTAssertEqual(s.ctxTokens, 7391)
        // 91 tokens over the decode window (1500 - 300 = 1200 ms) = 75.8 tok/s -> 758 tenths.
        XCTAssertEqual(s.speedRate10, 758)
        XCTAssertEqual(TextUtil.fmtSpeed(s.speedRate10), "76词元/秒")
    }

    func testUnreadStateHelpers() {
        var s = AppState()
        XCTAssertFalse(s.isUnread("s-1"))
        s.unread = ["s-1"]
        XCTAssertTrue(s.isUnread("s-1"))
        XCTAssertFalse(s.isUnread("s-2"))
    }

    func testProviderLogoMapping() {
        XCTAssertEqual(ProviderLogo.assetName(for: "vercel/deepseek/deepseek-v4.1-flash-1214"), "provider-vercel")
        XCTAssertTrue(ProviderLogo.isTemplate(for: "vercel/deepseek/deepseek-v4.1-flash-1214"))
        XCTAssertEqual(ProviderLogo.assetName(for: "routerplus/deepseek/deepseek-v4.1-flash-1214"), "provider-routerplus")
        XCTAssertEqual(ProviderLogo.assetName(for: "openkodo-cache/deepseek-v4.1-flash-1214"), "provider-openkodo")
        XCTAssertEqual(ProviderLogo.assetName(for: "openkodo/deepseek-v4.1-flash-1214"), "provider-openkodo")
        XCTAssertEqual(ProviderLogo.assetName(for: "fireworks-nexus/accounts/fireworks/routers/x"), "provider-fireworks")
        XCTAssertEqual(ProviderLogo.assetName(for: "workbuddy/deepseek-v4.1-flash"), "provider-workbuddy")
        XCTAssertEqual(ProviderLogo.assetName(for: "mystery/deepseek-v4"), "provider-deepseek")
        XCTAssertNil(ProviderLogo.assetName(for: "mystery/some-model"))
        XCTAssertEqual(ProviderLogo.fallbackLetter(for: "mystery/some-model"), "M")
    }

    func testContextTooltipShowsPercentAndAutocompact() {
        XCTAssertEqual(TextUtil.contextPct(tokens: 25970, window: 1000000), 3)
        XCTAssertEqual(TextUtil.contextPct(tokens: 0, window: 1000000), 0)
        XCTAssertEqual(TextUtil.contextTooltip(tokens: 25970, window: 1000000, autocompactPct: 50), "上下文 3%（25,970 / 1,000,000） · 自动压缩 50% 触发")
        XCTAssertEqual(TextUtil.contextTooltip(tokens: 25970, window: 1000000, autocompactPct: 0), "上下文 3%（25,970 / 1,000,000） · 自动压缩 关闭")
        // Trigger uses the same rounded percentage: 49.6% -> 50% reaches a 50% threshold.
        XCTAssertEqual(TextUtil.contextPct(tokens: 496000, window: 1000000), 50)
    }

    func testSpeedGuardsAndFormatting() {
        // No ttft / zero duration -> unknown.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 50, reasoning: 0, ms: 1000, ttft: 0, think: 0, firstText: 0, flow: 0), 0)
        XCTAssertEqual(EventReducer.measuredSpeed(output: 50, reasoning: 0, ms: 0, ttft: 100, think: 0, firstText: 0, flow: 0), 0)
        // Reasoning then answer: measures answer tokens from first text.
        let r = EventReducer.measuredSpeed(output: 300, reasoning: 200, ms: 5000, ttft: 200, think: 0, firstText: 2500, flow: 0)
        XCTAssertEqual(r, 400) // 100 tokens / 2.5s = 40 tok/s
        XCTAssertEqual(TextUtil.fmtSpeed(400), "40词元/秒")
        // Implausible burst guard.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 20000, reasoning: 0, ms: 1000, ttft: 100, think: 0, firstText: 0, flow: 0), 0)
        // Non-stream (flow only at the tail) guard.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 100, reasoning: 0, ms: 5000, ttft: 200, think: 0, firstText: 0, flow: 500), 0)
        // Fast model after a long prompt prefill: short decode window but flow
        // timing proves progressive streaming, so the speed is measured.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 42, reasoning: 35, ms: 5764, ttft: 5162, think: 0, firstText: 5331, flow: 447), 161)
        XCTAssertEqual(TextUtil.fmtSpeed(1234), "123词元/秒")
        XCTAssertEqual(TextUtil.fmtSpeed(12345), "1.2K词元/秒")
    }

    func testErrorsClassifiedWithNextStep() {
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"error\",\"where\":\"request\",\"message\":\"HTTP 401: unauthorized\"}")!)
        XCTAssertEqual(s.lines.count, 2)
        XCTAssertEqual(s.lines[0].kind, .error)
        XCTAssertEqual(s.lines[1].kind, .hint)
        XCTAssertTrue(s.lines[0].text.hasPrefix("凭据无效："))
        XCTAssertTrue(s.lines[1].text.hasPrefix("检查 KIWI_API_KEY"))
    }

    func testSessionListAndMessagesParse() {
        let rows = Wire.sessions(fromResponse: Wire.parse("{\"type\":\"response\",\"id\":1,\"ok\":true,\"result\":[{\"id\":\"s-1\",\"messages\":3,\"title\":\"修复解析边界\"},{\"id\":\"s-2\",\"messages\":1,\"title\":\"\"}]}")!)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].id, "s-1")
        XCTAssertEqual(rows[0].title, "修复解析边界")
        XCTAssertEqual(rows[0].messages, 3)
        XCTAssertEqual(rows[1].title, "")
        let lines = Wire.messages(fromResponse: Wire.parse("{\"type\":\"response\",\"id\":2,\"ok\":true,\"result\":[{\"role\":\"system\",\"content\":\"sys\"},{\"role\":\"user\",\"content\":\"hello\"},{\"role\":\"assistant\",\"content\":\"hi there\"}]}")!)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].kind, .user)
        XCTAssertEqual(lines[0].marker, "❯")
        XCTAssertEqual(lines[0].text, "hello")
        XCTAssertEqual(lines[1].kind, .assistant)
        XCTAssertEqual(lines[1].text, "hi there")
    }

    func testModelsAndResultParsing() {
        let models = Wire.models(fromResponse: Wire.parse("{\"type\":\"response\",\"result\":{\"current\":\"a/b\",\"models\":[{\"id\":\"a/b\",\"context\":1000000},{\"id\":\"c/d\",\"context\":0}]}}")!)
        XCTAssertEqual(models.count, 2)
        XCTAssertEqual(models[0].id, "a/b")
        XCTAssertEqual(models[0].context, 1000000)
        let obj = Wire.parse("{\"type\":\"response\",\"result\":{\"repo\":\"shadow-demon\",\"cwd\":\"/tmp\"}}")!
        XCTAssertEqual(Wire.resultString(obj, key: "repo"), "shadow-demon")
    }

    func testTextHelpers() {
        XCTAssertEqual(TextUtil.trimSlash("/tmp/kiwi/"), "/tmp/kiwi")
        XCTAssertEqual(TextUtil.trimSlash("/"), "/")
        XCTAssertEqual(TextUtil.pathBase("/tmp/kiwi/"), "kiwi")
        XCTAssertEqual(TextUtil.pathBase("/tmp/kiwi"), "kiwi")
        XCTAssertEqual(TextUtil.shortModel("openkodo/deepseek-v4.1-flash-1214"), "deepseek-v4.1-flash-1214")
        let (m, d) = TextUtil.splitDuration("codemode(bash echo hi)  12ms ✓")
        XCTAssertEqual(m, "codemode(bash echo hi)")
        XCTAssertEqual(d, "12ms ✓")
        let (n, a) = TextUtil.splitCall("codemode(x)")
        XCTAssertEqual(n, "codemode")
        XCTAssertEqual(a, "(x)")
        XCTAssertEqual(TextUtil.fmtThousands(1234567), "1,234,567")
    }

    func testRequestIDsAreUniqueAcrossClients() {
        // Control requests may ride on a reused session process, so ids from
        // different clients must never collide (a duplicate id could let a
        // session.list response complete an in-flight session.load).
        let a = KiwiClient(binary: "/usr/bin/false")
        let b = KiwiClient(binary: "/usr/bin/false")
        var seen = Set<Int>()
        for _ in 0..<20 {
            seen.insert(a.nextID())
            seen.insert(b.nextID())
        }
        XCTAssertEqual(seen.count, 40)
    }

    func testBundledKiwiResolution() {
        XCTAssertEqual(KiwiLocator.bundledPath(executable: "/Applications/Candy.app/Contents/MacOS/Candy"), "/Applications/Candy.app/Contents/Resources/bin/kiwi")
        XCTAssertEqual(KiwiLocator.bundledPath(executable: "/tmp/candy"), "/tmp/kiwi")
        XCTAssertEqual(KiwiLocator.bundledPath(executable: "candy"), "kiwi")
        XCTAssertEqual(KiwiLocator.resolve(env: ["KIWI_BIN": "/custom/kiwi"], executable: "/tmp/x"), "/custom/kiwi")
    }

    func testProjectStoreInTempDir() {
        let dir = NSTemporaryDirectory() + "candy-test-" + UUID().uuidString
        let file = dir + "/projects.txt"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let projects = [ProjectRow(name: "kiwi", path: "/tmp/kiwi"), ProjectRow(name: "Candy", path: "/tmp/Candy")]
        ProjectStore.save(projects, file: file)
        let loaded = ProjectStore.load(file: file)
        XCTAssertEqual(loaded.map(\.path), ["/tmp/kiwi", "/tmp/Candy"])
        XCTAssertEqual(loaded.map(\.name), ["kiwi", "Candy"])
    }

    func testRequestEncodingIsSingleLineJSON() {
        let req = Wire.requestSend(id: 7, session: "s-1", prompt: "hi \"there\"\nline2", maxTurns: 12, model: "m")
        XCTAssertFalse(req.contains("\n"))
        let obj = Wire.parse(req)!
        XCTAssertEqual(obj["id"] as? Int, 7)
        XCTAssertEqual(obj["method"] as? String, "session.send")
        XCTAssertEqual(obj["session"] as? String, "s-1")
        XCTAssertEqual(obj["prompt"] as? String, "hi \"there\"\nline2")
        XCTAssertEqual(obj["max_turns"] as? Int, 12)
        XCTAssertEqual(obj["model"] as? String, "m")
    }

    func testKiwiClientAgainstTempStub() async throws {
        // A tiny fake kiwi that answers session.list and echoes a delta + response.
        let dir = NSTemporaryDirectory() + "candy-stub-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let stub = dir + "/kiwi"
        let script = "#!/bin/sh\nread line\nprintf '{\"type\":\"ready\",\"version\":\"0\"}\n'\nprintf '{\"type\":\"text.delta\",\"text\":\"hello\"}\n'\nprintf '{\"type\":\"response\",\"id\":1,\"ok\":true,\"result\":[{\"id\":\"s-1\",\"messages\":2,\"title\":\"T\"}]}\n'\n"
        try script.write(toFile: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let lines = await client.send(Wire.requestList(id: 1))
        XCTAssertTrue(lines.contains { $0.contains("text.delta") })
        XCTAssertTrue(lines.last?.contains("\"response\"") ?? false)
    }

    func testKiwiStreamingDeliversLinesIncrementally() async throws {
        let dir = NSTemporaryDirectory() + "candy-stream-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let stub = dir + "/kiwi"
        let script = #"""
        #!/usr/bin/python3
        import sys, time
        sys.stdin.readline()
        def w(s):
            sys.stdout.write(s + chr(10)); sys.stdout.flush()
        w('{"type":"ready","version":"0"}')
        w('{"type":"text.delta","text":"a"}')
        time.sleep(0.4)
        w('{"type":"text.delta","text":"b"}')
        w('{"type":"response","id":1,"ok":true,"result":"ok"}')
        """#

        try script.write(toFile: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            private var stamps: [(String, Date)] = []
            func add(_ s: String) { lock.lock(); stamps.append((s, Date())); lock.unlock() }
            func all() -> [(String, Date)] { lock.lock(); defer { lock.unlock() }; return stamps }
        }
        let collector = Collector()
        let start = Date()
        _ = await client.sendStreaming(Wire.requestSend(id: 1, session: "s", prompt: "hi", maxTurns: 1, model: "m")) { raw in
            collector.add(raw)
        }
        let all = collector.all()
        let ready = all.first { $0.0.contains("\"ready\"") }
        let deltas = all.filter { $0.0.contains("text.delta") }
        XCTAssertNotNil(ready)
        XCTAssertEqual(deltas.count, 2)
        guard let readyAt = ready?.1, deltas.count == 2 else { return }
        // First delta follows ready almost immediately; the second only after the 0.4s sleep.
        XCTAssertLessThan(deltas[0].1.timeIntervalSince(readyAt), 0.25)
        XCTAssertGreaterThan(deltas[1].1.timeIntervalSince(deltas[0].1), 0.25)
        _ = start
    }

    func testFinalAnswerDividerAfterToolsAndProgress() {
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"turn.start\",\"turn\":1,\"depth\":0}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"text.delta\",\"text\":\"先看看目录\"}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"tool.start\",\"turn\":1,\"depth\":0,\"id\":\"c1\",\"name\":\"codemode\",\"args\":\"{}\"}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"tool.end\",\"turn\":1,\"depth\":0,\"id\":\"c1\",\"name\":\"codemode\",\"ok\":true,\"duration_ms\":5,\"output\":\"\",\"error\":\"\",\"nested\":[]}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"text.delta\",\"text\":\"结论如下\"}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"run.end\",\"turns\":1,\"elapsed_ms\":500,\"prompt_tokens\":10,\"completion_tokens\":5,\"tool_calls\":1,\"error\":\"\"}")!)
        let assistants = s.lines.filter { $0.kind == .assistant }
        XCTAssertEqual(assistants.count, 2)
        XCTAssertFalse(assistants[0].dividerBefore)
        XCTAssertTrue(assistants[1].dividerBefore)
    }

    func testPlainAnswerHasNoDivider() {
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"turn.start\",\"turn\":1,\"depth\":0}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"text.delta\",\"text\":\"直接回答\"}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"run.end\",\"turns\":1,\"elapsed_ms\":500,\"prompt_tokens\":10,\"completion_tokens\":5,\"tool_calls\":0,\"error\":\"\"}")!)
        let assistants = s.lines.filter { $0.kind == .assistant }
        XCTAssertEqual(assistants.count, 1)
        XCTAssertFalse(assistants[0].dividerBefore)
    }
}
