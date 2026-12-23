import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class EffectGradientPlanTests: XCTestCase {
    func testAxialGradientResolvesDefaultAngleExplicitPointsAndStops() {
        let defaultPlan = LoomGradientPlan([:], colorCount: 2)
        XCTAssertEqual(defaultPlan.kind, .axial)
        XCTAssertEqual(defaultPlan.startPoint.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(defaultPlan.startPoint.y, 0, accuracy: 1e-6)
        XCTAssertEqual(defaultPlan.endPoint.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(defaultPlan.endPoint.y, 1, accuracy: 1e-6)
        XCTAssertNil(defaultPlan.locations)

        let explicit = LoomGradientPlan([
            "start": .list([.double(0), .double(0.25)]),
            "end": .list([.double(1), .double(0.75)]),
            "stops": .list([.double(0), .double(0.4), .double(1)]),
        ], colorCount: 3)
        XCTAssertEqual(explicit.kind, .axial)
        XCTAssertEqual(explicit.startPoint, CGPoint(x: 0, y: 0.25))
        XCTAssertEqual(explicit.endPoint, CGPoint(x: 1, y: 0.75))
        XCTAssertEqual(explicit.locations, [0, 0.4, 1])

        let mismatchedStops = LoomGradientPlan([
            "locations": .list([.double(0), .double(1)]),
        ], colorCount: 3)
        XCTAssertNil(mismatchedStops.locations)
    }

    func testRadialAndConicGradientsResolveDefaultsAndAngles() {
        let radial = LoomGradientPlan(["type": .string("radial")], colorCount: 2)
        XCTAssertEqual(radial.kind, .radial)
        XCTAssertEqual(radial.startPoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(radial.endPoint, CGPoint(x: 1, y: 1))

        let conicWithEnd = LoomGradientPlan([
            "type": .string("conic"),
            "center": .list([.double(0.2), .double(0.3)]),
            "end": .list([.double(0.8), .double(0.9)]),
        ], colorCount: 2)
        XCTAssertEqual(conicWithEnd.kind, .conic)
        XCTAssertEqual(conicWithEnd.startPoint, CGPoint(x: 0.2, y: 0.3))
        XCTAssertEqual(conicWithEnd.endPoint, CGPoint(x: 0.8, y: 0.9))

        let conicWithAngle = LoomGradientPlan([
            "type": .string("conic"),
            "start": .list([.double(0.5), .double(0.5)]),
            "startAngle": .double(.pi / 2),
            "end": .list([.double(0), .double(0)]),
        ], colorCount: 2)
        XCTAssertEqual(conicWithAngle.kind, .conic)
        XCTAssertEqual(conicWithAngle.startPoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(conicWithAngle.endPoint.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(conicWithAngle.endPoint.y, 1.0, accuracy: 1e-6)
    }

    func testUnitPointRejectsInvalidOrNonFiniteLists() {
        XCTAssertNil(LoomGradientPlan.unitPoint(.list([.double(0.5)])))
        XCTAssertNil(LoomGradientPlan.unitPoint(.list([.double(.nan), .double(0.5)])))
        XCTAssertNil(LoomGradientPlan.unitPoint(.list([.double(.infinity), .double(0.5)])))
        XCTAssertEqual(LoomGradientPlan.unitPoint(.list([.int(0), .double(1)])), CGPoint(x: 0, y: 1))
    }
}
