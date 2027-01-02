import Foundation

/// Append-only JSONL trace for the kiwi subprocess lifecycle.
///
/// Always on, on purpose: an unexpected interruption must leave evidence on
/// disk even when the UI has nowhere to show it. Every line is written with a
/// single append + close so a crash or SIGKILL of Candy still leaves every
/// event emitted before it (no buffering in user space).
public final class KiwiTrace: @unchecked Sendable {
    public let dir: String
    private let lock = NSLock()

    public init(dir: String) { self.dir = dir }

    /// Trace directory for a client env:
    /// CANDY_TRACE_DIR → CANDY_HOME/logs → (under XCTest) a temp dir →
    /// ~/Library/Application Support/Candy/logs.
    public static func defaultDir(env: [String: String]) -> String {
        if let d = env["CANDY_TRACE_DIR"], !d.isEmpty { return d }
        if let h = env["CANDY_HOME"], !h.isEmpty { return h + "/logs" }
        if env["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil {
            return NSTemporaryDirectory() + "candy-trace-tests"
        }
        if let h = env["HOME"], !h.isEmpty { return h + "/Library/Application Support/Candy/logs" }
        return NSTemporaryDirectory() + "candy-trace"
    }

    private static func day() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// Writes one event line. Fields are JSON-serialized as-is; anything that
    /// is not JSON-serializable is stringified instead of dropping the event.
    public func emit(_ event: String, _ fields: [String: Any] = [:]) {
        var obj: [String: Any] = [
            "ts": ISO8601DateFormatter().string(from: Date()),
            "event": event,
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
        ]
        for (k, v) in fields { obj[k] = v }
        var data: Data
        if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) {
            data = d
        } else {
            var flat: [String: Any] = ["ts": obj["ts"]!, "event": event]
            for (k, v) in fields { flat[k] = String(describing: v) }
            guard let d = try? JSONSerialization.data(withJSONObject: flat, options: [.sortedKeys]) else { return }
            data = d
        }
        data.append(10)
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir) {
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let path = dir + "/kiwi-trace-" + KiwiTrace.day() + ".jsonl"
        if !fm.fileExists(atPath: path) {
            fm.createFile(atPath: path, contents: nil)
        }
        guard let fh = FileHandle(forWritingAtPath: path) else { return }
        defer { try? fh.close() }
        _ = try? fh.seekToEnd()
        try? fh.write(contentsOf: data)
    }

    /// Reads back every trace line in the directory (oldest first). Used by
    /// tests and by post-mortem tooling.
    public static func readAll(dir: String) -> [[String: Any]] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        var out: [[String: Any]] = []
        for n in names.sorted() where n.hasPrefix("kiwi-trace-") && n.hasSuffix(".jsonl") {
            guard let text = try? String(contentsOfFile: dir + "/" + n, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                if let d = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    out.append(o)
                }
            }
        }
        return out
    }
}
