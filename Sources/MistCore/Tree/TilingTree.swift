import Foundation
import CoreGraphics

/// The arrangement of managed windows, as a tree of containers.
///
/// This is the i3 and AeroSpace model rather than a formula. A container holds
/// children side by side or stacked, and every child can be a window or another
/// container, so "split left, then split the left half downward" is expressible
/// and a window's slot survives its neighbours changing. The BSP layout, by
/// contrast, recomputes every frame from the window count, so nothing can be
/// resized and a closed window reshuffles the screen.
///
/// The tree is a value type and every operation returns a new tree, which keeps
/// it testable without a window server and makes undo trivial later.
public indirect enum TilingNode: Equatable, Sendable {
    case leaf(LayoutItemID)
    case container(orientation: TreeOrientation, children: [TilingNode], weights: [Double])

    var orientation: TreeOrientation? {
        if case .container(let orientation, _, _) = self { return orientation }
        return nil
    }

    var children: [TilingNode] {
        if case .container(_, let children, _) = self { return children }
        return []
    }
}

public enum TreeOrientation: String, Equatable, Sendable {
    /// Children sit next to each other, left to right.
    case horizontal
    /// Children stack, top to bottom.
    case vertical

    var opposite: TreeOrientation {
        self == .horizontal ? .vertical : .horizontal
    }
}

public struct TilingTree: Equatable, Sendable {
    public private(set) var root: TilingNode?

    public init() {}

    public init(root: TilingNode?) {
        self.root = root.map(Self.flattened)
    }

    /// Window ids in tree order, which is the order a preset or a query shows.
    public var leafIDs: [LayoutItemID] {
        guard let root else { return [] }
        return Self.leaves(of: root)
    }

    public func contains(_ id: LayoutItemID) -> Bool {
        leafIDs.contains(id)
    }

    /// Adds a window as a sibling of `focused`, or as the root when the tree is
    /// empty.
    ///
    /// The first window becomes the root leaf. The second forces a container in
    /// `orientation`, because a tree needs an axis before it can split, and the
    /// caller picks it from the config's default (horizontal shows two windows
    /// side by side, which is what people expect on a wide screen).
    public mutating func insert(_ id: LayoutItemID,
                                nextTo focused: LayoutItemID?,
                                orientation: TreeOrientation = .horizontal) {
        guard let current = root else {
            root = .leaf(id)
            return
        }
        guard let focused, contains(focused) else {
            root = Self.inserting(.leaf(id), beside: nil, in: current, orientation: orientation)
            return
        }
        root = Self.inserting(.leaf(id), beside: focused, in: current, orientation: orientation)
    }

    /// Splits the container holding `id` along the other axis, which is what
    /// "split" does in i3: the focused window's parent flips orientation, so the
    /// next window opens in the other direction.
    public mutating func split(_ id: LayoutItemID) {
        guard let root else { return }
        self.root = Self.mapping(root) { node in
            guard case .container(let orientation, let children, let weights) = node,
                  children.contains(where: { Self.leaves(of: $0).contains(id) }) else {
                return node
            }
            return .container(orientation: orientation.opposite, children: children, weights: weights)
        }
    }

    /// Removes a window and repairs the tree: an empty container disappears, and
    /// a container left with one child is replaced by that child, so a single
    /// window never hides behind a layer of structure.
    public mutating func remove(_ id: LayoutItemID) {
        guard let root else { return }
        self.root = Self.removing(id, from: root).map(Self.flattened)
    }

    /// Frames for every leaf inside `rect`.
    ///
    /// A container divides its rect among children by weight, and each leaf
    /// takes its slice minus half a gap on every side, so neighbours end up one
    /// gap apart and the outer gap stands alone.
    public func frames(in rect: CGRect, config: LayoutConfig = LayoutConfig()) -> LayoutResult {
        var result: LayoutResult = [:]
        guard let root else { return result }
        let half = config.gap / 2
        let usable = rect.insetBy(dx: config.outerGap - half, dy: config.outerGap - half)
        place(root, in: usable, gap: half, into: &result)
        return result
    }

    private func place(_ node: TilingNode, in rect: CGRect, gap: CGFloat, into result: inout LayoutResult) {
        switch node {
        case .leaf(let id):
            result[id] = rect.insetBy(dx: gap, dy: gap).standardized
        case .container(let orientation, let children, let weights):
            guard !children.isEmpty else { return }
            let sizes = Self.distribute(rect, orientation: orientation, weights: weights, count: children.count)
            for (child, childRect) in zip(children, sizes) {
                place(child, in: childRect, gap: gap, into: &result)
            }
        }
    }

    /// Splits `rect` into `count` slices along `orientation`, proportionally to
    /// `weights` when they are the right size, evenly otherwise.
    static func distribute(_ rect: CGRect,
                           orientation: TreeOrientation,
                           weights: [Double]?,
                           count: Int) -> [CGRect] {
        guard count > 0 else { return [] }
        let usableWeights: [Double]
        if let weights, weights.count == count, weights.allSatisfy({ $0 > 0 }) {
            usableWeights = weights
        } else {
            usableWeights = Array(repeating: 1, count: count)
        }
        let total = usableWeights.reduce(0, +)
        let length = orientation == .horizontal ? rect.width : rect.height
        var frames: [CGRect] = []
        var offset: CGFloat = 0
        for weight in usableWeights {
            let slice = length * CGFloat(weight / total)
            if orientation == .horizontal {
                frames.append(CGRect(x: rect.minX + offset, y: rect.minY, width: slice, height: rect.height))
            } else {
                frames.append(CGRect(x: rect.minX, y: rect.minY + offset, width: rect.width, height: slice))
            }
            offset += slice
        }
        return frames
    }

    // MARK: tree surgery

    private static func leaves(of node: TilingNode) -> [LayoutItemID] {
        switch node {
        case .leaf(let id):
            return [id]
        case .container(_, let children, _):
            return children.flatMap(leaves(of:))
        }
    }

    /// Removes containers that hold nothing, and replaces a container left with
    /// one child by that child, so a lone window never hides behind a layer of
    /// structure. Weights survive when the child count is unchanged.
    private static func flattened(_ node: TilingNode) -> TilingNode {
        guard case .container(let orientation, let children, let weights) = node else { return node }
        let kept = children.map(flattened)
        guard !kept.isEmpty else { return .container(orientation: orientation, children: [], weights: []) }
        guard kept.count > 1 else { return kept[0] }
        return .container(orientation: orientation, children: kept, weights: weightsOrEqual(weights, kept.count))
    }

    private static func mapping(_ node: TilingNode, _ transform: (TilingNode) -> TilingNode) -> TilingNode {
        switch node {
        case .leaf:
            return transform(node)
        case .container(let orientation, let children, let weights):
            let mapped = children.map { mapping($0, transform) }
            return transform(.container(orientation: orientation, children: mapped, weights: weights))
        }
    }

    private static func inserting(_ new: TilingNode,
                                  beside focused: LayoutItemID?,
                                  in node: TilingNode,
                                  orientation: TreeOrientation) -> TilingNode {
        guard let focused else {
            // Nothing is focused: append at the root, on the axis it already has.
            if case .container(let existing, let children, let weights) = node {
                return .container(orientation: existing, children: children + [new], weights: weights + [1])
            }
            return .container(orientation: orientation, children: [node, new], weights: [1, 1])
        }

        // The focused window is the whole tree: wrap the pair in a container.
        if case .leaf(let id) = node, id == focused {
            return .container(orientation: orientation, children: [node, new], weights: [1, 1])
        }
        guard case .container(let existing, let children, let weights) = node else {
            return node
        }
        for (index, child) in children.enumerated() {
            if case .leaf(let id) = child, id == focused {
                var updated = children
                updated.insert(new, at: index + 1)
                return .container(orientation: existing, children: updated, weights: equal(updated.count))
            }
            if case .container = child {
                let replaced = inserting(new, beside: focused, in: child, orientation: orientation)
                guard replaced != child else { continue }
                var updated = children
                updated[index] = replaced
                return .container(orientation: existing, children: updated, weights: weightsOrEqual(weights, updated.count))
            }
        }
        return node
    }

    private static func removing(_ id: LayoutItemID, from node: TilingNode) -> TilingNode? {
        switch node {
        case .leaf(let leaf):
            return leaf == id ? nil : node
        case .container(let orientation, let children, let weights):
            var kept: [TilingNode] = []
            for (index, child) in children.enumerated() {
                guard let remaining = removing(id, from: child) else {
                    _ = index
                    continue
                }
                kept.append(remaining)
            }
            if kept.isEmpty { return nil }
            return .container(orientation: orientation, children: kept, weights: weightsOrEqual(weights, kept.count))
        }
    }

    private static func equal(_ count: Int) -> [Double] {
        Array(repeating: 1, count: count)
    }

    private static func weightsOrEqual(_ weights: [Double], _ count: Int) -> [Double] {
        weights.count == count ? weights : equal(count)
    }
}
