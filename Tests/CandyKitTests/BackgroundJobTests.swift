import XCTest
@testable import CandyKit

final class BackgroundJobTests: XCTestCase {
    func testBackgroundStartAndUpdate() {
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"background.start\",\"pid\":\"1234\",\"command\":\"swift build -c release\",\"log_path\":\"/tmp/a.log\"}")!)
        XCTAssertEqual(s.backgroundJobs.count, 1)
        XCTAssertEqual(s.backgroundJobs[0].pid, "1234")
        XCTAssertEqual(s.backgroundJobs[0].command, "swift build -c release")
        XCTAssertEqual(s.backgroundJobs[0].state, "running")

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"background.update\",\"pid\":\"1234\",\"state\":\"done\",\"exit_code\":0,\"timed_out\":false}")!)
        XCTAssertEqual(s.backgroundJobs.count, 1)
        XCTAssertEqual(s.backgroundJobs[0].state, "done")
        XCTAssertEqual(s.backgroundJobs[0].exitCode, 0)

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"background.start\",\"pid\":\"5555\",\"command\":\"swift test\"}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"background.update\",\"pid\":\"5555\",\"state\":\"failed\",\"exit_code\":2,\"timed_out\":false}")!)
        XCTAssertEqual(s.backgroundJobs.count, 2)
        XCTAssertEqual(s.backgroundJobs[1].state, "failed")
        XCTAssertEqual(s.backgroundJobs[1].exitCode, 2)
    }

    func testBackgroundUpdateTimeoutKeepsRunning() {
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"background.start\",\"pid\":\"77\",\"command\":\"sleep 5\"}")!)
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"background.update\",\"pid\":\"77\",\"state\":\"running\",\"exit_code\":0,\"timed_out\":true}")!)
        XCTAssertEqual(s.backgroundJobs[0].state, "running")
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"background.update\",\"pid\":\"77\",\"state\":\"done\",\"exit_code\":0,\"timed_out\":false}")!)
        XCTAssertEqual(s.backgroundJobs[0].state, "done")
    }
    func testBackgroundJobReconcilesFromStatusFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-bg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let status = dir.appendingPathComponent("job.status")
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"background.start\",\"pid\":\"9001\",\"command\":\"make\",\"status_path\":\"\(status.path)\"}")!)
        XCTAssertEqual(s.backgroundJobs.count, 1)
        XCTAssertEqual(s.backgroundJobs[0].statusPath, status.path)
        XCTAssertEqual(s.backgroundJobs[0].reconciledWithStatusFile().state, "running")
        try "0\n".write(to: status, atomically: true, encoding: .utf8)
        let done = s.backgroundJobs[0].reconciledWithStatusFile()
        XCTAssertEqual(done.state, "done")
        XCTAssertEqual(done.exitCode, 0)
        try "3\n".write(to: status, atomically: true, encoding: .utf8)
        let failed = s.backgroundJobs[0].reconciledWithStatusFile()
        XCTAssertEqual(failed.state, "failed")
        XCTAssertEqual(failed.exitCode, 3)
    }

    func testReconcilerDropsFinishedJobsAfterGrace() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let running = BackgroundJob(pid: "1", command: "sleep 60", state: "running")
        let done = BackgroundJob(pid: "2", command: "make", state: "done", exitCode: 0)
        var finishedAt: [String: Date] = [:]

        // First step: done job is kept for the grace period and stamped.
        var kept = BackgroundJobReconciler.step(jobs: [running, done], finishedAt: &finishedAt, now: t0, grace: 2)
        XCTAssertEqual(kept.map(\.pid), ["1", "2"])
        XCTAssertEqual(finishedAt["2"], t0)
        XCTAssertNil(finishedAt["1"])

        // 1s later: still visible.
        kept = BackgroundJobReconciler.step(jobs: [running, done], finishedAt: &finishedAt, now: t0.addingTimeInterval(1), grace: 2)
        XCTAssertEqual(kept.map(\.pid), ["1", "2"])

        // 2s later: the finished job is dropped, the running one stays.
        kept = BackgroundJobReconciler.step(jobs: [running, done], finishedAt: &finishedAt, now: t0.addingTimeInterval(2), grace: 2)
        XCTAssertEqual(kept.map(\.pid), ["1"])
        XCTAssertNil(finishedAt["2"])
    }

    func testReconcilerClosesPanelWhenStatusFileCompletes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-bg-reconcile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let status = dir.appendingPathComponent("job.status")
        let job = BackgroundJob(pid: "42", command: "build", state: "running", statusPath: status.path)
        var finishedAt: [String: Date] = [:]
        let t0 = Date(timeIntervalSince1970: 2_000)

        // Still running while the status file does not exist.
        var kept = BackgroundJobReconciler.step(jobs: [job], finishedAt: &finishedAt, now: t0, grace: 2)
        XCTAssertEqual(kept.map(\.pid), ["42"])

        // The job's runner writes the exit code: the job flips to done and is
        // kept briefly so 完成 is visible.
        try "0\n".write(to: status, atomically: true, encoding: .utf8)
        kept = BackgroundJobReconciler.step(jobs: [job], finishedAt: &finishedAt, now: t0, grace: 2)
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept[0].state, "done")
        XCTAssertEqual(kept[0].exitCode, 0)

        // After the grace period the job is dropped and the panel closes.
        kept = BackgroundJobReconciler.step(jobs: kept, finishedAt: &finishedAt, now: t0.addingTimeInterval(2.5), grace: 2)
        XCTAssertTrue(kept.isEmpty)
        XCTAssertTrue(finishedAt.isEmpty)
    }

    func testReconcilerKeepsNewJobStartedAfterOtherFinished() {
        let t0 = Date(timeIntervalSince1970: 3_000)
        let done = BackgroundJob(pid: "10", command: "a", state: "done", exitCode: 0)
        var finishedAt: [String: Date] = [:]
        _ = BackgroundJobReconciler.step(jobs: [done], finishedAt: &finishedAt, now: t0, grace: 2)
        // A new job starts while the old one is in its grace window.
        let fresh = BackgroundJob(pid: "11", command: "b", state: "running")
        var kept = BackgroundJobReconciler.step(jobs: [done, fresh], finishedAt: &finishedAt, now: t0.addingTimeInterval(1), grace: 2)
        XCTAssertEqual(kept.map(\.pid), ["10", "11"])
        kept = BackgroundJobReconciler.step(jobs: [done, fresh], finishedAt: &finishedAt, now: t0.addingTimeInterval(3), grace: 2)
        XCTAssertEqual(kept.map(\.pid), ["11"])
        XCTAssertEqual(kept[0].state, "running")
    }
}
