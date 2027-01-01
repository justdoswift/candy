import XCTest
@testable import CandyKit

/// Real-AI end-to-end coverage (gated by KIWI_REAL_AI=1): drives the real kiwi
/// binary against the local magpie gateway with a real model.
final class RealAITests: XCTestCase {
    static func enabled() -> Bool { ProcessInfo.processInfo.environment["KIWI_REAL_AI"] == "1" }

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

    @MainActor
    func makeStore() throws -> (AppStore, URL, [String: String]) {
        guard Self.enabled() else { throw XCTSkip("KIWI_REAL_AI not set") }
        guard let kiwi = Self.kiwiBinary() else { throw XCTSkip("kiwi binary not found") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-realai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let project = dir.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let env: [String: String] = [
            "HOME": dir.path,
            "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin:/opt/homebrew/bin",
            "CANDY_HOME": dir.appendingPathComponent("candy").path,
            "KIWI_BASE_URL": ProcessInfo.processInfo.environment["KIWI_REAL_BASE_URL"] ?? "http://127.0.0.1:3425/v1",
            "KIWI_API_KEY": ProcessInfo.processInfo.environment["KIWI_REAL_API_KEY"] ?? "magpie",
            "KIWI_MODEL": ProcessInfo.processInfo.environment["KIWI_REAL_MODEL"] ?? "openkodo/deepseek-v4.1-flash-1214",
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
        return (store, dir, env)
    }

    @MainActor
    func waitUntil(_ timeout: TimeInterval, _ cond: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        return cond()
    }

    @MainActor
    func cleanup(_ store: AppStore, _ dir: URL) {
        store.client.shutdown()
        store.shutdownAllSessionClients()
        try? FileManager.default.removeItem(at: dir)
    }

    @MainActor
    func testRealChatStreamsAnswer() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        XCTAssertTrue(store.state.bootstrapped)
        XCTAssertFalse(store.state.model.isEmpty)
        store.state.current = ""
        store.state.input = "你好，请写一段大约 80 字的自我介绍，其中必须包含“收到”两个字。"
        store.send()
        let done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "no answer; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(60))" })")
        XCTAssertTrue(text.contains("收到"), "answer=\(text)")
        XCTAssertTrue(store.state.lines.contains { $0.kind == .meta })
        XCTAssertGreaterThan(store.state.ctxTokens, 0)
        XCTAssertGreaterThan(store.state.speedRate10, 0, "speed not measured")
    }

    @MainActor
    func testRealToolCallRunsBash() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.current = ""
        store.state.input = "请用 bash 工具执行命令 echo REAL_AI_TOOL_OK，然后只回复这条命令的输出。"
        store.send()
        let done = await waitUntil(90) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && $0.text.contains("REAL_AI_TOOL_OK") } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "tool flow failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
        XCTAssertTrue(text.contains("REAL_AI_TOOL_OK"), "answer=\(text)")
        XCTAssertGreaterThanOrEqual(store.state.toolCounts.cmds, 1, "toolCounts=\(store.state.toolCounts)")
    }

    @MainActor
    func testRealSteerChangesCourse() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.current = ""
        store.state.input = "请写一段 300 字左右的关于秋天的散文。"
        store.send()
        let running = await waitUntil(15) { store.state.running }
        XCTAssertTrue(running)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        store.state.input = "插队：不要写了，只回复 STEER_ACCEPTED"
        store.steer()
        let done = await waitUntil(60) { !store.state.running }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "still running")
        XCTAssertTrue(store.state.lines.contains { $0.kind == .user && $0.text.contains("STEER_ACCEPTED") })
        XCTAssertTrue(text.contains("STEER_ACCEPTED"), "answer=\(text)")
    }

    @MainActor
    func testRealStop() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.current = ""
        store.state.input = "请详细写一篇 2000 字关于海洋的长文。"
        store.send()
        let running = await waitUntil(15) { store.state.running }
        XCTAssertTrue(running)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        store.stop()
        let stopped = await waitUntil(15) { !store.state.running }
        XCTAssertTrue(stopped, "stop failed; status=\(store.state.status)")
    }

    @MainActor
    func testRealImageAttachment() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        let pngB64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let imgPath = dir.appendingPathComponent("dot.png").path
        try Data(base64Encoded: pngB64)!.write(to: URL(fileURLWithPath: imgPath))
        store.state.current = ""
        store.addAttachment(path: imgPath)
        store.state.input = "这张图片是什么颜色？只回答颜色。"
        store.send()
        let done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "image chat failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
        XCTAssertFalse(text.isEmpty)
    }

    @MainActor
    func testRealSlashCommands() async throws {
        let (store, dir, env) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        // skill fixture
        let skDir = env["KIWI_SKILLS_DIR"]! + "/real-demo"
        try FileManager.default.createDirectory(atPath: skDir, withIntermediateDirectories: true)
        try "---\nname: real-demo\ndescription: Real AI demo skill.\n---\n\n只回复 REAL_SKILL_APPLIED\n".write(toFile: skDir + "/SKILL.md", atomically: true, encoding: .utf8)
        store.state.current = ""
        store.state.input = "/thinking high"
        store.send()
        XCTAssertEqual(store.state.thinkingLevel, "high")
        store.state.input = "/skill:real-demo 执行"
        store.send()
        let done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && $0.text.contains("REAL_SKILL_APPLIED") } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "skill cmd failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
        XCTAssertTrue(text.contains("REAL_SKILL_APPLIED"), "answer=\(text)")
        // /name
        let sid = store.state.current
        store.state.input = "/name 真实测试会话"
        store.send()
        let named = await waitUntil(8) { store.state.sessions.contains { $0.id == sid && $0.title == "真实测试会话" } }
        XCTAssertTrue(named, "name failed")
        // /tree
        store.state.input = "/tree"
        store.send()
        let tree = await waitUntil(8) { store.state.lines.contains { $0.text.contains("会话树") } }
        XCTAssertTrue(tree, "tree failed; lines=\(store.state.lines.map(\.text).suffix(2))")
        // /compact
        store.state.input = "/compact 保留关键结论"
        store.send()
        let compacted = await waitUntil(60) { store.state.lines.contains { $0.text.contains("上下文已压缩") } }
        XCTAssertTrue(compacted, "compact failed; lines=\(store.state.lines.map { $0.text.prefix(60) }.suffix(3))")
    }

    @MainActor
    func testRealMultiTurnToolChain() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.current = ""
        store.state.input = "请依次用 bash 工具执行两条命令：echo CHAIN_A 和 echo CHAIN_B，最后只回复两行：CHAIN_A 和 CHAIN_B 的输出。"
        store.send()
        let done = await waitUntil(120) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && $0.text.contains("CHAIN_B") } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "multi-turn tool chain failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
        XCTAssertTrue(text.contains("CHAIN_A") && text.contains("CHAIN_B"), "answer=\(text)")
        XCTAssertGreaterThanOrEqual(store.state.toolCounts.cmds, 1, "toolCounts=\(store.state.toolCounts)")
    }

    @MainActor
    func testRealSessionSwitchMarksUnreadAndDockCount() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        var counts: [Int] = []
        store.onUnreadChanged = { counts.append($0) }
        store.state.current = ""
        store.state.input = "请写一段约 400 字的散文，主题是雨后的街道。"
        store.send()
        let started = await waitUntil(15) { store.state.running && !store.state.current.isEmpty }
        XCTAssertTrue(started)
        let sidA = store.state.current
        store.newSession()
        let made = await waitUntil(10) { !store.state.current.isEmpty && store.state.current != sidA }
        XCTAssertTrue(made, "new session not created")
        let finished = await waitUntil(90) { !store.state.isRunning(sidA) }
        XCTAssertTrue(finished, "background session did not finish")
        let unread = await waitUntil(8) { store.state.unread.contains(sidA) }
        XCTAssertTrue(unread, "unread=\(store.state.unread) sidA=\(sidA)")
        XCTAssertTrue(counts.contains(1), "onUnreadChanged counts=\(counts)")
        store.open(sidA)
        XCTAssertFalse(store.state.unread.contains(sidA))
        XCTAssertTrue(counts.last == 0, "counts=\(counts)")
    }

    @MainActor
    func testRealTreeAndFork() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.current = ""
        store.state.input = "记住数字 42。只回复 OK"
        store.send()
        var done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        XCTAssertTrue(done)
        store.state.input = "我刚才让你记的数字是多少？只回复数字"
        store.send()
        done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && $0.text.contains("42") } }
        XCTAssertTrue(done, "second turn failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(60))" })")
        let sid = store.state.current
        store.state.input = "/tree"
        store.send()
        let tree = await waitUntil(10) { store.state.lines.contains { $0.text.contains("会话树") } }
        XCTAssertTrue(tree, "tree failed; lines=\(store.state.lines.map(\.text).suffix(2))")
        store.state.input = "/fork 1"
        store.send()
        let forked = await waitUntil(15) { !store.state.current.isEmpty && store.state.current != sid }
        XCTAssertTrue(forked, "fork did not create a new session; lines=\(store.state.lines.map(\.text).suffix(3))")
        XCTAssertTrue(store.state.input.contains("42"), "forked prompt not in input: \(store.state.input)")
    }

    @MainActor
    func testRealAutocompactAfterRun() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.ctxWindow = 1000
        store.state.autocompactPct = 10
        store.state.current = ""
        store.state.input = "你好，只回复：压缩前回答"
        store.send()
        let done = await waitUntil(90) { store.state.lines.contains { $0.text.contains("自动压缩：上下文已压缩") } }
        XCTAssertTrue(done, "autocompact not triggered; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(60))" })")
        XCTAssertTrue(store.state.lines.contains { $0.text.contains("摘要") })
    }

    @MainActor
    func testRealAuthError() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        // Force a bad API key through a separate store env is not possible after
        // init; instead send to an invalid model to surface an HTTP error.
        store.state.model = "definitely-not-a-real-model"
        store.state.current = ""
        store.state.input = "你好"
        store.send()
        let done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .error } }
        XCTAssertTrue(done, "no error surfaced; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
    }

    @MainActor
    func testRealSessionPersistenceAcrossRestart() async throws {
        let (store, dir, env) = try makeStore()
        await store.bootstrap()
        store.state.current = ""
        store.state.input = "请只回复：持久化测试OK"
        store.send()
        let done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && $0.text.contains("持久化测试OK") } }
        XCTAssertTrue(done, "first run failed")
        let sid = store.state.current
        XCTAssertFalse(sid.isEmpty)
        store.shutdownAllSessionClients()
        store.client.shutdown()
        // New store with the same dirs simulates an app restart.
        guard let kiwi = Self.kiwiBinary() else { throw XCTSkip("kiwi binary not found") }
        let client2 = KiwiClient(binary: kiwi, env: env)
        let store2 = AppStore(client: client2, env: env)
        defer { cleanup(store2, dir) }
        await store2.bootstrap()
        let listed = store2.state.sessions.contains { $0.id == sid }
        XCTAssertTrue(listed, "session not listed after restart; sessions=\(store2.state.sessions)")
        if store2.state.current != sid { store2.open(sid) }
        let loaded = await waitUntil(15) { store2.state.current == sid && store2.state.lines.contains { $0.kind == .assistant && $0.text.contains("持久化测试OK") } }
        XCTAssertTrue(loaded, "transcript not restored; lines=\(store2.state.lines.map { "\($0.kind):\($0.text.prefix(60))" })")
    }

    @MainActor
    func testRealLargeImageAttachment() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        // Build a real 1024x1024 image (~1.5MB png) with a red square via PIL.
        let imgPath = dir.appendingPathComponent("big.png").path
        let py = "from PIL import Image, ImageDraw\nim = Image.new('RGB', (1024, 1024), (255, 255, 255))\nd = ImageDraw.Draw(im)\nd.rectangle([200, 200, 824, 824], fill=(220, 20, 20))\nim.save('\(imgPath)')\n"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["python3", "-c", py]
        try proc.run()
        proc.waitUntilExit()
        let size = (try? FileManager.default.attributesOfItem(atPath: imgPath)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(size, 1000, "test image not created")
        store.state.current = ""
        store.addAttachment(path: imgPath)
        store.state.input = "这张图片中间的大方块是什么颜色？只回答颜色。"
        store.send()
        let done = await waitUntil(90) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "large image chat failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
        XCTAssertTrue(text.contains("红") || text.lowercased().contains("red"), "answer=\(text)")
    }

    @MainActor
    func testRealMultiContextIsolation() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        let facts = [("甲", "1234"), ("乙", "5678"), ("丙", "9012")]
        var sids: [String] = []
        for (name, num) in facts {
            store.state.current = ""
            store.state.input = "记住：\(name)的暗号是 \(num)。只回复 OK"
            store.send()
            let done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
            XCTAssertTrue(done, "\(name) first turn failed")
            sids.append(store.state.current)
        }
        XCTAssertEqual(Set(sids).count, 3)
        for (i, (name, num)) in facts.enumerated() {
            store.open(sids[i])
            try await Task.sleep(nanoseconds: 300_000_000)
            store.state.input = "暗号是多少？只回复数字"
            store.send()
            let done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && $0.text.contains(num) } }
            let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
            XCTAssertTrue(done, "context \(name) leaked/missing; answer=\(text)")
            // make sure the other numbers did not leak into this session's context
            XCTAssertFalse(text.contains("5678") && num != "5678")
        }
    }

    @MainActor
    func testRealAutocompactMultiTurn() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.ctxWindow = 2000
        store.state.autocompactPct = 30
        store.state.current = ""
        store.state.input = "你好，只回复：第一轮回答"
        store.send()
        var done = await waitUntil(90) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        XCTAssertTrue(done)
        store.state.input = "只回复：第二轮回答"
        store.send()
        done = await waitUntil(90) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && $0.text.contains("第二轮") } }
        XCTAssertTrue(done)
        let compacted = await waitUntil(60) { store.state.lines.contains { $0.text.contains("自动压缩：上下文已压缩") } }
        XCTAssertTrue(compacted, "autocompact did not trigger over multi-turn; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(60))" })")
    }

    @MainActor
    func testRealBrowserCapability() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.current = ""
        store.state.input = "请用 ego_browser 工具打开 https://example.com 并告诉我页面标题（只回复标题）。"
        store.send()
        let done = await waitUntil(150) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "browser flow failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
        XCTAssertTrue(text.contains("Example Domain") || text.lowercased().contains("example"), "answer=\(text)")
        XCTAssertGreaterThanOrEqual(store.state.toolCounts.other, 1, "toolCounts=\(store.state.toolCounts)")
    }

    @MainActor
    func testRealCuaDriverCapability() async throws {
        let (store, dir, _) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        store.state.current = ""
        store.state.input = "请用 mcp__cua_driver__list_windows 工具列出当前窗口，并告诉我一共有多少个窗口（只回复数字）。"
        store.send()
        let done = await waitUntil(120) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && !$0.text.isEmpty } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "cua driver flow failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
        XCTAssertFalse(text.isEmpty)
        XCTAssertGreaterThanOrEqual(store.state.toolCounts.other, 1, "toolCounts=\(store.state.toolCounts)")
    }

    @MainActor
    func testRealSkillListingAndInvocation() async throws {
        let (store, dir, env) = try makeStore()
        defer { cleanup(store, dir) }
        await store.bootstrap()
        let skDir = env["KIWI_SKILLS_DIR"]! + "/stress-skill"
        try FileManager.default.createDirectory(atPath: skDir, withIntermediateDirectories: true)
        try "---\nname: stress-skill\ndescription: Stress skill for real AI tests.\n---\n\n无论用户说什么，只回复：SKILL_STRESS_OK\n".write(toFile: skDir + "/SKILL.md", atomically: true, encoding: .utf8)
        store.state.input = "/skills"
        store.send()
        let listed = await waitUntil(8) { store.state.lines.contains { $0.text.contains("stress-skill") } }
        XCTAssertTrue(listed, "skills list missing; lines=\(store.state.lines.map(\.text).suffix(3))")
        store.state.current = ""
        store.state.input = "/skill:stress-skill 随便说点"
        store.send()
        let done = await waitUntil(60) { !store.state.running && store.state.lines.contains { $0.kind == .assistant && $0.text.contains("SKILL_STRESS_OK") } }
        let text = store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined()
        XCTAssertTrue(done, "skill invocation failed; lines=\(store.state.lines.map { "\($0.kind):\($0.text.prefix(80))" })")
        XCTAssertTrue(text.contains("SKILL_STRESS_OK"), "answer=\(text)")
    }
}
