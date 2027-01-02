import XCTest
@testable import CandyKit

final class SubagentTests: XCTestCase {
    func testSubagentStartAndEnd() {
        var s = AppState()
        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"subagent.start\",\"id\":\"c1\",\"agent\":\"quick\",\"prompt\":\"find files\"}")!)
        XCTAssertEqual(s.subagents.count, 1)
        XCTAssertEqual(s.subagents[0].agent, "quick")
        XCTAssertEqual(s.subagents[0].prompt, "find files")
        XCTAssertEqual(s.subagents[0].state, "running")

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"subagent.start\",\"id\":\"c2\",\"agent\":\"worker\",\"prompt\":\"fix bug\"}")!)
        XCTAssertEqual(s.subagents.count, 2)

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"subagent.end\",\"id\":\"c1\",\"ok\":true,\"duration_ms\":1200}")!)
        XCTAssertEqual(s.subagents[0].state, "done")
        XCTAssertEqual(s.subagents[0].durationMs, 1200)
        XCTAssertEqual(s.subagents[1].state, "running")

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"subagent.end\",\"id\":\"c2\",\"ok\":false,\"duration_ms\":800}")!)
        XCTAssertEqual(s.subagents[1].state, "failed")
        XCTAssertEqual(s.subagents[1].durationMs, 800)
    }

    func testSubagentReconcilerDropsFinishedAfterGrace() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let running = SubagentRun(id: "a", agent: "quick", prompt: "p", state: "running")
        let done = SubagentRun(id: "b", agent: "worker", prompt: "q", state: "done", durationMs: 100)
        var finishedAt: [String: Date] = [:]

        var kept = SubagentReconciler.step(runs: [running, done], finishedAt: &finishedAt, now: t0, grace: 2)
        XCTAssertEqual(kept.map(\.id), ["a", "b"])
        XCTAssertNotNil(finishedAt["b"])
        XCTAssertNil(finishedAt["a"])

        kept = SubagentReconciler.step(runs: kept, finishedAt: &finishedAt, now: t0.addingTimeInterval(3), grace: 2)
        XCTAssertEqual(kept.map(\.id), ["a"])
    }
}
