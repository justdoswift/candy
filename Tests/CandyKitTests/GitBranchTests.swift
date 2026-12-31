import XCTest
@testable import CandyKit

final class GitBranchTests: XCTestCase {
    func testReadsNormalRepoBranch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-git-\(UUID().uuidStringPrefix())")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: dir.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitBranch.current(cwd: dir.path), "main")
        try? FileManager.default.removeItem(at: dir)
    }

    func testReadsWorktreeGitdirFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("candy-wt-\(UUID().uuidString)")
        let work = root.appendingPathComponent("wt")
        let gitdir = root.appendingPathComponent("realgit")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gitdir, withIntermediateDirectories: true)
        try "gitdir: \(gitdir.path)\n".write(to: work.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        try "ref: refs/heads/dark-willow\n".write(to: gitdir.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitBranch.current(cwd: work.path), "dark-willow")
        try? FileManager.default.removeItem(at: root)
    }

    func testDetachedHeadAndNonRepo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-detached-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "abcdef1234567890\n".write(to: dir.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitBranch.current(cwd: dir.path), "abcdef1")
        XCTAssertEqual(GitBranch.current(cwd: "/nonexistent-candy-dir"), "")
        try? FileManager.default.removeItem(at: dir)
    }
}

private extension UUID {
    func uuidStringPrefix() -> String { String(uuidString.prefix(8)) }
}
