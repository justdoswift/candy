import XCTest
@testable import CandyKit

final class KiwiTraceTests: XCTestCase {
    private func makeDir(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-trace-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testEmitAndReadAllRoundTrip() {
        let dir = makeDir("roundtrip")
        defer { try? FileManager.default.removeItem(at: dir) }
        let trace = KiwiTrace(dir: dir.path)
        trace.emit("spawn", ["kiwi_pid": 123, "binary": "/bin/kiwi"])
        trace.emit("request_begin", ["id": 7, "method": "session.send", "timeout_s": 0])
        let all = KiwiTrace.readAll(dir: dir.path)
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[0]["event"] as? String, "spawn")
        XCTAssertEqual(all[0]["kiwi_pid"] as? Int, 123)
        XCTAssertEqual(all[1]["event"] as? String, "request_begin")
        XCTAssertEqual(all[1]["id"] as? Int, 7)
        XCTAssertNotNil(all[0]["ts"])
        XCTAssertNotNil(all[0]["pid"])
    }

    func testNonJSONValuesAreStringifiedInsteadOfDropped() {
        let dir = makeDir("nonjson")
        defer { try? FileManager.default.removeItem(at: dir) }
        let trace = KiwiTrace(dir: dir.path)
        trace.emit("weird", ["url": URL(string: "https://example.com/a")!, "date": Date(timeIntervalSince1970: 0)])
        let all = KiwiTrace.readAll(dir: dir.path)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0]["event"] as? String, "weird")
        XCTAssertTrue((all[0]["url"] as? String ?? "").contains("example.com"))
    }

    func testCreatesMissingDirectoryAndAppendsMultipleWrites() {
        let dir = makeDir("nested").appendingPathComponent("a/b/c")
        defer { try? FileManager.default.removeItem(at: dir) }
        let trace = KiwiTrace(dir: dir.path)
        for i in 0..<50 { trace.emit("tick", ["n": i]) }
        let all = KiwiTrace.readAll(dir: dir.path)
        XCTAssertEqual(all.count, 50)
        XCTAssertEqual(all.map { $0["n"] as? Int ?? -1 }, Array(0..<50))
    }

    func testConcurrentEmitsDoNotLoseOrCorruptLines() {
        let dir = makeDir("concurrent")
        defer { try? FileManager.default.removeItem(at: dir) }
        let trace = KiwiTrace(dir: dir.path)
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            trace.emit("c", ["i": i])
        }
        let all = KiwiTrace.readAll(dir: dir.path)
        XCTAssertEqual(all.count, 200)
        XCTAssertEqual(Set(all.compactMap { $0["i"] as? Int }).count, 200)
    }

    func testReadAllOnMissingDirectoryIsEmpty() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-trace-missing-\(UUID().uuidString)")
        XCTAssertTrue(KiwiTrace.readAll(dir: dir.path).isEmpty)
    }

    func testDefaultDirPrecedence() {
        let tmp = makeDir("env")
        defer { try? FileManager.default.removeItem(at: tmp) }
        XCTAssertEqual(KiwiTrace.defaultDir(env: ["CANDY_TRACE_DIR": tmp.path + "/t", "CANDY_HOME": tmp.path + "/h"]),
                       tmp.path + "/t")
        XCTAssertEqual(KiwiTrace.defaultDir(env: ["CANDY_HOME": tmp.path + "/h"]), tmp.path + "/h/logs")
        // Under XCTest, no env still lands in a temp dir, never the real user dir.
        let fallback = KiwiTrace.defaultDir(env: ["HOME": tmp.path])
        XCTAssertFalse(fallback.hasPrefix(tmp.path + "/Library"))
        XCTAssertTrue(fallback.contains("candy-trace"))
    }
}
