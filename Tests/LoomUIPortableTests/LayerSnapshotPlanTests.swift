import XCTest
import LoomGeometry
@testable import LoomUI

final class LayerSnapshotPlanTests: XCTestCase {
    func testSiblingsFollowFirstParentThenStableDepthAndTreeOrder() {
        final class Layer {
            weak var parent: Layer?
            var children: [Layer] = []
            let z: CGFloat
            init(_ z: CGFloat = 0, in parent: Layer? = nil) {
                self.z = z
                self.parent = parent
                parent?.children.append(self)
            }
        }
        let a = Layer(), b = Layer()
        defer { withExtendedLifetime((a, b)) {} }
        let first = Layer(2, in: a), second = Layer(2, in: a), low = Layer(-1, in: a)
        let other = Layer(1, in: b)
        _ = Layer(-5, in: a)
        let selected = [other, second, Layer(), first, other, low]
        let result = LoomLayerSnapshotPlan.orderedSiblings(selected, parent: \.parent, children: \.children, depth: \.z)
        XCTAssertEqual(result.map(ObjectIdentifier.init), [other, low, first, second].map(ObjectIdentifier.init))
    }

    func testOrderedLayersKeepTiesAndOnlyReadEachDepthOnce() {
        let layers: [CGFloat] = [-3, -1, 0, 2, 2]
        var reads = 0
        let result = LoomLayerSnapshotPlan.ordered(layers) { z in
            reads += 1
            return z
        }
        XCTAssertEqual(result, layers)
        XCTAssertEqual(reads, layers.count)
        reads = 0
        let unsorted = LoomLayerSnapshotPlan.ordered([0, 2, 4, -1]) { value in
            reads += 1
            return CGFloat(value)
        }
        XCTAssertEqual(unsorted, [-1, 0, 2, 4])
        XCTAssertEqual(reads, 4)
    }

    func testPixelMetricsRoundingAndStride() {
        XCTAssertNil(LoomLayerSnapshotPlan.pixelMetrics(size: CGSize(width: 0.5, height: 10), scale: 2, usesNativeSpace: false))
        let offscreen = LoomLayerSnapshotPlan.pixelMetrics(size: CGSize(width: 10.2, height: 5.2), scale: 2, usesNativeSpace: false)
        XCTAssertEqual(offscreen?.width, 21)
        XCTAssertEqual(offscreen?.height, 11)
        XCTAssertEqual(offscreen?.bytesPerRow, 0)

        let native = LoomLayerSnapshotPlan.pixelMetrics(size: CGSize(width: 10.4, height: 5.4), scale: 2, usesNativeSpace: true)
        XCTAssertEqual(native?.width, 20)
        XCTAssertEqual(native?.height, 10)
        XCTAssertEqual(native?.bytesPerRow, 128)

        XCTAssertNil(LoomLayerSnapshotPlan.pixelMetrics(size: CGSize(width: CGFloat(Int.max) / 2, height: 10), scale: 2, usesNativeSpace: false))
        XCTAssertNil(LoomLayerSnapshotPlan.pixelMetrics(size: CGSize(width: 10, height: CGFloat.infinity), scale: 2, usesNativeSpace: true))
    }

    func testDrawRectFlipsYWithinSnapshotRect() {
        let drawn = LoomLayerSnapshotPlan.drawRect(
            frame: CGRect(x: 15, y: 20, width: 30, height: 40),
            in: CGRect(x: 10, y: 10, width: 100, height: 80)
        )
        XCTAssertEqual(drawn, CGRect(x: 5, y: 30, width: 30, height: 40))
    }

    func testOrderedIndicesPreservesInputWhenFlatAndSortsByZ() {
        XCTAssertEqual(LoomLayerSnapshotPlan.orderedIndices(zPositions: [0, 0, 0]), [0, 1, 2])
        XCTAssertEqual(LoomLayerSnapshotPlan.orderedIndices(zPositions: [2, -1, 0, 2]), [1, 2, 0, 3])
    }

    func testExtractAlphaChannelRespectsRowPaddingAndBounds() {
        let source: [UInt8] = [
            1, 2, 3, 10, 4, 5, 6, 20, 0xaa, 0xbb,
            7, 8, 9, 30, 10, 11, 12, 40, 0xcc, 0xdd,
        ]
        XCTAssertEqual(LoomLayerSnapshotPlan.extractAlphaChannel(from: source, width: 2, height: 2, bytesPerRow: 10), [10, 20, 30, 40])
        XCTAssertNil(LoomLayerSnapshotPlan.extractAlphaChannel(from: source, width: 3, height: 2, bytesPerRow: 10))
        XCTAssertNil(LoomLayerSnapshotPlan.extractAlphaChannel(from: [1, 2, 3], width: 1, height: 2, bytesPerRow: 4))
    }
}
