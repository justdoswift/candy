import Foundation

/// Pure event -> state reducer, mirroring the kiwi serve --stdio event stream.
public enum EventReducer {
    public static func applyEvent(_ s: inout AppState, _ object: [String: Any]) {
        let ty = Wire.string(object["type"])
        switch ty {
        case "turn.start":
            // Each turn gets its own Sweet-style tool summary and thinking tally.
            s.toolCounts = ToolCounts()
            s.toolSummaryRow = -1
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
            if let last = s.lines.indices.last, s.lines[last].kind == .assistant {
                s.lines[last].text += txt
            } else {
                s.lines.append(Line(kind: .assistant, marker: " ", text: txt))
            }
        case "tool.start":
            let name = Wire.string(object["name"])
            let depth = Wire.int(object["depth"])
            if depth == 0 && !name.isEmpty { s.toolName = name }
            s.toolCounts.running += 1
            upsertSummary(&s)
        case "tool.end":
            let ok = Wire.bool(object["ok"], fallback: true)
            s.toolCounts.running = max(0, s.toolCounts.running - 1)
            if !ok { s.toolCounts.failed += 1 }
            if let arr = object["nested"] as? [[String: Any]], !arr.isEmpty {
                for el in arr { bumpTool(&s.toolCounts, Wire.string(el["tool"])) }
            } else {
                bumpTool(&s.toolCounts, Wire.string(object["name"]))
            }
            if s.toolCounts.running == 0 { s.toolName = "" }
            upsertSummary(&s)
            let err = Wire.string(object["error"])
            if !err.isEmpty {
                s.lines.append(Line(kind: .error, marker: "!", text: "工具执行出错：\(TextUtil.clipPreview(err, max: 120))"))
            }
        case "turn.end":
            let pt = Wire.int(object["prompt_tokens"])
            let ct = Wire.int(object["completion_tokens"])
            let dms = Wire.int(object["duration_ms"])
            if pt > 0 { s.ctxTokens = pt + ct }
            if dms > 0 && ct > 0 { s.speedTPS = ct * 10000 / dms }
        case "error":
            pushError(&s, Wire.string(object["message"]))
        case "run.end":
            let turns = Wire.int(object["turns"])
            let ms = Wire.int(object["elapsed_ms"])
            let pt = Wire.int(object["prompt_tokens"])
            let ct = Wire.int(object["completion_tokens"])
            let total = pt + ct
            let secs = (ms + 500) / 1000
            s.lines.append(Line(kind: .meta, marker: " ", text: "── \(turns) 轮 · \(secs) 秒 · \(TextUtil.fmtThousands(total)) 词元 ──"))
        default:
            break
        }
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

    /// Sweet-style one-line summary: 运行了 1 个命令，查看了 2 个文件，修改了 1 个文件 …
    public static func summaryText(_ c: ToolCounts) -> String {
        var parts: [String] = []
        if c.cmds > 0 { parts.append("运行了 \(c.cmds) 个命令") }
        if c.reads > 0 { parts.append("查看了 \(c.reads) 个文件") }
        if c.searches > 0 { parts.append("搜索了 \(c.searches) 次") }
        if c.edits > 0 { parts.append("修改了 \(c.edits) 个文件") }
        if c.other > 0 { parts.append("调用了 \(c.other) 个工具") }
        if parts.isEmpty { return c.running > 0 ? "正在运行工具" : "调用了 1 个工具" }
        return parts.joined(separator: "，")
    }

    private static func upsertSummary(_ s: inout AppState) {
        let running = s.toolCounts.running > 0
        let failed = s.toolCounts.failed > 0
        let marker = running ? "●" : (failed ? "✗" : "✓")
        let kind: LineKind = running ? .toolActive : .tool
        let text = summaryText(s.toolCounts)
        if s.toolSummaryRow >= 0, s.toolSummaryRow < s.lines.count,
           s.lines[s.toolSummaryRow].kind == .tool || s.lines[s.toolSummaryRow].kind == .toolActive {
            s.lines[s.toolSummaryRow].kind = kind
            s.lines[s.toolSummaryRow].marker = marker
            s.lines[s.toolSummaryRow].text = text
        } else {
            s.lines.append(Line(kind: kind, marker: marker, text: text))
            s.toolSummaryRow = s.lines.count - 1
        }
    }

    public static func pushError(_ s: inout AppState, _ raw: String) {
        let title = TextUtil.errTitle(raw)
        let detail = TextUtil.clipPreview(raw, max: 120)
        s.lines.append(Line(kind: .error, marker: "!", text: "\(title)：\(detail)"))
        s.lines.append(Line(kind: .hint, marker: " ", text: TextUtil.errHint(raw)))
    }

    public static func pushOutput(_ s: inout AppState, _ out: String) {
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
