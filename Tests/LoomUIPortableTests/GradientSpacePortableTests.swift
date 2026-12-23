import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class GradientSpacePortableTests: XCTestCase {
    private final class Layer: LoomGradientSpaceLayer {
        var extent: (top: CGFloat, height: CGFloat)?
        var colors: [CGFloat]?
        var draws = 0

        init(top: CGFloat, height: CGFloat) { extent = (top, height) }
        func gradientExtent(in root: Void) -> (top: CGFloat, height: CGFloat)? { extent }
        func showGradientColors(_ colors: [CGFloat]?) {
            self.colors = colors
            draws += 1
        }
    }

    private let spaces = LoomGradientSpaces<Layer>()

    func testLayersSampleTheSpaceAcrossTheirOwnHeightAndOnlyWhenSomethingMoved() {
        let layer = Layer(top: 30, height: 70)
        spaces.set("card", offset: 100) { $0 }
        spaces.bind(layer, space: "card", samples: 3)
        spaces.resample(in: ())
        XCTAssertEqual(layer.colors, [130, 165, 200])
        spaces.resample(in: ())
        XCTAssertEqual(layer.draws, 1)
        XCTAssertFalse(spaces.move("card", offset: 100))
        XCTAssertTrue(spaces.move("card", offset: 90))
        spaces.resample(in: (), only: "other")
        XCTAssertEqual(layer.draws, 1)
        spaces.resample(in: (), only: "card")
        XCTAssertEqual(layer.colors, [120, 155, 190])
        layer.extent = nil
        XCTAssertTrue(spaces.move("card", offset: 0))
        spaces.resample(in: ())
        XCTAssertEqual(layer.draws, 2)
    }

    func testNewColorsNewBindingAndRemovedSpaceRepaint() {
        let layer = Layer(top: 0, height: 10)
        spaces.set("card", offset: 0) { $0 }
        spaces.bind(layer, space: "card", samples: 2)
        spaces.resample(layer, in: ())
        spaces.set("card", offset: 0) { $0 + 1 }
        spaces.resample(in: ())
        XCTAssertEqual(layer.colors, [1, 11])
        spaces.bind(layer, space: "card", samples: 2, sampleAt: 4)
        spaces.resample(in: ())
        XCTAssertEqual(layer.colors, [5, 5])
        XCTAssertTrue(spaces.remove("card"))
        XCTAssertFalse(spaces.remove("card"))
        spaces.resample(in: ())
        XCTAssertNil(layer.colors)
    }

    func testBindingsEndWithTheirLayer() {
        var layer: Layer? = Layer(top: 0, height: 10)
        let other = Layer(top: 0, height: 10)
        spaces.bind(layer!, space: "card", samples: 2)
        spaces.bind(other, space: "card", samples: 2)
        XCTAssertTrue(spaces.unbind(other))
        XCTAssertFalse(spaces.unbind(other))
        XCTAssertNil(spaces.binding(other))
        XCTAssertTrue(spaces.hasBindings)
        layer = nil
        spaces.resample(in: ())
        XCTAssertFalse(spaces.hasBindings)
    }

    func testDocumentOptionsAreClamped() {
        XCTAssertEqual(LoomGradientSampling.samples(LoomRecord([:])), 8)
        XCTAssertEqual(LoomGradientSampling.samples(LoomRecord(["samples": .int(1)])), 2)
        XCTAssertEqual(LoomGradientSampling.samples(LoomRecord(["samples": .int(500)])), 64)
        XCTAssertEqual(LoomGradientSampling.samples(LoomRecord(["samples": .double(1e20)])), 64)
        XCTAssertEqual(LoomGradientSampling.samples(LoomRecord(["samples": .double(-1e20)])), 2)
        XCTAssertEqual(LoomGradientSampling.samples(LoomRecord(["samples": .double(.infinity)])), 8)
        XCTAssertNil(LoomGradientSampling.sampleAt(LoomRecord(["sampleAt": .double(.nan)])))
        XCTAssertEqual(LoomGradientSampling.sampleAt(LoomRecord(["sampleAt": .double(12.5)])), 12.5)
    }
}
