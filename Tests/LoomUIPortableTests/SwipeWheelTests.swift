@testable import LoomCore
import XCTest
@testable import LoomUI

final class SwipeWheelTests: XCTestCase {
    private typealias Wheel = LoomSwipeWheel<Int>

    func testATrackedSwipeAddsUpAndSwallowsItsMomentum() {
        var wheel = Wheel()
        XCTAssertNil(wheel.track(.changed, dx: 5, needsHorizontal: false))
        XCTAssertEqual(wheel.begin(dx: 4, needsHorizontal: false), 4)
        XCTAssertEqual(wheel.track(.changed, dx: 5, needsHorizontal: false), .update(9))
        XCTAssertEqual(wheel.track(.stationary, dx: 0, needsHorizontal: false), .report)
        XCTAssertEqual(wheel.track(.mayBegin, dx: 0, needsHorizontal: false), .ignore)
        XCTAssertEqual(wheel.track(.ended, dx: 2, needsHorizontal: false), .end(translation: 11, updates: true, cancelled: false, consumes: true))
        XCTAssertFalse(wheel.isTracking)
        XCTAssertTrue(wheel.consumesMomentum(.changed))
        XCTAssertTrue(wheel.consumesMomentum(.ended))
        XCTAssertFalse(wheel.consumesMomentum(.changed))
    }

    func testACancelledSwipeIgnoresTheLastDelta() {
        var wheel = Wheel()
        _ = wheel.begin(dx: 4, needsHorizontal: false)
        XCTAssertEqual(wheel.track(.cancelled, dx: 9, needsHorizontal: false), .end(translation: 4, updates: false, cancelled: true, consumes: true))
    }

    func testAHorizontalOnlyHostSkipsTheFirstChangeAndKeepsTheEnd() {
        var wheel = Wheel()
        XCTAssertNil(wheel.begin(dx: 6, needsHorizontal: true))
        XCTAssertEqual(wheel.track(.changed, dx: 5, needsHorizontal: true), .update(0))
        XCTAssertEqual(wheel.track(.changed, dx: 5, needsHorizontal: true), .update(5))
        XCTAssertEqual(wheel.track(.cancelled, dx: 5, needsHorizontal: true), .end(translation: 5, updates: false, cancelled: false, consumes: false))
        XCTAssertFalse(wheel.consumesMomentum(.changed))
    }

    func testAHeldEventIsReleasedOnce() {
        var wheel = Wheel()
        XCTAssertNil(wheel.release())
        wheel.hold(7)
        XCTAssertFalse(wheel.consumesMomentum(.changed))
        XCTAssertEqual(wheel.release(), 7)
        XCTAssertNil(wheel.release())
    }

    func testDirectionNeedsAMostlyHorizontalMove() {
        XCTAssertEqual(Wheel.direction(dx: 3, dy: 1, phase: .began), 1)
        XCTAssertEqual(Wheel.direction(dx: -3, dy: 1, phase: .changed), -1)
        XCTAssertNil(Wheel.direction(dx: 3, dy: 3, phase: .changed))
        XCTAssertNil(Wheel.direction(dx: 3, dy: 0, phase: .ended))
        XCTAssertTrue(Wheel.isVertical(dx: 3, dy: -3))
        XCTAssertFalse(Wheel.isVertical(dx: 0, dy: 0))
        XCTAssertTrue(Wheel.canStart(dx: 0, dy: 5, needsHorizontal: false))
        XCTAssertFalse(Wheel.canStart(dx: 2, dy: 1, needsHorizontal: true))
        XCTAssertTrue(Wheel.canStart(dx: 2, dy: 0, needsHorizontal: true))
    }

    private final class Host: LoomSwipeWheelHost {
        var revealWheel = LoomSwipeWheel<String>()
        var revealWheelCandidate: Element?
        var requiresHorizontalRevealStart = false
        var allowsRevealDirection: ((CGFloat) -> Bool)?
        var isRevealScrollInverted = true
        var isRevealActive: Bool { revealedElement != nil }
        var isRevealOpen = false
        var revealedElement: Element?
        var under: Element?
        var begins = true
        var log: [String] = []

        func revealScrollDelta(_ event: CGPoint) -> CGPoint { event }
        func heldRevealScroll(_ event: CGPoint, at point: CGPoint) -> String { "held \(Int(point.x))" }
        func revealElement(at point: CGPoint) -> Element? {
            log.append("find")
            return under
        }
        func beginReveal(_ element: Element, direction: CGFloat) -> Bool {
            log.append("begin \(Int(direction))")
            if begins { revealedElement = element }
            return begins
        }
        func updateReveal(translation: CGFloat, velocity: CGFloat?) { log.append("update \(Int(translation))") }
        func endReveal(translation: CGFloat, velocity: CGFloat?, cancelled: Bool) { log.append("end \(Int(translation)) \(cancelled)") }
        func closeReveal(animated: Bool) { log.append("close \(animated)") }
        func revealScrollStarted() { log.append("started") }
        func claimRevealScroll(_ event: CGPoint) { log.append("claim") }
        func replayRevealScroll(_ held: String) { log.append("replay " + held) }

        func send(_ phase: LoomEventPhase, _ dx: CGFloat = 0, _ dy: CGFloat = 0, momentum: LoomEventPhase = [], at point: CGPoint? = CGPoint(x: 3, y: 0)) -> Bool {
            log = []
            return revealScrollWheel(CGPoint(x: dx, y: dy), phase: phase, momentum: momentum, at: point)
        }
    }

    private func row(rightToLeft: Bool = false) -> Element {
        let row = Element(node: 0, kind: .hstack, scope: .empty)
        if rightToLeft { row.storedDirection = Element.directionRTL }
        return row
    }

    func testMomentumIsLeftToTheWheelState() {
        let host = Host()
        host.under = row()
        XCTAssertFalse(host.send(.began, 5, 0, momentum: .changed))
        XCTAssertEqual(host.log, [])
        XCTAssertTrue(host.send(.began, 5))
        XCTAssertTrue(host.send(.changed, 5, momentum: .changed))
        XCTAssertEqual(host.log, [])
    }

    func testMayBeginIsTakenOverARowUnlessTheStartMustBeHorizontal() {
        let host = Host()
        XCTAssertFalse(host.send(.mayBegin))
        host.under = row()
        XCTAssertTrue(host.send(.mayBegin))
        XCTAssertEqual(host.log, ["find"])
        XCTAssertFalse(host.send(.mayBegin, at: nil))
        XCTAssertEqual(host.log, [])
        host.requiresHorizontalRevealStart = true
        XCTAssertFalse(host.send(.mayBegin))
        XCTAssertEqual(host.log, [])
    }

    func testAStrokeStartsTheRowUnderThePointerAndFollowsIt() {
        let host = Host()
        host.under = row()
        XCTAssertTrue(host.send(.began, 5, 1))
        XCTAssertEqual(host.log, ["find", "begin 1", "started", "update 5", "claim"])
        XCTAssertNil(host.revealWheelCandidate)
        XCTAssertTrue(host.send(.changed, 4))
        XCTAssertEqual(host.log, ["update 9", "claim"])
        XCTAssertTrue(host.send(.stationary))
        XCTAssertEqual(host.log, ["claim"])
        XCTAssertTrue(host.send(.mayBegin))
        XCTAssertEqual(host.log, ["find"])
        XCTAssertTrue(host.send(.ended, 2))
        XCTAssertEqual(host.log, ["update 11", "end 11 false"])
        XCTAssertTrue(host.send(.changed, 3, momentum: .ended))
        XCTAssertFalse(host.send(.changed, 3, momentum: .changed))
    }

    func testTheWheelDirectionFollowsTheScrollSetting() {
        let host = Host()
        host.under = row()
        host.isRevealScrollInverted = false
        XCTAssertTrue(host.send(.began, 5))
        XCTAssertEqual(host.log, ["find", "begin -1", "started", "update -5", "claim"])
    }

    func testANewStrokeClosesTheTrackedRowAndLooksOnlyWhenItMayStart() {
        let host = Host()
        host.under = row()
        XCTAssertTrue(host.send(.began, 5))
        XCTAssertFalse(host.send(.began, 0, 0, at: nil))
        XCTAssertEqual(host.log, ["close true"])
        XCTAssertFalse(host.revealWheel.isTracking)
        host.revealedElement = nil
        host.requiresHorizontalRevealStart = true
        XCTAssertFalse(host.send(.began, 5, 1))
        XCTAssertEqual(host.log, [])
        XCTAssertTrue(host.send(.began, 5, 0))
        XCTAssertEqual(host.log, ["find", "begin 1", "started", "claim"])
        XCTAssertTrue(host.send(.changed, 7))
        XCTAssertEqual(host.log, ["update 0", "claim"])
        XCTAssertFalse(host.send(.ended, 7))
        XCTAssertEqual(host.log, ["end 0 false"])
    }

    func testAnEndPassesOnWhenTheStartMustBeHorizontal() {
        let host = Host()
        host.requiresHorizontalRevealStart = true
        host.revealedElement = row()
        host.revealWheelCandidate = row()
        XCTAssertFalse(host.send(.ended, 5))
        XCTAssertFalse(host.send(.cancelled, 5))
        XCTAssertEqual(host.log, [])
        XCTAssertNotNil(host.revealWheelCandidate)
    }

    func testAVerticalStrokeWithoutACandidateClosesAnOpenRow() {
        let host = Host()
        XCTAssertFalse(host.send(.changed, 0, 5))
        XCTAssertEqual(host.log, [])
        host.revealedElement = row()
        XCTAssertFalse(host.send(.changed, 0, 5))
        XCTAssertEqual(host.log, [])
        host.isRevealOpen = true
        XCTAssertFalse(host.send(.changed, 5, 1))
        XCTAssertEqual(host.log, [])
        XCTAssertFalse(host.send(.changed, 0, 5))
        XCTAssertEqual(host.log, ["close true"])
    }

    func testAStrokeWithoutMotionIsHeldUntilItMoves() {
        let host = Host()
        host.under = row()
        XCTAssertTrue(host.send(.began))
        XCTAssertEqual(host.log, ["find"])
        XCTAssertTrue(host.send(.changed))
        XCTAssertTrue(host.send(.stationary))
        XCTAssertEqual(host.log, [])
        XCTAssertNotNil(host.revealWheelCandidate)
        host.isRevealOpen = true
        XCTAssertFalse(host.send(.changed, 1, 5))
        XCTAssertEqual(host.log, ["replay held 3", "close true"])
        XCTAssertNil(host.revealWheelCandidate)
        XCTAssertTrue(host.send(.began))
        XCTAssertFalse(host.send(.ended, 5))
        XCTAssertEqual(host.log, [])
        XCTAssertNil(host.revealWheel.release())
    }

    func testOnlyTheStartOfAStrokeIsHeld() {
        let host = Host()
        host.revealWheelCandidate = row()
        XCTAssertFalse(host.send(.began, at: nil))
        XCTAssertNil(host.revealWheel.release())
        host.revealWheelCandidate = row()
        XCTAssertTrue(host.send(.changed))
        XCTAssertNil(host.revealWheel.release())
    }

    func testTheDirectionIsAskedInReadingOrderAndNotForTheOpenRow() {
        let host = Host(), right = row(rightToLeft: true)
        var asked: [CGFloat] = []
        host.allowsRevealDirection = {
            asked.append($0)
            return false
        }
        host.under = right
        XCTAssertFalse(host.send(.began, 5))
        XCTAssertEqual(asked, [-1])
        XCTAssertEqual(host.log, ["find"])
        host.under = row()
        XCTAssertFalse(host.send(.began, 5))
        XCTAssertEqual(asked, [-1, 1])
        host.revealedElement = host.under
        XCTAssertTrue(host.send(.began, 5))
        XCTAssertEqual(asked, [-1, 1])
        XCTAssertEqual(host.log, ["find", "begin 1", "started", "update 5", "claim"])
    }

    func testARowThatDoesNotBeginPassesTheStrokeOn() {
        let host = Host()
        host.under = row()
        host.begins = false
        XCTAssertFalse(host.send(.began, 5))
        XCTAssertEqual(host.log, ["find", "begin 1"])
        XCTAssertFalse(host.revealWheel.isTracking)
        XCTAssertFalse(host.send(.changed, 5))
        XCTAssertEqual(host.log, [])
    }
}
