import XCTest
@testable import CandyKit

/// Regression coverage for the deep-audit fixes: overflow traps, remote
/// asset path traversal, update script quoting/safety, cancel-before-start,
/// non-blocking shutdown, git stderr pipe deadlock and bounded file reads.
final class FixRegressionTests: XCTestCase {
    func testSafeAssetNameRejectsTraversal() {
        XCTAssertEqual(UpdateChecker.safeAssetName("Candy-0.0.5.zip"), "Candy-0.0.5.zip")
        XCTAssertEqual(UpdateChecker.safeAssetName("../../evil.zip"), "evil.zip")
        XCTAssertEqual(UpdateChecker.safeAssetName("/etc/passwd"), "passwd")
        XCTAssertNil(UpdateChecker.safeAssetName(".."))
        XCTAssertNil(UpdateChecker.safeAssetName("."))
        XCTAssertEqual(UpdateChecker.safeAssetName(""), "update.zip")
    }

    func testShellSingleQuoteNeutralisesMetacharacters() {
        XCTAssertEqual(UpdateChecker.shellSingleQuote("/tmp/Candy.app"), "'/tmp/Candy.app'")
        XCTAssertEqual(UpdateChecker.shellSingleQuote("a'b"), "'a'\\''b'")
        XCTAssertEqual(UpdateChecker.shellSingleQuote("/tmp/$(rm -rf x)"), "'/tmp/$(rm -rf x)'")
    }

    func testReplacementScriptCopiesBeforeReplacing() {
        let s = UpdateChecker.replacementScript(
            newApp: URL(fileURLWithPath: "/tmp/new/Candy.app"),
            target: URL(fileURLWithPath: "/Applications/Candy.app")
        )
        XCTAssertTrue(s.contains("SRC='/tmp/new/Candy.app'"), s)
        XCTAssertTrue(s.contains("DST='/Applications/Candy.app'"), s)
        // The old bundle must only be moved aside after a successful copy.
        let dittoIdx = s.range(of: "ditto")!.lowerBound
        let moveIdx = s.range(of: "mv \"$DST\" \"$BACKUP\"")!.lowerBound
        XCTAssertLessThan(dittoIdx, moveIdx)
        XCTAssertFalse(s.contains("rm -rf \"/Applications/Candy.app\""))
        XCTAssertTrue(s.contains("if ! /usr/bin/ditto"))
    }

    func testMeasuredSpeedAndContextPctNeverOverflow() {
        let r = EventReducer.measuredSpeed(output: Int.max, reasoning: Int.max, ms: Int.max,
                                           ttft: 1, think: Int.max, firstText: Int.max, flow: Int.max)
        XCTAssertGreaterThanOrEqual(r, 0)
        XCTAssertEqual(TextUtil.contextPct(tokens: Int.max, window: 1000), 4611686018427388)
        XCTAssertEqual(TextUtil.contextPct(tokens: 500, window: 1000), 50)
        XCTAssertEqual(TextUtil.contextPct(tokens: 100, window: 0), 0)
    }

    func testTurnEndAndRunEndWithHugeTokensDoNotTrap() {
        var s = AppState()
        let huge = Int.max
        EventReducer.applyEvent(&s, ["type": "turn.end", "prompt_tokens": huge, "completion_tokens": huge,
                                     "duration_ms": huge, "ttft_ms": huge, "output_tokens": huge])
        EventReducer.applyEvent(&s, ["type": "run.end", "turns": huge, "elapsed_ms": huge,
                                     "prompt_tokens": huge, "completion_tokens": huge])
        XCTAssertGreaterThan(s.ctxTokens, 0)
        XCTAssertTrue(s.lines.contains { $0.kind == .meta })
    }

    func testAttachmentBoundedReadCapsHugeFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-att-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("big.txt")
        let big = String(repeating: "a", count: AttachmentBuilder.maxFileChars * 3)
        try big.write(to: file, atomically: true, encoding: .utf8)
        let a = Attachment(kind: .file, path: file.path, name: "big.txt")
        let payload = AttachmentBuilder.build(prompt: "hi", attachments: [a])
        XCTAssertTrue(payload.prompt.contains("内容过长"))
        XCTAssertLessThan(payload.prompt.count, AttachmentBuilder.maxFileChars + 1000)
    }

    func testCancelBeforeRequestStartsIsHonoured() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-cancelpre-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stub-kiwi")
        let script = "#!/bin/sh\nwhile read line; do echo '{\"type\":\"response\",\"id\":1,\"ok\":true}'; done\n"
        try script.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        var env = ProcessInfo.processInfo.environment
        env["CANDY_HOME"] = dir.path
        let client = KiwiClient(binary: stub.path, env: env)
        client.cancel()
        let lines = await client.send("{\"id\":1,\"method\":\"noop\"}", workdir: dir.path, timeout: 5)
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("cancelled"), "lines=\(lines)")
    }

    func testShutdownReturnsImmediatelyForStuckProcess() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-shut-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stuck-kiwi")
        try "#!/bin/sh\ntrap '' TERM\nexec sleep 30\n".write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        var env = ProcessInfo.processInfo.environment
        env["CANDY_HOME"] = dir.path
        let client = KiwiClient(binary: stub.path, env: env)
        let task = Task { await client.send("{\"id\":1,\"method\":\"noop\"}", workdir: dir.path, timeout: 30) }
        try await Task.sleep(nanoseconds: 400_000_000)
        let started = Date()
        client.shutdown()
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 0.5, "shutdown must not block the caller")
        client.cancel()
        _ = await task.value
    }

    func testGitPublishDoesNotDeadlockOnLargeStderr() async throws {
        let root = NSTemporaryDirectory() + "candy-git-stderr-" + UUID().uuidString
        let work = root + "/work"
        try FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        func git(_ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = args
            p.currentDirectoryURL = URL(fileURLWithPath: work)
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
        }
        try git(["init", "-b", "main"])
        try git(["config", "user.email", "test@example.com"])
        try git(["config", "user.name", "Test"])
        try "hello\n".write(toFile: work + "/a.txt", atomically: true, encoding: .utf8)
        try git(["add", "-A"])
        try git(["commit", "-m", "init"])
        // pre-commit prints far more than the 64KB pipe buffer to stderr and
        // fails: reading stdout before stderr used to deadlock here forever.
        let hook = work + "/.git/hooks/pre-commit"
        let script = "#!/bin/sh\ni=0\nwhile [ $i -lt 4000 ]; do printf 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\n' >&2; i=$((i+1)); done\nexit 1\n"
        try script.write(toFile: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook)
        try "world\n".write(toFile: work + "/a.txt", atomically: true, encoding: .utf8)
        let res = await withTimeout(seconds: 15) { await GitPublisher.publish(cwd: work) }
        XCTAssertNotNil(res, "publish deadlocked on large stderr")
        XCTAssertFalse(res?.ok ?? true)
    }

    private func withTimeout<T: Sendable>(seconds: TimeInterval, _ body: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await body() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}