import LoomCore
@testable import LoomUI
import XCTest

final class ChartMotionClockTests: XCTestCase {
    private final class Driver: LoomFrameDriver {
        var ticks: [(Double) -> Void] = []
        var stops = 0

        func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
            XCTAssertEqual(maxFps, 0)
            ticks.append(tick)
            return { self.stops += 1 }
        }
    }

    func testARunningClockIsNotStartedTwiceAndStopsOnce() {
        let clock = ChartMotionClock(), driver = Driver()
        XCTAssertFalse(clock.isRunning)
        XCTAssertTrue(clock.start(on: driver, now: { 1 }, step: { _ in }))
        XCTAssertTrue(clock.start(on: driver, now: { 5 }, step: { _ in }))
        XCTAssertEqual(driver.ticks.count, 1)
        XCTAssertEqual(clock.elapsed(at: 2), 1)
        clock.halt()
        clock.halt()
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(driver.stops, 1)
    }

    func testAClockWithoutADriverDoesNotStart() {
        let clock = ChartMotionClock()
        XCTAssertFalse(clock.start(on: nil, now: { XCTFail(); return 0 }, step: { _ in XCTFail() }))
        XCTAssertFalse(clock.isRunning)
    }

    func testStepsReadTheClockAndMeasureFromTheLastFrame() {
        let clock = ChartMotionClock(), driver = Driver()
        var time = 10.0, elapsed: [Double] = []
        XCTAssertTrue(clock.start(on: driver, now: { time }, step: { elapsed.append(clock.elapsed(at: $0)) }))
        for next in [10.5, 10.75, 12] {
            time = next
            driver.ticks.first?(0)
        }
        XCTAssertEqual(elapsed, [0.5, 0.25, 1.25])
        clock.halt()
    }

    func testARestartForgetsThePauseBefore() {
        let clock = ChartMotionClock(), driver = Driver()
        XCTAssertTrue(clock.start(on: driver, now: { 1 }, step: { _ in }))
        clock.halt()
        XCTAssertTrue(clock.start(on: driver, now: { 100 }, step: { _ in }))
        XCTAssertEqual(clock.elapsed(at: 100.5), 0.5)
    }

    func testAnAbandonedClockStopsItsFrames() {
        let driver = Driver()
        var clock: ChartMotionClock? = ChartMotionClock()
        XCTAssertEqual(clock?.start(on: driver, now: { 0 }, step: { _ in }), true)
        clock = nil
        XCTAssertEqual(driver.stops, 1)
    }
}
