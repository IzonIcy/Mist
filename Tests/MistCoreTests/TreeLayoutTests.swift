import Foundation
import CoreGraphics
import Testing
@testable import MistCore

@Suite("Tree layout")
struct TreeLayoutTests {
    private let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)

    private func items(_ count: Int) -> [LayoutItem] {
        (0..<count).map { LayoutItem(id: LayoutItemID("w\($0)")) }
    }

    @Test func oneWindowFillsTheUsableRect() {
        let frames = TreeLayout().arrange(items: items(1), in: screen, config: LayoutConfig(gap: 10, outerGap: 20))
        let frame = frames[LayoutItemID("w0")]
        #expect(frame?.minX == 20)
        #expect(frame?.maxX == 1180)
        #expect(frame?.minY == 20)
        #expect(frame?.maxY == 780)
    }

    @Test func everyWindowGetsAFrame() {
        for count in 1...7 {
            let frames = TreeLayout().arrange(items: items(count), in: screen, config: LayoutConfig())
            #expect(frames.count == count)
        }
    }

    @Test func twoWindowsStackTopAndBottom() {
        let frames = TreeLayout().arrange(items: items(2), in: screen, config: LayoutConfig(gap: 0, outerGap: 0))
        #expect(abs((frames[LayoutItemID("w0")]?.height ?? 0) - 400) < 0.001)
        #expect(abs((frames[LayoutItemID("w1")]?.height ?? 0) - 400) < 0.001)
        #expect(frames[LayoutItemID("w0")]?.minY == 0)
        #expect(frames[LayoutItemID("w1")]?.minY == 400)
    }

    @Test func framesDoNotOverlap() {
        let frames = TreeLayout().arrange(items: items(5), in: screen, config: LayoutConfig(gap: 8, outerGap: 16))
        let all = Array(frames.values)
        for (index, frame) in all.enumerated() {
            for other in all[(index + 1)...] {
                let overlap = frame.intersection(other)
                #expect(overlap.isNull || overlap.width < 0.001 || overlap.height < 0.001,
                        "windows \(frame) and \(other) overlap")
            }
        }
    }

    @Test func everyFrameStaysOnScreen() {
        let frames = TreeLayout().arrange(items: items(6), in: screen, config: LayoutConfig(gap: 8, outerGap: 16))
        for frame in frames.values {
            #expect(frame.minX >= 15.999 && frame.maxX <= 1184.001)
            #expect(frame.minY >= 15.999 && frame.maxY <= 784.001)
        }
    }

    @Test func theTreeAlternatesTheSplitAxis() {
        guard case .container(let rootOrientation, let children, _) = TreeLayout.tree(from: items(4).map(\.id), orientation: .vertical) else {
            Issue.record("four windows should build a container")
            return
        }
        #expect(rootOrientation == .vertical)
        #expect(children.count == 2)
        guard case .container(let inner, _, _) = children[0] else {
            Issue.record("each half should be a container")
            return
        }
        #expect(inner == .horizontal)
    }

    @Test func anEmptyListMakesNoTree() {
        #expect(TreeLayout.tree(from: [], orientation: .vertical) == nil)
    }
}
