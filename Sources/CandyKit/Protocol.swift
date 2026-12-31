import Foundation

public enum Wire {
    /// Encodes a single JSON object on one line (no trailing newline).
    public static func encode(_ object: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    public static func string(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    public static func int(_ value: Any?) -> Int {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) ?? 0 }
        return 0
    }

    public static func bool(_ value: Any?, fallback: Bool) -> Bool {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return fallback
    }

    public static func parse(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public static func sessions(fromResponse object: [String: Any]) -> [SessionRow] {
        guard let arr = object["result"] as? [[String: Any]] else { return [] }
        return arr.compactMap { el in
            let id = string(el["id"])
            guard !id.isEmpty else { return nil }
            return SessionRow(id: id, title: string(el["title"]), messages: int(el["messages"]))
        }
    }

    public static func models(fromResponse object: [String: Any]) -> [ModelRow] {
        guard let result = object["result"] as? [String: Any],
              let arr = result["models"] as? [[String: Any]] else { return [] }
        return arr.compactMap { el in
            let id = string(el["id"])
            guard !id.isEmpty else { return nil }
            return ModelRow(id: id, context: int(el["context"]))
        }
    }

    public static func resultString(_ object: [String: Any], key: String) -> String {
        guard let result = object["result"] as? [String: Any] else { return "" }
        return string(result[key])
    }

    public static func resultString(_ object: [String: Any]) -> String {
        string(object["result"])
    }

    public static func messages(fromResponse object: [String: Any]) -> [Line] {
        guard let arr = object["result"] as? [[String: Any]] else { return [] }
        var out: [Line] = []
        for m in arr {
            let role = string(m["role"])
            let content = string(m["content"])
            guard !content.isEmpty else { continue }
            if role == "user" {
                out.append(Line(kind: .user, marker: "❯", text: content))
            } else if role == "assistant" {
                out.append(Line(kind: .assistant, marker: " ", text: content))
                out.append(Line(kind: .gap, marker: " ", text: ""))
            }
        }
        return out
    }

    public static func nestedLines(from object: [String: Any]) -> [Line] {
        guard let arr = object["nested"] as? [[String: Any]] else { return [] }
        return arr.map { el in
            let tool = string(el["tool"])
            let ms = int(el["ms"])
            let args = string(el["args"])
            let ok = bool(el["ok"], fallback: true)
            let mark = ok ? "✓" : "✗"
            let pv = TextUtil.clipPreview(args, max: 60)
            return Line(kind: .nested, marker: "└", text: "\(tool)(\(pv))  \(ms)ms \(mark)")
        }
    }

    public static func requestList(id: Int) -> String {
        encode(["id": id, "method": "session.list"])
    }

    public static func requestNew(id: Int) -> String {
        encode(["id": id, "method": "session.new"])
    }

    public static func requestLoad(id: Int, session: String) -> String {
        encode(["id": id, "method": "session.load", "session": session])
    }

    public static func requestSteer(id: Int, session: String, prompt: String, images: [String] = []) -> String {
        var body: [String: Any] = [
            "id": id,
            "method": "session.steer",
            "session": session,
            "prompt": prompt,
        ]
        if !images.isEmpty {
            body["images"] = images.joined(separator: "\n")
        }
        return encode(body)
    }

    public static func requestSend(id: Int, session: String, prompt: String, maxTurns: Int, model: String, images: [String] = []) -> String {
        var body: [String: Any] = [
            "id": id,
            "method": "session.send",
            "session": session,
            "prompt": prompt,
            "max_turns": maxTurns,
            "model": model,
        ]
        if !images.isEmpty {
            // kiwi serve reads newline-separated image paths.
            body["images"] = images.joined(separator: "\n")
        }
        return encode(body)
    }
}
