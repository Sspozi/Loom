import XCTest
import LoomCore
@testable import LoomUI

final class GlassLayerPlanTests: XCTestCase {
    func testMaterialAndMissingBackdropClearFilters() {
        XCTAssertNil(LoomBackdropPlan(.null, limit: 12))
        XCTAssertNil(LoomBackdropPlan(.record(["material": .null, "blur": .int(9)]), limit: 12))
        let plain = LoomBackdropPlan(.record([:]), limit: 12)
        XCTAssertEqual(plain?.blur, 12)
        XCTAssertEqual(plain?.adjustsColor, false)
        XCTAssertEqual(LoomBackdropPlan(.double(3.5), limit: 10)?.blur, 3.5)
    }

    func testBlurPriorityAndColorControls() {
        let plan = LoomBackdropPlan(.record(["blur": .int(0), "value": .int(12), "brightness": .double(-0.5)]), limit: 8)
        XCTAssertEqual(plan?.blur, 0)
        XCTAssertEqual(plan?.brightness, -0.5)
        XCTAssertEqual(plan?.saturation, 1)
        XCTAssertEqual(plan?.adjustsColor, true)
        let fallback = LoomBackdropPlan(.record(["blur": .null, "value": .int(7), "saturation": .int(0)]), limit: 8)
        XCTAssertEqual(fallback?.blur, 7)
        XCTAssertEqual(fallback?.saturation, 0)
        XCTAssertEqual(fallback?.adjustsColor, true)
    }

    func testOnlyPinnedInstancesAreRemovedWithoutReorderingTheirSiblings() {
        final class Layer {}
        let a = Layer(), b = Layer(), c = Layer()
        var pins = LoomPinnedLayers()
        let layers = [a, b, a, c, b]
        pins.insert(ObjectIdentifier(b))
        XCTAssertTrue(pins.contains(b))
        XCTAssertFalse(pins.contains(c))
        XCTAssertEqual(pins.unpinned(layers)?.map(ObjectIdentifier.init), [a, a, c].map(ObjectIdentifier.init))
        XCTAssertEqual(pins.unpinned([b])?.count, 0)
        XCTAssertNil(pins.unpinned(nil as [Layer]?))
        pins.remove(ObjectIdentifier(b))
        XCTAssertEqual(pins.unpinned(layers)?.count, layers.count)
    }
}
