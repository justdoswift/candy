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
}
