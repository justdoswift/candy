import Foundation

public enum AttachmentKind: String, Sendable, Equatable {
    case image
    case file
}

/// A local image or text file picked by the user and sent with the next prompt.
public struct Attachment: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let kind: AttachmentKind
    public let path: String
    public let name: String

    public init(id: UUID = UUID(), kind: AttachmentKind, path: String, name: String) {
        self.id = id
        self.kind = kind
        self.path = path
        self.name = name
    }

    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp"]

    public static func make(path: String) -> Attachment {
        let ext = (path as NSString).pathExtension.lowercased()
        let kind: AttachmentKind = imageExtensions.contains(ext) ? .image : .file
        return Attachment(kind: kind, path: path, name: (path as NSString).lastPathComponent)
    }

    /// When a clipboard only carries the plain-text path of an existing local
    /// image (WeWork copies the screenshot path before the image data is
    /// available), return that path so ⌘V can attach it instead of pasting
    /// the path into the composer. Only single-line, existing image files
    /// qualify; ordinary text and non-image paths stay plain text.
    public static func existingPastedImagePath(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\n"), !trimmed.contains("\r") else { return nil }
        var path = trimmed
        if let url = URL(string: trimmed), url.isFileURL { path = url.path }
        guard path.hasPrefix("/") else { return nil }
        let ext = (path as NSString).pathExtension.lowercased()
        guard imageExtensions.contains(ext) else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        return path
    }
}

public struct TodoItem: Sendable, Equatable {
    public var text: String
    /// pending | in_progress | completed
    public var status: String

    public init(text: String, status: String) {
        self.text = text
        self.status = status
    }
}

public struct BackgroundJob: Sendable, Equatable {
    public var pid: String
    public var command: String
    /// running | done | failed
    public var state: String
    public var exitCode: Int?
    /// File kiwi writes the exit code to when the job exits (optional).
    public var statusPath: String?

    public init(pid: String, command: String, state: String, exitCode: Int? = nil, statusPath: String? = nil) {
        self.pid = pid
        self.command = command
        self.state = state
        self.exitCode = exitCode
        self.statusPath = statusPath
    }

    /// Applies the status file written by kiwi when the background job exits.
    /// Covers jobs whose completion event never reached the client (for
    /// example the kiwi process exited right after the turn ended).
    public func reconciledWithStatusFile() -> BackgroundJob {
        guard state == "running", let path = statusPath, !path.isEmpty else { return self }
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return self }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let code = Int(trimmed) else { return self }
        var job = self
        job.state = code == 0 ? "done" : "failed"
        job.exitCode = code
        return job
    }
}

/// Reconciles background jobs with their status files and drops jobs that
/// finished more than `grace` seconds ago, so the panel closes itself once
/// everything is done instead of listing finished jobs forever.
public enum BackgroundJobReconciler {
    /// - Parameters:
    ///   - jobs: the session's current background jobs.
    ///   - finishedAt: per-pid timestamp of when a job was first seen finished.
    ///     Updated in place: stamped with `now` for newly finished jobs and
    ///     cleared for jobs that are still running.
    ///   - now: current time (injected so tests do not sleep).
    ///   - grace: how long a finished job stays visible before being dropped.
    /// - Returns: the jobs to keep, with status files applied.
    public static func step(jobs: [BackgroundJob], finishedAt: inout [String: Date], now: Date, grace: TimeInterval) -> [BackgroundJob] {
        var out: [BackgroundJob] = []
        for raw in jobs {
            let job = raw.reconciledWithStatusFile()
            if job.state == "running" {
                finishedAt.removeValue(forKey: job.pid)
                out.append(job)
                continue
            }
            let t = finishedAt[job.pid] ?? now
            if now.timeIntervalSince(t) >= grace {
                finishedAt.removeValue(forKey: job.pid)
                continue
            }
            finishedAt[job.pid] = t
            out.append(job)
        }
        return out
    }
}

/// Splits a user message into the text the user typed and the image files
/// attached to it. kiwi stores an attachment as a "[Image: /path]" note
/// (followed by a model-facing vision description) inside the message text;
/// Candy's local send display uses "[图片 N: name]" tokens instead, whose
/// paths are carried separately.
public enum UserMessageDisplay {
    public static func split(_ text: String, images: [String] = []) -> (body: String, images: [String]) {
        if let r = text.range(of: "[Image: ") {
            var paths: [String] = []
            var rest = text[r.lowerBound...]
            while let m = rest.range(of: "[Image: ") {
                let after = rest[m.upperBound...]
                guard let close = after.firstIndex(of: "]") else { break }
                let p = String(after[..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !p.isEmpty { paths.append(p) }
                rest = after[after.index(after: close)...]
            }
            let body = String(text[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (body, paths)
        }
        var body = text
        while let r = body.range(of: "[图片 ") {
            guard let close = body[r.lowerBound...].firstIndex(of: "]") else { break }
            var head = String(body[..<r.lowerBound])
            if head.hasSuffix(" ") { head.removeLast() }
            body = head + String(body[close...].dropFirst())
        }
        return (body.trimmingCharacters(in: .whitespacesAndNewlines), images)
    }
}

public struct AttachmentPayload: Sendable, Equatable {
    public var display: String
    public var prompt: String
    public var images: [String]
}

/// Turns picked attachments into what the user sees (display) and what kiwi
/// receives (prompt with file contents appended, image paths separately).
/// Mirrors kiwi's own TUI behaviour.
public enum AttachmentBuilder {
    public static let maxFileChars = 120_000

    /// Reads at most `maxChars` characters (+1 to know it was truncated)
    /// worth of bytes instead of loading a multi-GB file into memory. Called
    /// from the main actor during send, so the bound also protects the UI.
    private static func readBounded(_ path: String, maxChars: Int) -> String {
        guard maxChars > 0, let fh = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? fh.close() }
        let byteLimit = maxChars * 4 + 4
        let data = (try? fh.read(upToCount: byteLimit)) ?? Data()
        return String(String(decoding: data, as: UTF8.self).prefix(maxChars + 1))
    }

    public static func clipMiddle(_ text: String, max: Int) -> String {
        guard text.count > max else { return text }
        let head = max / 2
        let tail = max - head
        return String(text.prefix(head)) + "\n…（内容过长，已截断）…\n" + String(text.suffix(tail))
    }

    public static func build(prompt: String, attachments: [Attachment]) -> AttachmentPayload {
        let base = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let empty = base.isEmpty && !attachments.isEmpty
        var display = empty ? "" : prompt
        var wire = empty ? "" : prompt
        var images: [String] = []
        var ai = 0
        var fi = 0
        for a in attachments {
            switch a.kind {
            case .image:
                ai += 1
                images.append(a.path)
                display += (display.isEmpty ? "" : " ") + "[图片 \(ai): \(a.name)]"
            case .file:
                fi += 1
                let content = readBounded(a.path, maxChars: maxFileChars)
                let clipped = clipMiddle(content, max: maxFileChars)
                wire += (wire.isEmpty ? "" : "\n\n") + "[文件：\(a.path)]\n" + clipped + "\n"
                display += (display.isEmpty ? "" : " ") + "[文件 \(fi): \(a.name)]"
            }
        }
        if !attachments.isEmpty {
            if wire.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { wire = "请查看附件。" }
            if display.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { display = "请查看附件。" }
        }
        return AttachmentPayload(display: display, prompt: wire, images: images)
    }
}
