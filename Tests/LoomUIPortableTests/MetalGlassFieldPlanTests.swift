@testable import LoomUI
import Foundation
import LoomCore
import XCTest

final class MetalGlassFieldPlanTests: XCTestCase {
    func testInvalidFieldSizeSkipsReadingPathBounds() {
        let rect = CGRect(x: 0, y: 0, width: 2, height: 4096)
        func unexpectedBounds() -> CGRect {
            XCTFail("Границы контура не нужны при неподдерживаемом размере поля")
            return .zero
        }

        XCTAssertNil(MetalGlassFieldPlan(rect: rect, scale: 1, bounds: unexpectedBounds(), distances: nil, dark: false))
        XCTAssertNil(MetalGlassFieldPlan(rect: rect, scale: 2, bounds: unexpectedBounds(), distances: nil, dark: false))
        XCTAssertNil(MetalGlassFieldPlan(rect: rect, scale: .infinity, bounds: unexpectedBounds(), distances: nil, dark: false))
    }

    func testRoundedPixelDimensionsAndDefaultDistances() throws {
        let rect = CGRect(x: -3, y: 7, width: 1.25, height: 2048)
        let bounds = CGRect(x: 2, y: 3, width: 120, height: 96)
        let light = try XCTUnwrap(MetalGlassFieldPlan(rect: rect, scale: 2, bounds: bounds, distances: nil, dark: false))
        let dark = try XCTUnwrap(MetalGlassFieldPlan(rect: rect, scale: 2, bounds: bounds, distances: nil, dark: true))

        XCTAssertEqual(light.width, 3)
        XCTAssertEqual(light.height, 4096)
        XCTAssertEqual(light.distances.zero, MetalGlassPathSDF.margin(m: 96))
        XCTAssertEqual(dark.distances.zero, MetalGlassPathSDF.margin(m: 96, dark: true))
        XCTAssertEqual(light.distances.one, -48)
        XCTAssertEqual(dark.distances.one, -48)
        XCTAssertNotEqual(light.cacheKey, dark.cacheKey)
    }

    func testExplicitDistancesAndCacheIdentity() throws {
        let rect = CGRect(x: 2, y: 4, width: 32, height: 32)
        let bounds = CGRect(x: 5, y: 7, width: 12, height: 18)
        let plan = try XCTUnwrap(MetalGlassFieldPlan(rect: rect, scale: 1, bounds: bounds, distances: (3, -9), dark: false))
        let dark = try XCTUnwrap(MetalGlassFieldPlan(rect: rect, scale: 1, bounds: bounds, distances: (3, -9), dark: true))
        let shifted = try XCTUnwrap(MetalGlassFieldPlan(rect: rect.offsetBy(dx: 1, dy: 0), scale: 1, bounds: bounds, distances: (3, -9), dark: false))

        XCTAssertEqual(plan.distances.zero, 3)
        XCTAssertEqual(plan.distances.one, -9)
        XCTAssertEqual(plan.cacheKey, dark.cacheKey)
        XCTAssertNotEqual(plan.cacheKey, shifted.cacheKey)
    }

    func testAnalyticAndCacheBudgetsAtTheirLimits() throws {
        let rect = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let plan = try XCTUnwrap(MetalGlassFieldPlan(rect: rect, scale: 1, bounds: rect, distances: nil, dark: false))
        let lastFieldBeforeCountLimit = MetalGlassPathSDF.cachedFields - 1
        let pixelsBeforeInsertion = MetalGlassPathSDF.cachedFieldPixels - 1_000_000

        XCTAssertTrue(plan.allowsAnalyticPath(segmentCount: 200))
        XCTAssertFalse(plan.allowsAnalyticPath(segmentCount: 201))
        XCTAssertFalse(plan.shouldClearCache(heldFields: lastFieldBeforeCountLimit, heldPixels: pixelsBeforeInsertion))
        XCTAssertTrue(plan.shouldClearCache(heldFields: lastFieldBeforeCountLimit, heldPixels: pixelsBeforeInsertion + 1))
        XCTAssertTrue(plan.shouldClearCache(heldFields: MetalGlassPathSDF.cachedFields, heldPixels: pixelsBeforeInsertion))
    }
}
