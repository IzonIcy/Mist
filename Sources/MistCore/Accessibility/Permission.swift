import Foundation
@preconcurrency import ApplicationServices

/// Reads whether the process is trusted by the accessibility system.
///
/// Exposed as a tiny protocol so the rest of the app can depend on the shape
/// and swap a fake in tests without touching the AX API.
public protocol AccessibilityTrustChecking {
    /// True once the process is granted accessibility.
    var isTrusted: Bool { get }
    /// Prompts the OS to re-check (this shows the System Settings path).
    func requestPermission()
}

/// Default `AccessibilityTrustChecking` backed by the real AX APIs.
public struct SystemAccessibilityTrust: AccessibilityTrustChecking {
    // Swift 6 flags the AX global as shared mutable state; it's a constant
    // CFString key that never changes.
    private nonisolated(unsafe) static let promptKey: CFString = kAXTrustedCheckOptionPrompt.takeUnretainedValue()

    public init() {}

    public var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    public func requestPermission() {
        // The options-dict variant is what actually shows the System Settings
        // prompt; the plain call only queries.
        let key = Self.promptKey as String
        let options = [key: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }
}
