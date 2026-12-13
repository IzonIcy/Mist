import Foundation

/// What the app sends back for one command.
///
/// Every reply is one JSON object on one line, so a shell caller can pipe it to
/// `jq` and a person can read it without one.
public struct MistResponse: Encodable, Equatable, Sendable {
    public var ok: Bool
    public var message: String
    public var state: MistState?

    public init(ok: Bool, message: String, state: MistState? = nil) {
        self.ok = ok
        self.message = message
        self.state = state
    }

    public static func failure(_ message: String) -> MistResponse {
        MistResponse(ok: false, message: message)
    }

    public func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"message":"could not encode response","ok":false}"#
        }
        return text
    }
}

/// The snapshot `query` returns: what Mist believes about windows and
/// workspaces right now, in stable id order.
public struct MistState: Encodable, Equatable, Sendable {
    public var activeWorkspace: String?
    public var windows: [MistWindowState]
    public var workspaces: [MistWorkspaceState]

    public init(activeWorkspace: String?,
                windows: [MistWindowState],
                workspaces: [MistWorkspaceState]) {
        self.activeWorkspace = activeWorkspace
        self.windows = windows
        self.workspaces = workspaces
    }
}

public struct MistWindowState: Encodable, Equatable, Sendable {
    public var id: String
    public var app: String
    public var title: String
    public var floating: Bool
    public var workspace: String?
    public var frame: MistRect

    public init(id: String, app: String, title: String, floating: Bool, workspace: String?, frame: MistRect) {
        self.id = id
        self.app = app
        self.title = title
        self.floating = floating
        self.workspace = workspace
        self.frame = frame
    }
}

/// A window frame as the window server reports it, in top-left origin points.
public struct MistRect: Encodable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct MistWorkspaceState: Encodable, Equatable, Sendable {
    public var id: String
    public var active: Bool
    public var layout: String
    public var windows: Int

    public init(id: String, active: Bool, layout: String, windows: Int) {
        self.id = id
        self.active = active
        self.layout = layout
        self.windows = windows
    }
}
