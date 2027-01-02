import XCTest
@testable import CandyKit

@MainActor
final class HistoryPagingTests: XCTestCase {
    /// Stub kiwi that serves 50 user/assistant pairs through session.page.
    private func makeStub(_ dir: URL) throws -> String {
        let stub = dir.appendingPathComponent("stub-kiwi-page")
        let py = [
            "import sys, json",
            "print(json.dumps({'type':'ready','version':'0.0.24'}), flush=True)",
            "MSGS = []",
            "for i in range(50):",
            "    MSGS.append({'role':'user','content':'u%d' % i})",
            "    MSGS.append({'role':'assistant','content':'a%d' % i})",
            "def handle(req):",
            "    mid = req.get('id', 0)",
            "    m = req.get('method', '')",
            "    if m == 'session.page':",
            "        off = int(req.get('offset', 0)); lim = int(req.get('limit', 40))",
            "        total = len(MSGS)",
            "        end = max(0, total - off); start = max(0, end - lim)",
            "        page = MSGS[start:end]",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':{'lines':page,'count':len(page),'total':total,'offset':off}}), flush=True)",
            "    elif m == 'session.load':",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':MSGS}), flush=True)",
            "    elif m == 'session.list':",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':[{'id':'s1','messages':100,'title':'P'}]}), flush=True)",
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

    func testOpenShowsTailFirstThenPagesOlderHistoryIn() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-page-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = try makeStub(dir)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "P", messages: 100)]
        store.state.sessionMeta = ["s1": SessionMeta(project: dir.path, place: .active)]
        store.state.current = "s0"
        store.open("s1")
        // Tail page (last 24 display messages) must appear first, without
        // waiting for the whole history.
        var sawTail = false
        for _ in 0..<40 {
            let texts = store.state.lines.map(\.text)
            if texts.contains("u49") && texts.contains("a49") {
                sawTail = true
                break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(sawTail, "tail page not shown; lines=\(store.state.lines.map(\.text).suffix(5))")
        // Opening only fetches the newest page; older history waits until the
        // user scrolls to the top (the view calls loadOlderHistory()).
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(store.state.lines.map(\.text).filter { !$0.isEmpty }.first, "u38")
        XCTAssertEqual(store.state.revealCount, 2, "fresh page starts chunked for reveal")
        XCTAssertFalse(store.state.lines.contains(where: { $0.text == "u0" }), "older history loaded eagerly")
        XCTAssertTrue(store.state.historyHasMore)
        XCTAssertFalse(store.state.historyLoading)
        // Scrolling to the top asks for older pages one at a time.
        var complete = false
        for _ in 0..<80 {
            store.loadOlderHistory()
            for _ in 0..<10 {
                if store.state.lines.contains(where: { $0.text == "u0" }) && store.state.lines.contains(where: { $0.text == "a0" }) {
                    complete = true
                    break
                }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            if complete { break }
        }
        XCTAssertTrue(complete, "older history never completed; count=\(store.state.lines.count)")
        XCTAssertFalse(store.state.historyHasMore)
        let texts = store.state.lines.map(\.text)
        XCTAssertEqual(texts.first, "u0")
        XCTAssertEqual(texts.last(where: { !$0.isEmpty }), "a49")
        // Order is preserved: u0,a0,u1,a1,...,u49,a49.
        let compact = texts.filter { !$0.isEmpty }
        XCTAssertEqual(compact.count, 100)
        XCTAssertEqual(compact[0], "u0")
        XCTAssertEqual(compact[1], "a0")
        XCTAssertEqual(compact[98], "u49")
        XCTAssertEqual(compact[99], "a49")
        XCTAssertEqual(store.state.pending, .none)
    }

    func testCompactedSessionKeepsArchivedHistoryVisible() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-compact-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stub-kiwi-compact")
        let py = [
            "import sys, json",
            "print(json.dumps({'type':'ready','version':'0.0.29'}), flush=True)",
            "MSGS = []",
            "for i in range(40):",
            "    MSGS.append({'role':'user','content':'old-u%d' % i})",
            "    MSGS.append({'role':'assistant','content':'old-a%d' % i})",
            "MSGS.append({'role':'hint','content':'上下文已压缩'})",
            "MSGS.append({'role':'user','content':'new-u'})",
            "MSGS.append({'role':'assistant','content':'new-a'})",
            "def handle(req):",
            "    mid = req.get('id', 0)",
            "    m = req.get('method', '')",
            "    if m == 'session.page':",
            "        off = int(req.get('offset', 0)); lim = int(req.get('limit', 40))",
            "        total = len(MSGS)",
            "        end = max(0, total - off); start = max(0, end - lim)",
            "        page = MSGS[start:end]",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':{'lines':page,'count':len(page),'total':total,'offset':off}}), flush=True)",
            "    elif m == 'session.list':",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':[{'id':'s1','messages':84,'title':'P'}]}), flush=True)",
            "    else:",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':''}), flush=True)",
            "for line in sys.stdin:",
            "    line = line.strip()",
            "    if not line: continue",
            "    handle(json.loads(line))",
        ].joined(separator: "\n")
        try ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.projects = [ProjectRow(name: "P", path: dir.path)]
        store.state.activeProject = dir.path
        store.state.sessions = [SessionRow(id: "s1", title: "P", messages: 84)]
        store.state.sessionMeta = ["s1": SessionMeta(project: dir.path, place: .active)]
        store.state.current = "s0"
        store.open("s1")
        var sawTail = false
        for _ in 0..<40 {
            let texts = store.state.lines.map(\.text)
            if texts.contains("new-a") { sawTail = true; break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(sawTail, "tail page not shown; lines=\(store.state.lines.map(\.text).suffix(5))")
        // Compaction only shrinks the model context: the archived
        // pre-compaction messages stay in the transcript and page in above.
        for _ in 0..<8 {
            store.loadOlderHistory()
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        let texts = store.state.lines.map(\.text)
        XCTAssertTrue(texts.contains("new-u"))
        XCTAssertTrue(texts.contains("new-a"))
        XCTAssertTrue(texts.contains("old-u0"), "pre-compaction history missing: \(texts.prefix(4))")
        XCTAssertTrue(texts.contains("old-a39"))
        let marker = texts.firstIndex { $0.contains("上下文已压缩") }
        XCTAssertNotNil(marker)
        if let marker {
            XCTAssertTrue(texts[..<marker].contains("old-a39"))
            XCTAssertTrue(texts[(marker + 1)...].contains("new-u"))
        }
        XCTAssertEqual(texts.filter { $0.contains("上下文已压缩") }.count, 1)
        XCTAssertFalse(store.state.historyHasMore)
        client.cancel()
    }
}
