import LoomGeometry
import XCTest
import LoomCore

final class RadialProgressModelTests: XCTestCase {
    func testGlyphNamesMatchTheHostStates() {
        XCTAssertEqual(RadialGlyph("download", icon: ""), .remote)
        XCTAssertEqual(RadialGlyph("cancel", icon: ""), .fetching)
        XCTAssertEqual(RadialGlyph("done", icon: ""), .success)
        XCTAssertEqual(RadialGlyph("icon", icon: "pause"), .icon("pause"))
        XCTAssertEqual(RadialGlyph("unknown", icon: "pause"), .none)
    }

    func testRemoteToFetchingUsesThePortableFlowAndSettlesOnTheTargetProgress() {
        var model = RadialProgressModel()
        model.set(RadialState(glyph: .remote, progress: 0, force: false), animated: false, at: 0, reduceMotion: false)
        model.set(RadialState(glyph: .fetching, progress: 0.4, force: false), animated: true, at: 1, reduceMotion: false)
        XCTAssertNotNil(model.flowTrack)
        XCTAssertNotNil(model.morphTrack)
        XCTAssertTrue(model.isAnimating)
        model.advance(to: 1.1)
        let frame = RadialFrame(model, at: 1.1)
        XCTAssertNotNil(frame.flow)
        model.advance(to: 3)
        XCTAssertFalse(model.isAnimating)
        XCTAssertEqual(model.ring.displayedProgress, 0.4, accuracy: 0.0001)
        XCTAssertEqual(model.ring.alpha, 1, accuracy: 0.0001)
        XCTAssertTrue(model.rotating)
    }

    func testFetchingToRemoteFinishesTheRingAndRotationWithoutAHost() {
        var model = RadialProgressModel()
        model.set(RadialState(glyph: .fetching, progress: 0.7, force: false), animated: false, at: 0, reduceMotion: false)
        XCTAssertTrue(model.rotating)
        model.set(RadialState(glyph: .remote, progress: 0, force: false), animated: true, at: 1, reduceMotion: false)
        model.advance(to: 2)
        XCTAssertEqual(model.ring.alpha, 0, accuracy: 0.0001)
        XCTAssertEqual(model.ring.displayedProgress, 0, accuracy: 0.0001)
        XCTAssertFalse(model.rotating)
        XCTAssertFalse(model.isAnimating)
    }

    func testFlowPathGeometryIsSharedWithTheRenderer() {
        let center = RadialProgressModel().ringCenter
        let radius = RadialProgressModel().ringRadius
        let path = RadialProgressFlowCache.path(diameter: 40, center: center, radius: radius)
        XCTAssertEqual(path.diameter, 40)
        XCTAssertEqual(path.radius, radius, accuracy: 0.0001)
        XCTAssertGreaterThan(path.total, path.entryDistance)
        XCTAssertGreaterThan(path.entryDistance, path.stemLength)
    }

    private func fetching(_ progress: CGFloat = 0.4) -> RadialProgressModel {
        var model = RadialProgressModel()
        model.set(RadialState(glyph: .fetching, progress: progress, force: false), animated: false, at: 0, reduceMotion: false)
        return model
    }

    func testFramesStopAtTheEndOfEveryTrack() {
        var model = fetching()
        model.set(RadialState(glyph: .play, progress: 0, force: false), animated: true, at: 1, reduceMotion: false)
        let frames = model.frames(from: 1.1)
        XCTAssertEqual(frames.map(\.time), frames.map(\.time).sorted())
        XCTAssertEqual(frames.first?.time, 1.1)
        XCTAssertEqual(frames.last?.time, model.horizon)
        XCTAssertEqual(frames.count, 4)
        XCTAssertEqual(frames.last?.ring.alpha, 0)
        XCTAssertNotNil(frames.first?.old)
        XCTAssertNil(frames.last?.old)
        XCTAssertEqual(model.frames(from: 5).count, 1)
        XCTAssertEqual(model.frame(at: model.horizon).content, .glyph(.play))
        XCTAssertNotNil(model.swapTrack)
    }

    func testTheRingSpinsUntilTheFrameThatHidesIt() throws {
        var model = fetching()
        let endless = try XCTUnwrap(RadialSpin(model.frames(from: 0)))
        XCTAssertEqual(endless.begin, 0)
        XCTAssertEqual(endless.duration, .infinity)
        XCTAssertEqual(RadialSpin.turn, 2)
        model.set(RadialState(glyph: .play, progress: 0, force: false), animated: true, at: 1, reduceMotion: false)
        let last = try XCTUnwrap(RadialSpin(model.frames(from: 1)))
        XCTAssertEqual(last.begin, 0)
        XCTAssertEqual(last.duration, try XCTUnwrap(model.ring.alphaTrack).end, accuracy: 1e-9)
        model.advance(to: 3)
        XCTAssertNil(RadialSpin(model.frames(from: 3)))
        XCTAssertNil(RadialSpin([]))
    }

    func testAFlowSpinsFromTheAngleWhereTheArrowEntersTheRing() throws {
        var model = RadialProgressModel()
        model.set(RadialState(glyph: .remote, progress: 0, force: false), animated: false, at: 0, reduceMotion: false)
        model.set(RadialState(glyph: .fetching, progress: 0.4, force: false), animated: true, at: 1, reduceMotion: false)
        let spin = try XCTUnwrap(RadialSpin(model.frames(from: 1)))
        XCTAssertEqual(spin.begin, try XCTUnwrap(model.flowTrack).end)
        XCTAssertEqual(spin.from, model.flowPath().entryAngle + .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(spin.duration, .infinity)
    }

    func testReducedMotionKeepsAGlyphChangeStillUntilItEnds() {
        for reduced in [true, false] {
            var model = fetching()
            model.set(RadialState(glyph: .play, progress: 0, force: false), animated: true, at: 1, reduceMotion: reduced)
            model.set(RadialState(glyph: .play, progress: 0.5, force: false), animated: false, at: 1.05, reduceMotion: false)
            let frame = model.frame(at: 1.1)
            XCTAssertNotNil(frame.old)
            XCTAssertGreaterThan(frame.alpha, 0)
            XCTAssertLessThan(frame.alpha, 1)
            XCTAssertEqual(frame.scale == 1, reduced)
            XCTAssertEqual(frame.oldScale == 1, reduced)
        }
    }

    func testAFadingRingKeepsItsPictureAndAMaskIsRemovedAtRest() {
        func picture(_ alpha: CGFloat, cutout: Bool, masked: Bool = false, resting: Bool = false) -> RadialRingPicture {
            RadialRingPicture(RadialRingKey(alpha: alpha, progress: 0.3), cutout: cutout, masked: masked, resting: resting)
        }
        let full = RadialRingKey(alpha: 1, progress: 0.3), half = RadialRingKey(alpha: 0.5, progress: 0.3), none = RadialRingKey(alpha: 0, progress: 0.3)
        XCTAssertEqual(picture(0.5, cutout: false), .arc(full, opacity: 0.5))
        XCTAssertEqual(picture(1, cutout: false), .arc(full, opacity: 1))
        XCTAssertEqual(picture(0, cutout: false, resting: true), .arc(none, opacity: 1))
        XCTAssertEqual(picture(0.5, cutout: true), .cut(half))
        XCTAssertEqual(picture(1, cutout: true, masked: true, resting: true), .cut(full))
        XCTAssertEqual(picture(0, cutout: true, masked: true), .cut(none))
        XCTAssertEqual(picture(0, cutout: true), .unchanged)
        XCTAssertEqual(picture(0, cutout: true, masked: true, resting: true), .uncut)
        XCTAssertEqual(picture(0, cutout: true, resting: true), .uncut)
    }
}
