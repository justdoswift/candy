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

        EventReducer.applyEvent(&s, Wire.parse("{\"type\":\"subagent.end\",\"id\":\"c2\",\"ok\":false,\"duration_ms\":800,\"error\":\"max_turns reached (1)\"}")!)
        XCTAssertEqual(s.subagents[1].state, "failed")
        XCTAssertEqual(s.subagents[1].durationMs, 800)
        XCTAssertEqual(s.subagents[1].error, "max_turns reached (1)")
        XCTAssertNil(s.subagents[0].error)
    }

    /// Events emitted by a child agent (depth > 0) must never touch the parent
    /// transcript, tool counters, token usage, or todo list.
    func testChildDepthEventsAreIgnored() {
        var rt = SessionRuntime()
        EventReducer.applyEvent(&rt, Wire.parse("{\"type\":\"tool.start\",\"turn\":1,\"depth\":0,\"id\":\"c1\",\"name\":\"subagent\",\"args\":\"{}\"}")!)
        EventReducer.applyEvent(&rt, Wire.parse("{\"type\":\"subagent.start\",\"id\":\"c1\",\"agent\":\"quick\",\"prompt\":\"find files\"}")!)
        let linesBefore = rt.lines.count
        EventReducer.applyEvent(&rt, Wire.parse("{\"type\":\"turn.start\",\"turn\":1,\"depth\":1}")!)
        EventReducer.applyEvent(&rt, Wire.parse("{\"type\":\"tool.start\",\"turn\":1,\"depth\":1,\"id\":\"c9\",\"name\":\"codemode\",\"args\":\"{}\"}")!)
        EventReducer.applyEvent(&rt, Wire.parse("{\"type\":\"tool.end\",\"turn\":1,\"depth\":1,\"id\":\"c9\",\"name\":\"codemode\",\"ok\":true,\"duration_ms\":5,\"output\":\"\",\"error\":\"\",\"nested\":[]}")!)
        EventReducer.applyEvent(&rt, Wire.parse("{\"type\":\"turn.end\",\"turn\":1,\"depth\":1,\"prompt_tokens\":999,\"completion_tokens\":1,\"total_tokens\":1000}")!)
        EventReducer.applyEvent(&rt, Wire.parse("{\"type\":\"run.end\",\"depth\":1,\"turns\":1,\"elapsed_ms\":120,\"prompt_tokens\":999,\"completion_tokens\":1,\"tool_calls\":0,\"nested_tool_calls\":0,\"final_chars\":5,\"finished\":true,\"error\":\"\"}")!)
        EventReducer.applyEvent(&rt, Wire.parse("{\"type\":\"error\",\"depth\":1,\"message\":\"child failed\"}")!)
        XCTAssertEqual(rt.lines.count, linesBefore)
        XCTAssertEqual(rt.toolCounts.running, 1)
        XCTAssertEqual(rt.toolCounts.other, 0)
        XCTAssertEqual(rt.toolName, "subagent")
        XCTAssertNotEqual(rt.ctxTokens, 1000)
        XCTAssertEqual(rt.subagents.map(\.state), ["running"])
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
