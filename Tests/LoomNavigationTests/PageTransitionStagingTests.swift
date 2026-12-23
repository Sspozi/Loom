import Foundation
import LoomCore
@testable import LoomNavigation
import XCTest

final class PageTransitionStagingTests: XCTestCase {
    private func scroll(_ phase: LoomEventPhase, _ deltaX: CGFloat, deltaY: CGFloat = 0, at time: TimeInterval = 0) -> LoomSwipeTracker.Scroll {
        .init(phase: phase, deltaX: deltaX, deltaY: deltaY, time: time)
    }

    func testAPushFadesTheIncomingBackdropInAndAPopFadesTheOutgoingOneOut() {
        let push = LoomTransitionStaging(isPush: true, interactive: false, duration: 0.3)
        XCTAssertEqual(push.incomingBackdrop, 0)
        XCTAssertEqual(push.outgoingBackdrop, 1)
        XCTAssertEqual(push.fade.page, .incoming)
        XCTAssertEqual(push.fade.opacity, 1)
        XCTAssertEqual(push.fade.duration, 0.1, accuracy: 0.00001)
        let pop = LoomTransitionStaging(isPush: false, interactive: false, duration: 0.6)
        XCTAssertEqual(pop.incomingBackdrop, 1)
        XCTAssertEqual(pop.outgoingBackdrop, 1)
        XCTAssertEqual(pop.fade.page, .outgoing)
        XCTAssertEqual(pop.fade.opacity, 0)
        XCTAssertEqual(pop.fade.duration, 0.2, accuracy: 0.00001)
    }

    func testAnInteractiveTurnLeavesTheBackdropsWhereTheFingerPutThem() {
        for isPush in [true, false] {
            let staging = LoomTransitionStaging(isPush: isPush, interactive: true, duration: 0.3)
            XCTAssertNil(staging.incomingBackdrop)
            XCTAssertNil(staging.outgoingBackdrop)
            XCTAssertEqual(staging.fade.page, isPush ? .incoming : .outgoing)
        }
    }

    func testOnlyANewPushedPageIsParkedBeforeItIsAttached() {
        let push = LoomTransitionStaging(isPush: true, interactive: false, duration: 1)
        let pop = LoomTransitionStaging(isPush: false, interactive: false, duration: 1)
        XCTAssertTrue(push.parksBeforeAttach(isAttached: false))
        XCTAssertFalse(push.parksBeforeAttach(isAttached: true))
        XCTAssertFalse(pop.parksBeforeAttach(isAttached: false))
    }

    func testAPageFrameIsKeptPlacedOrAnimated() {
        let old = CGRect(x: 0, y: 40, width: 100, height: 200), new = CGRect(x: 0, y: 80, width: 100, height: 160)
        XCTAssertEqual(LoomPageFrameChange.step(from: old, to: old, animated: true, hasLayer: true), .keep)
        XCTAssertEqual(LoomPageFrameChange.step(from: old, to: new, animated: true, hasLayer: true), .animate)
        XCTAssertEqual(LoomPageFrameChange.step(from: old, to: new, animated: true, hasLayer: false), .place)
        XCTAssertEqual(LoomPageFrameChange.step(from: old, to: new, animated: false, hasLayer: true), .place)
    }

    func testAHeaderChangeAnimatesOnlyWhatDiffersFromTheShownPage() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 200)
        let taller = CGRect(x: 0, y: 0, width: 100, height: 240), scrolled = CGRect(x: 0, y: 9, width: 100, height: 200)
        let both = LoomPageFrameChange(shownY: 10, shownBounds: bounds, placedY: 30, placedBounds: taller)
        XCTAssertEqual(both.slidesFrom, 10)
        XCTAssertEqual(both.growsFrom, bounds)
        let still = LoomPageFrameChange(shownY: 30, shownBounds: scrolled, placedY: 30, placedBounds: bounds)
        XCTAssertNil(still.slidesFrom)
        XCTAssertNil(still.growsFrom)
    }

    func testASwipeStartsOnlyWithAHorizontalFirstEvent() {
        XCTAssertNil(LoomSwipeTracker(scroll(.changed, 5), inverted: true, rightToLeft: false))
        XCTAssertNil(LoomSwipeTracker(scroll(.began, 5, deltaY: 1), inverted: true, rightToLeft: false))
        XCTAssertNil(LoomSwipeTracker(scroll([.began, .changed], 5), inverted: true, rightToLeft: false))
        XCTAssertEqual(LoomSwipeTracker(scroll(.began, 5), inverted: true, rightToLeft: false)?.direction, .back)
        XCTAssertEqual(LoomSwipeTracker(scroll(.began, 5), inverted: true, rightToLeft: true)?.direction, .forward)
    }

    func testEachPhaseMovesEndsOrIgnoresTheSwipe() throws {
        let start = try XCTUnwrap(LoomSwipeTracker(scroll(.began, 5), inverted: true, rightToLeft: false))
        func next(_ swipe: LoomSwipeTracker, _ scroll: LoomSwipeTracker.Scroll?, flings: Bool = false) -> LoomSwipeTracker? {
            swipe.advanced(by: scroll, inverted: true, rightToLeft: false, width: 100, flings: flings)
        }
        let first = try XCTUnwrap(next(start, scroll(.changed, 10, at: 0.01)))
        XCTAssertEqual(first.phase, .changed)
        XCTAssertEqual(first.distance, 0)
        let moved = try XCTUnwrap(next(first, scroll(.changed, 40, at: 0.02)))
        XCTAssertEqual(moved.distance, 40)
        XCTAssertEqual(next(moved, scroll(.ended, 0, at: 0.03))?.phase, .committed)
        XCTAssertEqual(next(moved, scroll(.cancelled, 0, at: 0.03), flings: true)?.phase, .cancelled)
        XCTAssertEqual(next(first, scroll(.ended, 0, at: 0.03))?.phase, .cancelled)
        XCTAssertEqual(next(moved, nil)?.phase, .cancelled)
        XCTAssertEqual(next(moved, nil)?.distance, 40)
        XCTAssertNil(next(moved, scroll(.stationary, 0)))
        XCTAssertNil(next(moved, scroll(.began, 5)))
        XCTAssertNil(next(moved, scroll([], 5)))
    }
}
