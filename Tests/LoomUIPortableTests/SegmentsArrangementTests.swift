import LoomCore
@testable import LoomUI
import XCTest

final class SegmentsArrangementTests: XCTestCase {
    private func state(_ widths: [CGFloat], selected: Int? = nil, rightToLeft: Bool = false) -> LoomSegmentsState {
        var state = LoomSegmentsState()
        state.layout.labelSizes = widths.map { CGSize(width: $0, height: 14) }
        state.layout.elementRightToLeft = rightToLeft
        if let selected {
            state.selectedIndex = selected
            _ = state.select(CGFloat(selected), animated: false, now: 0, reduceMotion: true)
        }
        return state
    }

    func testAWideControlNeitherClipsNorRoundsItsViewport() {
        var state = state([40, 40], selected: 1)
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 36)
        let arrangement = LoomSegmentsArrangement(&state, bounds: bounds, scale: 2)
        XCTAssertFalse(arrangement.scrolls)
        XCTAssertEqual(arrangement.viewportRadius, 0)
        XCTAssertEqual(state.layout.bounds, bounds)
        XCTAssertEqual(arrangement.pill, state.layout.pillFrame(at: 1, slots: state.slots))
    }

    func testANarrowControlClipsAndRevealsTheSelectionFirst() {
        var state = state([90, 90, 90, 90], selected: 3)
        let bounds = CGRect(x: 0, y: 0, width: 150, height: 36)
        let arrangement = LoomSegmentsArrangement(&state, bounds: bounds, scale: 1)
        XCTAssertTrue(arrangement.scrolls)
        XCTAssertEqual(arrangement.viewportRadius, 18)
        XCTAssertGreaterThan(state.scrollOffset, 0)
        XCTAssertEqual(arrangement.pill?.maxX ?? 0, bounds.width - state.layout.slotInset, accuracy: 0.001)
    }

    func testThePillNeedsASelectionAndSlots() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 36)
        var unselected = state([40, 40]), empty = state([], selected: 0)
        XCTAssertNil(LoomSegmentsArrangement(&unselected, bounds: bounds, scale: 1).pill)
        XCTAssertNil(LoomSegmentsArrangement(&empty, bounds: bounds, scale: 1).pill)
    }

    func testLabelsSitInTheirSlotsAndLaterOnesAreLeftOut() throws {
        var state = state([40, 60])
        let arrangement = LoomSegmentsArrangement(&state, bounds: CGRect(x: 0, y: 0, width: 300, height: 36), scale: 2)
        XCTAssertEqual(arrangement.size(at: 1, drawn: .zero), CGSize(width: 60, height: 14))
        XCTAssertEqual(arrangement.size(at: 2, drawn: CGSize(width: 9, height: 8)), CGSize(width: 9, height: 8))
        for (index, slot) in state.slots.enumerated() {
            let size = arrangement.size(at: index, drawn: .zero)
            let frame = try XCTUnwrap(arrangement.label(at: index, size: size))
            XCTAssertEqual(frame.size, size)
            XCTAssertEqual(frame.midX, slot.midX, accuracy: 0.5)
            XCTAssertEqual(frame.midY, 18, accuracy: 0.5)
        }
        XCTAssertNil(arrangement.label(at: 2, size: CGSize(width: 9, height: 8)))
    }

    func testTextAndIconsSwapSidesRightToLeft() {
        let label = CGSize(width: 100, height: 18), text = CGSize(width: 40, height: 14)
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 36)
        var forward = state([100]), backward = state([100], rightToLeft: true)
        let left = LoomSegmentsArrangement(&forward, bounds: bounds, scale: 1), right = LoomSegmentsArrangement(&backward, bounds: bounds, scale: 1)
        XCTAssertEqual(left.text(text, in: label), CGRect(x: 0, y: 2, width: 40, height: 14))
        XCTAssertEqual(right.text(text, in: label), CGRect(x: 60, y: 2, width: 40, height: 14))
        for index in 0..<2 {
            let icon = left.icon(at: index, after: 40, in: label), mirrored = right.icon(at: index, after: 40, in: label)
            XCTAssertGreaterThan(icon.minX, 40)
            XCTAssertEqual(mirrored.minX, 100 - icon.maxX, accuracy: 0.001)
            XCTAssertEqual(mirrored.minY, icon.minY)
        }
        XCTAssertGreaterThan(left.icon(at: 1, after: 40, in: label).minX, left.icon(at: 0, after: 40, in: label).minX)
    }

    func testAPillThatAppearsDoesNotSlideIn() {
        XCTAssertEqual(LoomSegmentsArrangement.transition(.spring(0.4), appears: true), .immediate)
        XCTAssertEqual(LoomSegmentsArrangement.transition(.spring(0.4), appears: false), .spring(0.4))
    }
}
