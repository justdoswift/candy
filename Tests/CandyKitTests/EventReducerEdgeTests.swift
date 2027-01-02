import XCTest
@testable import CandyKit

/// Edge-case coverage for the pure event -> state reducer: every event type,
/// malformed payloads (must never crash), nested tool tallies, checklist
/// todos, error classification and the measured-speed guards.
final class EventReducerEdgeTests: XCTestCase {
    private func ev(_ s: inout AppState, _ json: String) {
        guard let obj = Wire.parse(json) else { XCTFail("bad json: \(json)"); return }
        EventReducer.applyEvent(&s, obj)
    }

    func testTurnStartResetsPerTurnCountersButKeepsTotals() {
        var s = AppState()
        s.toolCounts = ToolCounts()
        s.toolCounts.cmds = 3; s.toolCounts.reads = 1; s.toolCounts.edits = 2; s.toolCounts.searches = 1
        s.toolCounts.other = 4; s.toolCounts.failed = 1; s.toolCounts.running = 2
        s.thinkCJK = 5
        s.thinkOther = 8
        s.thinkingTokens = 99
        ev(&s, #"{"type":"turn.start","turn":2,"depth":0}"#)
        XCTAssertEqual(s.toolCounts.running, 0)
        XCTAssertEqual(s.toolCounts.cmds, 3)
        XCTAssertEqual(s.toolCounts.failed, 1)
        XCTAssertEqual(s.thinkingTokens, 0)
        XCTAssertEqual(s.thinkCJK, 0)
        XCTAssertEqual(s.thinkOther, 0)
        XCTAssertEqual(s.toolName, "")
    }

    func testThinkingDeltaCountsCJKAndAsciiQuarters() {
        var s = AppState()
        ev(&s, #"{"type":"thinking.delta","text":"你好"}"#)
        XCTAssertEqual(s.thinkCJK, 2)
        XCTAssertEqual(s.thinkOther, 0)
        XCTAssertEqual(s.thinkingTokens, 2)
        ev(&s, #"{"type":"thinking.delta","text":"abcd"}"#)
        XCTAssertEqual(s.thinkOther, 4)
        XCTAssertEqual(s.thinkingTokens, 2 + 1)
        ev(&s, #"{"type":"thinking.delta","text":"ab"}"#)
        XCTAssertEqual(s.thinkOther, 6)
        XCTAssertEqual(s.thinkingTokens, 2 + 2)
        // Missing text is a no-op, not a crash.
        ev(&s, #"{"type":"thinking.delta"}"#)
        XCTAssertEqual(s.thinkCJK, 2)
        XCTAssertEqual(s.thinkingTokens, 4)
    }

    func testTextDeltaCreatesThenAppendsAssistantLine() {
        var s = AppState()
        ev(&s, #"{"type":"text.delta","text":"A"}"#)
        ev(&s, #"{"type":"text.delta","text":"B"}"#)
        XCTAssertEqual(s.lines.count, 1)
        XCTAssertEqual(s.lines[0].text, "AB")
        // A tool boundary forces the next delta onto a new line.
        ev(&s, #"{"type":"tool.start","name":"bash","depth":0}"#)
        ev(&s, #"{"type":"tool.end","name":"bash","ok":true,"nested":[]}"#)
        ev(&s, #"{"type":"text.delta","text":"C"}"#)
        XCTAssertEqual(s.lines.map(\.text), ["AB", "C"])
    }

    func testNestedToolsAndChecklistTodos() {
        var s = AppState()
        ev(&s, #"{"type":"tool.start","name":"codemode","depth":0}"#)
        XCTAssertEqual(s.toolName, "codemode")
        XCTAssertEqual(s.toolCounts.running, 1)
        ev(&s, #"{"type":"tool.nested.start","tool":"read"}"#)
        ev(&s, #"{"type":"tool.nested.start","tool":"bash"}"#)
        XCTAssertEqual(s.runtime.nestedRunning, 2)
        XCTAssertEqual(s.runtime.nestedTool, "bash")
        ev(&s, #"{"type":"tool.nested.end"}"#)
        XCTAssertEqual(s.runtime.nestedRunning, 1)
        XCTAssertEqual(s.runtime.nestedTool, "bash")
        ev(&s, #"{"type":"tool.nested.end"}"#)
        XCTAssertEqual(s.runtime.nestedRunning, 0)
        XCTAssertEqual(s.runtime.nestedTool, "")
        // Extra nested.end never drives the counter below zero.
        ev(&s, #"{"type":"tool.nested.end"}"#)
        XCTAssertEqual(s.runtime.nestedRunning, 0)

        // A valid list replaces the panel; any invalid item makes kiwi's
        // tool_checklist reject the whole call, so nothing is applied.
        ev(&s, "{\"type\":\"tool.end\",\"name\":\"codemode\",\"ok\":true,\"nested\":[{\"tool\":\"checklist\",\"args\":\"{\\\"todos\\\":[{\\\"text\\\":\\\"a\\\",\\\"status\\\":\\\"completed\\\"},{\\\"text\\\":\\\"b\\\",\\\"status\\\":\\\"pending\\\"}]}\"}]}")
        XCTAssertEqual(s.todos.map(\.text), ["a", "b"])
        XCTAssertEqual(s.todos[0].status, "completed")
        XCTAssertEqual(s.todos[1].status, "pending")
        let bad = "{\"todos\":[{\"text\":\"c\",\"status\":\"completed\"},{\"text\":\"\",\"status\":\"pending\"},{\"text\":\"d\",\"status\":\"weird\"}]}"
        let badEsc = bad.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        ev(&s, "{\"type\":\"tool.end\",\"name\":\"codemode\",\"ok\":true,\"nested\":[{\"tool\":\"checklist\",\"args\":\"\(badEsc)\"}]}")
        XCTAssertEqual(s.todos.map(\.text), ["a", "b"], "invalid list must not half-apply")
        // Explicit empty list clears the panel.
        ev(&s, #"{"type":"tool.end","name":"codemode","ok":true,"nested":[{"tool":"checklist","args":"{\"todos\":[]}"}]}"#)
        XCTAssertTrue(s.todos.isEmpty)
        XCTAssertEqual(s.toolCounts.running, 0)
        XCTAssertEqual(s.toolCounts.other, 3)
        XCTAssertEqual(s.toolName, "")
    }

    func testToolEndFailureBumpsFailedAndAppendsErrorLine() {
        var s = AppState()
        ev(&s, #"{"type":"tool.start","name":"bash","depth":0}"#)
        ev(&s, #"{"type":"tool.end","name":"bash","ok":false,"error":"exit status 1"}"#)
        XCTAssertEqual(s.toolCounts.failed, 1)
        XCTAssertEqual(s.toolCounts.running, 0)
        XCTAssertEqual(s.toolCounts.cmds, 1)
        XCTAssertTrue(s.lines.contains { $0.kind == .error && $0.text.contains("exit status 1") })
    }

    func testToolEndWithoutNestedArrayStillTalliesByName() {
        var s = AppState()
        for (name, expect) in [("read", "reads"), ("edit", "edits"), ("write", "edits"), ("search", "searches"),
                               ("grep", "searches"), ("glob", "searches"), ("find", "searches"), ("rg", "searches"),
                               ("bash", "cmds"), ("custom", "other"), ("", "other")] {
            var c = ToolCounts()
            EventReducer.bumpTool(&c, name)
            switch expect {
            case "reads": XCTAssertEqual(c.reads, 1, name)
            case "edits": XCTAssertEqual(c.edits, 1, name)
            case "searches": XCTAssertEqual(c.searches, 1, name)
            case "cmds": XCTAssertEqual(c.cmds, 1, name)
            default: XCTAssertEqual(c.other, name.isEmpty ? 0 : 1, name)
            }
        }
        ev(&s, #"{"type":"tool.end","name":"unknown_tool","ok":true}"#)
        XCTAssertEqual(s.toolCounts.other, 1)
    }

    func testSubagentEventsWithMissingOrUnknownIds() {
        var s = AppState()
        // Missing id: ignored, no crash.
        ev(&s, #"{"type":"subagent.start","agent":"quick"}"#)
        XCTAssertTrue(s.subagents.isEmpty)
        ev(&s, #"{"type":"subagent.start","id":"c1"}"#)
        XCTAssertEqual(s.subagents.count, 1)
        XCTAssertEqual(s.subagents[0].agent, "subagent")
        ev(&s, #"{"type":"subagent.start","id":"c1","agent":"worker","prompt":"do it"}"#)
        XCTAssertEqual(s.subagents.count, 1)
        XCTAssertEqual(s.subagents[0].agent, "worker")
        XCTAssertEqual(s.subagents[0].prompt, "do it")
        XCTAssertEqual(s.subagents[0].state, "running")
        // End for an unknown id is ignored.
        ev(&s, #"{"type":"subagent.end","id":"nope","ok":true}"#)
        XCTAssertEqual(s.subagents.count, 1)
        ev(&s, #"{"type":"subagent.end","id":"c1","ok":false,"duration_ms":0}"#)
        XCTAssertEqual(s.subagents[0].state, "failed")
        XCTAssertNil(s.subagents[0].durationMs)
    }

    func testBackgroundEventsMissingFieldsAndDefaults() {
        var s = AppState()
        ev(&s, #"{"type":"background.start","pid":"10"}"#)
        XCTAssertEqual(s.backgroundJobs.count, 1)
        XCTAssertEqual(s.backgroundJobs[0].command, "")
        ev(&s, #"{"type":"background.update","pid":"10"}"#)
        XCTAssertEqual(s.backgroundJobs[0].state, "done")
        XCTAssertNil(s.backgroundJobs[0].exitCode)
        // Update for an unknown pid appends a row with empty command.
        ev(&s, #"{"type":"background.update","pid":"20","state":"failed","exit_code":"2"}"#)
        XCTAssertEqual(s.backgroundJobs.count, 2)
        XCTAssertEqual(s.backgroundJobs[1].state, "failed")
        XCTAssertEqual(s.backgroundJobs[1].exitCode, 2)
        // Empty pid ignored.
        ev(&s, #"{"type":"background.start"}"#)
        XCTAssertEqual(s.backgroundJobs.count, 2)
    }

    func testErrorEventPushesTitleDetailAndHint() {
        var s = AppState()
        ev(&s, #"{"type":"error","message":"HTTP 401 unauthorized"}"#)
        XCTAssertEqual(s.lines.first?.kind, .error)
        XCTAssertTrue(s.lines.first?.text.contains("凭据无效") ?? false)
        XCTAssertEqual(s.lines.last?.kind, .hint)
        // Missing message still produces a classified line, no crash.
        var s2 = AppState()
        ev(&s2, #"{"type":"error"}"#)
        XCTAssertEqual(s2.lines.count, 2)
        XCTAssertEqual(s2.lines[0].kind, .error)
    }

    func testRunEndDividerOnlyWhenToolsOrMultipleAnswers() {
        var s = AppState()
        ev(&s, #"{"type":"text.delta","text":"only"}"#)
        ev(&s, #"{"type":"run.end","turns":1,"elapsed_ms":0,"prompt_tokens":0,"completion_tokens":0}"#)
        XCTAssertFalse(s.lines[0].dividerBefore)
        XCTAssertEqual(s.lines.last?.kind, .meta)
        XCTAssertEqual(s.lines.last?.text, "── 1 轮 · 0 秒 · 0 词元 ──")

        var s2 = AppState()
        ev(&s2, #"{"type":"tool.start","name":"bash","depth":0}"#)
        ev(&s2, #"{"type":"tool.end","name":"bash","ok":true}"#)
        ev(&s2, #"{"type":"text.delta","text":"final"}"#)
        ev(&s2, #"{"type":"run.end","turns":2,"elapsed_ms":2500,"prompt_tokens":1000,"completion_tokens":500}"#)
        let final = s2.lines.last { $0.kind == .assistant }
        XCTAssertTrue(final?.dividerBefore ?? false)
        XCTAssertEqual(s2.lines.last?.text, "── 2 轮 · 3 秒 · 1,500 词元 ──")
    }

    func testTurnEndContextOnlyUpdatesWhenPromptTokensPositive() {
        var s = AppState()
        s.ctxTokens = 42
        ev(&s, #"{"type":"turn.end","prompt_tokens":0,"completion_tokens":10}"#)
        XCTAssertEqual(s.ctxTokens, 42)
        ev(&s, #"{"type":"turn.end","prompt_tokens":10,"completion_tokens":10,"duration_ms":1000,"ttft_ms":100}"#)
        XCTAssertEqual(s.ctxTokens, 20)
        // 10 output tokens over the 900 ms decode window (1000 - 100 ttft) = 111 tenths.
        XCTAssertEqual(s.speedRate10, 111)
    }

    func testMeasuredSpeedGuards() {
        // Non-stream burst (short window after a long prompt prefill) is rejected.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 100, reasoning: 0, ms: 300, ttft: 280, think: 0, firstText: 0, flow: 0), 0)
        // Streaming proven by flow timing is accepted even with a short window.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 100, reasoning: 0, ms: 400, ttft: 280, think: 0, firstText: 0, flow: 250), 8333)
        // A held burst with no flow proof is rejected (start > 4x window).
        XCTAssertEqual(EventReducer.measuredSpeed(output: 100, reasoning: 0, ms: 510, ttft: 410, think: 0, firstText: 0, flow: 0), 0)
        // Reasoning without first-text timing falls back to the plain window.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 100, reasoning: 50, ms: 1000, ttft: 100, think: 0, firstText: 0, flow: 0), 1111)
        // Reasoning longer than the total output is impossible.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 10, reasoning: 50, ms: 1000, ttft: 100, think: 50, firstText: 100, flow: 0), 0)
        // Zero width window.
        XCTAssertEqual(EventReducer.measuredSpeed(output: 100, reasoning: 0, ms: 100, ttft: 100, think: 0, firstText: 0, flow: 0), 0)
    }

    func testPushOutputTruncatesLongOutputAndLines() {
        var rt = SessionRuntime()
        let many = (0..<30).map { "line \($0)" }.joined(separator: "\n")
        EventReducer.pushOutput(&rt, many)
        XCTAssertEqual(rt.lines.filter { $0.kind == .output }.count, 12)
        XCTAssertTrue(rt.lines.contains { $0.kind == .hint && $0.text.contains("已截断") })

        var rt2 = SessionRuntime()
        EventReducer.pushOutput(&rt2, String(repeating: "x", count: 1000))
        XCTAssertEqual(rt2.lines.filter { $0.kind == .output }.first?.text.count, 401)
        // Empty input produces nothing.
        var rt3 = SessionRuntime()
        EventReducer.pushOutput(&rt3, "")
        XCTAssertTrue(rt3.lines.isEmpty)
        // Leading blank line still terminates.
        var rt4 = SessionRuntime()
        EventReducer.pushOutput(&rt4, "\nrest")
        XCTAssertFalse(rt4.lines.isEmpty)
    }

    func testMalformedEventsNeverCrash() {
        var s = AppState()
        let junk: [[String: Any]] = [
            [:],
            ["type": NSNull()],
            ["type": "text.delta", "text": NSNull()],
            ["type": "tool.start", "name": 123, "depth": "x"],
            ["type": "tool.end", "ok": "no", "nested": "not-an-array"],
            ["type": "tool.end", "nested": [["tool": NSNull()], ["args": "{"]]],
            ["type": "subagent.start", "id": 5, "agent": ["x"], "prompt": 7],
            ["type": "background.update", "pid": 12, "exit_code": ["bad"]],
            ["type": "turn.end", "prompt_tokens": "abc", "completion_tokens": 1.5],
            ["type": "run.end", "turns": NSNull()],
            ["type": "unknown.event", "x": [1, 2, 3]],
            ["type": "error", "message": ["not", "a", "string"]],
        ]
        for obj in junk { EventReducer.applyEvent(&s, obj) }
        // Still usable after junk.
        ev(&s, #"{"type":"text.delta","text":"ok"}"#)
        XCTAssertTrue(s.lines.contains { $0.text == "ok" })
    }

    func testHugeAndUnicodePayloadsAreBounded() {
        var s = AppState()
        let huge = String(repeating: "你", count: 20000)
        ev(&s, "{\"type\":\"text.delta\",\"text\":\"\(huge)\"}")
        XCTAssertEqual(s.lines.count, 1)
        XCTAssertEqual(s.lines[0].text.count, 20000)
        // Emoji / combining scalars survive untouched.
        ev(&s, #"{"type":"thinking.delta","text":"😀e\u0301"}"#)
        XCTAssertGreaterThan(s.thinkOther, 0)
        // Empty event type is ignored.
        ev(&s, #"{"type":""}"#)
    }

    func testApplyEventOnAppStateTargetsCurrentRuntime() {
        var s = AppState()
        s.current = "s1"
        ev(&s, #"{"type":"text.delta","text":"hi"}"#)
        XCTAssertEqual(s.runtimes["s1"]?.lines.count, 1)
        XCTAssertEqual(s.lines.count, 1)
        ev(&s, #"{"type":"error","message":"429 too many"}"#)
        XCTAssertEqual(s.runtimes["s1"]?.lines.count, 3)
        EventReducer.pushError(&s, "等待超过 30 秒被中断，已记录日志")
        XCTAssertTrue(s.lines.contains { $0.text.contains("运行被中断") })
    }

    func testNormalRunEndCompletesPendingTodos() {
        var s = AppState()
        let args = "{\"todos\":[{\"text\":\"done\",\"status\":\"completed\"},{\"text\":\"left\",\"status\":\"pending\"},{\"text\":\"run\",\"status\":\"in_progress\"}]}"
        let escaped = args.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        ev(&s, "{\"type\":\"tool.end\",\"name\":\"codemode\",\"ok\":true,\"nested\":[{\"tool\":\"checklist\",\"args\":\"\(escaped)\"}]}")
        XCTAssertEqual(s.todos.count, 3)
        ev(&s, #"{"type":"run.end","depth":0,"turns":3,"finished":true}"#)
        XCTAssertTrue(s.todos.allSatisfy { $0.status == "completed" })
        XCTAssertEqual(s.todos.map(\.text), ["done", "left", "run"])
    }

    func testUnfinishedRunEndKeepsPendingTodos() {
        var s = AppState()
        let args = "{\"todos\":[{\"text\":\"left\",\"status\":\"pending\"}]}"
        let escaped = args.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        ev(&s, "{\"type\":\"tool.end\",\"name\":\"codemode\",\"ok\":true,\"nested\":[{\"tool\":\"checklist\",\"args\":\"\(escaped)\"}]}")
        ev(&s, #"{"type":"run.end","depth":0,"turns":3,"finished":false}"#)
        XCTAssertEqual(s.todos.first?.status, "pending")
        ev(&s, #"{"type":"run.end","depth":0,"turns":3,"error":"aborted"}"#)
        XCTAssertEqual(s.todos.first?.status, "pending")
        ev(&s, #"{"type":"run.end","depth":1,"turns":3,"finished":true}"#)
        XCTAssertEqual(s.todos.first?.status, "pending")
    }

    func testRunEndLegacyWithoutFinishedKeepsPendingTodos() {
        var s = AppState()
        let args = "{\"todos\":[{\"text\":\"left\",\"status\":\"pending\"}]}"
        let escaped = args.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        ev(&s, "{\"type\":\"tool.end\",\"name\":\"codemode\",\"ok\":true,\"nested\":[{\"tool\":\"checklist\",\"args\":\"\(escaped)\"}]}")
        // Older kiwi binaries omit finished: do not guess.
        ev(&s, #"{"type":"run.end","depth":0,"turns":2}"#)
        XCTAssertEqual(s.todos.first?.status, "pending")
        // finished=true but an error is present is not a normal finish.
        ev(&s, #"{"type":"run.end","depth":0,"turns":2,"finished":true,"error":"aborted"}"#)
        XCTAssertEqual(s.todos.first?.status, "pending")
        // finished as a string (defensive) is not treated as true.
        ev(&s, #"{"type":"run.end","depth":0,"turns":2,"finished":"true"}"#)
        XCTAssertEqual(s.todos.first?.status, "pending")
    }

    func testRunEndFinishedWithNoTodosIsHarmlessAndIdempotent() {
        var s = AppState()
        ev(&s, #"{"type":"run.end","depth":0,"turns":1,"finished":true}"#)
        XCTAssertTrue(s.todos.isEmpty)
        let args = "{\"todos\":[{\"text\":\"a\",\"status\":\"in_progress\"},{\"text\":\"b\",\"status\":\"pending\"}]}"
        let escaped = args.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        ev(&s, "{\"type\":\"tool.end\",\"name\":\"codemode\",\"ok\":true,\"nested\":[{\"tool\":\"checklist\",\"args\":\"\(escaped)\"}]}")
        ev(&s, #"{"type":"run.end","depth":0,"turns":2,"finished":true}"#)
        ev(&s, #"{"type":"run.end","depth":0,"turns":3,"finished":true}"#)
        XCTAssertEqual(s.todos.map(\.status), ["completed", "completed"])
        XCTAssertEqual(s.todos.map(\.text), ["a", "b"])
    }
}
