import Foundation
import CoreGraphics
import Testing
@testable import MistCore

@Suite("Tiling tree")
struct TilingTreeTests {
    private let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)

    private func insert(_ ids: [String], into tree: inout TilingTree, nextTo focus: String? = nil) {
        for id in ids {
            tree.insert(LayoutItemID(id), nextTo: focus.map(LayoutItemID.init))
        }
    }

    @Test func firstWindowIsTheRoot() {
        var tree = TilingTree()
        tree.insert(LayoutItemID("a"), nextTo: nil)
        #expect(tree.root == .leaf(LayoutItemID("a")))
        #expect(tree.leafIDs == [LayoutItemID("a")])
    }

    @Test func secondWindowOpensBesideTheFirst() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"), orientation: .horizontal)
        #expect(tree.root == .container(orientation: .horizontal,
                                        children: [.leaf(LayoutItemID("a")), .leaf(LayoutItemID("b"))],
                                        weights: [1, 1]))
        #expect(tree.leafIDs == [LayoutItemID("a"), LayoutItemID("b")])
    }

    @Test func insertingNextToNestedWindowKeepsTheOuterAxis() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"))
        tree.split(LayoutItemID("b")) // the a|b container becomes vertical
        tree.insert(LayoutItemID("c"), nextTo: LayoutItemID("b"))
        #expect(tree.leafIDs == [LayoutItemID("a"), LayoutItemID("b"), LayoutItemID("c")])
        guard case .container(let outer, let children, _) = tree.root else {
            Issue.record("root should be a container")
            return
        }
        #expect(outer == .vertical)
        #expect(children.count == 3)
    }

    @Test func splitFlipsOnlyTheContainerHoldingTheWindow() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"), orientation: .horizontal)
        tree.split(LayoutItemID("a"))
        #expect(tree.root?.orientation == .vertical)
        tree.split(LayoutItemID("a"))
        #expect(tree.root?.orientation == .horizontal)
    }

    @Test func removingAWindowCollapsesOneChildContainers() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"))
        tree.remove(LayoutItemID("b"))
        #expect(tree.root == .leaf(LayoutItemID("a")))
        #expect(tree.leafIDs == [LayoutItemID("a")])
    }

    @Test func removingTheLastWindowEmptiesTheTree() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.remove(LayoutItemID("a"))
        #expect(tree.root == nil)
        #expect(tree.leafIDs.isEmpty)
    }

    @Test func twoWindowsSplitTheWidthEvenlyWithAGap() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"), orientation: .horizontal)
        let frames = tree.frames(in: screen, config: LayoutConfig(gap: 10, outerGap: 20))

        guard let left = frames[LayoutItemID("a")], let right = frames[LayoutItemID("b")] else {
            Issue.record("both windows should have frames")
            return
        }
        #expect(left.minX == 20) // the outer gap exactly
        #expect(right.maxX == 1180)
        #expect(right.minX > left.maxX) // the gap sits between them
        #expect(abs(left.width - right.width) < 0.001)
        #expect(left.minY == 20 && left.maxY == 780)
    }

    @Test func verticalContainerStacksTopToBottom() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"), orientation: .vertical)
        let frames = tree.frames(in: screen, config: LayoutConfig(gap: 0, outerGap: 0))
        guard let top = frames[LayoutItemID("a")], let bottom = frames[LayoutItemID("b")] else {
            Issue.record("both windows should have frames")
            return
        }
        #expect(top.maxY <= bottom.minY)
        #expect(top.minX == bottom.minX)
        #expect(abs(top.height - bottom.height) < 0.001)
    }

    @Test func nestedContainersDivideOnlyTheirOwnSlice() {
        let tree = TilingTree(root: .container(
            orientation: .horizontal,
            children: [
                .leaf(LayoutItemID("a")),
                .container(orientation: .vertical,
                           children: [.leaf(LayoutItemID("b")), .leaf(LayoutItemID("c"))],
                           weights: [1, 1])
            ],
            weights: [1, 1]
        ))

        let frames = tree.frames(in: screen, config: LayoutConfig(gap: 0, outerGap: 0))
        guard let a = frames[LayoutItemID("a")], let b = frames[LayoutItemID("b")], let c = frames[LayoutItemID("c")] else {
            Issue.record("three windows should have frames")
            return
        }
        // a holds the left half; b and c share the right half vertically.
        #expect(abs(a.width - 600) < 0.001)
        #expect(abs(b.height - 400) < 0.001)
        #expect(abs(c.height - 400) < 0.001)
        #expect(b.minY == 0 && c.maxY == 800)
        #expect(b.minX == 600)
    }

    @Test func insertingBesideANestedWindowKeepsTheOuterAxis() {
        var tree = TilingTree(root: .container(
            orientation: .horizontal,
            children: [
                .leaf(LayoutItemID("a")),
                .container(orientation: .vertical,
                           children: [.leaf(LayoutItemID("b")), .leaf(LayoutItemID("c"))],
                           weights: [1, 1])
            ],
            weights: [1, 1]
        ))
        tree.insert(LayoutItemID("d"), nextTo: LayoutItemID("c"))
        #expect(tree.leafIDs == [LayoutItemID("a"), LayoutItemID("b"), LayoutItemID("c"), LayoutItemID("d")])
        guard case .container(let outer, _, _) = tree.root else {
            Issue.record("root should stay a container")
            return
        }
        #expect(outer == .horizontal)
    }

    @Test func weightsAreHonoredWhenTheyMatchTheChildren() {
        let tree = TilingTree(root: .container(orientation: .horizontal,
                                               children: [.leaf(LayoutItemID("a")), .leaf(LayoutItemID("b"))],
                                               weights: [1, 3]))
        let frames = tree.frames(in: CGRect(x: 0, y: 0, width: 800, height: 400),
                                 config: LayoutConfig(gap: 0, outerGap: 0))
        #expect(abs((frames[LayoutItemID("a")]?.width ?? 0) - 200) < 0.001)
        #expect(abs((frames[LayoutItemID("b")]?.width ?? 0) - 600) < 0.001)
    }

    @Test func mismatchedWeightsFallBackToEvenSlices() {
        let tree = TilingTree(root: .container(orientation: .horizontal,
                                               children: [.leaf(LayoutItemID("a")), .leaf(LayoutItemID("b"))],
                                               weights: [1]))
        let frames = tree.frames(in: CGRect(x: 0, y: 0, width: 800, height: 400),
                                 config: LayoutConfig(gap: 0, outerGap: 0))
        #expect(abs((frames[LayoutItemID("a")]?.width ?? 0) - 400) < 0.001)
    }

    @Test func initializerCollapsesAWrappedRoot() {
        let wrapped = TilingNode.container(orientation: .horizontal,
                                           children: [.leaf(LayoutItemID("only"))],
                                           weights: [1])
        let tree = TilingTree(root: wrapped)
        #expect(tree.root == .leaf(LayoutItemID("only")))
    }

    @Test func emptyTreeHasNoFrames() {
        let tree = TilingTree()
        #expect(tree.frames(in: screen).isEmpty)
    }

    @Test func resizeMovesAreaBetweenNeighbours() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"), orientation: .horizontal)
        let before = tree.frames(in: screen, config: LayoutConfig(gap: 0, outerGap: 0))
        let grew = tree.adjustWeight(LayoutItemID("a"), direction: .horizontal, points: 120, in: screen,
                                     config: LayoutConfig(gap: 0, outerGap: 0))
        #expect(grew)
        let after = tree.frames(in: screen, config: LayoutConfig(gap: 0, outerGap: 0))
        #expect(abs((after[LayoutItemID("a")]?.width ?? 0) - ((before[LayoutItemID("a")]?.width ?? 0) + 120)) < 0.001)
        #expect(abs((after[LayoutItemID("b")]?.width ?? 0) - ((before[LayoutItemID("b")]?.width ?? 0) - 120)) < 0.001)
    }

    @Test func resizeOnTheWrongAxisIsRefused() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"), orientation: .horizontal)
        let grew = tree.adjustWeight(LayoutItemID("a"), direction: .vertical, points: 50, in: screen)
        #expect(grew == false)
    }

    @Test func resizeCannotCollapseANeighbour() {
        var tree = TilingTree()
        insert(["a"], into: &tree)
        tree.insert(LayoutItemID("b"), nextTo: LayoutItemID("a"), orientation: .horizontal)
        let grew = tree.adjustWeight(LayoutItemID("a"), direction: .horizontal, points: 5000, in: screen)
        #expect(grew == false)
    }

    @Test func resizeSurvivesInsideANestedContainer() {
        var tree = TilingTree(root: .container(
            orientation: .horizontal,
            children: [
                .leaf(LayoutItemID("a")),
                .container(orientation: .vertical,
                           children: [.leaf(LayoutItemID("b")), .leaf(LayoutItemID("c"))],
                           weights: [1, 1])
            ],
            weights: [1, 1]
        ))
        let grew = tree.adjustWeight(LayoutItemID("b"), direction: .vertical, points: 100, in: screen,
                                     config: LayoutConfig(gap: 0, outerGap: 0))
        #expect(grew)
        let frames = tree.frames(in: screen, config: LayoutConfig(gap: 0, outerGap: 0))
        #expect((frames[LayoutItemID("b")]?.height ?? 0) > (frames[LayoutItemID("c")]?.height ?? 0))
    }
}
