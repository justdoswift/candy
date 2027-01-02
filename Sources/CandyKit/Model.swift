import Foundation

public enum LineKind: String, Sendable, Equatable {
    case user
    case assistant
    case toolActive = "tool_active"
    case tool
    case nested
    case output
    case meta
    case hint
    case error
    case gap
}

public struct Line: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var kind: LineKind
    public var marker: String
    public var text: String
    public var duration: String?
    /// Draw a dim rule above this row (the final answer after progress/tools).
    public var dividerBefore: Bool
    /// Local image files attached to a user message (rendered as thumbnails).
    public var images: [String]

    public init(id: UUID = UUID(), kind: LineKind, marker: String, text: String, duration: String? = nil, dividerBefore: Bool = false, images: [String] = []) {
        self.id = id
        self.kind = kind
        self.marker = marker
        self.text = text
        self.duration = duration
        self.dividerBefore = dividerBefore
        self.images = images
    }
}

public struct SessionRow: Identifiable, Sendable, Equatable {
    public let id: String
    public var title: String
    public var messages: Int

    public init(id: String, title: String, messages: Int) {
        self.id = id
        self.title = title
        self.messages = messages
    }
}

public struct ModelRow: Identifiable, Sendable, Equatable {
    public let id: String
    public var context: Int

    public init(id: String, context: Int) {
        self.id = id
        self.context = context
    }
}

public struct SkillRow: Identifiable, Sendable, Equatable {
    public var id: String { name }
    public let name: String
    public let description: String

    public init(name: String, description: String) {
        self.name = name
        self.description = description
    }
}

public struct ProjectRow: Identifiable, Sendable, Equatable {
    public var id: String { path }
    public let name: String
    public let path: String

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

public enum SessionPlace: String, Codable, Sendable, Equatable {
    case active
    case idle
    case archived
}

public struct SessionMeta: Codable, Sendable, Equatable {
    public var project: String?
    public var place: SessionPlace

    public init(project: String? = nil, place: SessionPlace = .active) {
        self.project = project
        self.place = place
    }
}

public enum SettingsTab: String, Sendable, CaseIterable {
    case general
    case theme
    case archive
    case about

    public var title: String {
        switch self {
        case .general: "通用"
        case .theme: "主题"
        case .archive: "归档"
        case .about: "关于"
        }
    }

    public var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .theme: "paintpalette"
        case .archive: "archivebox"
        case .about: "info.circle"
        }
    }
}

public enum RunStatus: String, Sendable, Equatable {
    case ready
    case running
    case stopping
    case stopped
    case error

    public var label: String {
        switch self {
        case .ready: "就绪"
        case .running: "运行中"
        case .stopping: "停止中"
        case .stopped: "已停止"
        case .error: "出错"
        }
    }

    public var marker: String {
        switch self {
        case .ready: "●"
        case .running: "◐"
        case .stopping: "…"
        case .stopped: "■"
        case .error: "✕"
        }
    }
}
