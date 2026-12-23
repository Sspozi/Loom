import Foundation
import LoomCore
import XCTest

final class MenuMotionTests: XCTestCase {
    private let shape = CGRect(x: 10, y: 20, width: 200, height: 100)
    private let complete: Value = [1, 1, 1, 1]

    private func reveal(_ frames: [Value], band: Value = 0.25) -> LoomMenuReveal {
        LoomMenuReveal(["frames": .list(frames), "band": band])
    }

    func testDefaultClipGrowsFromTheChosenCornerAndFadesInBeforeItFinishes() {
        let plan = LoomMenuReveal(nil)
        let count = plan.frameCount(duration: 0.25)
        XCTAssertEqual(count, 31)
        XCTAssertEqual(plan.frameCount(duration: 0.001), 2)
        let first = plan.frame(at: 0, count: count, shape: shape, leading: false, upper: true)
        XCTAssertEqual(first.rect, CGRect(x: 110, y: 20, width: 100, height: 30))
        XCTAssertEqual(first.opacity, 0)
        let opaque = plan.frame(at: 9, count: count, shape: shape, leading: false, upper: true)
        XCTAssertEqual(opaque.fraction, 0.3)
        XCTAssertEqual(opaque.opacity, 1)
        XCTAssertEqual(opaque.rect.width, 186.60254, accuracy: 0.00001)
        XCTAssertEqual(opaque.rect.height, 82.17492, accuracy: 0.00001)
        XCTAssertEqual(plan.frame(at: count - 1, count: count, shape: shape, leading: false, upper: true).rect, shape)
    }

    func testDocumentFramesControlTheClipAndMirrorTheFadeBand() {
        let plan = reveal([[0.25, 0.5, 0.75, 0.125], complete])
        let count = plan.frameCount(duration: 0.25)
        guard count == 2 else { return XCTFail("Expected two document frames, got \(count)") }
        let first = plan.frame(at: 0, count: count, shape: shape, leading: true, upper: false)
        XCTAssertEqual(first.rect, CGRect(x: 10, y: 70, width: 50, height: 50))
        XCTAssertEqual(first.opacity, 0.75)
        let fade = plan.fade(at: 0, upper: false)
        XCTAssertEqual(fade.start, CGPoint(x: 0.5, y: 0.875))
        XCTAssertEqual(fade.end, CGPoint(x: 0.5, y: 0.625))
        XCTAssertEqual(plan.fade(at: 1, upper: true).end, CGPoint(x: 0.5, y: 1.25))
    }

    func testFrameAndBandLimitsAreInclusive() {
        let frames = Array(repeating: complete, count: 120)
        XCTAssertEqual(reveal(frames, band: 0).frameCount(duration: 0.25), 120)
        XCTAssertEqual(reveal(frames, band: 1).band, 1)
        XCTAssertEqual(reveal(frames + [complete]), LoomMenuReveal(nil))
        XCTAssertEqual(reveal([complete]), LoomMenuReveal(nil))
    }

    func testInvalidSamplesOrIncompleteEndingDiscardTheEntirePlan() {
        let fallback = LoomMenuReveal(nil)
        let invalid: [Value] = [[0, 0, 0], [1, 1.1, 1, 1], [1, 1, .double(.nan), 1], [1, 1, 1, .double(-0.1)]]
        for sample in invalid {
            XCTAssertEqual(reveal([complete, sample, complete]), fallback)
        }
        XCTAssertEqual(reveal([complete, [1, 1, 1, 0.9]]), fallback)
        XCTAssertEqual(reveal([complete, complete], band: 1.1), fallback)
    }

    func testBubbleOvershootsAndSettlesExactlyAtFullSize() throws {
        let values = LoomMenuBubble.openness
        XCTAssertEqual(LoomMenuBubble.duration, 1.0 / 3, accuracy: 1e-10)
        XCTAssertEqual(values.first, 0)
        XCTAssertEqual(try XCTUnwrap(values.max()), 1.00772, accuracy: 0.00001)
        XCTAssertEqual(values.last, 1)
        XCTAssertEqual(LoomMenuBubble.opacity(-0.1), 0)
        XCTAssertEqual(LoomMenuBubble.opacity(0.175), 0.5)
        XCTAssertEqual(LoomMenuBubble.opacity(0.5), 1)
    }

    func testBubbleFramesGrowFromTheGivenScaleAndSettleOnTheRestingCorner() throws {
        let bubble = LoomMenuBubble(fromScale: 0.4, restingRadius: 12, size: CGSize(width: 200, height: 61))
        XCTAssertTrue(bubble.morphsCorner)
        XCTAssertEqual(bubble.frames.count, LoomMenuBubble.openness.count)
        let first = try XCTUnwrap(bubble.frames.first)
        XCTAssertEqual(first.fraction, 0)
        XCTAssertEqual(first.scale, 0.4, accuracy: 0.000001)
        XCTAssertEqual(first.opacity, 0, accuracy: 0.000001)
        XCTAssertEqual(first.radius, 30, accuracy: 0.000001)
        let last = try XCTUnwrap(bubble.frames.last)
        XCTAssertEqual(last.fraction, 1)
        XCTAssertEqual(last.scale, 1)
        XCTAssertEqual(last.opacity, 1)
        XCTAssertEqual(last.radius, 12)
    }

    func testBubbleKeepsTheCornerWhenThePanelIsNoTallerThanItsRounding() {
        for height in [10, 24, 25] as [CGFloat] {
            let bubble = LoomMenuBubble(fromScale: 0.4, restingRadius: 12, size: CGSize(width: 200, height: height))
            XCTAssertFalse(bubble.morphsCorner)
            XCTAssertTrue(bubble.frames.allSatisfy { $0.radius == 12 })
        }
        XCTAssertTrue(LoomMenuBubble(fromScale: 0.4, restingRadius: 12, size: CGSize(width: 26, height: 200)).morphsCorner)
    }

    func testPlanOpensFromTheCornerNearestTheAnchorAndTiesGoToTheTopLeading() throws {
        let motion = LoomMenuReveal(nil)
        func first(_ x: CGFloat, _ y: CGFloat) throws -> CGRect {
            try XCTUnwrap(motion.plan(anchor: CGPoint(x: x, y: y), shape: shape, duration: 0.25)?.rects.first)
        }
        XCTAssertEqual(try first(110, 70), CGRect(x: 10, y: 20, width: 100, height: 30))
        XCTAssertEqual(try first(110.5, 70), CGRect(x: 110, y: 20, width: 100, height: 30))
        XCTAssertEqual(try first(110, 70.5), CGRect(x: 10, y: 90, width: 100, height: 30))
        let plan = try XCTUnwrap(motion.plan(anchor: .zero, shape: shape, duration: 0.25))
        XCTAssertEqual(plan.fractions.count, 31)
        XCTAssertEqual(plan.opacities.count, 31)
        XCTAssertEqual(plan.rects.last, shape)
        XCTAssertNil(plan.fade)
    }

    func testABubbleDrawnFrameByFrameFollowsTheKeyframesOfTheLayer() throws {
        let size = CGSize(width: 200, height: 61)
        let bubble = LoomMenuBubble(fromScale: LoomMenuBubble.appearScale, restingRadius: 12, size: size)
        func frame(_ time: Double) -> LoomMenuBubble.Frame? { LoomMenuBubble.frame(at: time, restingRadius: 12, size: size) }
        for key in bubble.frames.dropLast() {
            let drawn = try XCTUnwrap(frame(key.fraction * LoomMenuBubble.duration))
            XCTAssertEqual(drawn.scale, key.scale, accuracy: 1e-9)
            XCTAssertEqual(drawn.opacity, key.opacity, accuracy: 1e-9)
            XCTAssertEqual(drawn.radius, key.radius, accuracy: 1e-9)
        }
        let between = try XCTUnwrap(frame(LoomMenuBubble.duration * 1.5 / Double(bubble.frames.count - 1)))
        XCTAssertEqual(between.scale, (bubble.frames[1].scale + bubble.frames[2].scale) / 2, accuracy: 1e-9)
        XCTAssertEqual(frame(-1), frame(0))
        XCTAssertEqual(try XCTUnwrap(frame(0)).scale, 0.42)
        XCTAssertEqual(try XCTUnwrap(frame(0)).radius, 30)
        XCTAssertNil(frame(LoomMenuBubble.duration))
    }

    func testAClosedMenuFadesOnceAndIsGone() throws {
        XCTAssertEqual(LoomMenuBubble.fadeOpacity(at: 0), 1)
        let early = try XCTUnwrap(LoomMenuBubble.fadeOpacity(at: 0.05)), late = try XCTUnwrap(LoomMenuBubble.fadeOpacity(at: 0.15))
        XCTAssertGreaterThan(early, late)
        XCTAssertGreaterThan(late, 0)
        XCTAssertNil(LoomMenuBubble.fadeOpacity(at: 0.2))
    }

    func testPlanCarriesTheDocumentFadeAndRejectsEmptyShapesOrDurations() throws {
        let motion = LoomMenuMotion(show: -1, hide: 0.15, reveal: ["frames": [[0.25, 0.5, 0.75, 0.125], complete], "band": 0.25])
        XCTAssertEqual(motion.show, 0)
        XCTAssertEqual(motion.hide, 0.15)
        let fade = try XCTUnwrap(motion.reveal.plan(anchor: CGPoint(x: 0, y: 100), shape: shape, duration: 0.2)?.fade)
        XCTAssertEqual(fade.starts, [CGPoint(x: 0.5, y: 0.875), CGPoint(x: 0.5, y: 0)])
        XCTAssertEqual(fade.ends, [CGPoint(x: 0.5, y: 0.625), CGPoint(x: 0.5, y: -0.25)])
        XCTAssertNil(motion.reveal.plan(anchor: .zero, shape: shape, duration: 0))
        XCTAssertNil(motion.reveal.plan(anchor: .zero, shape: CGRect(x: 0, y: 0, width: 0, height: 10), duration: 0.2))
        XCTAssertNil(motion.reveal.plan(anchor: .zero, shape: CGRect(x: 0, y: 0, width: 10, height: 0), duration: 0.2))
    }
}
