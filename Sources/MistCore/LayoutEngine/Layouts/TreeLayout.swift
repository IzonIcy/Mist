import Foundation
import CoreGraphics

/// Tiles windows through a container tree instead of a formula.
///
/// The tree is built by halving and alternating the split axis, the same rule the
/// BSP layout uses, so the two look alike on screen. What differs is the
/// representation: the tree keeps containers and weights, which is what lets a
/// later slice insert next to a focused window, split one region, and resize a
/// slot without recomputing the whole screen from the window count.
///
/// Pick it with `layout = "tree"` in config.
public struct TreeLayout: Layout {
    public let layoutName: LayoutName = .tree

    public init() {}

    public func arrange(items: [LayoutItem], in rect: CGRect, config: LayoutConfig) -> LayoutResult {
        TilingTree(root: Self.tree(from: items.map(\.id), orientation: .vertical))
            .frames(in: rect, config: config)
    }

    /// Half the windows to the first child and the rest to the second, flipping
    /// the axis at every level so the split edges cross instead of stacking.
    static func tree(from ids: [LayoutItemID], orientation: TreeOrientation) -> TilingNode? {
        guard !ids.isEmpty else { return nil }
        guard ids.count > 1 else { return .leaf(ids[0]) }
        let mid = ids.count / 2
        let first = tree(from: Array(ids[..<mid]), orientation: orientation.opposite)
        let second = tree(from: Array(ids[mid...]), orientation: orientation.opposite)
        let children = [first, second].compactMap { $0 }
        return .container(orientation: orientation, children: children, weights: Array(repeating: 1, count: children.count))
    }
}
