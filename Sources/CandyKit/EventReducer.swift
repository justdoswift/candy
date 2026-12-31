import Foundation

/// Pure event -> state reducer, mirroring the kiwi serve --stdio event stream.
public enum EventReducer {
    public static func applyEvent(_ s: inout AppState, _ object: [String: Any]) {
        let ty = Wire.string(object["type"])
        switch ty {
        case "text.delta":
            let txt = Wire.string(object["text"])
            if let last = s.lines.indices.last, s.lines[last].kind == .assistant {
                s.lines[last].text += txt
            } else {
                s.lines.append(Line(kind: .assistant, marker: " ", text: txt))
            }
        case "tool.start":
            let name = Wire.string(object["name"])
            let args = Wire.string(object["args"])
            let pv = TextUtil.clipPreview(args, max: 80)
            s.lines.append(Line(kind: .toolActive, marker: "◌", text: "\(name)(\(pv))"))
            s.toolRow = s.lines.count - 1
        case "tool.end":
            let ok = Wire.bool(object["ok"], fallback: true)
            let ms = Wire.int(object["duration_ms"])
            let mark = ok ? "✓" : "✗"
            if s.toolRow >= 0, s.toolRow < s.lines.count {
                s.lines[s.toolRow].kind = .tool
                s.lines[s.toolRow].marker = "●"
                s.lines[s.toolRow].text += "  \(ms)ms \(mark)"
            }
            s.toolRow = -1
            s.lines.append(contentsOf: Wire.nestedLines(from: object))
            let err = Wire.string(object["error"])
            if !err.isEmpty {
                s.lines.append(Line(kind: .error, marker: "!", text: "工具执行出错：\(TextUtil.clipPreview(err, max: 120))"))
            }
            let out = Wire.string(object["output"])
            if !out.isEmpty { pushOutput(&s, out) }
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
