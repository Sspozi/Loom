import XCTest
@testable import LoomUI

final class SwipePressTests: XCTestCase {
    private final class Host: LoomSwipePressHost {
        var isRevealActive = true
        var isTrackingReveal = false
        var revealPressed: Int?
        var revealButtonCount = 3
        var revealOptionCount = 3
        var row = CGRect(x: 0, y: 0, width: 100, height: 40)
        var log: [String] = []

        func revealButton(at point: CGPoint) -> Int? { point.x >= 100 && point.x < 190 ? Int((point.x - 100) / 30) : nil }
        func revealRowContains(_ point: CGPoint) -> Bool { row.contains(point) }
        func highlightReveal(_ button: Int, _ on: Bool) { log.append("\(button) \(on)") }
        func deliverReveal(_ option: Int) { log.append("deliver \(option)") }
        func closeReveal(animated: Bool) { log.append("close \(animated)") }
    }

    private func point(_ x: CGFloat) -> CGPoint { CGPoint(x: x, y: 10) }

    func testAPressOnAButtonHighlightsIt() {
        let host = Host()
        XCTAssertTrue(host.revealMouseDown(point(140)))
        XCTAssertEqual(host.revealPressed, 1)
        XCTAssertEqual(host.log, ["1 true"])
    }

    func testAPressBesideTheButtonsClosesTheRowAndIsTakenOnlyInsideIt() {
        let host = Host()
        XCTAssertTrue(host.revealMouseDown(point(50)))
        XCTAssertFalse(host.revealMouseDown(point(300)))
        XCTAssertEqual(host.log, ["close true", "close true"])
        XCTAssertNil(host.revealPressed)
    }

    func testAPressIsIgnoredWithoutARowOrDuringASwipe() {
        let host = Host()
        host.isTrackingReveal = true
        XCTAssertFalse(host.revealMouseDown(point(140)))
        host.isTrackingReveal = false
        host.isRevealActive = false
        XCTAssertFalse(host.revealMouseDown(point(50)))
        XCTAssertEqual(host.log, [])
    }

    func testADragHighlightsOnlyOverThePressedButton() {
        let host = Host()
        XCTAssertFalse(host.revealMouseDragged(point(140)))
        host.revealPressed = 1
        XCTAssertTrue(host.revealMouseDragged(point(140)))
        XCTAssertTrue(host.revealMouseDragged(point(170)))
        XCTAssertTrue(host.revealMouseDragged(point(50)))
        XCTAssertEqual(host.log, ["1 true", "1 false", "1 false"])
        host.revealButtonCount = 1
        XCTAssertFalse(host.revealMouseDragged(point(140)))
    }

    func testAReleaseDeliversOnlyOverThePressedButton() {
        let host = Host()
        XCTAssertFalse(host.revealMouseUp(point(140)))
        XCTAssertEqual(host.log, [])
        host.revealPressed = 1
        XCTAssertTrue(host.revealMouseUp(point(140)))
        XCTAssertNil(host.revealPressed)
        XCTAssertEqual(host.log, ["0 false", "1 false", "2 false", "deliver 1"])
        host.log = []
        host.revealPressed = 1
        XCTAssertTrue(host.revealMouseUp(point(110)))
        XCTAssertEqual(host.log, ["0 false", "1 false", "2 false"])
        host.log = []
        host.revealPressed = 2
        host.revealOptionCount = 2
        XCTAssertTrue(host.revealMouseUp(point(170)))
        XCTAssertEqual(host.log, ["0 false", "1 false", "2 false"])
    }
}
