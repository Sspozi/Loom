@testable import LoomCore
@testable import LoomUI
import XCTest

final class HostedPlaybackRulesTests: XCTestCase {
    private final class Layer {
        let isHidden: Bool
        let isContent: Bool
        weak var parent: Layer?

        init(hidden: Bool = false, content: Bool = false, in parent: Layer? = nil) {
            isHidden = hidden
            isContent = content
            self.parent = parent
        }
    }

    private let visible = CGRect(x: 0, y: 0, width: 400, height: 300)

    private func cell(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 40, height: 40) }

    func testAScrollOriginIsMeasuredOncePerScroll() {
        let scrolls = (0..<3).map { _ in Layer() }
        let places: [CGPoint?] = [CGPoint(x: 0, y: -120), nil, CGPoint(x: 40, y: 8)]
        var origins = LoomHostedScrollOrigins()
        var measured: [Int] = []
        for i in [0, 0, 1, 1, 0, 2, 1, 2, 0] {
            let origin = origins.origin(of: ObjectIdentifier(scrolls[i])) {
                measured.append(i)
                return places[i]
            }
            XCTAssertEqual(origin, places[i])
        }
        XCTAssertEqual(measured, [0, 1, 2])
    }

    func testAPlayerStartsAfterItsDwellAndWithinTheBudget() {
        var since = 0.0, other = 0.0
        var first = LoomHostedStarts(dwell: 0.08, budget: 1) { 10 }
        XCTAssertFalse(first.admits(since: &since, leaves: false))
        XCTAssertEqual(since, 10)
        var early = LoomHostedStarts(dwell: 0.08, budget: 1) { 10.05 }
        XCTAssertFalse(early.admits(since: &since, leaves: false))
        XCTAssertEqual(since, 10)
        other = 10
        var late = LoomHostedStarts(dwell: 0.08, budget: 1) { 10.09 }
        XCTAssertFalse(late.admits(since: &since, leaves: true))
        XCTAssertEqual(late.budget, 1)
        XCTAssertTrue(late.admits(since: &since, leaves: false))
        XCTAssertEqual(late.budget, 0)
        XCTAssertFalse(late.admits(since: &other, leaves: false))
    }

    func testWithoutADwellTheClockAndTheBudgetDoNotCount() {
        var starts = LoomHostedStarts(dwell: 0, budget: 0) {
            XCTFail("the clock is not needed")
            return 5
        }
        var since = 0.0
        XCTAssertEqual(starts.budget, .max)
        XCTAssertTrue(starts.admits(since: &since, leaves: false))
    }

    func testCellsAboutToScrollOutLeaveInTheDirectionOfTheScroll() {
        func leaves(_ rect: CGRect, _ x: CGFloat, _ y: CGFloat) -> Bool {
            LoomHostedStarts.leaves(rect, visible: visible, velocity: CGPoint(x: x, y: y))
        }
        let top = cell(200, 0), bottom = cell(200, 260), left = cell(0, 150), right = cell(360, 150)
        XCTAssertEqual([top, bottom, left, right].map { leaves($0, 0, 0) }, [false, false, false, false])
        XCTAssertEqual([top, bottom, left, right].map { leaves($0, 0, 400) }, [true, false, false, false])
        XCTAssertEqual([top, bottom, left, right].map { leaves($0, 0, -400) }, [false, true, false, false])
        XCTAssertEqual([top, bottom, left, right].map { leaves($0, 400, 0) }, [false, false, true, false])
        XCTAssertEqual([top, bottom, left, right].map { leaves($0, -400, 0) }, [false, false, false, true])
        XCTAssertFalse(leaves(top, 0, 160))
        XCTAssertTrue(leaves(top, 0, 161))
    }

    func testAPlayingLayerKeepsAWiderArea() {
        XCTAssertEqual(LoomHostedPlayback.area(visible, playing: false), visible)
        XCTAssertEqual(LoomHostedPlayback.area(visible, playing: true), CGRect(x: -200, y: -200, width: 800, height: 700))
        XCTAssertEqual(LoomHostedPlayback.area(CGRect(x: 0, y: 0, width: 100, height: 600), playing: true), CGRect(x: -50, y: -300, width: 200, height: 1200))
    }

    func testViewportEdgesWithoutVisiblePixelsDoNotStartPlayback() {
        let element = Element(node: 0, kind: .text, scope: .empty)
        for touching in [cell(-40, 0), cell(400, 0), cell(0, -40), cell(0, 300), .null] {
            XCTAssertFalse(LoomHostedPlayback.shows(element, in: visible) { _ in touching })
        }
        XCTAssertTrue(LoomHostedPlayback.shows(element, in: visible) { _ in cell(399, 0) })
    }

    func testTheRangeEndsWhereALayerWouldChangeItsVisibility() {
        let start = CGPoint(x: 7, y: -90)
        for x in stride(from: CGFloat(-60), through: 420, by: 30) {
            for y in stride(from: CGFloat(-90), through: 360, by: 30) {
                let rect = cell(x, y)
                let inside = FlatLevels.overlaps(rect, visible)
                var range = LoomHostedRange()
                range.limit(rect, inside: inside, of: visible, origin: start)
                XCTAssertTrue(range.contains(start) || !inside)
                for dx in stride(from: CGFloat(-450), through: 450, by: 75) {
                    for dy in stride(from: CGFloat(-350), through: 350, by: 35) where range.contains(CGPoint(x: start.x + dx, y: start.y + dy)) {
                        XCTAssertEqual(FlatLevels.overlaps(rect.offsetBy(dx: dx, dy: dy), visible), inside, "\(rect) moved by \(dx), \(dy)")
                    }
                }
            }
        }
    }

    func testTheClosestLayerLimitsTheRange() {
        var range = LoomHostedRange()
        range.limit(cell(0, 350), inside: false, of: visible, origin: .zero)
        range.limit(cell(0, 320), inside: false, of: visible, origin: .zero)
        range.limit(cell(0, 0), inside: true, of: LoomHostedPlayback.area(visible, playing: true), origin: .zero)
        XCTAssertTrue(range.contains(CGPoint(x: 0, y: -19)))
        XCTAssertFalse(range.contains(CGPoint(x: 0, y: -20)))
        XCTAssertTrue(range.contains(CGPoint(x: 0, y: 499)))
        XCTAssertFalse(range.contains(CGPoint(x: 0, y: 500)))
    }

    func testOnlyAnUnscaledScrollGivesAnOrigin() {
        XCTAssertEqual(LoomHostedPlayback.scrollOrigin(zero: CGPoint(x: 5, y: -20), unit: CGPoint(x: 6, y: -19)), CGPoint(x: 5, y: -20))
        XCTAssertNil(LoomHostedPlayback.scrollOrigin(zero: .zero, unit: CGPoint(x: 2, y: 1)))
        XCTAssertNil(LoomHostedPlayback.scrollOrigin(zero: .zero, unit: CGPoint(x: 1, y: -1)))
    }

    func testAnElementShowsThroughEveryScrollViewAroundIt() {
        let kinds: [NodeKind] = [.vstack, .scroll, .vstack, .scroll, .text]
        let chain = kinds.enumerated().map { Element(node: Int32($0.offset), kind: $0.element, scope: .empty) }
        for (parent, child) in zip(chain, chain.dropFirst()) { child.parent = parent }
        var rects = [1: CGRect(x: 0, y: 100, width: 400, height: 100), 3: CGRect(x: 0, y: 150, width: 400, height: 200), 4: cell(0, 180)]
        func shows() -> Bool {
            LoomHostedPlayback.shows(chain[4], in: visible) { element in chain.firstIndex { $0 === element }.flatMap { rects[$0] } ?? .null }
        }
        XCTAssertTrue(shows())
        rects[4] = cell(0, 200)
        XCTAssertFalse(shows(), "below the outer scroll view")
        rects[4] = cell(0, 180)
        rects[3] = CGRect(x: 0, y: 250, width: 400, height: 50)
        XCTAssertFalse(shows(), "the scroll views do not meet")
        rects[3] = CGRect(x: 0, y: 150, width: 400, height: 200)
        for index in [2, 4] {
            chain[index].storedStyle.hidden = true
            XCTAssertFalse(shows())
            chain[index].storedStyle.hidden = false
        }
        XCTAssertTrue(shows())
    }

    func testALayerIsAttachedThroughItsNearestScrollContent() {
        let root = Layer(), outer = Layer(content: true, in: root), middle = Layer(in: outer), inner = Layer(content: true, in: middle), leaf = Layer(in: inner)
        func content(of layer: Layer, to root: Layer) -> Layer? {
            LoomHostedPlayback.attachedContent(of: layer, to: root, parent: { $0.parent }, isHidden: { $0.isHidden }, isContent: { $0.isContent })
        }
        XCTAssertTrue(content(of: leaf, to: root) === inner)
        XCTAssertTrue(content(of: middle, to: root) === outer)
        let plain = Layer(in: root), hidden = Layer(hidden: true, in: root), below = Layer(in: hidden)
        XCTAssertTrue(content(of: plain, to: root) === root)
        XCTAssertNil(content(of: below, to: root))
        XCTAssertNil(content(of: leaf, to: Layer()))
        XCTAssertTrue(content(of: Layer(hidden: true), to: root) == nil)
    }
}
