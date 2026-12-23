import LoomCore
import XCTest

final class ChartFadeTests: XCTestCase {
    func testTheFadeStartsWithItsFirstFrameAndEndsOnce() throws {
        var fade = ChartFade()
        XCTAssertEqual(fade.progress(at: 40), 0)
        let early = try XCTUnwrap(fade.progress(at: 40.05)), late = try XCTUnwrap(fade.progress(at: 40.11))
        XCTAssertGreaterThan(early, 0.05 / ChartFade.duration)
        XCTAssertGreaterThan(late, early)
        XCTAssertLessThan(late, 1)
        XCTAssertNil(fade.progress(at: 40.23))
        XCTAssertNil(fade.progress(at: 41))
    }

    func testAClockThatRunsBackKeepsTheFirstPicture() {
        var fade = ChartFade()
        _ = fade.progress(at: 10)
        XCTAssertEqual(fade.progress(at: 9), 0)
    }

    func testStillChartsAndReducedMotionDoNotFade() {
        var options = ChartOptions()
        XCTAssertTrue(ChartFade.runs(options, reduceMotion: false))
        XCTAssertFalse(ChartFade.runs(options, reduceMotion: true))
        options.animated = false
        XCTAssertFalse(ChartFade.runs(options, reduceMotion: false))
    }
}
