import Foundation

/// The root error type for every failure the app knows how to name.
public enum MistError: Error, CustomStringConvertible {
    /// A file could not be read.
    case readFailed(path: String, underlying: Error)

    /// TOML source could not be parsed. `field` names the offending key and
    /// `line` is 1-based; both are optional when the failure is structural.
    case configParseFailed(field: String?, line: Int?, message: String)

    /// Configuration parsed but failed semantic validation.
    case invalidConfiguration(String)

    /// A required accessibility operation failed. Never crashes; callers catch
    /// and downgrade.
    case accessibility(description: String, underlying: Error?)

    /// Two distinct actions claim the same hotkey.
    case hotkeyConflict(key: String, firstAction: String, secondAction: String)

    public var description: String {
        switch self {
        case let .readFailed(path, underlying):
            return "Could not read '\(path)': \(underlying)"
        case let .configParseFailed(field, line, message):
            var out = "Invalid TOML"
            if let field { out += " (field '\(field)')" }
            if let line { out += " at line \(line)" }
            return "\(out): \(message)"
        case let .invalidConfiguration(message):
            return "Invalid configuration: \(message)"
        case let .accessibility(description, underlying):
            var out = "Accessibility failure: \(description)"
            if let underlying { out += " (\(underlying))" }
            return out
        case let .hotkeyConflict(key, firstAction, secondAction):
            return "Hotkey \(key) is bound to both '\(firstAction)' and '\(secondAction)'"
        }
    }
}
