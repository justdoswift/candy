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
                let content = (try? String(contentsOfFile: a.path, encoding: .utf8)) ?? ""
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
