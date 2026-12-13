import Foundation
import CoreGraphics

/// The live model of one managed window.
///
/// It is deliberately a thin, app-agnostic projection of an accessibility
/// element. Direct `AXUIElement` manipulation lives in the Accessibility module;
/// this type holds only the facts the layout needs.
public struct Window: Identifiable, Hashable, Sendable {
    public let id: String
    /// Display identifier the window currently lives on.
    public let displayIdentifier: String?
    public let appName: String
    public let title: String
    public let bundleID: String
    public var frame: CGRect
    /// Whether the window is floating (not placed by the layout engine).
    public var isFloating: Bool
    /// Whether the window is on top (Z-order) of other windows.
    public var isAlwaysOnTop: Bool

    public init(id: String,
                displayIdentifier: String?,
                appName: String,
                title: String,
                bundleID: String,
                frame: CGRect,
                isFloating: Bool = false,
                isAlwaysOnTop: Bool = false) {
        self.id = id
        self.displayIdentifier = displayIdentifier
        self.appName = appName
        self.title = title
        self.bundleID = bundleID
        self.frame = frame
        self.isFloating = isFloating
        self.isAlwaysOnTop = isAlwaysOnTop
    }

    /// The immutable snapshot the rules engine can consume.
    public var snapshot: WindowSnapshot {
        WindowSnapshot(appName: appName,
                       title: title,
                       bundleID: bundleID,
                       displayIdentifier: displayIdentifier)
    }
}

/// Owns the current set of windows and the operations the manager exposes.
///
/// This holds no `AXUIElement` or `CGWindow` handles; it is pure bookkeeping,
/// so it can be unit-tested without touching the accessibility stack.
public final class WindowManager {
    private let lock = NSLock()
    private var store: [String: Window] = [:]
    /// Insertion-ordered window ids approximating Z-order: surviving windows
    /// keep their relative order, newly-seen windows are appended on top.
    /// Consumers like focus-follows-mouse rely on "later = higher".
    private var order: [String] = []

    public init() {}

    public var windows: [Window] {
        lock.lock()
        defer { lock.unlock() }
        return orderedWindows
    }

    /// Reconciles without ever trapping: duplicate ids collapse to their last
    /// occurrence. Windows that survive the scan keep their float and
    /// always-on-top flags; a rescan is an update, not a reset.
    public func reconcile(with newWindows: [Window]) {
        lock.lock()
        let previous = store
        store = Dictionary(newWindows.map { ($0.id, $0) }, uniquingKeysWith: { _, newer in newer })
        for (id, window) in store {
            if let old = previous[id] {
                var carried = window
                carried.isFloating = old.isFloating
                carried.isAlwaysOnTop = old.isAlwaysOnTop
                store[id] = carried
            }
        }
        var scanned = Set<String>()
        let uniqueNew = newWindows.filter { scanned.insert($0.id).inserted }
        order = computeOrder(previous: order, incoming: uniqueNew)
        lock.unlock()
    }

    public func setFloating(_ floating: Bool, for windowID: String) {
        update(windowID) { $0.isFloating = floating }
    }

    /// Records a frame the app just applied, so `query` reports where a window
    /// actually is instead of where the last scan saw it. Parking and retiling
    /// both move windows after the scan, and without this the model runs a
    /// refresh behind reality.
    public func setFrame(_ frame: CGRect, for windowID: String) {
        update(windowID) { $0.frame = frame }
    }

    // MARK: helpers

    /// Caller must hold `lock`. Windows in stored order.
    private var orderedWindows: [Window] {
        order.compactMap { store[$0] }
    }

    /// Merges previous order with the new set: surviving windows keep their
    /// relative order (stable Z), newly-seen ids are appended on top in scan
    /// order. Duplicate ids must never reach `order`.
    private func computeOrder(previous: [String], incoming: [Window]) -> [String] {
        var seen = Set<String>()
        var merged: [String] = []
        for id in previous where store[id] != nil {
            if seen.insert(id).inserted { merged.append(id) }
        }
        for window in incoming where !seen.contains(window.id) {
            seen.insert(window.id)
            merged.append(window.id)
        }
        return merged
    }

    private func update(_ windowID: String, _ mutate: (inout Window) -> Void) {
        lock.lock()
        guard var window = store[windowID] else {
            lock.unlock()
            return
        }
        mutate(&window)
        store[windowID] = window
        lock.unlock()
    }
}
