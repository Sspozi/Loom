import LoomCore
import XCTest

final class MediaClockTests: XCTestCase {
    private let gif = LoomMediaTimeline(starts: [0, 0.1, 0.3, 0.6], duration: 1)

    private func source(_ flags: String) throws -> LoomMediaSource { try XCTUnwrap(LoomMediaSource("gif:wave" + flags)) }

    private func names(_ events: [Value]) -> [String] {
        events.map { event in
            guard case let .record(fields) = event else { return "" }
            return (fields["event"]?.text ?? "") + (fields["frame"] ?? fields["frames"] ?? .null).text
        }
    }

    private func play(_ steps: [(Double, String)]) throws -> [String] {
        var clock = LoomMediaClock()
        return try steps.map { time, flags in
            let shown = clock.show(try source(flags), gif, at: time)
            return "\(shown.frame)\(shown.moves ? ">" : "|")" + names(shown.events).joined(separator: ",")
        }
    }

    func testAnInactiveWindowHoldsTheFrameAndItsEvents() throws {
        var clock = LoomMediaClock()
        let looped = try source(":loop"), once = try source(":once:at=2")
        XCTAssertEqual(clock.show(looped, gif, at: 10).frame, 0)
        XCTAssertEqual(clock.show(looped, gif, at: 10.2).frame, 1)
        let held = clock.show(looped, gif, at: 10.25, inActiveWindow: false)
        XCTAssertEqual(held.frame, 1)
        XCTAssertFalse(held.moves)
        XCTAssertEqual(clock.show(looped, gif, at: 60, inActiveWindow: false).frame, 1)
        XCTAssertEqual(clock.show(looped, gif, at: 90).frame, 1)
        XCTAssertEqual(clock.show(looped, gif, at: 90.1).frame, 2)
        clock = LoomMediaClock()
        XCTAssertEqual(clock.show(once, gif, at: 0, inActiveWindow: false).frame, 0)
        XCTAssertEqual(names(clock.show(once, gif, at: 9, inActiveWindow: false).events), [])
        _ = clock.show(once, gif, at: 20)
        XCTAssertEqual(names(clock.show(once, gif, at: 20.4).events), ["frame2"])
        XCTAssertEqual(names(clock.show(once, gif, at: 21).events), ["end3"])
    }

    func testAPauseInAnInactiveWindowGoesOnAfterIt() throws {
        var clock = LoomMediaClock()
        _ = clock.show(try source(":loop"), gif, at: 0)
        XCTAssertEqual(clock.show(try source(":loop:paused"), gif, at: 0.4).frame, 2)
        XCTAssertEqual(clock.show(try source(":loop:paused"), gif, at: 5, inActiveWindow: false).frame, 2)
        XCTAssertFalse(clock.show(try source(":loop:paused"), gif, at: 6).moves)
        _ = clock.show(try source(":loop"), gif, at: 7)
        XCTAssertEqual(clock.show(try source(":loop"), gif, at: 7.3).frame, 3)
    }

    func testFramesKeepTheirOwnLength() {
        XCTAssertEqual([-1, 0, 0.09, 0.1, 0.29, 0.3, 0.6, 5].map(gif.frame), [0, 0, 0, 1, 1, 2, 3, 3])
        for frame in 0..<4 { XCTAssertEqual(gif.frame(at: gif.time(showing: frame)), frame) }
        XCTAssertEqual(gif.time(showing: 9), 0)
        XCTAssertFalse(LoomMediaTimeline(starts: [0], duration: 0).isAnimated)
    }

    func testANameWithoutFlagsIsLeftToTheHost() throws {
        for (flags, controls, repeats) in [("", false, true), (":tint", false, true), (":loop", true, true), (":paused", true, true), (":once", true, false), (":play=1", true, false), (":at=2", true, true), (":from=1:loop", true, true)] {
            XCTAssertEqual(try source(flags).controlsPlayback, controls, flags)
            XCTAssertEqual(try source(flags).repeats, repeats, flags)
        }
        let data = try XCTUnwrap(LoomMediaSource("lottie:data:a"))
        XCTAssertTrue(data.controlsPlayback)
        XCTAssertFalse(data.repeats)
    }

    func testOncePlaysToItsLastFrameAndReportsTheEndOnce() throws {
        XCTAssertEqual(try play([(10, ":once"), (10.35, ":once"), (11, ":once"), (12, ":once")]), ["0>load4", "2>", "3|end3", "3|"])
    }

    func testALoopReportsEachPassAndSkippedOnesOnce() throws {
        XCTAssertEqual(try play([(0, ":loop"), (0.95, ":loop"), (1.05, ":loop"), (9.2, ":loop")]), ["0>load4", "3>", "0>loop3", "1>loop3"])
    }

    func testARangePlaysBetweenItsFrames() throws {
        let range = ":from=2:to=1"
        XCTAssertEqual(try play([(0, range), (0.19, range), (0.21, range), (0.6, range)]), ["1>load4", "1>", "2>", "2|end2"])
        XCTAssertEqual(try play([(0, range + ":loop"), (0.55, range + ":loop")]), ["1>load4", "1>loop2"])
    }

    func testPauseHoldsTheFrameAndGoesOnFromIt() throws {
        XCTAssertEqual(try play([(0, ":loop"), (0.35, ":loop:paused"), (5, ":loop:paused"), (6, ":loop"), (6.3, ":loop")]), ["0>load4", "2|", "2|", "2>", "3>"])
        XCTAssertEqual(try play([(0, ":once:paused"), (9, ":once:paused"), (9.5, ":once"), (9.65, ":once")]), ["0|load4", "0|", "0>", "1>"])
    }

    func testANewTokenRestartsAndManualWaitsForIt() throws {
        XCTAssertEqual(try play([(0, ":play=1"), (2, ":play=1"), (3, ":play=2"), (3.2, ":play=2")]), ["0>load4", "3|end3", "0>", "1>"])
        XCTAssertEqual(try play([(0, ":manual:from=1"), (5, ":manual:from=1"), (6, ":manual:from=1:play=a"), (6.3, ":manual:from=1:play=a")]), ["1|load4", "1|", "1>", "2>"])
        XCTAssertEqual(try play([(0, ":still:from=2"), (5, ":still:from=2")]), ["2|load4", "2|"])
    }

    func testTriggersRunOncePerPassAlsoWhenFramesAreSkipped() throws {
        let at = ":loop:at=0,2"
        XCTAssertEqual(try play([(0, at), (0.05, at), (0.7, at), (1.02, at), (1.9, at)]), ["0>load4,frame0", "0>", "3>frame2", "0>loop3,frame0", "3>frame2"])
        XCTAssertEqual(try play([(0, ":once:at=3,8"), (4, ":once:at=3,8")]), ["0>load4", "3|frame3,end3"])
    }

    func testStillPicturesAndEmptyMediaDoNotMove() throws {
        var clock = LoomMediaClock()
        let still = clock.show(try source(":once"), LoomMediaTimeline(starts: [0], duration: 0), at: 1)
        XCTAssertEqual(still.frame, 0)
        XCTAssertFalse(still.moves)
        XCTAssertEqual(still.events, [LoomMediaPlaybackEvent.loaded(frames: 1)])
        XCTAssertEqual(clock.show(try source(":loop"), LoomMediaTimeline(starts: [], duration: 0), at: 1).events, [])
    }

    func testAnotherPictureStartsAgain() throws {
        var clock = LoomMediaClock()
        _ = clock.show(try source(":loop"), gif, at: 0)
        let next = clock.show(try XCTUnwrap(LoomMediaSource("gif:other:loop")), gif, at: 0.7)
        XCTAssertEqual(next.frame, 0)
        XCTAssertEqual(names(next.events), ["load4"])
    }
}
