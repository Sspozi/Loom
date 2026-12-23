import XCTest
@testable import LoomUI

final class SelectionLensPlanTests: XCTestCase {
    private let left = CGRect(x: 0, y: 3, width: 50, height: 34)
    private let right = CGRect(x: 100, y: 3, width: 50, height: 34)

    private func resting(at frame: CGRect) -> LoomSelectionLensPlan {
        var plan = LoomSelectionLensPlan()
        plan.request(frame)
        if let render = plan.update(lifted: false, transition: .immediate, now: 0).render { _ = plan.lensFrame(selection: render.selection, lifted: render.lifted) }
        return plan
    }

    func testLiftGrowsInPlaceBeforeItTravels() {
        var plan = resting(at: left)
        plan.request(right)
        let step = plan.update(lifted: true, transition: .immediate, now: 1)
        XCTAssertEqual(step.render, .init(selection: left, lifted: true, transition: .spring(0.3)))
        XCTAssertEqual(step.timer, .travel)
        XCTAssertEqual(step.delay, 0.1)
        XCTAssertEqual(plan.update(lifted: true, transition: .immediate, now: 1.05), .init())
        XCTAssertEqual(plan.fire(.travel), .init(selection: right, lifted: true, transition: .spring(0.4)))
        XCTAssertFalse(plan.hasTravel)
        XCTAssertEqual(plan.update(lifted: true, transition: .easeOut(0.1), now: 1.2).render,
                       .init(selection: right, lifted: true, transition: .easeOut(0.1)))
    }

    func testLiftInPlaceDoesNotTravel() {
        var plan = resting(at: left)
        let step = plan.update(lifted: true, transition: .immediate, now: 1)
        XCTAssertNil(step.timer)
        XCTAssertEqual(step.render, .init(selection: left, lifted: true, transition: .immediate))
    }

    func testQuickReleaseWaitsForTheShortestLift() {
        var plan = resting(at: left)
        _ = plan.update(lifted: true, transition: .immediate, now: 1)
        let step = plan.update(lifted: false, transition: .spring(0.4), now: 1.1)
        XCTAssertEqual(step.render, .init(selection: left, lifted: true, transition: .spring(0.4)))
        XCTAssertEqual(step.timer, .drop)
        XCTAssertEqual(step.delay, 0.25, accuracy: 0.0001)
        XCTAssertEqual(plan.update(lifted: false, transition: .immediate, now: 1.2), .init())
        XCTAssertTrue(plan.isLifted)
        XCTAssertEqual(plan.fire(.drop), .init(selection: left, lifted: false, transition: .spring(0.45)))
        XCTAssertFalse(plan.isLifted)
    }

    func testReleaseDuringTravelKeepsBothTimers() {
        var plan = resting(at: left)
        plan.request(right)
        _ = plan.update(lifted: true, transition: .immediate, now: 1)
        let step = plan.update(lifted: false, transition: .immediate, now: 1.05)
        XCTAssertNil(step.render)
        XCTAssertEqual(step.timer, .drop)
        XCTAssertTrue(plan.hasTravel)
        XCTAssertEqual(plan.fire(.travel)?.selection, right)
        XCTAssertEqual(plan.fire(.drop)?.lifted, false)
    }

    func testPressingAgainCancelsTheDrop() {
        var plan = resting(at: left)
        _ = plan.update(lifted: true, transition: .immediate, now: 1)
        _ = plan.update(lifted: false, transition: .immediate, now: 1.1)
        let step = plan.update(lifted: true, transition: .immediate, now: 1.2)
        XCTAssertTrue(step.cancelsDrop)
        XCTAssertFalse(plan.hasDrop)
        let late = plan.update(lifted: false, transition: .immediate, now: 2)
        XCTAssertEqual(late.render, .init(selection: left, lifted: false, transition: .spring(0.45)))
        XCTAssertNil(late.timer)
    }

    func testLateReleaseCancelsTheTravel() {
        var plan = resting(at: left)
        plan.request(right)
        _ = plan.update(lifted: true, transition: .immediate, now: 1)
        let step = plan.update(lifted: false, transition: .spring(0.4), now: 3)
        XCTAssertTrue(step.cancelsTravel)
        XCTAssertEqual(step.render, .init(selection: right, lifted: false, transition: .spring(0.4)))
    }

    func testMetalFollowsTheLiftAtOnce() {
        var plan = resting(at: left)
        plan.request(right)
        _ = plan.update(lifted: true, transition: .immediate, now: 1)
        let step = plan.updateMetal(lifted: false, now: 2)
        XCTAssertTrue(step.cancelsTravel)
        XCTAssertEqual(step.render, .init(selection: right, lifted: false, transition: .spring(0.34)))
        XCTAssertFalse(plan.isLifted)
    }

    func testLensFrameGrowsWhenLiftedAndSkipsEmptySelections() {
        var plan = LoomSelectionLensPlan()
        XCTAssertEqual(plan.lensFrame(selection: left, lifted: true), CGRect(x: -10, y: -5, width: 70, height: 50))
        XCTAssertEqual(plan.lensFrame(selection: left, lifted: false), left)
        XCTAssertNil(plan.lensFrame(selection: nil, lifted: false))
        XCTAssertNil(plan.lensFrame(selection: CGRect(x: 1, y: 1, width: 0, height: 9), lifted: true))
    }

    func testSettlingForgetsTheRestingPlace() {
        var plan = resting(at: left)
        plan.settle()
        plan.request(right)
        XCTAssertNil(plan.update(lifted: true, transition: .immediate, now: 1).timer)
    }

    func testTheLensModeReportsOnlyRealChanges() {
        var mode = LoomSelectionLensMode()
        XCTAssertTrue(mode.update(permitted: false, available: true, enabled: true))
        XCTAssertEqual(mode.isEnabled, false)
        XCTAssertFalse(mode.update(permitted: true, available: false, enabled: true))
        XCTAssertFalse(mode.update(permitted: true, available: true, enabled: false))
        XCTAssertTrue(mode.update(permitted: true, available: true, enabled: true))
        XCTAssertEqual(mode.isEnabled, true)
        XCTAssertFalse(mode.update(permitted: true, available: true, enabled: true))
        XCTAssertEqual([true, false].map(LoomSelectionLensMode.pillOpacity), [0, 1])
    }

    func testTheLensIsNotLookedUpWhenTheStyleForbidsIt() {
        var mode = LoomSelectionLensMode(), lookups = 0
        func look() -> Bool { lookups += 1; return true }
        _ = mode.update(permitted: false, available: look(), enabled: look())
        XCTAssertEqual(lookups, 0)
        _ = mode.update(permitted: true, available: look(), enabled: look())
        XCTAssertEqual(lookups, 2)
    }
}
