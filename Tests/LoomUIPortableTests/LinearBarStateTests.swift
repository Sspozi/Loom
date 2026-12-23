import XCTest
import LoomCore
@testable import LoomUI

final class LinearBarStateTests: XCTestCase {
    func testAPictureLoadsOnANewNameOrAnotherScaleOnly() {
        var picture = LoomLinearPicture()
        XCTAssertFalse(picture.needsUpdate(to: "", scale: 2, shownScale: 1))
        XCTAssertTrue(picture.needsUpdate(to: "knob", scale: 2, shownScale: 1))
        XCTAssertEqual(picture.load { $0 + "@2x" }, "knob@2x")
        XCTAssertTrue(picture.isShown)
        XCTAssertFalse(picture.needsUpdate(to: "knob", scale: 2, shownScale: 2))
        XCTAssertTrue(picture.needsUpdate(to: "knob", scale: 1, shownScale: 2))
    }

    func testAMissingPictureIsNotShownAndNotAskedAgainForItsScale() {
        var picture = LoomLinearPicture()
        XCTAssertTrue(picture.needsUpdate(to: "gone", scale: 2, shownScale: 1))
        XCTAssertNil(picture.load { (_: String) -> Int? in nil })
        XCTAssertFalse(picture.isShown)
        XCTAssertFalse(picture.needsUpdate(to: "gone", scale: 2, shownScale: 1))
        picture.forget()
        XCTAssertTrue(picture.needsUpdate(to: "gone", scale: 2, shownScale: 1))
    }

    func testAnEmptyNameHidesThePictureWithoutLoading() {
        var picture = LoomLinearPicture()
        _ = picture.needsUpdate(to: "knob", scale: 1, shownScale: 1)
        _ = picture.load { _ in 1 }
        XCTAssertTrue(picture.needsUpdate(to: "", scale: 1, shownScale: 1))
        XCTAssertNil(picture.load { (_: String) -> Int? in XCTFail(); return 1 })
        XCTAssertFalse(picture.isShown)
    }

    func testATrackRunsFromItsStartAndDropsOnAStillLayout() {
        var track = LoomLinearTrack<CGFloat>()
        XCTAssertEqual(track.move(from: 1, to: 5, animated: true), .run(from: 1))
        XCTAssertTrue(track.isRunning)
        XCTAssertEqual(track.move(from: 5, to: 5, animated: true), .keep)
        XCTAssertTrue(track.isRunning)
        XCTAssertEqual(track.move(from: 3, to: 7, animated: false), .drop)
        XCTAssertFalse(track.isRunning)
        XCTAssertEqual(track.move(from: 3, to: 7, animated: false), .keep)
    }

    func testATrackEndsWhenItsAnimationIsGone() {
        var track = LoomLinearTrack<CGPoint>()
        XCTAssertFalse(track.resume(attached: true))
        track.start()
        XCTAssertTrue(track.resume(attached: true))
        XCTAssertFalse(track.resume(attached: false))
        XCTAssertFalse(track.resume(attached: true))
        XCTAssertFalse(track.stop())
    }

    func testAnIdleTrackDoesNotLookForAnAnimation() {
        var track = LoomLinearTrack<CGFloat>()
        func attached() -> Bool { XCTFail(); return true }
        XCTAssertFalse(track.resume(attached: attached()))
    }

    func testAWidthWithinRoundingDoesNotRun() {
        var track = LoomLinearTrack<CGFloat>()
        XCTAssertEqual(track.move(from: 1, to: 1 + CGFloat.ulpOfOne, animated: true, differs: LoomLinearTracks.differs), .keep)
        XCTAssertEqual(track.move(from: 1, to: 1.01, animated: true, differs: LoomLinearTracks.differs), .run(from: 1))
    }

    func testPlaybackCarriesOnOnlyWithEveryAnimationItNeeds() {
        var run = LoomLinearPlayback(), tracks = LoomLinearTracks()
        let playback = LoomLinearOptions.Playback(duration: 10, begin: 0, offset: 0, speed: 1, seek: nil)
        XCTAssertEqual(run.apply(playback, at: 0, width: 100, scrubber: .zero, attached: false), .start(playback))
        XCTAssertFalse(tracks.carry(run, at: 1, hasScrubber: false, widthAttached: true, positionAttached: true))
        tracks.width.start()
        XCTAssertTrue(tracks.carry(run, at: 1, hasScrubber: false, widthAttached: true, positionAttached: false))
        XCTAssertFalse(tracks.carry(run, at: 1, hasScrubber: false, widthAttached: false, positionAttached: true))
        XCTAssertFalse(tracks.carry(run, at: 1, hasScrubber: true, widthAttached: true, positionAttached: true))
        tracks.position.start()
        XCTAssertTrue(tracks.carry(run, at: 1, hasScrubber: true, widthAttached: true, positionAttached: true))
        XCTAssertFalse(tracks.carry(run, at: 1, hasScrubber: true, widthAttached: true, positionAttached: false))
        XCTAssertFalse(tracks.carry(run, at: 10, hasScrubber: true, widthAttached: true, positionAttached: true))
    }

    func testPaintChangesWithAnyOfItsSources() {
        func paint(_ tint: String?, _ background: String?, _ fetching: Value, _ preview: Value) -> LoomLinearPaint {
            LoomLinearPaint(tint: tint.flatMap { ColorRef(.string($0)) }, background: background.flatMap { ColorRef(.string($0)) }, fetching: fetching, preview: preview)
        }
        let base = paint("accent", nil, .null, .null)
        XCTAssertEqual(base, paint("accent", nil, .null, .null))
        XCTAssertNotEqual(base, paint("text", nil, .null, .null))
        XCTAssertNotEqual(base, paint("accent", "text", .null, .null))
        XCTAssertNotEqual(base, paint("accent", nil, .string("text"), .null))
        XCTAssertNotEqual(base, paint("accent", nil, .null, .string("text")))
    }
}
