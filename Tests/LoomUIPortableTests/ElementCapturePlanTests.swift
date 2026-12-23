import XCTest
import LoomGeometry
@testable import LoomUI

final class ElementCapturePlanTests: XCTestCase {
    func testCaptureGeometryAndGuards() {
        XCTAssertEqual(LoomElementCapturePlan.canvasFrame(pixelWidth: 64, pixelHeight: 32), CGRect(x: 0, y: 0, width: 64, height: 32))
        XCTAssertTrue(LoomElementCapturePlan.shouldGenerateMipmaps(mipmapped: true, mipmapLevelCount: 4))
        XCTAssertFalse(LoomElementCapturePlan.shouldGenerateMipmaps(mipmapped: true, mipmapLevelCount: 1))
        XCTAssertFalse(LoomElementCapturePlan.shouldGenerateMipmaps(mipmapped: false, mipmapLevelCount: 4))
        XCTAssertEqual(LoomElementCapturePlan.drawOriginOffset(bounds: CGRect(x: 8, y: -4, width: 20, height: 30)), CGPoint(x: -8, y: 4))
    }

    private final class Layer: LoomCaptureLayer {
        weak var superlayer: Layer?
        var mask: Layer?
        var sublayers: [Layer]?
        let isHidden = false, bounds = CGRect.zero, masksToBounds = false
        let morphs: Bool

        init(morphs: Bool = false, _ children: Layer...) {
            self.morphs = morphs
            for child in children { addSublayer(child) }
        }

        func convert(_ rect: CGRect, from layer: Layer?) -> CGRect { rect }

        func addSublayer(_ layer: Layer) {
            layer.superlayer = self
            sublayers = (sublayers ?? []) + [layer]
        }
    }

    func testAlphaIsFilteredWhenAnyLayerOfTheTreeMorphs() {
        var visited = 0
        func filters(_ layer: Layer) -> Bool {
            visited = 0
            return LoomElementCapturePlan.filtersAlpha(layer) {
                visited += 1
                return $0.morphs
            }
        }
        XCTAssertFalse(filters(Layer()))
        XCTAssertFalse(filters(Layer(Layer(), Layer(Layer()))))
        XCTAssertEqual(visited, 4)
        XCTAssertTrue(filters(Layer(Layer(), Layer(Layer(morphs: true)), Layer())))
        XCTAssertEqual(visited, 4)
        XCTAssertTrue(filters(Layer(morphs: true, Layer(), Layer())))
        XCTAssertEqual(visited, 1)
    }
}
