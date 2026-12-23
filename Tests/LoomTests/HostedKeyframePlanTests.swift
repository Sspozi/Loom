@testable import LoomCore
import LoomGeometry
import XCTest

final class HostedKeyframePlanTests: XCTestCase {
    private func plan(_ value: Value, on surface: LoomHostedSurface = .plain, colored: Bool = false) -> LoomHostedKeyframePlan? {
        LoomHostedKeyframePlan(value, on: surface, colored: colored)
    }

    private func channel(_ value: Value, _ track: String, on surface: LoomHostedSurface = .plain, colored: Bool = false) throws -> LoomHostedKeyframePlan.Channel {
        try XCTUnwrap(plan(value, on: surface, colored: colored)?.channels.first { $0.track == track })
    }

    func testOnlyARecordWithADurationAndATrackRuns() {
        XCTAssertNotNil(plan(["opacity": [0, 1], "duration": 0.2]))
        XCTAssertNil(plan(["opacity": [0, 1]]))
        XCTAssertNil(plan(["opacity": [0, 1], "duration": 0]))
        XCTAssertNil(plan(["opacity": [0, 1], "duration": -1]))
        XCTAssertNil(plan(["opacity": [1], "duration": 1]))
        XCTAssertNil(plan(["rotation": [0, 1], "duration": 1]))
        XCTAssertNil(plan([0, 1]))
    }

    func testOffsetsAreAddedToThePositionOfTheLayer() throws {
        let move: Value = ["x": [3, 0], "y": [30, -4], "duration": 0.2]
        XCTAssertEqual(try channel(move, "x"), .init(track: "x", keyPath: "position", samples: .points([CGPoint(x: 3, y: 0), .zero]), additive: true))
        XCTAssertEqual(try channel(move, "y"), .init(track: "y", keyPath: "position", samples: .points([CGPoint(x: 0, y: 30), CGPoint(x: 0, y: -4)]), additive: true))
    }

    func testSizesAndNumbersReplaceTheValueOfTheLayer() throws {
        let value: Value = ["width": [10, 20], "height": [5, 6], "cornerRadius": [1, 2], "opacity": [0, 1.5], "strokeEnd": [-0.5, 0.25, 1.5], "duration": 1]
        XCTAssertEqual(try channel(value, "width"), .init(track: "width", keyPath: "bounds.size.width", samples: .numbers([10, 20]), additive: false))
        XCTAssertEqual(try channel(value, "height"), .init(track: "height", keyPath: "bounds.size.height", samples: .numbers([5, 6]), additive: false))
        XCTAssertEqual(try channel(value, "cornerRadius"), .init(track: "cornerRadius", keyPath: "cornerRadius", samples: .numbers([1, 2]), additive: false))
        XCTAssertEqual(try channel(value, "opacity"), .init(track: "opacity", keyPath: "opacity", samples: .numbers([0, 1.5]), additive: false))
        XCTAssertEqual(try channel(value, "strokeEnd"), .init(track: "strokeEnd", keyPath: "strokeEnd", samples: .numbers([0, 0.25, 1]), additive: false))
    }

    func testAbsoluteTracksArePairedIntoAPlaceAndASize() throws {
        let value: Value = ["absolute": true, "x": [1, 2], "y": [3, 4], "width": [10, -20], "height": [-14, 24], "opacity": [0, 1], "duration": 0.3]
        let plan = try XCTUnwrap(plan(value))
        XCTAssertEqual(plan.channels.map(\.track), ["position", "bounds", "opacity"])
        XCTAssertEqual(plan.channels[0], .init(track: "position", keyPath: "position", samples: .points([CGPoint(x: 1, y: 3), CGPoint(x: 2, y: 4)]), additive: false))
        XCTAssertEqual(plan.channels[1], .init(track: "bounds", keyPath: "bounds", samples: .sizes([CGSize(width: 10, height: 0), CGSize(width: 0, height: 24)]), additive: false))
    }

    func testAbsoluteTracksWithoutTheirPairAreLeftOut() {
        XCTAssertNil(plan(["absolute": true, "x": [1, 2], "duration": 1]))
        XCTAssertNil(plan(["absolute": true, "width": [1, 2], "height": [1, 2, 3], "duration": 1]))
        XCTAssertEqual(plan(["absolute": true, "x": [1, 2], "y": [1, 2, 3], "opacity": [0, 1], "duration": 1])?.channels.map(\.track), ["opacity"])
    }

    func testAMatrixWinsOverAScale() throws {
        let matrix: Value = [2, 0, 0, 2, 3, 4]
        let both = try channel(["matrix": [[1, 0, 0, 1, 0, 0], matrix], "scale": [5, 6], "duration": 1], "transform")
        XCTAssertEqual(both, .init(track: "transform", keyPath: "transform", samples: .transforms([.identity, try XCTUnwrap(LoomTransform3D(loom: matrix))]), additive: false))
        let scale = try channel(["scale": [1, 0.5], "duration": 1], "transform")
        var half = LoomTransform3D.identity
        half.m11 = 0.5
        half.m22 = 0.5
        XCTAssertEqual(scale.samples, .transforms([.identity, half]))
        XCTAssertEqual(scale.keyPath, "transform")
        XCTAssertFalse(scale.additive)
    }

    func testAColorNeedsAHostThatMixesIt() throws {
        let value: Value = ["params": ["color": [0, 0.5, 1]], "duration": 1]
        XCTAssertNil(plan(value))
        XCTAssertEqual(try channel(value, "color", colored: true), .init(track: "color", keyPath: "backgroundColor", samples: .colors([0, 0.5, 1]), additive: false))
        XCTAssertEqual(try channel(value, "color", on: .shape, colored: true).keyPath, "fillColor")
        XCTAssertEqual(try channel(value, "color", on: .gradient(stops: 2), colored: true).keyPath, "backgroundColor")
    }

    func testAGradientMovesItsEndAndItsStops() throws {
        let value: Value = ["params": ["endX": [0, 1], "endY": [0, 2]], "gradientStops": [[0, -1], [0.5, 3]], "duration": 0.9]
        XCTAssertNil(plan(value))
        XCTAssertNil(plan(value, on: .shape))
        let moved = try XCTUnwrap(plan(value, on: .gradient(stops: 2)))
        XCTAssertEqual(moved.channels, [
            .init(track: "endPoint", keyPath: "endPoint", samples: .points([.zero, CGPoint(x: 1, y: 2)]), additive: false),
            .init(track: "gradientStops", keyPath: "locations", samples: .stops([[0, 0], [0.5, 1]]), additive: false)
        ])
        XCTAssertEqual(moved.samples(of: "gradientStops"), .stops([[0, 0], [0.5, 1]]))
        XCTAssertNil(moved.samples(of: "strokeEnd"))
    }

    func testStopsMustFitTheColorsOfTheGradient() {
        let stops: Value = ["gradientStops": [[0, 1], [0, 0.5]], "duration": 1]
        XCTAssertNil(plan(stops, on: .gradient(stops: nil)))
        XCTAssertNil(plan(stops, on: .gradient(stops: 3)))
        XCTAssertNil(plan(["gradientStops": [[0, 1], [0]], "duration": 1], on: .gradient(stops: 2)))
        XCTAssertNil(plan(["gradientStops": [[], []], "duration": 1], on: .gradient(stops: 0)))
        XCTAssertNil(plan(["params": ["endX": [0, 1], "endY": [0, 1, 2]], "duration": 1], on: .gradient(stops: 2)))
    }

    func testTheHostHearsOfTheEndFromTheLastTrack() {
        let value: Value = ["opacity": [0, 1], "x": [0, 1], "scale": [0, 1], "strokeEnd": [0, 1], "params": ["color": [0, 1], "endX": [0, 1], "endY": [0, 1]], "duration": 1]
        XCTAssertEqual(plan(value, on: .gradient(stops: 2), colored: true)?.channels.map(\.track), ["transform", "x", "opacity", "strokeEnd", "color", "endPoint"])
    }

    func testALoneTrackHasTheNameTheHostGave() throws {
        func names(_ value: Value) throws -> [String] {
            let plan = try XCTUnwrap(plan(value))
            return plan.channels.map { plan.name(of: $0, key: "move") }
        }
        XCTAssertEqual(try names(["y": [1, 0], "duration": 1]), ["move"])
        XCTAssertEqual(try names(["x": [1, 0], "y": [1, 0], "duration": 1]), ["move.x", "move.y"])
        XCTAssertEqual(try names(["absolute": true, "opacity": [1, 0], "duration": 1]), ["move.opacity"])
    }

    func testTimesApplyOnlyToATrackOfTheSameLength() throws {
        let plan = try XCTUnwrap(plan(["opacity": [0, 1, 0], "x": [0, 1], "times": [0, 0.3, 1], "duration": 1]))
        XCTAssertEqual(plan.times(for: 3), [0, 0.3, 1])
        XCTAssertNil(plan.times(for: 2))
    }

    func testATrackIsShownBeforeItStartsAndAfterItEndsOnlyWhenAsked() throws {
        func fill(_ extra: LoomRecord) throws -> LoomHostedKeyframePlan.Fill {
            var record: LoomRecord = ["opacity": [0, 1], "duration": 1]
            for (key, value) in extra { record[key] = value }
            return try XCTUnwrap(plan(.record(record))).fill
        }
        XCTAssertEqual(try fill([:]), .removed)
        XCTAssertEqual(try fill(["delay": 0.1]), .backwards)
        XCTAssertEqual(try fill(["since": 12]), .backwards)
        XCTAssertEqual(try fill(["keep": true]), .forwards)
        XCTAssertEqual(try fill(["keep": true, "delay": 0.1]), .both)
        XCTAssertEqual(try fill(["keep": true, "since": 12]), .both)
    }

    func testOneCurveCanCoverTheWholeTimeline() {
        XCTAssertNil(plan(["y": [1, 0], "duration": 1, "curve": "easeIn"])?.timeline)
        XCTAssertEqual(plan(["y": [1, 0], "duration": 1, "timelineCurve": "easeOut"])?.timeline, .named("easeOut"))
    }

    func testAStrokeIsScaledFromItsBoxToTheLayer() throws {
        func stroke(_ mask: Value) -> LoomHostedKeyframePlan.Stroke? {
            plan(["strokeEnd": [0, 1], "strokeMask": mask, "duration": 1])?.stroke
        }
        let brush = try XCTUnwrap(stroke(["path": "M4 6 L46 6", "box": 50, "lineWidth": 18]))
        XCTAssertEqual(brush, .init(path: "M4 6 L46 6", box: 50, lineWidth: 18))
        XCTAssertEqual(brush.scale(width: 25), 0.5)
        let plain = try XCTUnwrap(stroke(["path": "M0 0"]))
        XCTAssertEqual(plain.lineWidth, 1)
        XCTAssertEqual(plain.scale(width: 25), 1)
        XCTAssertEqual(try XCTUnwrap(stroke(["path": "M0 0", "box": 0])).scale(width: 25), 25)
        XCTAssertNil(stroke(["box": 50]))
        XCTAssertNil(stroke("M0 0"))
    }

    func testTheMaskOfAStrokeLeavesAfterTheRunUnlessAPartialStrokeIsKept() throws {
        func lifetime(_ end: Double, keep: Bool) throws -> Double? {
            let value: Value = ["strokeEnd": [0, .double(end)], "delay": 0.4, "duration": 0.35, "keep": .bool(keep)]
            return try XCTUnwrap(plan(value)).strokeMaskLifetime
        }
        XCTAssertEqual(try XCTUnwrap(lifetime(1, keep: false)), 0.8, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(lifetime(0.5, keep: false)), 0.8, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(lifetime(1, keep: true)), 0.8, accuracy: 1e-9)
        XCTAssertNil(try lifetime(0.5, keep: true))
    }

    func testPicturesShowOneFrameOrRunThroughAll() {
        XCTAssertNil(LoomHostedPictures([:], count: 0))
        XCTAssertEqual(LoomHostedPictures([:], count: 3), LoomHostedPictures(["frame": 0], count: 3))
        XCTAssertEqual([-4, 1, 9].map { LoomHostedPictures(["frame": .int($0)], count: 3)?.shown }, [0, 1, 2])
        XCTAssertNil(LoomHostedPictures(["frame": 1], count: 3)?.playback)
        for duration in [0, -1, .infinity, .nan] as [Double] {
            XCTAssertNil(LoomHostedPictures(["duration": .double(duration)], count: 3)?.playback)
        }
        XCTAssertNil(LoomHostedPictures(["duration": 2], count: 1)?.playback)
        XCTAssertEqual(LoomHostedPictures(["duration": 2], count: 2)?.playback, .init(duration: 2, repeats: false, since: nil, offset: nil))
        XCTAssertEqual(LoomHostedPictures(["duration": 2, "repeat": true, "since": 7, "offset": 0.5], count: 2)?.playback,
                       .init(duration: 2, repeats: true, since: 7, offset: 0.5))
        XCTAssertEqual(LoomHostedPictures(["duration": 2, "since": .double(.infinity), "offset": .double(.nan)], count: 2)?.playback,
                       .init(duration: 2, repeats: false, since: nil, offset: nil))
    }

    func testAFadeLastsAMinuteAtMost() {
        let fade = LoomHostedFade(["transition": "fade", "duration": 0.25, "curve": "easeIn"])
        XCTAssertEqual(fade?.duration, 0.25)
        XCTAssertEqual(fade?.timing, .named("easeIn"))
        XCTAssertEqual(LoomHostedFade(["transition": "fade", "duration": 90])?.duration, 60)
        XCTAssertNil(LoomHostedFade(["transition": "fade", "duration": 90])?.timing)
        XCTAssertNil(LoomHostedFade(["transition": "push", "duration": 1]))
        XCTAssertNil(LoomHostedFade(["transition": "fade", "duration": 0]))
        XCTAssertNil(LoomHostedFade(["transition": "fade"]))
    }
}
