import LoomCore
@testable import LoomUI
import XCTest

final class ModalAppearanceTests: XCTestCase {
    private let frame = CGRect(x: 10, y: 20, width: 300, height: 180)
    private let source = CGRect(x: 4, y: 6, width: 60, height: 90)
    private let slowFade = ModalLayerAnimation.fade(from: 0.1, to: 1, duration: 0.25, springs: true)

    private func entrance(_ appear: LoomModalAppear, fullScreen: Bool = false) -> ModalEntrance {
        ModalEntrance(appear, to: frame, fullScreen: fullScreen)
    }

    func testASheetLiftsGrowsOrLeavesItsSource() {
        XCTAssertEqual(entrance(.bottomToCenter).container, [slowFade, .spring(.position(from: CGPoint(x: 10, y: 120), to: CGPoint(x: 10, y: 20)), duration: 0.2)])
        XCTAssertEqual(entrance(.scaleCenter).container, [slowFade])
        XCTAssertEqual(entrance(.scaleFrom(source)).container, [
            .fade(from: 0.1, to: 1, duration: 0.15, springs: true),
            .spring(.position(from: CGPoint(x: 4, y: 6), to: CGPoint(x: 10, y: 20)), duration: 0.3),
            .spring(.scaleX(from: 0.2, to: 1), duration: 0.3),
            .spring(.scaleY(from: 0.5, to: 1), duration: 0.3)
        ])
        XCTAssertEqual(entrance(.none).container, [slowFade])
        XCTAssertEqual(entrance(.alpha).container, [])
        XCTAssertEqual(entrance(.animateBackground).container, [])
    }

    func testAFullScreenPageOnlyFades() {
        for appear in [LoomModalAppear.bottomToCenter, .scaleCenter, .scaleFrom(source), .none] {
            XCTAssertEqual(entrance(appear, fullScreen: true).container, [slowFade])
            XCTAssertFalse(entrance(appear, fullScreen: true).grows)
            XCTAssertNil(entrance(appear, fullScreen: true).effect)
            XCTAssertEqual(entrance(appear).grows, appear == .scaleCenter)
        }
        for fullScreen in [false, true] {
            XCTAssertEqual(entrance(.animateBackground, fullScreen: fullScreen).effect, .fade(from: 0, to: 1, duration: 0.2))
            XCTAssertEqual(entrance(.alpha, fullScreen: fullScreen), entrance(.alpha))
        }
    }

    func testAViewFliesToItsTargetWithoutDividingByNothing() {
        XCTAssertEqual(ModalExit.flight(from: frame, to: source), [
            .spring(.position(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 4, y: 6)), duration: 0.25),
            .spring(.scaleX(from: 1, to: 0.2), duration: 0.25),
            .spring(.scaleY(from: 1, to: 0.5), duration: 0.25)
        ])
        XCTAssertEqual(ModalExit.scale(of: source, in: .zero), CGPoint(x: 60, y: 90))
    }

    func testSpringsRunTheirHalfSecondInTheGivenTime() {
        XCTAssertEqual(ModalLayerAnimation.curve(duration: 0.2, springs: true),
                       LoomCurve(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.2, delay: 0))
        XCTAssertEqual(ModalLayerAnimation.curve(duration: 0.2, springs: false), LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0))
    }

    func testEveryChangeAnimatesItsOwnLayerValue() {
        let fade = ModalEntrance.backdrop.change.track
        XCTAssertEqual(fade, ModalLayerTrack(keyPath: "opacity", from: .number(0), to: .number(1)))
        XCTAssertEqual(ModalExit.flight(from: frame, to: source).map(\.change.track), [
            ModalLayerTrack(keyPath: "position", from: .point(CGPoint(x: 10, y: 20)), to: .point(CGPoint(x: 4, y: 6))),
            ModalLayerTrack(keyPath: "transform.scale.x", from: .number(1), to: .number(0.2)),
            ModalLayerTrack(keyPath: "transform.scale.y", from: .number(1), to: .number(0.5))
        ])
    }

    func testASheetGrowsFromHalfItsSizeAroundAWholePixel() {
        let growth = ModalGrowth(size: CGSize(width: 301, height: 181), scale: 1)
        XCTAssertEqual([growth.from.m11, growth.from.m22, growth.to.m11, growth.to.m22], [0.5, 0.5, 1, 1])
        XCTAssertEqual([growth.from.m41, growth.from.m42], [75, 45])
        XCTAssertTrue(growth.to.isIdentity)
        let sharp = ModalGrowth(size: CGSize(width: 301, height: 181), scale: 2)
        XCTAssertEqual([sharp.from.m41, sharp.from.m42], [75.25, 45.25])
        XCTAssertEqual(ModalGrowth.duration, 0.35)
    }

    func testDocumentModalsEnterTheSameWay() throws {
        func number(_ record: LoomRecord, _ field: String) throws -> CGFloat { CGFloat(try XCTUnwrap(record[field]?.asDouble)) }
        for appear in [LoomModalAppear.bottomToCenter, .scaleCenter, .scaleFrom(source), .alpha, .none, .animateBackground] {
            for fullScreen in [false, true] {
                let plan = LoomDocumentModal.styled("enterSheet", [.string(appear.planKind), .bool(fullScreen), .bool(true), .bool(true),
                                                                  appear.planSource, LoomDocumentModal.rectValue(frame)])
                let entrance = entrance(appear, fullScreen: fullScreen)
                var steps = try XCTUnwrap(plan["body"]?.asList)
                if entrance.grows, case let .record(spring)? = steps.popLast() {
                    XCTAssertEqual(spring["property"], .string("spring"))
                }
                XCTAssertEqual(steps.count, entrance.container.count, appear.planKind)
                XCTAssertEqual(plan["backdrop"]?.asList?.count, entrance.effect == nil ? 0 : 1)
                for (step, animation) in zip(steps, entrance.container) {
                    guard case let .record(step) = step else { return XCTFail(appear.planKind) }
                    XCTAssertEqual(step["duration"]?.asDouble ?? 0, animation.duration, accuracy: 1e-12)
                    switch animation.change {
                    case let .opacity(from, to), let .scaleX(from, to), let .scaleY(from, to):
                        XCTAssertEqual(try number(step, "from"), from, accuracy: 1e-12)
                        XCTAssertEqual(try number(step, "to"), to, accuracy: 1e-12)
                    case let .position(from, to):
                        XCTAssertEqual(step.frame("source").origin, from)
                        XCTAssertEqual(step.frame("target").origin, to)
                    }
                }
            }
        }
    }
}
