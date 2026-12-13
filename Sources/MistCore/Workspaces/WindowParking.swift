import Foundation
import CoreGraphics

/// Where a window goes when its workspace is not the active one.
///
/// Parking beats minimizing because a minimized window has to be animated back
/// and can lose its frame, while a window moved past the bottom edge of the
/// display keeps its size and state. The position is deliberately just off the
/// screen rather than far away: the window server keeps both windows on the same
/// display, so restoring one is a single frame set with no space switch.
public enum WindowParking {
    /// How far past the bottom edge a parked window sits, leaving a margin so a
    /// window with a shadow cannot peek back on screen.
    public static let clearance: CGFloat = 200

    /// The frame for `windowFrame`, keeping its size and moving it below
    /// `display`.
    public static func frame(for windowFrame: CGRect, on display: CGRect) -> CGRect {
        CGRect(x: display.minX,
               y: display.maxY + clearance,
               width: max(windowFrame.width, 1),
               height: max(windowFrame.height, 1))
    }

    /// Whether `frame` is outside the display vertically, which is what makes it
    /// parked rather than merely moved.
    public static func isParked(_ frame: CGRect, on display: CGRect) -> Bool {
        frame.minY >= display.maxY
    }
}
