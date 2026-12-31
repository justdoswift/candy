import XCTest
@testable import CandyKit

@MainActor
final class EmptySessionTests: XCTestCase {
    private func makeTempEnv() -> (env: [String: String], root: String) {
        let root = NSTemporaryDirectory() + "candy-empty-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return (["CANDY_HOME": root + "/home", "HOME": root, "KIWI_SESSION_DIR": root + "/sessions"], root)
    }

    func testNewEmptySessionIsListedAndPersisted() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.projects = [ProjectRow(name: "Candy", path: "/tmp/Candy")]
        store.state.activeProject = "/tmp/Candy"
        store.state.sessions = [SessionRow(id: "s-old", title: "旧会话", messages: 2)]

        store.registerNewSession("s-new")

        XCTAssertEqual(store.state.sessions.first?.id, "s-new")
        XCTAssertEqual(store.state.sessions.first?.title, "")
        XCTAssertEqual(store.state.sessions.first?.messages, 0)
        XCTAssertEqual(store.state.place(of: "s-new"), .active)
        XCTAssertEqual(store.state.project(of: "s-new"), "/tmp/Candy")
        let saved = SessionMetaStore.load(file: SessionMetaStore.file(env: env))
        XCTAssertEqual(saved["s-new"]?.place, .active)
        XCTAssertEqual(saved["s-new"]?.project, "/tmp/Candy")
    }

    func testRefreshKeepsLocalOnlyEmptySessions() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.sessionMeta = ["s-new": SessionMeta(project: "/tmp/Candy", place: .active)]
        let merged = store.mergeLocalSessions(rows: [SessionRow(id: "s-old", title: "旧会话", messages: 2)])
        XCTAssertEqual(merged.map(\.id), ["s-new", "s-old"])
        XCTAssertEqual(merged[0].title, "")
        XCTAssertEqual(merged[0].messages, 0)

        // When kiwi later persists the session (after the first message), it wins with its title.
        let afterSend = store.mergeLocalSessions(rows: [SessionRow(id: "s-new", title: "你好", messages: 2)])
        XCTAssertEqual(afterSend.map(\.id), ["s-new"])
        XCTAssertEqual(afterSend[0].title, "你好")
    }

    func testIdleAndArchivedLocalSessionsStayInTheirPlaces() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.projects = [ProjectRow(name: "Candy", path: "/tmp/Candy")]
        store.state.sessionMeta = [
            "s-idle": SessionMeta(project: "/tmp/Candy", place: .idle),
            "s-arch": SessionMeta(project: "/tmp/Candy", place: .archived),
        ]
        store.state.sessions = store.mergeLocalSessions(rows: [])
        XCTAssertEqual(store.state.idleSessions.map(\.id), ["s-idle"])
        XCTAssertEqual(store.state.archivedSessions.map(\.id), ["s-arch"])
        XCTAssertTrue(store.state.sessions(in: "/tmp/Candy").isEmpty)
    }
}
