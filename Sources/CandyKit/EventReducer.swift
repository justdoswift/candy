import Foundation

/// Pure event -> state reducer, mirroring the kiwi serve --stdio event stream.
public enum EventReducer {
    /// Applies an event to the currently shown session of an app state.
    public static func applyEvent(_ s: inout AppState, _ object: [String: Any]) {
        var rt = s.runtime
        applyEvent(&rt, object)
        s.runtime = rt
    }

    /// Applies an event to one session's runtime.
    public static func applyEvent(_ s: inout SessionRuntime, _ object: [String: Any]) {
        let ty = Wire.string(object["type"])
        // Events from a child agent (depth > 0) belong to its own transcript and
        // state; only top-level events may touch the parent session.
        if Wire.int(object["depth"]) > 0 { return }
        switch ty {
        case "turn.start":
            // Reset the per-turn thinking tally and running tool state; the
            // accumulated tool tally belongs to the whole run (send() clears it).
            s.toolCounts.running = 0
            s.toolName = ""
            s.thinkingTokens = 0
            s.thinkCJK = 0
            s.thinkOther = 0
        case "thinking.delta":
            let txt = Wire.string(object["text"])
            for sc in txt.unicodeScalars {
                if sc.value >= 0x2E80 { s.thinkCJK += 1 } else { s.thinkOther += 1 }
            }
            s.thinkingTokens = s.thinkCJK + (s.thinkOther + 3) / 4
        case "text.delta":
            let txt = Wire.string(object["text"])
            if !s.newAssistantLine, let last = s.lines.indices.last, s.lines[last].kind == .assistant {
                s.lines[last].text += txt
            } else {
                s.lines.append(Line(kind: .assistant, marker: " ", text: txt))
                s.newAssistantLine = false
            }
        case "tool.start":
            let name = Wire.string(object["name"])
            let depth = Wire.int(object["depth"])
            if depth == 0 {
                if !name.isEmpty { s.toolName = name }
                s.nestedTool = ""
                s.nestedRunning = 0
            }
            s.toolCounts.running += 1
            s.runHadTools = true
            s.newAssistantLine = true
        case "tool.nested.start":
            // A tools.* call inside codemode, reported live by kiwi's bridge.
            s.nestedRunning += 1
            s.nestedTool = Wire.string(object["tool"])
        case "tool.nested.end":
            s.nestedRunning = max(0, s.nestedRunning - 1)
            if s.nestedRunning == 0 { s.nestedTool = "" }
        case "tool.end":
            let ok = Wire.bool(object["ok"], fallback: true)
            s.toolCounts.running = max(0, s.toolCounts.running - 1)
            if !ok { s.toolCounts.failed += 1 }
            if let arr = object["nested"] as? [[String: Any]], !arr.isEmpty {
                for el in arr {
                    let name = Wire.string(el["tool"])
                    bumpTool(&s.toolCounts, name)
                    // The checklist tool's args carry the structured todo list.
                    if name == "checklist", let args = Wire.parse(Wire.string(el["args"])),
                       let todos = args["todos"] as? [[String: Any]] {
                        // Mirror kiwi's tool_checklist validation: any item with
                        // empty text or an unknown status makes the whole call
                        // fail there, so do not apply a half-valid list here.
                        // An explicit empty array clears the panel (the tool
                        // guidance says "or clear it with todos: []").
                        var items: [TodoItem] = []
                        var valid = true
                        for t in todos {
                            let text = Wire.string(t["text"])
                            let status = Wire.string(t["status"])
                            let okStatus = status == "pending" || status == "in_progress" || status == "completed"
                            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !okStatus {
                                valid = false
                                break
                            }
                            items.append(TodoItem(text: text, status: status))
                        }
                        if valid { s.todos = items }
                    }
                }
            } else {
                bumpTool(&s.toolCounts, Wire.string(object["name"]))
            }
            if s.toolCounts.running == 0 {
                s.toolName = ""
                s.nestedTool = ""
                s.nestedRunning = 0
            }
            s.runHadTools = true
            s.newAssistantLine = true
            let err = Wire.string(object["error"])
            if !err.isEmpty {
                s.lines.append(Line(kind: .error, marker: "!", text: "工具执行出错：\(TextUtil.clipPreview(err, max: 120))"))
            }
        case "subagent.start":
            let sid = Wire.string(object["id"])
            let agent = Wire.string(object["agent"])
            let prompt = Wire.string(object["prompt"])
            if !sid.isEmpty {
                if let idx = s.subagents.firstIndex(where: { $0.id == sid }) {
                    s.subagents[idx].agent = agent.isEmpty ? s.subagents[idx].agent : agent
                    s.subagents[idx].prompt = prompt.isEmpty ? s.subagents[idx].prompt : prompt
                    s.subagents[idx].state = "running"
                    s.subagents[idx].durationMs = nil
                } else {
                    s.subagents.append(SubagentRun(id: sid, agent: agent.isEmpty ? "subagent" : agent, prompt: prompt, state: "running"))
                }
            }
        case "subagent.end":
            let sid = Wire.string(object["id"])
            let ok = Wire.bool(object["ok"], fallback: true)
            let ms = Wire.int(object["duration_ms"])
            let err = Wire.string(object["error"])
            if let idx = s.subagents.firstIndex(where: { $0.id == sid }) {
                s.subagents[idx].state = ok ? "done" : "failed"
                s.subagents[idx].durationMs = ms > 0 ? ms : nil
                s.subagents[idx].error = ok || err.isEmpty ? nil : err
            }
        case "background.start":
            let pid = Wire.string(object["pid"])
            let command = Wire.string(object["command"])
            let statusPath = Wire.string(object["status_path"])
            if !pid.isEmpty {
                if let idx = s.backgroundJobs.firstIndex(where: { $0.pid == pid }) {
                    s.backgroundJobs[idx].command = command
                    s.backgroundJobs[idx].state = "running"
                    s.backgroundJobs[idx].exitCode = nil
                    if !statusPath.isEmpty { s.backgroundJobs[idx].statusPath = statusPath }
                } else {
                    s.backgroundJobs.append(BackgroundJob(pid: pid, command: command, state: "running", statusPath: statusPath.isEmpty ? nil : statusPath))
                }
            }
        case "background.update":
            let pid = Wire.string(object["pid"])
            let rawState = Wire.string(object["state"])
            let state = rawState.isEmpty ? "done" : rawState
            let code: Int? = object["exit_code"] == nil ? nil : Wire.int(object["exit_code"])
            let statusPath = Wire.string(object["status_path"])
            if !pid.isEmpty {
                if let idx = s.backgroundJobs.firstIndex(where: { $0.pid == pid }) {
                    s.backgroundJobs[idx].state = state
                    if let code { s.backgroundJobs[idx].exitCode = code }
                    if !statusPath.isEmpty { s.backgroundJobs[idx].statusPath = statusPath }
                } else {
                    s.backgroundJobs.append(BackgroundJob(pid: pid, command: "", state: state, exitCode: code, statusPath: statusPath.isEmpty ? nil : statusPath))
                }
            }
        case "turn.end":
            let pt = saneCount(Wire.int(object["prompt_tokens"]))
            let ct = saneCount(Wire.int(object["completion_tokens"]))
            if pt > 0 { s.ctxTokens = pt + ct }
            let rate = measuredSpeed(
                output: ct,
                reasoning: Wire.int(object["reasoning_tokens"]),
                ms: Wire.int(object["duration_ms"]),
                ttft: Wire.int(object["ttft_ms"]),
                think: Wire.int(object["first_reason_ms"]),
                firstText: Wire.int(object["first_text_ms"]),
                flow: Wire.int(object["flow_ms"])
            )
            if rate > 0 { s.speedRate10 = rate }
        case "user.steer":
            // kiwi injected the steered message into the next turn: it now
            // becomes a real user line at the right point in the transcript.
            if !s.pendingSteers.isEmpty {
                let st = s.pendingSteers.removeFirst()
                s.newAssistantLine = true
                let parsed = UserMessageDisplay.split(st.display, images: st.images)
                s.lines.append(Line(kind: .user, marker: "❯", text: parsed.body, images: parsed.images))
            }
        case "error":
            pushError(&s, Wire.string(object["message"]))
        case "run.end":
            // Sweet's completeChecklist: a normal finish (model gave a final
            // answer with no tool call) closes out stale pending items so the
            // panel does not stay stuck at e.g. 5/6 after the session ended.
            // Errors, aborts and max-turns exits keep the unfinished list.
            if Wire.bool(object["finished"], fallback: false)
                && Wire.int(object["depth"]) == 0
                && Wire.string(object["error"]).isEmpty
                && !s.todos.isEmpty {
                for i in s.todos.indices where s.todos[i].status != "completed" {
                    s.todos[i].status = "completed"
                }
            }
            // Sweet's conclusionDivider: the final answer gets a dim rule above
            // it when the run had tool calls or earlier progress updates.
            let nonEmpty = s.lines.filter {
                $0.kind == .assistant && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if s.runHadTools || nonEmpty.count > 1,
               let last = s.lines.lastIndex(where: {
                   $0.kind == .assistant && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
               }) {
                s.lines[last].dividerBefore = true
            }
            s.runHadTools = false
            let turns = saneCount(Wire.int(object["turns"]))
            let ms = saneCount(Wire.int(object["elapsed_ms"]))
            let pt = saneCount(Wire.int(object["prompt_tokens"]))
            let ct = saneCount(Wire.int(object["completion_tokens"]))
            let total = pt + ct
            let secs = (ms + 500) / 1000
            s.lines.append(Line(kind: .meta, marker: " ", text: "── \(turns) 轮 · \(secs) 秒 · \(TextUtil.fmtThousands(total)) 词元 ──"))
        default:
            break
        }
    }

    /// Same measured reply speed as kiwi/Sweet (tokens/sec * 10): output tokens
    /// over the decode window from the first output of any kind to the end,
    /// with guards against non-streams and bursts. Returns 0 when timing
    /// cannot tell a speed.
    /// Token/time values come straight from kiwi JSON: clamp them before any
    /// arithmetic so a bogus huge number cannot trap on Int overflow.
    private static func saneCount(_ n: Int) -> Int {
        max(0, min(n, 1_000_000_000))
    }

    static func measuredSpeed(output: Int, reasoning: Int, ms: Int, ttft: Int, think: Int, firstText: Int, flow: Int) -> Int {
        let output = saneCount(output)
        let reasoning = saneCount(reasoning)
        let ms = saneCount(ms)
        let ttft = saneCount(ttft)
        let think = saneCount(think)
        let firstText = saneCount(firstText)
        let flow = saneCount(flow)
        if ttft == 0 || ms == 0 { return 0 }
        var tokens = output
        var start = ttft
        let from = ttft
        let answer = output > reasoning ? output - reasoning : 0
        if reasoning > 0 && firstText > 0 {
            if think == 0 {
                tokens = answer
                start = firstText
            } else if reasoning > output {
                return 0
            } else if think < start {
                start = think
            }
        }
        if start >= ms { return 0 }
        let w = ms - start
        if tokens == 0 || w < 100 || Int64(tokens) * 1000 > Int64(w) * 10000 { return 0 }
        let tail = ms > from ? ms - from : 0
        if flow > 0 && Int64(flow) * 4 < Int64(tail) { return 0 }
        // The held-window guard rejects non-stream bursts; when flow timing
        // proves the reply streamed progressively, a short decode window after
        // a long prompt prefill is a real (fast) speed, not a held burst.
        if flow == 0 && w < 1000 && start > 4 * w { return 0 }
        if reasoning > 0 && firstText > 0 {
            let ftDelta = firstText > ttft ? firstText - ttft : 0
            // Double math: even clamped Int64 products can overflow here.
            if Double(answer) * Double(ftDelta) > 20 * Double(reasoning) * Double(tail) { return 0 }
        }
        return Int(Int64(tokens) * 10000 / Int64(w))
    }

    static func bumpTool(_ c: inout ToolCounts, _ name: String) {
        switch name {
        case "bash": c.cmds += 1
        case "read": c.reads += 1
        case "edit", "write": c.edits += 1
        case "search", "grep", "glob", "find", "rg": c.searches += 1
        case "": break
        default: c.other += 1
        }
    }

    public static func pushError(_ s: inout AppState, _ raw: String) {
        var rt = s.runtime
        pushError(&rt, raw)
        s.runtime = rt
    }

    public static func pushError(_ s: inout SessionRuntime, _ raw: String) {
        let title = TextUtil.errTitle(raw)
        let detail = TextUtil.clipPreview(raw, max: 120)
        s.lines.append(Line(kind: .error, marker: "!", text: "\(title)：\(detail)"))
        s.lines.append(Line(kind: .hint, marker: " ", text: TextUtil.errHint(raw)))
    }

    public static func pushOutput(_ s: inout AppState, _ out: String) {
        var rt = s.runtime
        pushOutput(&rt, out)
        s.runtime = rt
    }

    public static func pushOutput(_ s: inout SessionRuntime, _ out: String) {
        let maxLines = 12
        var rest = out
        var shown = 0
        while !rest.isEmpty && shown < maxLines {
            let one = TextUtil.firstLine(rest)
            // Very long lines make SwiftUI text layout crawl; clip for display.
            let shownLine = one.count > 400 ? String(one.prefix(400)) + "…" : one
            s.lines.append(Line(kind: .output, marker: "|", text: shownLine))
            if one.utf8.count >= rest.utf8.count { return }
            rest = String(rest.dropFirst(one.count + 1))
            shown += 1
        }
        if !rest.isEmpty { s.lines.append(Line(kind: .hint, marker: " ", text: "… 输出较长，已截断")) }
    }
}
