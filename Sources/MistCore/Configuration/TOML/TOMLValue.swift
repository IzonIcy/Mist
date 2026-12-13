import Foundation

/// A value in a TOML document.
///
/// Being an enum rather than a bag of `Any` means the parser and the config
/// mapper can `switch` over it exhaustively.
public indirect enum TOMLValue: Equatable, Sendable {
    case string(String)
    case integer(Int64)
    case float(Double)
    case bool(Bool)
    case array([TOMLValue])
    case table(TOMLTable)
}

/// An ordered map of TOML keys to values.
///
/// `Dictionary` has no ordering guarantee, but diagnostics and round-tripping
/// want insertion order, so this wraps an ordered key list plus a store.
public struct TOMLTable: Equatable, Sendable {
    /// Keys in the order they appeared in source.
    public private(set) var keys: [String]
    /// The values, keyed by name.
    private var storage: [String: TOMLValue]

    public init() {
        self.keys = []
        self.storage = [:]
    }

    /// Inserts or replaces `value` for `key`.
    public mutating func set(_ value: TOMLValue, forKey key: String) {
        if storage[key] == nil {
            keys.append(key)
        }
        storage[key] = value
    }

    /// Reads a value, or `nil` if absent.
    public func value(forKey key: String) -> TOMLValue? {
        storage[key]
    }

    /// Reads a string value if present and a string.
    public func string(forKey key: String) -> String? {
        guard case let .string(value) = storage[key] else { return nil }
        return value
    }

    /// Reads an integer value if present and an integer.
    public func integer(forKey key: String) -> Int64? {
        guard case let .integer(value) = storage[key] else { return nil }
        return value
    }

    /// Reads a float value if present and a float.
    public func float(forKey key: String) -> Double? {
        guard case let .float(value) = storage[key] else { return nil }
        return value
    }

    /// Reads a boolean value if present and a boolean.
    public func bool(forKey key: String) -> Bool? {
        guard case let .bool(value) = storage[key] else { return nil }
        return value
    }
}

/// A fully parsed TOML document: its root table plus the path the source was
/// read from (useful for diagnostics and hot reload).
public struct TOMLDocument: Equatable, Sendable {
    public var root: TOMLTable
    public var sourceName: String

    public init(root: TOMLTable = TOMLTable(), sourceName: String = "<memory>") {
        self.root = root
        self.sourceName = sourceName
    }
}
