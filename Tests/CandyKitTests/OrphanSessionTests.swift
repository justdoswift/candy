import XCTest
@testable import CandyKit

@MainActor
final class OrphanSessionTests: XCTestCase {
    private func makeTempEnv() -> (env: [String: String], root: String) {
        let root = NSTemporaryDirectory() + "candy-orphan-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return (["CANDY_HOME": root + "/home", "HOME": root, "KIWI_SESSION_DIR": root + "/sessions"], root)
    }

    func testOrphanSessionsAdoptFirstProjectAndCollapse() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.projects = [ProjectRow(name: "Candy", path: "/tmp/Candy")]
        store.state.sessions = [
            SessionRow(id: "s-1", title: "你好", messages: 1),
            SessionRow(id: "s-2", title: "你好啊", messages: 1),
            SessionRow(id: "s-3", title: "已归档", messages: 1),
        ]
        store.state.sessionMeta = ["s-3": SessionMeta(project: "/tmp/Candy", place: .archived)]
        store.adoptOrphanSessions()

        XCTAssertEqual(store.state.project(of: "s-1"), "/tmp/Candy")
        XCTAssertEqual(store.state.project(of: "s-2"), "/tmp/Candy")
        XCTAssertTrue(store.state.ungroupedSessions.isEmpty)
        XCTAssertEqual(store.state.sessions(in: "/tmp/Candy").map(\.id), ["s-1", "s-2"])
        // Archived sessions stay archived and are not adopted back to active.
        XCTAssertEqual(store.state.place(of: "s-3"), .archived)

        // Collapsing the project hides its sessions.
        store.toggleProject("/tmp/Candy")
        XCTAssertFalse(store.state.isExpanded("/tmp/Candy"))
    }

    func testOrphanSessionsUseActiveProjectWhenSet() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        store.state.projects = [
            ProjectRow(name: "Candy", path: "/tmp/Candy"),
            ProjectRow(name: "kiwi", path: "/tmp/kiwi"),
        ]
        store.state.activeProject = "/tmp/kiwi"
        store.state.sessions = [SessionRow(id: "s-1", title: "A", messages: 1)]
        store.adoptOrphanSessions()
        XCTAssertEqual(store.state.project(of: "s-1"), "/tmp/kiwi")
    }
}
