import LoomCore
import XCTest
@testable import LoomUI

final class GPUIShapeRulesTests: XCTestCase {
    private let box = CGRect(x: 10, y: 20, width: 40, height: 30)

    func testRadiusOfARoundedOutline() {
        let end = CGPoint(x: 50, y: 35)
        XCTAssertEqual(GPUIRoundedOutline.radius(in: box, end: end, corner: CGPoint(x: 42, y: 50)), 8)
        XCTAssertNil(GPUIRoundedOutline.radius(in: box, end: end, corner: CGPoint(x: 50, y: 50)))
        XCTAssertNil(GPUIRoundedOutline.radius(in: box, end: end, corner: nil))
        var asked = false
        func corner() -> CGPoint? {
            asked = true
            return CGPoint(x: 42, y: 50)
        }
        XCTAssertNil(GPUIRoundedOutline.radius(in: box, end: CGPoint(x: 50, y: 20), corner: corner()))
        XCTAssertFalse(asked)
    }

    private func clip(_ change: (inout GPUIShapeClip) -> Void = { _ in }) -> GPUIShapeClip {
        var clip = GPUIShapeClip(hasContents: false, opacity: 1, shadowOpacity: 0, borderWidth: 0, background: 0, lineWidth: 0,
                                 masksToBounds: false, cornerRadius: 0, bounds: box)
        change(&clip)
        return clip
    }

    func testOnlyAPlainOpaqueShapeBecomesAClip() {
        XCTAssertTrue(clip().paintsOnlyFill(fill: 0x112233FF, stroke: 0xFF0000FF))
        XCTAssertFalse(clip().paintsOnlyFill(fill: 0x112233FE, stroke: 0))
        XCTAssertFalse(clip { $0.lineWidth = 1 }.paintsOnlyFill(fill: 0xFF, stroke: 0xFF0000FF))
        XCTAssertTrue(clip { $0.lineWidth = 1 }.paintsOnlyFill(fill: 0xFF, stroke: 0))
        let changes: [(inout GPUIShapeClip) -> Void] = [
            { $0.hasContents = true }, { $0.opacity = 0.99 }, { $0.shadowOpacity = 0.1 }, { $0.borderWidth = 1 }, { $0.background = 0xFF },
        ]
        for change in changes { XCTAssertFalse(clip(change).paintsOnlyFill(fill: 0xFF, stroke: 0)) }
    }

    func testAMaskThatCutsItsOwnShapeIsNotAClip() {
        let inside = box.insetBy(dx: 2, dy: 2), outside = box.offsetBy(dx: 1, dy: 0)
        XCTAssertTrue(clip().keepsWhole(outside))
        XCTAssertTrue(clip { $0.masksToBounds = true }.keepsWhole(inside))
        XCTAssertFalse(clip { $0.masksToBounds = true }.keepsWhole(outside))
        XCTAssertFalse(clip { $0.masksToBounds = true; $0.cornerRadius = 1 }.keepsWhole(inside))
        XCTAssertTrue(GPUIShapeClip.keepsRound(horizontal: 2, vertical: 2.0000001))
        XCTAssertFalse(GPUIShapeClip.keepsRound(horizontal: 2, vertical: 2.1))
        XCTAssertFalse(GPUIShapeClip.keepsRound(horizontal: 2, vertical: -2))
    }

    func testStrokeShowsBetweenItsEnds() {
        let line = GPUIShapeStroke(color: 0xFF, width: 3, from: -0.5, to: 1.5, miterLimit: 10)
        XCTAssertEqual([line.start, line.end], [0, 1])
        XCTAssertTrue(line.isShown)
        XCTAssertEqual(line.reach, 30)
        XCTAssertEqual(GPUIShapeStroke(color: 0xFF, width: 3, from: 0, to: 1, miterLimit: 0.5).reach, 3)
        XCTAssertEqual(GPUIShapeStroke(color: 0xFF, width: 3, from: 0, to: 1, miterLimit: nil).reach, 3)
        let hidden = [GPUIShapeStroke(color: 0, width: 3, from: 0, to: 1, miterLimit: 10), GPUIShapeStroke(color: 0xFF, width: 0, from: 0, to: 1, miterLimit: 10),
                      GPUIShapeStroke(color: 0xFF, width: 3, from: 0.4, to: 0.4, miterLimit: 10), GPUIShapeStroke(color: 0xFF, width: 3, from: 0.6, to: 0.4, miterLimit: 10)]
        for line in hidden {
            XCTAssertFalse(line.isShown)
            XCTAssertEqual(line.reach, 0)
        }
    }

    func testUnusableDashesDrawASolidLine() {
        XCTAssertEqual(GPUIShapeStroke.dashes([9, 0, 5]), [9, 0, 5])
        for pattern in [[], [0, 0], [4, -1], [4, .infinity], [4, .nan], [Float](repeating: 1, count: 4097)] as [[Float]] {
            XCTAssertEqual(GPUIShapeStroke.dashes(pattern), [])
        }
        XCTAssertEqual(GPUIShapeStroke.dashes([Float](repeating: 1, count: 4096)).count, 4096)
    }

    private func stops(_ colors: [UInt32], at locations: [Float], turnsBack: Bool = false) -> [GPUIStop] {
        GPUIGradientStops.make(colors.count, locations: locations.count, turnsBack: turnsBack, location: { locations[$0] }) { colors[$0] }
    }

    func testStopsNeverRunBackwards() {
        XCTAssertEqual(stops([1, 2, 3], at: []).map(\.location), [0, 0.5, 1])
        XCTAssertEqual(stops([1, 2, 3], at: [0.2, 0.7]).map(\.location), [0, 0.5, 1])
        XCTAssertEqual(stops([1, 2, 3, 4], at: [-1, 0.75, 0.25, 2]).map(\.location), [0, 0.75, 0.75, 1])
        let turned = stops([1, 2, 3], at: [0, 0.25, 1], turnsBack: true)
        XCTAssertEqual(turned, [GPUIStop(location: 0, color: 3), GPUIStop(location: 0.75, color: 2), GPUIStop(location: 1, color: 1)])
        XCTAssertEqual([1, 2, 4096, 4097].map(GPUIGradientStops.canPaint), [false, true, true, false])
    }

    func testAClearStopKeepsItsHue() {
        XCTAssertEqual(GPUIGradientStops.color(0, alpha: 0, opaque: 0x336699FF), 0x33669900)
        XCTAssertEqual(GPUIGradientStops.color(0, alpha: 0.001, opaque: 0x336699FF), 0)
        XCTAssertEqual(GPUIGradientStops.color(0x11223344, alpha: 0, opaque: 0x336699FF), 0x11223344)
        XCTAssertEqual(GPUIGradientStops.point(CGPoint(x: 0.25, y: 0.125), flipped: true), CGPoint(x: 0.25, y: 0.125))
        XCTAssertEqual(GPUIGradientStops.point(CGPoint(x: 0.25, y: 0.125), flipped: false), CGPoint(x: 0.25, y: 0.875))
    }

    func testReplicasStepColorOpacityAndTime() {
        let replicas = GPUIReplicas(count: 4, color: 0xFF0000FF, alpha: 1, colorOffsets: SIMD3(-0.25, 0.5, 0), alphaOffset: -0.4, delay: 0.1)
        XCTAssertEqual(replicas.indices, 0 ..< 4)
        XCTAssertEqual(replicas.tint(0), SIMD3(1, 0, 0))
        XCTAssertEqual(replicas.tint(1), SIMD3(0.75, 0.5, 0))
        XCTAssertEqual(replicas.tint(3), SIMD3(0.25, 1, 0))
        XCTAssertEqual(replicas.opacity(0), 1)
        XCTAssertEqual(replicas.opacity(1), 0.6, accuracy: 1e-6)
        XCTAssertEqual(replicas.opacity(3), 0)
        XCTAssertEqual(replicas.delay(3), 0.3, accuracy: 1e-12)
        let plain = GPUIReplicas(count: 5000, color: 0xFFFFFFFF, alpha: 1, colorOffsets: .zero, alphaOffset: 0, delay: 0)
        XCTAssertNil(plain.tint(7))
        XCTAssertEqual(plain.indices.count, 1000)
        XCTAssertTrue(GPUIReplicas(count: -1, color: 0, alpha: 1, colorOffsets: .zero, alphaOffset: 0, delay: 0).indices.isEmpty)
        XCTAssertEqual(GPUIReplicas.tinted(0xFF804077, by: SIMD3(0.5, 1, 0.25)), 0x80801077)
    }

    func testOnlyStrokeAnimationsRedrawAShape() {
        let known = ["strokeStart", "strokeEnd", "lineWidth", "lineDashPhase", "opacity", "transform", "transform.rotation", "transform.rotation.z", "transform.scale"]
        XCTAssertEqual(known.map { GPUIReplicaProperty(rawValue: $0)?.redrawsShape }, [true, true, true, true, false, false, false, false, false])
        XCTAssertNil(GPUIReplicaProperty(rawValue: "position"))
    }

    private func timing(_ change: (inout GPUIReplicaTiming) -> Void = { _ in }) -> GPUIReplicaTiming {
        var timing = GPUIReplicaTiming(begin: 10, duration: 2, speed: 1, offset: 0, autoreverses: false, repeatDuration: 0, repeatCount: 0,
                                       fillsBackwards: false, fillsForwards: false)
        change(&timing)
        return timing
    }

    func testReplicaClock() {
        XCTAssertEqual(timing().position(at: 10.5), 0.5)
        XCTAssertNil(timing { $0.begin = 0 }.position(at: 0.5))
        XCTAssertNil(timing { $0.duration = 0 }.position(at: 10))
        XCTAssertNil(timing().position(at: 9))
        XCTAssertEqual(timing { $0.fillsBackwards = true }.position(at: 9), 0)
        XCTAssertNil(timing().position(at: 12))
        XCTAssertEqual(timing { $0.fillsForwards = true }.position(at: 12), 2)
        XCTAssertEqual(timing { $0.speed = 2; $0.offset = 0.25 }.position(at: 10.5), 1.25)
    }

    func testReplicaClockRepeatsAndTurnsBack() {
        XCTAssertEqual(timing { $0.repeatCount = 3 }.position(at: 15), 1)
        XCTAssertNil(timing { $0.repeatCount = 3 }.position(at: 16))
        XCTAssertEqual(timing { $0.repeatCount = 0.5 }.position(at: 11.5), 1.5)
        XCTAssertNil(timing { $0.repeatCount = 9; $0.repeatDuration = 3 }.position(at: 13))
        XCTAssertEqual(timing { $0.autoreverses = true }.position(at: 13.5), 0.5)
        XCTAssertNil(timing { $0.autoreverses = true }.position(at: 14))
        XCTAssertEqual(timing { $0.autoreverses = true; $0.fillsForwards = true }.position(at: 14), 0)
    }

    func testFramesBetweenKeyTimes() {
        func frame(_ fraction: Double, _ count: Int, discrete: Bool = false, times: [Double] = []) -> GPUIReplicaFrame {
            GPUIReplicaFrame(at: fraction, count: count, discrete: discrete) { times.indices.contains($0) ? times[$0] : nil }
        }
        XCTAssertEqual(frame(0.25, 3), .moving(from: 0, fraction: 0.5))
        XCTAssertEqual(frame(0.5, 3), .moving(from: 1, fraction: 0))
        XCTAssertEqual(frame(1, 3), .still(2))
        XCTAssertEqual(frame(0.5, 1), .still(0))
        XCTAssertEqual(frame(0.7, 3, discrete: true), .still(2))
        XCTAssertEqual(frame(0.6, 3, discrete: true), .still(1))
        XCTAssertEqual(frame(0.5, 3, times: [0, 0.25, 0.75]), .moving(from: 1, fraction: 0.5))
        XCTAssertEqual(frame(0.1, 3, times: [0.5, 0.75, 1]), .moving(from: 0, fraction: 0))
        XCTAssertEqual(frame(0.1, 2, times: [0.5, 0.5]), .moving(from: 0, fraction: 1))
        XCTAssertEqual(GPUIReplicaTiming.between(2, 6, 0.25), 3)
        XCTAssertEqual(GPUIReplicaTiming.eased(0.5, (0, 0), (1, 1)), 0.5, accuracy: 1e-6)
        XCTAssertLessThan(GPUIReplicaTiming.eased(0.25, (0.42, 0), (1, 1)), 0.2)
        XCTAssertGreaterThan(GPUIReplicaTiming.eased(0.25, (0, 0), (0.58, 1)), 0.3)
    }

    func testTheThemeBehindAMaterialWinsOverPlainLayers() {
        var backdrop = GPUIMaterialBackdrop<String>()
        XCTAssertFalse(backdrop.isSettled(theme: nil, opaque: nil))
        XCTAssertNil(backdrop.color)
        XCTAssertFalse(backdrop.isSettled(theme: nil, opaque: "near"))
        XCTAssertFalse(backdrop.isSettled(theme: nil, opaque: "far"))
        XCTAssertEqual(backdrop.color, "near")
        XCTAssertTrue(backdrop.isSettled(theme: "theme", opaque: "behind"))
        XCTAssertEqual(backdrop.color, "theme")
    }

    func testMaterialColorAndLook() {
        XCTAssertEqual(GPUIMaterialBackdrop<String>.mix([1, 0, 0.5, 0.5], over: [0, 1, 0.5, 0.25]), [0.5, 0.5, 0.5, 1])
        XCTAssertNil(GPUIMaterialBackdrop<String>.mix([1, 0.5], over: [0, 0, 0, 1]))
        XCTAssertNil(GPUIMaterialBackdrop<String>.mix([0, 0, 0, 1], over: [1, 1]))
        let looks = [(false, false, true), (true, false, true), (false, true, true), (true, true, true), (false, false, false), (true, false, false)]
            .map { GPUIMaterialLook(dark: $0.0, blursOnly: $0.1, hasSystemGlass: $0.2) }
        XCTAssertEqual(looks, [.lightGlass, .darkGlass, .lightVisual, .darkVisual, .lightVisual, .darkVisual])
    }

    func testOnlyANativeBlurBehindTheWindowHasNoLook() {
        func looks(_ material: LoomNativeMaterial) -> [GPUIMaterialLook?] { [false, true].map { GPUIMaterialLook(material, dark: $0) } }
        XCTAssertEqual(looks(.blur(withinWindow: true)), [.lightVisual, .darkVisual])
        XCTAssertEqual(looks(.blur(withinWindow: false)), [nil, nil])
        XCTAssertEqual(looks(.glass(cornerRadius: 12)), [.lightGlass, .darkGlass])
    }
}
