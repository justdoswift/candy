import XCTest
@testable import CandyKit

final class ActivityPacerTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1000)

    func testAppearIsImmediate() {
        var p = ActivityPacer(minDwell: 0.9)
        XCTAssertNil(p.update("正在等待模型响应", now: t0))
        XCTAssertEqual(p.shown, "正在等待模型响应")
    }

    func testFastSwitchWaitsForMinDwell() {
        var p = ActivityPacer(minDwell: 0.9)
        XCTAssertNil(p.update("正在等待模型响应", now: t0))
        // 0.1s later the next step arrives: it must wait the remaining 0.8s.
        let wait = p.update("正在思考", now: t0.addingTimeInterval(0.1))
        XCTAssertEqual(wait ?? -1, 0.8, accuracy: 0.0001)
        XCTAssertEqual(p.shown, "正在等待模型响应")
        // A third step 0.2s later still keeps the first one visible.
        let wait2 = p.update("正在运行 bash", now: t0.addingTimeInterval(0.2))
        XCTAssertEqual(wait2 ?? -1, 0.7, accuracy: 0.0001)
        XCTAssertEqual(p.shown, "正在等待模型响应")
        // Once the dwell has passed, the latest target takes over.
        XCTAssertNil(p.update("正在运行 bash", now: t0.addingTimeInterval(0.9)))
        XCTAssertEqual(p.shown, "正在运行 bash")
    }

    func testSlowSwitchIsImmediate() {
        var p = ActivityPacerForTest.make()
        XCTAssertNil(p.update("正在思考", now: t0))
        XCTAssertNil(p.update("正在回答", now: t0.addingTimeInterval(2)))
        XCTAssertEqual(p.shown, "正在回答")
    }

    func testSameTargetIsNoop() {
        var p = ActivityPacer(minDwell: 0.9)
        XCTAssertNil(p.update("正在思考", now: t0))
        XCTAssertNil(p.update("正在思考", now: t0.addingTimeInterval(0.2)))
        XCTAssertEqualDate(p.shownSince, t0)
    }

    func testReturnToShownTargetCancelsWait() {
        var p = ActivityPacer(minDwell: 0.9)
        _ = p.update("正在思考", now: t0)
        XCTAssertNotNil(p.update("正在回答", now: t0.addingTimeInterval(0.2)))
        XCTAssertNil(p.update("正在思考", now: t0.addingTimeInterval(0.3)))
        XCTAssertEqual(p.shown, "正在思考")
    }

    func testDisappearIsImmediate() {
        var p = ActivityPacer(minDwell: 0.9)
        _ = p.update("正在运行工具", now: t0)
        XCTAssertNil(p.update("", now: t0.addingTimeInterval(0.1)))
        XCTAssertEqual(p.shown, "")
        // A new run's first label shows right away.
        XCTAssertNil(p.update("正在发送", now: t0.addingTimeInterval(0.2)))
        XCTAssertEqual(p.shown, "正在发送")
    }

    private func XCTAssertEqualDate(_ a: Date, _ b: Date) {
        XCTAssertEqual(a.timeIntervalSinceReferenceDate, b.timeIntervalSinceReferenceDate, accuracy: 0.0001)
    }
}

private enum ActivityPacerForTest {
    static func make() -> ActivityPacer { ActivityPacer(minDwell: 0.9) }
}
