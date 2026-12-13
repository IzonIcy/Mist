import Foundation

/// One instruction a client can send to the running app.
///
/// The grammar mirrors the CLI surface documented in the README, and parsing is
/// pure so a bad command is rejected before anything touches a window.
public enum MistCommand: Equatable, Sendable {
    case focus(FocusDirection)
    case split
    case resize(TreeOrientation, CGFloat)
    case toggleFloat
    case workspaceFocus(String)
    case workspaceMove(String)
    case query
    case reloadConfig
}

public enum MistCommandError: Error, Equatable, Sendable {
    case empty
    case unknownVerb(String)
    case missingArgument(String)
    case unknownDirection(String)
    case unknownWorkspaceOperation(String)
    case badNumber(String)

    public var message: String {
        switch self {
        case .empty:
            return "expected a command"
        case .unknownVerb(let verb):
            return "unknown command '\(verb)'"
        case .missingArgument(let verb):
            return "'\(verb)' needs an argument"
        case .unknownDirection(let direction):
            return "unknown direction '\(direction)'"
        case .unknownWorkspaceOperation(let operation):
            return "unknown workspace operation '\(operation)'"
        case .badNumber(let value):
            return "'\(value)' is not a positive number of points"
        }
    }
}

extension MistCommand {
    /// Parses one command line, the same text the `mist` CLI accepts.
    ///
    /// ```text
    /// focus left|right|up|down
    /// float toggle
    /// workspace focus <id>
    /// workspace move <id>
    /// query
    /// reload
    /// ```
    public static func parse(_ line: String) -> Result<MistCommand, MistCommandError> {
        let words = line.split(separator: " ").map(String.init)
        guard let verb = words.first else { return .failure(.empty) }

        switch verb {
        case "focus":
            guard words.count > 1 else { return .failure(.missingArgument("focus")) }
            guard let direction = FocusDirection(word: words[1]) else {
                return .failure(.unknownDirection(words[1]))
            }
            return .success(.focus(direction))
        case "split":
            return .success(.split)
        case "resize":
            guard words.count > 1 else { return .failure(.missingArgument("resize")) }
            guard let direction = FocusDirection(word: words[1]) else {
                return .failure(.unknownDirection(words[1]))
            }
            let points: CGFloat
            if words.count > 2 {
                guard let parsed = Double(words[2]), parsed > 0 else {
                    return .failure(.badNumber(words[2]))
                }
                points = CGFloat(parsed)
            } else {
                points = 40
            }
            return .success(.resize(direction.orientation, direction.grows ? points : -points))
        case "float":
            guard words.count > 1 else { return .failure(.missingArgument("float")) }
            guard words[1] == "toggle" else { return .failure(.unknownVerb("float \(words[1])")) }
            return .success(.toggleFloat)
        case "workspace":
            guard words.count > 1 else { return .failure(.missingArgument("workspace")) }
            switch words[1] {
            case "focus", "move":
                guard words.count > 2 else { return .failure(.missingArgument("workspace \(words[1])")) }
                return .success(words[1] == "focus" ? .workspaceFocus(words[2]) : .workspaceMove(words[2]))
            default:
                return .failure(.unknownWorkspaceOperation(words[1]))
            }
        case "query":
            return .success(.query)
        case "reload":
            return .success(.reloadConfig)
        default:
            return .failure(.unknownVerb(verb))
        }
    }
}

extension FocusDirection {
    /// Which axis a resize moves along, and whether it grows or shrinks.
    var orientation: TreeOrientation {
        self == .left || self == .right ? .horizontal : .vertical
    }

    var grows: Bool {
        self == .right || self == .down
    }

    init?(word: String) {
        switch word {
        case "left": self = .left
        case "right": self = .right
        case "up": self = .up
        case "down": self = .down
        default: return nil
        }
    }
}
