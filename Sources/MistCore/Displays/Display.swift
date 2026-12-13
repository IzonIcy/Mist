import Foundation
import CoreGraphics

/// A display (a "screen" in macOS terms) as Mist understands it.
public struct Display: Identifiable, Equatable, Sendable {
    /// Stable identifier (CGDirectDisplayID) as a string.
    public let id: String
    /// Bounds in points (already flipped to top-left-origin for the layout rect).
    public let frame: CGRect
    /// The workspace currently assigned to this display, if any.
    public var workspaceID: String?
}

/// Manages the set of connected displays.
///
/// It maps `CGDirectDisplayID` changes to a tidy model and survives unplug and
/// plug events without losing window→workspace associations, which live on the
/// workspace side keyed by the stable display id.
public final class DisplayManager {
    private let lock = NSLock()
    private var store: [String: Display] = [:]

    public init() {}

    public var displays: [Display] {
        lock.lock()
        defer { lock.unlock() }
        return Array(store.values).sorted { $0.frame.minX < $1.frame.minX }
    }

    public func reconcile(_ displays: [Display]) {
        lock.lock()
        // `uniquingKeysWith` rather than `uniqueKeysWithValues`, which traps on a
        // duplicate id. Display ids come from WindowServer, but a crash is not
        // an acceptable way to find out. Last one wins, matching WindowManager.
        store = Dictionary(displays.map { ($0.id, $0) }, uniquingKeysWith: { _, newer in newer })
        lock.unlock()
    }

    public func assign(workspace: String, to displayID: String) {
        lock.lock()
        guard var display = store[displayID] else {
            lock.unlock()
            return
        }
        display.workspaceID = workspace
        store[displayID] = display
        lock.unlock()
    }
}
