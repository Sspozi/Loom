#if DEBUG || os(Linux) || os(Windows)
import Foundation
import LoomGeometry
import XCTest
@testable import LoomUI

final class GPUIAnimationTrackTests: XCTestCase {
    private typealias Tracks = GPUILayerTracks

    func testTransformUsesTheModelForAMissingEndpoint() throws {
        var model = LoomTransform3D.identity
        model.m11 = 2
        model.m22 = 4
        model.m41 = -6
        model.m42 = 8
        var sample = GPUIAnimated(position: .zero, bounds: .zero, opacity: 1, cornerRadius: 0, transform: model)
        XCTAssertEqual(sample.matrix, model)
        let timing = try XCTUnwrap(Tracks.Timing(begin: 0, duration: 1))
        let track = Tracks.Track(target: .transform, timing: timing, curve: .ease(.init(), from: SIMD4(1, 2, 0, 4), to: nil), isAdditive: false)
        let tracks = try XCTUnwrap(Tracks([track], transform: model))
        XCTAssertTrue(tracks.apply(at: 0.5, to: &sample))
        XCTAssertTrue(sample.movesTransform)
        XCTAssertEqual(GPUIAnimated.parts(sample.matrix), SIMD4(1.5, 3, -3, 6))

        var perspective = model
        perspective.m34 = 0.01
        XCTAssertNil(Tracks([track], transform: perspective))
        var singleAxis = track
        singleAxis.target = .scaleX
        XCTAssertNil(Tracks([singleAxis], transform: model))
        XCTAssertNotNil(Tracks([singleAxis]))
        XCTAssertNotNil(Tracks([singleAxis], transform: .identity))
    }

    func testRotationCombinesOnlyWithUniformScale() throws {
        let timing = try XCTUnwrap(Tracks.Timing(begin: 0, duration: 1))
        let rotation = Tracks.Track(target: .rotation, timing: timing, curve: .ease(.init(), from: .zero, to: .init(repeating: .pi)), isAdditive: false)
        var scale = Tracks.Track(target: .scale, timing: timing, curve: .ease(.init(), from: nil, to: .init(repeating: 3)), isAdditive: false)
        let tracks = try XCTUnwrap(Tracks([rotation, scale]))
        var sample = GPUIAnimated(position: .zero, bounds: .zero, opacity: 1, cornerRadius: 0)
        XCTAssertTrue(tracks.apply(at: 0.5, to: &sample))
        XCTAssertEqual(sample.matrix.m11, 0, accuracy: 1e-12)
        XCTAssertEqual(sample.matrix.m12, 2, accuracy: 1e-12)
        XCTAssertEqual(sample.matrix.m21, -2, accuracy: 1e-12)
        XCTAssertEqual(sample.matrix.m22, 0, accuracy: 1e-12)
        scale.target = .scaleX
        XCTAssertNil(Tracks([rotation, scale]))
        XCTAssertNil(Tracks.Target("backgroundColor"))
        XCTAssertEqual(Tracks.Target("filters.blur.inputRadius"), .unseen)
    }

    func testGroupSuppliesTheDurationAndEasesTheChildClock() throws {
        let group = try XCTUnwrap(Tracks.Timing(begin: 5, duration: 2, fillsBefore: true))
        let child = try XCTUnwrap(Tracks.Timing(begin: 0, duration: 0, inherited: group.duration))
        let ease = Tracks.Ease(x1: 1.0 / 3, y1: 0, x2: 2.0 / 3, y2: 0)
        let track = Tracks.Track(target: .positionX, timing: child, group: group, groupEase: ease,
                                 curve: .ease(.init(), from: .zero, to: .init(repeating: 16)), isAdditive: true)
        var sample = GPUIAnimated(position: CGPoint(x: 8, y: 1), bounds: .zero, opacity: 1, cornerRadius: 0)
        XCTAssertTrue(track.apply(4, to: &sample))
        XCTAssertEqual(sample.position.x, 8)
        XCTAssertTrue(track.apply(6, to: &sample))
        XCTAssertEqual(sample.position, CGPoint(x: 10, y: 1))
        XCTAssertFalse(track.apply(7, to: &sample))
        XCTAssertEqual(Tracks.Timing(begin: 0, duration: 0)?.duration, 0.25)
        XCTAssertNil(Tracks.Timing(begin: 0, duration: 0, inherited: 0))
        XCTAssertNil(Tracks.Timing(begin: 0, speed: 0, duration: 1))
        XCTAssertNil(Tracks.Timing(begin: 0, duration: 1, repeatDuration: 2))
    }

    func testFractionalRepeatsHoldTheLastReversedSample() throws {
        let timing = try XCTUnwrap(Tracks.Timing(begin: 3, speed: 2, offset: 0.25, duration: 1, repeatCount: 1.75,
                                                 reverses: true, fillsAfter: true, ends: false))
        let track = Tracks.Track(target: .opacity, timing: timing, curve: .ease(.init(), from: .zero, to: .init(repeating: 1)), isAdditive: false)
        for (time, expected) in [(2.0, 0.6), (3.5, 0.75), (4.0, 0.25), (4.625, 0.5), (10.0, 0.5)] {
            var sample = GPUIAnimated(position: .zero, bounds: .zero, opacity: 0.6, cornerRadius: 0)
            XCTAssertTrue(track.apply(time, to: &sample))
            XCTAssertEqual(sample.opacity, expected)
        }
    }

    func testKeyframesRespectDiscreteSlotsAndRepeatedTimes() throws {
        let timing = try XCTUnwrap(Tracks.Timing(begin: 0, duration: 1, fillsAfter: true, ends: false))
        let values = [0.0, 4, 8, 24].map { SIMD4<Double>(repeating: $0) }
        func radius(_ time: Double, discrete: Bool, times: [Double]? = nil) throws -> Double {
            let keys = try XCTUnwrap(Tracks.keyTimes(times, count: values.count, discrete: discrete))
            let curve = Tracks.Curve.keys(.init(), times: keys, values: values, eases: [], isDiscrete: discrete)
            let track = Tracks.Track(target: .cornerRadius, timing: timing, curve: curve, isAdditive: false)
            var sample = GPUIAnimated(position: .zero, bounds: .zero, opacity: 1, cornerRadius: 0)
            XCTAssertTrue(track.apply(time, to: &sample))
            return sample.cornerRadius
        }
        XCTAssertEqual(try radius(0.25, discrete: true), 4)
        XCTAssertEqual(try radius(1, discrete: true), 24)
        XCTAssertEqual(try radius(0.5, discrete: true, times: [0, 0.5, 0.8, 1]), 4)
        XCTAssertEqual(try radius(0.75, discrete: false, times: [0, 0.5, 0.5, 1]), 16)
        XCTAssertNil(Tracks.keyTimes(nil, count: 1, discrete: false))
        XCTAssertNil(Tracks.keyTimes([0, 1], count: 3, discrete: true))
        XCTAssertNil(Tracks.keyTimes([0.1, 1], count: 2, discrete: false))
        XCTAssertNil(Tracks.keyTimes([0, 0.6, 0.4], count: 3, discrete: false))
    }

    func testSpringSupportsUnderdampedAndCriticalMotion() throws {
        let bounce = try XCTUnwrap(Tracks.Spring(mass: 1, stiffness: 4, damping: 0, velocity: 0))
        XCTAssertEqual(bounce(.pi / 4), 1, accuracy: 1e-12)
        let critical = try XCTUnwrap(Tracks.Spring(mass: 1, stiffness: 4, damping: 4, velocity: 1))
        XCTAssertEqual(critical(0.5), 1 - 1.5 * exp(-1.0), accuracy: 1e-12)
        XCTAssertNil(Tracks.Spring(mass: 1, stiffness: 4, damping: 5, velocity: 0))
        XCTAssertNil(Tracks.Spring(mass: 0, stiffness: 4, damping: 1, velocity: 0))
    }

    func testTargetsReadNumbersOrOneBoxedShape() {
        let boxes: [Tracks.Target: Tracks.Target.Box] = [.position: .point, .boundsOrigin: .point, .boundsSize: .size, .translation: .size,
                                                         .bounds: .rect, .transform: .transform]
        let targets: [Tracks.Target] = [.position, .positionX, .positionY, .bounds, .boundsOrigin, .boundsX, .boundsY, .boundsSize, .width,
                                        .height, .opacity, .cornerRadius, .transform, .scale, .scaleX, .scaleY, .rotation, .translation,
                                        .translationX, .translationY, .unseen]
        for target in targets {
            XCTAssertEqual(target.box, boxes[target])
            XCTAssertEqual(target.readsNumber, boxes[target] == nil)
        }
    }
}
#endif
