import XCTest
@testable import CandyKit
import Darwin

final class PipeSignalTests: XCTestCase {
    func testSteerToKilledChildDoesNotRaiseSigpipe() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-sigpipe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stub-kiwi")
        let py = [
            "#!/usr/bin/env python3",
            "import sys, json, time",
            "print(json.dumps({\"type\":\"ready\",\"version\":\"0.0.12\"}), flush=True)",
            "for line in sys.stdin:",
            "    time.sleep(0.05)",
        ].joined(separator: "\n") + "\n"
        try py.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let task = Task {
            await client.sendStreaming("{\"id\":1,\"method\":\"session.send\",\"session\":\"s1\",\"prompt\":\"hi\"}", timeout: 10) { _ in }
        }
        var fd: Int32 = -1
        for _ in 0..<100 {
            fd = client.stdinWriteFD
            if fd >= 0, let pid = client.pid, pid > 0 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertGreaterThanOrEqual(fd, 0, "child stdin pipe should exist")
        XCTAssertEqual(fcntl(fd, F_GETNOSIGPIPE), 1, "stdin pipe must disable SIGPIPE")
        if let pid = client.pid { kill(pid, SIGKILL) }
        // Writing to the dead child must fail gracefully (steer returns false),
        // never terminate this process with SIGPIPE.
        var lastSteer = true
        for _ in 0..<50 {
            lastSteer = client.steer("{\"id\":99,\"method\":\"session.steer\",\"session\":\"s1\",\"prompt\":\"x\"}")
            usleep(2_000)
        }
        XCTAssertFalse(lastSteer, "steer to a killed child must report failure")
        _ = await task.value
    }
}
