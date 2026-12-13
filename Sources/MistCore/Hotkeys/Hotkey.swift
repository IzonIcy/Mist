import Foundation
import Carbon.HIToolbox

/// A physical key (keycode) combined with modifiers.
///
/// `keyCode` is a Carbon virtual key code so it round-trips directly with the
/// Carbon event tap. Storing the code makes the mapping layout-independent.
public struct Hotkey: Equatable, Hashable, Sendable {
    public let keyCode: UInt16
    public var modifiers: ModifierMask

    public init(keyCode: UInt16, modifiers: ModifierMask = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// User-readable rendering for logs, e.g. "⌘+8".
    public var description: String {
        var parts: [String] = []
        if modifiers.contains(.command) { parts.append("⌘") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        parts.append(String(keyCode))
        return parts.joined(separator: "+")
    }
}

/// Modifier flags applicable to a hotkey.
public struct ModifierMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let command = ModifierMask(rawValue: 1 << 0)
    public static let option = ModifierMask(rawValue: 1 << 1)
    public static let control = ModifierMask(rawValue: 1 << 2)
    public static let shift = ModifierMask(rawValue: 1 << 3)
}

/// A named, configured binding: which key triggers which command.
public struct HotkeyConfiguration: Equatable, Sendable {
    public var name: String
    public var key: Hotkey
    public var action: String

    public init(name: String, key: Hotkey, action: String) {
        self.name = name
        self.key = key
        self.action = action
    }
}

/// Owns the live hotkey bindings.
public final class HotkeyManager {
    public init() {}

    private let lock = NSLock()
    private var map: [Hotkey: String] = [:]

    /// Replaces all bindings. Throws `MistError.hotkeyConflict` if two
    /// bindings claim the same `Hotkey`.
    public func setBindings(_ bindings: [HotkeyConfiguration]) throws {
        var byKey: [Hotkey: String] = [:]
        for binding in bindings {
            if let existing = byKey[binding.key] {
                throw MistError.hotkeyConflict(key: binding.key.description,
                                               firstAction: existing,
                                               secondAction: binding.action)
            }
            byKey[binding.key] = binding.action
        }

        lock.lock()
        defer { lock.unlock() }
        map = byKey
    }

    /// Returns the action bound to the given key, if any.
    public func action(for key: Hotkey) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return map[key]
    }
}
