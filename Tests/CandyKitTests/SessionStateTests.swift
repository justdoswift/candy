import XCTest
@testable import CandyKit

@MainActor
final class SessionStateTests: XCTestCase {
    private func makeTempEnv() -> (env: [String: String], root: String) {
        let root = NSTemporaryDirectory() + "candy-state-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: root + "/sessions", withIntermediateDirectories: true)
        return (["CANDY_HOME": root + "/home", "HOME": root, "KIWI_SESSION_DIR": root + "/sessions"], root)
    }

    func testMetaStoreRoundTrip() {
        let root = NSTemporaryDirectory() + "candy-meta-" + UUID().uuidString
        let file = root + "/sessions.json"
        defer { try? FileManager.default.removeItem(atPath: root) }
        let meta: [String: SessionMeta] = [
            "s-1": SessionMeta(project: "/tmp/Candy", place: .active),
            "s-2": SessionMeta(project: "/tmp/Candy", place: .idle),
            "s-3": SessionMeta(project: nil, place: .archived),
        ]
        SessionMetaStore.save(meta, file: file)
        let loaded = SessionMetaStore.load(file: file)
        XCTAssertEqual(loaded, meta)
    }

    func testGroupingExpandedCollapsedAndPlaces() {
        var s = AppState()
        s.projects = [ProjectRow(name: "Candy", path: "/tmp/Candy"), ProjectRow(name: "kiwi", path: "/tmp/kiwi")]
        s.sessions = [
            SessionRow(id: "s-1", title: "A", messages: 1),
            SessionRow(id: "s-2", title: "B", messages: 1),
            SessionRow(id: "s-3", title: "C", messages: 1),
            SessionRow(id: "s-4", title: "D", messages: 1),
        ]
        s.sessionMeta = [
            "s-1": SessionMeta(project: "/tmp/Candy", place: .active),
            "s-2": SessionMeta(project: "/tmp/Candy", place: .idle),
            "s-3": SessionMeta(project: "/tmp/Candy", place: .archived),
            "s-4": SessionMeta(project: "/tmp/gone", place: .active),
        ]
        XCTAssertEqual(s.sessions(in: "/tmp/Candy").map(\.id), ["s-1"])
        XCTAssertEqual(s.idleSessions.map(\.id), ["s-2"])
        XCTAssertEqual(s.archivedSessions.map(\.id), ["s-3"])
        // A session whose project is gone falls back to the ungrouped list.
        XCTAssertEqual(s.ungroupedSessions.map(\.id), ["s-4"])
        XCTAssertTrue(s.isExpanded("/tmp/Candy"))
        s.collapsedProjects.insert("/tmp/Candy")
        XCTAssertFalse(s.isExpanded("/tmp/Candy"))
    }

    func testIdleArchiveRestoreDeleteWithTempEnv() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.sessions = [
            SessionRow(id: "s-1", title: "A", messages: 1),
            SessionRow(id: "s-2", title: "B", messages: 1),
        ]
        store.state.current = "s-1"
        store.state.projects = [ProjectRow(name: "Candy", path: "/tmp/Candy")]
        store.state.sessionMeta = [
            "s-1": SessionMeta(project: "/tmp/Candy", place: .active),
            "s-2": SessionMeta(project: "/tmp/Candy", place: .active),
        ]

        store.putSessionIdle("s-2")
        XCTAssertEqual(store.state.idleSessions.map(\.id), ["s-2"])
        XCTAssertTrue(store.state.idleExpanded)
        XCTAssertEqual(SessionMetaStore.load(file: SessionMetaStore.file(env: env))["s-2"]?.place, .idle)

        store.archiveSession("s-2")
        XCTAssertTrue(store.state.idleSessions.isEmpty)
        XCTAssertEqual(store.state.archivedSessions.map(\.id), ["s-2"])

        store.restoreSession("s-2")
        XCTAssertTrue(store.state.archivedSessions.isEmpty)
        XCTAssertEqual(store.state.place(of: "s-2"), .active)
        XCTAssertFalse(store.state.settingsOpen)

        // Deleting an archived session removes its metadata and kiwi session file.
        let file = env["KIWI_SESSION_DIR"]! + "/s-2.jsonl"
        try? "{}\n".write(toFile: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file))
        store.archiveSession("s-2")
        store.deleteArchivedSession("s-2")
        XCTAssertFalse(store.state.sessions.contains { $0.id == "s-2" })
        XCTAssertNil(store.state.sessionMeta["s-2"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file))
    }

    func testDeleteRejectsUnsafeSessionIds() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let outside = root + "/victim.jsonl"
        try? "{}\n".write(toFile: outside, atomically: true, encoding: .utf8)
        SessionFiles.delete(id: "../victim", env: env)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside))
    }

    func testToggleProject() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.projects = [ProjectRow(name: "Candy", path: "/tmp/Candy")]
        XCTAssertTrue(store.state.isExpanded("/tmp/Candy"))
        store.toggleProject("/tmp/Candy")
        XCTAssertFalse(store.state.isExpanded("/tmp/Candy"))
        store.toggleProject("/tmp/Candy")
        XCTAssertTrue(store.state.isExpanded("/tmp/Candy"))
    }
}
