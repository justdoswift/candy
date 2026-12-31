import XCTest
@testable import CandyKit

final class StopTests: XCTestCase {
    func testCancelEndsStuckProcessWithCancelledLine() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-stop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("slow-kiwi")
        // Ignores SIGTERM so only the escalation kill can stop it.
        try "#!/bin/sh\ntrap '' TERM\nexec sleep 30\n".write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let task = Task { await client.sendStreaming("{\"id\":1}", timeout: 60) { _ in } }
        try await Task.sleep(nanoseconds: 300_000_000)
        let started = Date()
        client.cancel()
        let lines = await task.value
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertTrue(lines.contains { $0.contains("cancelled") }, "lines=\(lines)")
        XCTAssertLessThan(elapsed, 6.0)
    }
}
