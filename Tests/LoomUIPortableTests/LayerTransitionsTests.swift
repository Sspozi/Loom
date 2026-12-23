import Foundation
import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class LayerTransitionsTests: XCTestCase {
    func testTextRollSpecClampsAndSanitizesFields() {
        XCTAssertNil(TextRollSpec(.null))
        let spec = TextRollSpec(.record([
            "pending": .bool(true),
            "at": .double(.infinity),
            "duration": .double(25),
            "delay": .double(-4),
            "turns": .double(9),
            "curve": .string("easeOut")
        ]))
        XCTAssertEqual(spec?.pending, true)
        XCTAssertEqual(spec?.at, 0)
        XCTAssertEqual(spec?.duration, 10)
        XCTAssertEqual(spec?.delay, 0)
        XCTAssertEqual(spec?.turns, 5)
        XCTAssertEqual(spec?.curve, LoomTiming.parse(.string("easeOut")))
    }

    func testTextRollSpecClampsTurnsOutsideTheRangeOfInt() {
        func turns(_ value: Double) -> Int? { TextRollSpec(.record(["turns": .double(value)]))?.turns }
        XCTAssertEqual(turns(1e19), 5)
        XCTAssertEqual(turns(1e30), 5)
        XCTAssertEqual(turns(-1e30), 0)
        XCTAssertEqual(turns(3.9), 3)
        XCTAssertEqual(turns(.infinity), 2)
        XCTAssertEqual(turns(.nan), 2)
    }

    func testTextRollModelMorphAndDigitStepsAndBezier() {
        let rest = TextRollModel.morph(0, height: 20)
        XCTAssertEqual(rest.offsetY, 0, accuracy: 1e-6)
        XCTAssertEqual(rest.scale, 1, accuracy: 1e-6)
        XCTAssertEqual(rest.opacity, 1, accuracy: 1e-6)

        let half = TextRollModel.morph(0.5, height: 20)
        XCTAssertEqual(half.offsetY, 6, accuracy: 1e-6)
        XCTAssertEqual(half.scale, 0.65, accuracy: 1e-6)
        XCTAssertEqual(half.opacity, 0.5, accuracy: 1e-6)

        let clamped = TextRollModel.morph(-2.5, height: 20)
        XCTAssertEqual(clamped.offsetY, -12, accuracy: 1e-6)
        XCTAssertEqual(clamped.scale, 0.3, accuracy: 1e-6)
        XCTAssertEqual(clamped.opacity, 0, accuracy: 1e-6)

        XCTAssertEqual(TextRollModel.digitSteps(digits: [1, 2, 3], turns: 2), [1, 12, 23])
        XCTAssertEqual(TextRollModel.sampleCount(duration: 0.001), 2)
        XCTAssertEqual(TextRollModel.sampleCount(duration: 0.5), 60)

        XCTAssertEqual(TextRollModel.cubicBezierProgress(0, x1: 0.25, y1: 0, x2: 0.2, y2: 1), 0, accuracy: 1e-6)
        XCTAssertEqual(TextRollModel.cubicBezierProgress(1, x1: 0.25, y1: 0, x2: 0.2, y2: 1), 1, accuracy: 1e-6)
        XCTAssertEqual(TextRollModel.cubicBezierProgress(0.5, x1: 0, y1: 0, x2: 1, y2: 1), 0.5, accuracy: 1e-5)
    }

    func testCardFlipCurveAndRestoredFrame() {
        let shades = LoomCardFlipCurve.shadeValues(steps: 4)
        let scales = LoomCardFlipCurve.scaleValues(steps: 4)
        XCTAssertEqual(shades.count, 5)
        XCTAssertEqual(scales.count, 5)
        XCTAssertEqual(shades[0], 0, accuracy: 1e-6)
        XCTAssertEqual(shades[2], LoomCardFlipCurve.maximumShade, accuracy: 1e-6)
        XCTAssertEqual(shades[4], 0, accuracy: 1e-6)
        XCTAssertEqual(scales[0], 1, accuracy: 1e-6)
        XCTAssertEqual(scales[2], LoomCardFlipCurve.minimumScale, accuracy: 1e-6)
        XCTAssertEqual(scales[4], 1, accuracy: 1e-6)

        let outgoing = LoomCardFlipCurve.faceRotationAngles(isOutgoing: true)
        let incoming = LoomCardFlipCurve.faceRotationAngles(isOutgoing: false)
        XCTAssertEqual(outgoing.from, 0, accuracy: 1e-6)
        XCTAssertEqual(outgoing.to, .pi, accuracy: 1e-6)
        XCTAssertEqual(incoming.from, -.pi, accuracy: 1e-6)
        XCTAssertEqual(incoming.to, 0, accuracy: 1e-6)

        let saved = LoomRect(x: 12, y: 24, width: 100, height: 60)
        XCTAssertEqual(LoomCardFlipCurve.restoredFrame(current: LoomRect(x: 0, y: 0, width: 100, height: 60), saved: saved), saved)
        let moved = LoomRect(x: 40, y: 50, width: 120, height: 60)
        XCTAssertEqual(LoomCardFlipCurve.restoredFrame(current: moved, saved: saved), moved)
    }

    func testRippleGeometryRadiusAndWaveFrame() {
        let bounds = LoomRect(x: 0, y: 0, width: 200, height: 40)
        XCTAssertEqual(LoomRippleGeometry.radius(from: LoomPoint(x: 30, y: 10), in: bounds), hypot(170, 30), accuracy: 1e-4)
        XCTAssertEqual(LoomRippleGeometry.radius(from: LoomPoint(x: 100, y: 20), in: bounds), hypot(100, 20), accuracy: 1e-4)
        XCTAssertNil(LoomRippleGeometry.waveFrame(from: .zero, in: LoomRect(x: 0, y: 0, width: 0, height: 40)))

        let wave = LoomRippleGeometry.waveFrame(from: LoomPoint(x: 100, y: 20), in: bounds)
        let expectedRadius = hypot(100.0, 20.0)
        XCTAssertEqual(wave?.width ?? 0, expectedRadius * 2, accuracy: 1e-4)
        XCTAssertEqual(wave?.height ?? 0, expectedRadius * 2, accuracy: 1e-4)
        XCTAssertEqual(wave?.origin.x ?? 0, 100 - expectedRadius, accuracy: 1e-4)
        XCTAssertEqual(wave?.origin.y ?? 0, 20 - expectedRadius, accuracy: 1e-4)
    }
}
