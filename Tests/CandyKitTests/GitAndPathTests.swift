import XCTest
@testable import CandyKit

final class GitAndPathTests: XCTestCase {
    func testAbbreviatePath() {
        XCTAssertEqual(TextUtil.abbreviatePath("/Users/me", home: "/Users/me"), "~")
        XCTAssertEqual(TextUtil.abbreviatePath("/Users/me/Documents/Candy", home: "/Users/me"), "~/Documents/Candy")
        XCTAssertEqual(TextUtil.abbreviatePath("/tmp/other", home: "/Users/me"), "/tmp/other")
        XCTAssertEqual(TextUtil.abbreviatePath("", home: "/Users/me"), "")
    }

    func testPublishRejectsNonGitDirectory() async {
        let dir = NSTemporaryDirectory() + "candy-nogit-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let res = await GitPublisher.publish(cwd: dir)
        XCTAssertFalse(res.ok)
        XCTAssertEqual(res.message, "不是 git 仓库")
        let empty = await GitPublisher.publish(cwd: "")
        XCTAssertFalse(empty.ok)
    }

    func testPublishCommitsAndPushesInTempRepo() async throws {
        let root = NSTemporaryDirectory() + "candy-git-" + UUID().uuidString
        let remote = root + "/remote.git"
        let work = root + "/work"
        try FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        func git(_ args: [String], _ dir: String) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = args
            p.currentDirectoryURL = URL(fileURLWithPath: dir)
            p.standardOutput = Pipe(); p.standardError = Pipe()
            try p.run(); p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0, "git \(args.joined(separator: " ")) failed")
        }
        try git(["init", "--bare", "-b", "main", remote], root)
        try git(["init", "-b", "main"], work)
        try git(["config", "user.email", "test@example.com"], work)
        try git(["config", "user.name", "Test"], work)
        try "hello\n".write(toFile: work + "/a.txt", atomically: true, encoding: .utf8)
        try git(["add", "-A"], work)
        try git(["commit", "-m", "init"], work)
        try git(["remote", "add", "origin", remote], work)
        try git(["push", "-u", "origin", "main"], work)

        // Clean tree → nothing to publish.
        let clean = await GitPublisher.publish(cwd: work)
        XCTAssertTrue(clean.ok)
        XCTAssertEqual(clean.message, "没有可发布的改动")

        // Dirty tree → commit + push.
        try "world\n".write(toFile: work + "/a.txt", atomically: true, encoding: .utf8)
        let res = await GitPublisher.publish(cwd: work)
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(res.message, "已发布")
        let status = Process()
        status.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        status.arguments = ["status", "--porcelain"]
        status.currentDirectoryURL = URL(fileURLWithPath: work)
        let pipe = Pipe(); status.standardOutput = pipe
        try status.run(); status.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}
