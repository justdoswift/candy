import Foundation

public enum TextUtil {
    public static func firstLine(_ s: String) -> String {
        if let i = s.firstIndex(of: "\n") { return String(s[..<i]) }
        return s
    }

    public static func clipUTF8(_ s: String, max: Int) -> String {
        if s.utf8.count <= max { return s }
        var cut = s.startIndex
        var count = 0
        for idx in s.indices {
            let next = s.index(after: idx)
            let n = s.utf8.distance(from: idx, to: next)
            if count + n > max { break }
            count += n
            cut = next
        }
        return String(s[..<cut]) + "…"
    }

    public static func clipPreview(_ s: String, max: Int) -> String {
        clipUTF8(firstLine(s), max: max)
    }

    public static func fmtThousands(_ n: Int) -> String {
        let digits = String(n)
        var out = ""
        let len = digits.count
        for (i, ch) in digits.enumerated() {
            if i > 0 && (len - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return out
    }

    /// Context usage percentage, rounded like kiwi: (used*100 + window/2) / window.
    public static func contextPct(tokens: Int, window: Int) -> Int {
        guard window > 0, tokens > 0 else { return 0 }
        // tokens/window come from kiwi JSON: do the math in Int64 with a
        // bounded numerator so absurd values cannot trap on overflow.
        let used = Int64(min(tokens, Int.max / 200))
        let win = Int64(window)
        let pct = (used * 100 + win / 2) / win
        return pct > Int64(Int.max) ? Int.max : Int(pct)
    }

    /// Composer context-ring tooltip: percentage, raw token counts, and the
    /// autocompact trigger percentage (or 关闭 when disabled).
    public static func contextTooltip(tokens: Int, window: Int, autocompactPct: Int) -> String {
        let pct = contextPct(tokens: tokens, window: window)
        let raw = window > 0 ? "（\(fmtThousands(tokens)) / \(fmtThousands(window))）" : ""
        let ac = autocompactPct > 0 ? "\(autocompactPct)% 触发" : "关闭"
        return "上下文 \(pct)%\(raw) · 自动压缩 \(ac)"
    }

    /// Formats tenths of tokens/sec like kiwi: 123词元/秒, 1.2K词元/秒.
    public static func fmtSpeed(_ rate10: Int) -> String {
        if rate10 <= 0 { return "--" }
        if rate10 < 9995 { return "\((rate10 + 5) / 10)词元/秒" }
        if rate10 < 999500 {
            let kt = (rate10 + 500) / 1000
            return "\(kt / 10).\(kt % 10)K词元/秒"
        }
        let k = (rate10 + 5000) / 10000
        return "\(k)K词元/秒"
    }

    public static func trimSlash(_ p: String) -> String {
        var s = p
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    public static func pathBase(_ p: String) -> String {
        let s = trimSlash(p)
        guard let slash = s.lastIndex(of: "/") else { return s }
        return String(s[s.index(after: slash)...])
    }

    /// Splits a trailing "  412ms ✓" duration off a tool or nested row.
    public static func splitDuration(_ text: String) -> (String, String) {
        guard let range = text.range(of: "  ", options: .backwards) else { return (text, "") }
        let tail = String(text[range.upperBound...])
        let chars = Array(tail)
        guard chars.count >= 3, chars.count <= 14, let last = chars.last, last == "✓" || last == "✗" else {
            return (text, "")
        }
        return (String(text[..<range.lowerBound]), tail)
    }

    public static func splitCall(_ text: String) -> (String, String) {
        if let i = text.firstIndex(of: "(") {
            return (String(text[..<i]), String(text[i...]))
        }
        return (text, "")
    }

    public static func shortModel(_ id: String) -> String {
        if let slash = id.lastIndex(of: "/") { return String(id[id.index(after: slash)...]) }
        return id
    }

    public static func hasSub(_ h: String, _ n: String) -> Bool {
        if n.isEmpty { return true }
        return h.contains(n)
    }

    public static func errTitle(_ raw: String) -> String {
        if hasSub(raw, "401") || hasSub(raw, "unauthorized") || hasSub(raw, "Unauthorized") { return "凭据无效" }
        if hasSub(raw, "403") { return "没有权限" }
        if hasSub(raw, "429") { return "请求过于频繁" }
        if hasSub(raw, "HTTP 5") { return "模型服务暂时不可用" }
        if hasSub(raw, "transport") { return "无法连接到模型服务" }
        if hasSub(raw, "finish_reason") { return "流式响应中断" }
        if hasSub(raw, "等待超过") { return "运行被中断" }
        if hasSub(raw, "连接中断") { return "连接中断" }
        return "请求失败"
    }

    public static func errHint(_ raw: String) -> String {
        if hasSub(raw, "401") || hasSub(raw, "unauthorized") || hasSub(raw, "Unauthorized") || hasSub(raw, "403") {
            return "检查 KIWI_API_KEY 后重试，或重新发送上一条消息。"
        }
        if hasSub(raw, "429") { return "稍等片刻，再重新发送上一条消息。" }
        if hasSub(raw, "HTTP 5") { return "服务端暂时出错，稍后重新发送上一条消息。" }
        if hasSub(raw, "transport") { return "检查 KIWI_BASE_URL 与网络后重试。" }
        if hasSub(raw, "finish_reason") { return "重新发送上一条消息即可继续。" }
        if hasSub(raw, "等待超过") || hasSub(raw, "连接中断") {
            return "原因已写入 Candy 的 logs/kiwi-trace-*.jsonl，重新发送上一条消息即可继续。"
        }
        return "检查 KIWI_BASE_URL 与 KIWI_API_KEY 后重试。"
    }

    public static func abbreviatePath(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !path.isEmpty else { return "" }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    public static func projectsDir(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let h = env["CANDY_HOME"], !h.isEmpty { return h }
        if let h = env["HOME"], !h.isEmpty { return h + "/Library/Application Support/Candy" }
        return ""
    }

    /// Pasted clipboard images live next to the app data (not in tmp) so a
    /// message's thumbnail keeps working after the temp directory is pruned.
    public static func attachmentsDir(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let base = projectsDir(env: env)
        return base.isEmpty ? NSTemporaryDirectory() + "candy-attachments" : base + "/attachments"
    }

    public static func projectsFile(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let d = projectsDir(env: env)
        return d.isEmpty ? "" : d + "/projects.txt"
    }
}
