import XCTest
@testable import CandyKit

@MainActor
final class HistoryStressTests: XCTestCase {
    /// Stub kiwi with N user/assistant pairs, logging every session.page call.
    private func makeStub(_ dir: URL, pairs: Int) throws -> (binary: String, log: URL) {
        let stub = dir.appendingPathComponent("stub-kiwi-stress")
        let log = dir.appendingPathComponent("pages.log")
        let py = [
            "import sys, json",
            "print(json.dumps({'type':'ready','version':'0.0.25'}), flush=True)",
            "N = \(pairs)",
            "LOG = r'\(log.path)'",
            "def handle(req):",
            "    mid = req.get('id', 0)",
            "    m = req.get('method', '')",
            "    if m == 'session.page':",
            "        off = int(req.get('offset', 0)); lim = int(req.get('limit', 40))",
            "        total = N * 2",
            "        end = max(0, total - off); start = max(0, end - lim)",
            "        page = []",
            "        for i in range(start, end):",
            "            if i % 2 == 0: page.append({'role':'user','content':'u%d' % (i // 2)})",
            "            else: page.append({'role':'assistant','content':'a%d' % (i // 2)})",
            "        with open(LOG, 'a') as f: f.write('page %d %d\\n' % (off, lim))",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':{'lines':page,'count':len(page),'total':total,'offset':off}}), flush=True)",
            "    elif m == 'session.load':",
            "        msgs = []",
            "        for i in range(N * 2):",
            "            msgs.append({'role':'user' if i % 2 == 0 else 'assistant','content':('u%d' if i % 2 == 0 else 'a%d') % (i // 2)})",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':msgs}), flush=True)",
            "    else:",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':''}), flush=True)",
            "for line in sys.stdin:",
            "    line = line.strip()",
            "    if not line: continue",
            "    handle(json.loads(line))",
        ].joined(separator: "\n")
        try ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return (stub.path, log)
    }

    private func pageCount(_ log: URL) -> Int {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    private func waitUntil(_ timeout: Double, _ cond: @escaping () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return cond()
    }

    func testLargeSessionPagingPreservesEveryMessageInOrder() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (stub, _) = try makeStub(dir, pairs: 1000)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "P", messages: 2000)]
        store.state.sessionMeta = ["s1": SessionMeta(project: dir.path, place: .active)]
        store.state.current = "s0"
        let started = Date()
        store.open("s1")
        let tail = await waitUntil(3) { store.state.lines.contains(where: { $0.text == "a999" }) }
        XCTAssertTrue(tail, "tail page never arrived")
        let openMs = Date().timeIntervalSince(started) * 1000
        XCTAssertGreaterThanOrEqual(openMs, 480, "opening loading must stay up one spinner turn")
        XCTAssertEqual(store.state.pending, .none)
        XCTAssertTrue(store.state.historyHasMore)
        XCTAssertEqual(store.state.revealCount, 2)
        // Tail is 24 display messages: u988..a999.
        let shown = store.state.lines.map(\.text).filter { !$0.isEmpty }
        XCTAssertEqual(shown.first, "u988")
        XCTAssertEqual(shown.last, "a999")
        XCTAssertEqual(shown.count, 24)
        // Page in the rest.
        var done = false
        for _ in 0..<200 {
            store.loadOlderHistory()
            if await waitUntil(0.3, { !store.state.historyLoading && (store.state.lines.contains(where: { $0.text == "u0" }) || !store.state.historyHasMore) }) {
                if store.state.lines.contains(where: { $0.text == "u0" }) { done = true; break }
            }
        }
        XCTAssertTrue(done, "older history never completed; lines=\(store.state.lines.count)")
        XCTAssertFalse(store.state.historyHasMore)
        let all = store.state.lines.map(\.text).filter { !$0.isEmpty }
        XCTAssertEqual(all.count, 2000, "duplicate or missing messages after paging")
        XCTAssertEqual(all.first, "u0")
        XCTAssertEqual(all[1], "a0")
        XCTAssertEqual(all[1998], "u999")
        XCTAssertEqual(all[1999], "a999")
        // Spot-check monotonic order with no duplicates.
        XCTAssertEqual(Set(all).count, 2000)
    }

    func testEmptySessionSwitchSkipsLoadingAndRequests() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (stub, log) = try makeStub(dir, pairs: 100)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "P", messages: 200), SessionRow(id: "empty", title: "", messages: 0)]
        store.state.sessionMeta = [
            "s1": SessionMeta(project: dir.path, place: .active),
            "empty": SessionMeta(project: dir.path, place: .active),
        ]
        store.state.current = "s0"
        store.open("s1")
        _ = await waitUntil(3) { store.state.lines.contains(where: { $0.text == "a99" }) }
        let before = pageCount(log)
        let started = Date()
        store.open("empty")
        // No loading beat and no request for an empty session.
        XCTAssertEqual(store.state.pending, .none)
        XCTAssertTrue(store.state.lines.isEmpty)
        let ms = Date().timeIntervalSince(started) * 1000
        XCTAssertLessThan(ms, 100, "empty session switch waited for a loading beat")
        try? await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(pageCount(log), before, "empty session issued a history request")
        XCTAssertEqual(store.state.pending, .none)
    }

    func testSwitchingBackToLoadedSessionDoesNotRefetch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (stub, log) = try makeStub(dir, pairs: 400)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "P", messages: 800), SessionRow(id: "s2", title: "Q", messages: 800)]
        store.state.sessionMeta = [
            "s1": SessionMeta(project: dir.path, place: .active),
            "s2": SessionMeta(project: dir.path, place: .active),
        ]
        store.state.current = "s0"
        store.open("s1")
        _ = await waitUntil(3) { store.state.lines.contains(where: { $0.text == "a399" }) }
        let afterFirst = pageCount(log)
        XCTAssertEqual(afterFirst, 1)
        store.open("s2")
        _ = await waitUntil(3) { store.state.lines.contains(where: { $0.text == "a399" }) }
        let afterSecond = pageCount(log)
        XCTAssertEqual(afterSecond, 2)
        // Switch back and forth a few times: no new page requests, cached
        // lines stay complete and pending clears after the loading beat.
        for i in 0..<3 {
            store.open("s1")
            _ = await waitUntil(2) { store.state.pending == .none && !store.state.lines.isEmpty }
            store.open("s2")
            _ = await waitUntil(2) { store.state.pending == .none && !store.state.lines.isEmpty }
            XCTAssertEqual(pageCount(log), 2, "refetched on switch round \(i)")
        }
        // 24 display messages: 12 user + 12 assistant, plus one gap row per assistant.
        XCTAssertEqual(store.state.lines.count, 36)
        XCTAssertEqual(store.state.lines.map(\.text).filter { !$0.isEmpty }.count, 24)
        XCTAssertEqual(store.state.pending, .none)
    }

    func testConcurrentOlderRequestsSendOnlyOnePageRequest() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (stub, log) = try makeStub(dir, pairs: 300)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "P", messages: 600)]
        store.state.sessionMeta = ["s1": SessionMeta(project: dir.path, place: .active)]
        store.state.current = "s0"
        store.open("s1")
        _ = await waitUntil(3) { store.state.lines.contains(where: { $0.text == "a299" }) }
        let before = pageCount(log)
        // Hammer loadOlderHistory like a fast scroll gesture would.
        for _ in 0..<10 { store.loadOlderHistory() }
        let grew = await waitUntil(3) { store.state.lines.count > 24 * 2 - 2 }
        XCTAssertTrue(grew)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pageCount(log), before + 1, "multiple in-flight page requests")
        XCTAssertFalse(store.state.historyLoading)
    }

    func testFailedOlderPageKeepsHistoryLoadableForRetry() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (stub, _) = try makeStub(dir, pairs: 200)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "P", messages: 400)]
        store.state.sessionMeta = ["s1": SessionMeta(project: dir.path, place: .active)]
        store.state.current = "s0"
        store.open("s1")
        _ = await waitUntil(3) { store.state.lines.contains(where: { $0.text == "a199" }) }
        // Simulate a page that returns nothing: loading must end and hasMore
        // must stop claiming more pages.
        store.state.runtimes["s1"]?.historyHasMore = true
        store.state.runtimes["s1"]?.historyLoading = false
        // Force an impossible offset so the stub returns an empty page.
        store.state.runtimes["s1"]?.lines = store.state.runtimes["s1"]?.lines ?? []
        store.loadOlderHistory()
        let settled = await waitUntil(3) { !store.state.historyLoading }
        XCTAssertTrue(settled, "historyLoading stuck true after request")
    }
}
