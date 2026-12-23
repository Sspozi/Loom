import XCTest
import LoomCore
import LoomGeometry
@testable import LoomUI

final class TextPathLayoutTests: XCTestCase {
    func testClusterLayoutsRankingTrackingCopiesAndFiltering() {
        let pens: [LoomTextPathLayout.PenKey: LoomTextPathLayout.Pen] = [
            .init(line: 1, location: 0): .init(x: 0, advance: 10, lineStart: 40),
            .init(line: 0, location: 1): .init(x: 12, advance: 8, lineStart: 0),
            .init(line: 0, location: 0): .init(x: 0, advance: 10, lineStart: 0)
        ]
        let glyphs: [LoomTextPathLayout.GlyphInput] = [
            .init(line: 0, location: 1, frame: CGRect(x: 20, y: 10, width: 8, height: 10), origin: CGPoint(x: 2, y: 3)),
            .init(line: 0, location: 0, frame: CGRect(x: 0, y: 10, width: 0, height: 10), origin: CGPoint(x: 2, y: 3)),
            .init(line: 0, location: 9, frame: CGRect(x: 5, y: 10, width: 6, height: 10), origin: CGPoint(x: 2, y: 3)),
            .init(line: 1, location: 0, frame: CGRect(x: 10, y: 30, width: 10, height: 20), origin: CGPoint(x: 4, y: 20))
        ]

        let centered = LoomTextPathLayout.clusterLayouts(
            lineCount: 2, boxHeight: 40, atlasOrigin: CGPoint(x: 10, y: 5),
            pens: pens, glyphs: glyphs, centered: true, copies: 2, tracking: 4
        )
        XCTAssertEqual(centered.count, 4)

        XCTAssertEqual(centered[0].glyphIndex, 0)
        XCTAssertEqual(centered[0].copy, 0)
        XCTAssertEqual(centered[0].center, CGPoint(x: 10 + 2 + 12 + 4, y: 5 + 0 + 10))
        XCTAssertEqual(centered[0].anchorPoint, CGPoint(x: 1.0, y: 0.5))
        XCTAssertEqual(centered[0].distance, 0 + 12 + 4 + 4 * (1 + 0.5))

        XCTAssertEqual(centered[1].glyphIndex, 3)
        XCTAssertEqual(centered[1].copy, 0)
        XCTAssertEqual(centered[1].center, CGPoint(x: 10 + 4 + 0 + 5, y: 5 + 20 + 10))
        XCTAssertEqual(centered[1].distance, 40 + 0 + 5 + 4 * (2 + 0.5))

        XCTAssertEqual(centered[2].copy, 1)
        XCTAssertEqual(centered[3].copy, 1)

        let baseline = LoomTextPathLayout.clusterLayouts(
            lineCount: 2, boxHeight: 40, atlasOrigin: CGPoint(x: 10, y: 5),
            pens: pens, glyphs: glyphs, centered: false, copies: 1, tracking: 0
        )
        XCTAssertEqual(baseline.count, 2)
        XCTAssertEqual(baseline[0].center.y, 5 + 3)
        XCTAssertEqual(baseline[1].center.y, 5 + 20)

        let empty = LoomTextPathLayout.clusterLayouts(
            lineCount: 0, boxHeight: 0, atlasOrigin: .zero,
            pens: pens, glyphs: glyphs, centered: true, copies: 0, tracking: 0
        )
        XCTAssertTrue(empty.isEmpty)
    }

    func testAnimationStepsClamping() {
        XCTAssertEqual(LoomTextPathLayout.animationSteps(pathLength: -10), 8)
        XCTAssertEqual(LoomTextPathLayout.animationSteps(pathLength: 0), 8)
        XCTAssertEqual(LoomTextPathLayout.animationSteps(pathLength: 10), 8)
        XCTAssertEqual(LoomTextPathLayout.animationSteps(pathLength: 16), 8)
        XCTAssertEqual(LoomTextPathLayout.animationSteps(pathLength: 17), 9)
        XCTAssertEqual(LoomTextPathLayout.animationSteps(pathLength: 200), 100)
        XCTAssertEqual(LoomTextPathLayout.animationSteps(pathLength: 8192), 4096)
        XCTAssertEqual(LoomTextPathLayout.animationSteps(pathLength: 20000), 4096)
    }

    func testWrappedStartOffsetEdgeCases() {
        XCTAssertEqual(LoomTextPathLayout.wrappedStartOffset(rawOffset: 10, pathLength: 0), 0)
        XCTAssertEqual(LoomTextPathLayout.wrappedStartOffset(rawOffset: 10, pathLength: -50), 0)
        XCTAssertEqual(LoomTextPathLayout.wrappedStartOffset(rawOffset: 0, pathLength: 100), 0)
        XCTAssertEqual(LoomTextPathLayout.wrappedStartOffset(rawOffset: 100, pathLength: 100), 0)
        XCTAssertEqual(LoomTextPathLayout.wrappedStartOffset(rawOffset: -100, pathLength: 100), 0)
        XCTAssertEqual(LoomTextPathLayout.wrappedStartOffset(rawOffset: -100, pathLength: 100).sign, .plus)
        XCTAssertEqual(LoomTextPathLayout.wrappedStartOffset(rawOffset: -25, pathLength: 100), 75)
        XCTAssertEqual(LoomTextPathLayout.wrappedStartOffset(rawOffset: 235.5, pathLength: 100), 35.5, accuracy: 0.0001)
    }

    func testStatePlaceStaticMovingIdempotencyAndTravelled() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        let clusters: [LoomTextPathLayout.ClusterSpec] = [
            .init(distance: 10, copy: 0),
            .init(distance: 10, copy: 1)
        ]
        var state = LoomTextPathLayout.State()

        let staticSpec = LoomTextPathSpec(.record(["offset": .double(5), "radius": .double(10), "speed": .double(0), "repeat": .int(2)]))!
        var clockRead = false
        let staticPlan = state.place(spec: staticSpec, bounds: bounds, animate: true, carried: 50, now: { clockRead = true; return 10 }(), clusters: clusters)
        XCTAssertNotNil(staticPlan)
        XCTAssertFalse(clockRead)
        XCTAssertEqual(staticPlan?.carried, 0)
        XCTAssertNil(staticPlan?.animation)
        XCTAssertEqual(staticPlan?.placements.count, 2)
        XCTAssertNil(state.travelled(spec: staticSpec, now: 12))

        XCTAssertNil(state.place(spec: staticSpec, bounds: bounds, animate: true, carried: 0, now: { clockRead = true; return 20 }(), clusters: clusters))
        XCTAssertFalse(clockRead)

        let movingSpec = LoomTextPathSpec(.record(["offset": .double(-20), "radius": .double(0), "speed": .double(40), "repeat": .int(2)]))!
        let path = LoomRoundedRectPath(rect: bounds, radius: 0)
        let movingPlan = state.place(spec: movingSpec, bounds: bounds, animate: true, carried: path.length + 12, now: 100, clusters: clusters)
        XCTAssertNotNil(movingPlan)
        XCTAssertEqual(movingPlan?.carried ?? -1, 12, accuracy: 0.0001)
        XCTAssertNotNil(movingPlan?.animation)
        XCTAssertEqual(movingPlan?.animation?.steps, 200)
        XCTAssertEqual(movingPlan?.animation?.points.count, 201)
        XCTAssertEqual(movingPlan?.animation?.angles.count, 201)
        XCTAssertEqual(movingPlan?.animation?.keyTimes.first, 0)
        XCTAssertEqual(movingPlan?.animation?.keyTimes.last, 1)
        XCTAssertEqual(movingPlan?.animation?.timeOffsets.count, 2)
        XCTAssertEqual(movingPlan?.animation?.duration ?? 0, Double(path.length / 40), accuracy: 0.0001)
        XCTAssertEqual(movingPlan?.animation?.timeOffsets[0] ?? 0, Double(2 / 40.0), accuracy: 0.0001)
        XCTAssertEqual(movingPlan?.animation?.timeOffsets[1] ?? 0, Double(202 / 40.0), accuracy: 0.0001)

        XCTAssertEqual(state.travelled(spec: movingSpec, now: 102.5) ?? 0, 112, accuracy: 0.0001)
        XCTAssertNil(state.travelled(spec: staticSpec, now: 102.5))

        let pausedSpec = LoomTextPathSpec(.record(["offset": .double(0), "radius": .double(0), "speed": .double(40), "repeat": .int(1)]))!
        let pausedPlan = state.place(spec: pausedSpec, bounds: bounds, animate: false, carried: 80, now: { clockRead = true; return 200 }(), clusters: [.init(distance: 0, copy: 0)])
        XCTAssertFalse(clockRead)
        XCTAssertEqual(pausedPlan?.carried, 0)
        XCTAssertNil(pausedPlan?.animation)
        XCTAssertNil(state.travelled(spec: pausedSpec, now: 205))
    }
}
