@testable import LoomUI
import XCTest

final class SurfaceRingTests: XCTestCase {
    private struct Surface: Equatable {
        let number: Int
        let width: Int
    }

    private var ring = LoomSurfaceRing<Surface>()
    private var made = 0
    private var failing: Set<Int> = []

    override func setUp() {
        super.setUp()
        ring = LoomSurfaceRing()
        made = 0
        failing = []
    }

    private func current(_ width: Int = 100, space: String? = nil, restarts: Bool = true) -> Int? {
        ring.current(space: space, restarts: restarts, fits: { $0.width == width }, make: {
            made += 1
            return failing.contains(made) ? nil : Surface(number: made, width: width)
        })?.number
    }

    func testThreeSurfacesTakeTurns() {
        let shown = (0 ..< 7).map { _ -> Int? in
            let next = current()
            XCTAssertEqual(ring.advance().number, next)
            return next
        }
        XCTAssertEqual(shown, [1, 2, 3, 1, 2, 3, 1])
        XCTAssertEqual(made, 3)
    }

    func testSurfaceWaitsUntilItIsUsed() {
        XCTAssertEqual(current(), 1)
        XCTAssertEqual(current(), 1)
        ring.advance()
        XCTAssertEqual(current(), 2)
        XCTAssertEqual(made, 3)
    }

    func testAnotherSizeStartsOverWithNewSurfaces() {
        XCTAssertEqual(current(), 1)
        ring.advance()
        XCTAssertEqual(current(200), 4)
        XCTAssertEqual(current(200), 4)
        XCTAssertEqual(made, 6)
    }

    func testAnotherSizeMayKeepTheTurn() {
        XCTAssertEqual(current(), 1)
        ring.advance()
        ring.advance()
        XCTAssertEqual(current(200, restarts: false), 6)
        ring.advance()
        XCTAssertEqual(current(200, restarts: false), 4)
    }

    func testAnotherColorSpaceNeedsNewSurfaces() {
        XCTAssertEqual(current(), 1)
        XCTAssertEqual(current(space: "P3"), 4)
        XCTAssertEqual(current(space: "P3"), 4)
        XCTAssertEqual(current(), 7)
    }

    func testFailedSurfaceIsTriedAgain() {
        failing = [2]
        XCTAssertNil(current())
        XCTAssertEqual(made, 3)
        XCTAssertEqual(current(), 4)
        XCTAssertEqual(made, 6)
    }

    func testClearedRingMakesNewSurfaces() {
        XCTAssertEqual(current(), 1)
        ring.clear()
        XCTAssertEqual(current(), 4)
    }

    func testRejectedFrameGivesItsTurnBack() {
        XCTAssertEqual(current(), 1)
        ring.advance()
        let turn = ring.next
        ring.advance()
        ring.next = turn
        XCTAssertEqual(current(), 2)
    }
}
