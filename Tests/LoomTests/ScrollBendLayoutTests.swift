import Foundation
import LoomCoreAnimation
import LoomGeometry
import XCTest

final class ScrollBendLayoutTests: XCTestCase {
    private let tolerance: CGFloat = 1e-9

    func testLayoutFramesAndMaskParameters() {
        let layout = LoomScrollBendLayout(size: CGSize(width: 320, height: 200))
        XCTAssertEqual(layout.viewportFrame, CGRect(x: 0, y: 0, width: 320, height: 200))
        XCTAssertEqual(layout.clipFrame, CGRect(x: 0, y: 0, width: 320, height: 179))
        XCTAssertEqual(layout.edgeFrame, CGRect(x: 0, y: 175, width: 320, height: 25))
        XCTAssertEqual(layout.edgeMaskFrame, CGRect(x: 0, y: 0, width: 320, height: 25))
        XCTAssertEqual(layout.strips.count, LoomScrollBendLayout.stripCount)
        XCTAssertEqual(LoomScrollBendLayout.maskLocations, [0, 0.2, 0.4, 0.6, 0.8, 1])
        XCTAssertEqual(LoomScrollBendLayout.maskAlphas.first ?? -1, 1, accuracy: tolerance)
        XCTAssertEqual(LoomScrollBendLayout.maskAlphas.last ?? -1, 0, accuracy: tolerance)
        XCTAssertEqual(LoomScrollBendLayout.maskStartPoint.y, 1 - 6.0 / 25.0, accuracy: tolerance)
        XCTAssertEqual(LoomScrollBendLayout.maskEndPoint, CGPoint(x: 0, y: 1))
    }

    func testStripTransformsAndShortViewportClamp() {
        let layout = LoomScrollBendLayout(size: CGSize(width: 200, height: 10))
        XCTAssertEqual(layout.clipFrame.height, 0)
        XCTAssertEqual(layout.edgeFrame.origin.y, -15)
        let first = layout.strips[0]
        XCTAssertEqual(first.position, CGPoint(x: 100, y: LoomScrollBendLayout.lead))
        XCTAssertEqual(first.bounds.width, 200)
        XCTAssertEqual(first.bounds.height, layout.stripLength, accuracy: tolerance)
        XCTAssertEqual(first.portalFrame.origin.y, 0, accuracy: tolerance)
        let step = CGFloat.pi / 2 / CGFloat(LoomScrollBendLayout.stripCount)
        XCTAssertEqual(first.transform.m34, cos(step / 2) * LoomScrollBendLayout.perspective, accuracy: tolerance)
        let last = layout.strips[LoomScrollBendLayout.stripCount - 1]
        let expectedAngle = CGFloat(LoomScrollBendLayout.stripCount - 1) * step
        var expected = LoomTransform3D.identity
        expected.m34 = LoomScrollBendLayout.perspective
        expected = expected.translatedBy(x: 0, y: sin(expectedAngle) * LoomScrollBendLayout.depth, z: (1 - cos(expectedAngle)) * LoomScrollBendLayout.depth)
        expected = expected.rotatedBy(angle: expectedAngle + step / 2, x: 1, y: 0, z: 0)
        XCTAssertEqual(last.transform.m34, expected.m34, accuracy: tolerance)
        XCTAssertEqual(last.transform.m42, expected.m42, accuracy: tolerance)
        XCTAssertEqual(last.transform.m43, expected.m43, accuracy: tolerance)
        XCTAssertEqual(last.portalFrame.origin.y, -CGFloat(LoomScrollBendLayout.stripCount - 1) * layout.stripLength, accuracy: tolerance)
    }

    func testZeroStripCountProducesEmptyStrips() {
        let layout = LoomScrollBendLayout(size: CGSize(width: 100, height: 100), stripCount: 0)
        XCTAssertEqual(layout.stripLength, 0)
        XCTAssertTrue(layout.strips.isEmpty)
    }

    private final class Portal: LoomScrollBendPortal {
        var placements: [LoomScrollBendStrip] = []
        var connected = true

        func place(_ strip: LoomScrollBendStrip) { placements.append(strip) }
        func disconnect() { connected = false }
    }

    private func makeStrips() -> (LoomScrollBendStrips<Portal>, [Portal]) {
        var portals: [Portal] = []
        let strips = LoomScrollBendStrips {
            let portal = Portal()
            portals.append(portal)
            return portal
        }
        XCTAssertEqual(portals.count, LoomScrollBendLayout.stripCount)
        return (strips, portals)
    }

    func testResizingReusesPortalsAndPlacesThemWithTheViewport() {
        let (strips, portals) = makeStrips()
        var layouts: [LoomScrollBendLayout] = []
        let tall = CGSize(width: 320, height: 200)
        let short = CGSize(width: 180, height: 10)
        for size in [CGSize.zero, tall, tall, short, short, tall] {
            strips.layout(size) { layout, placeStrips in
                XCTAssertTrue(portals.allSatisfy { $0.placements.count == layouts.count })
                layouts.append(layout)
                placeStrips()
                XCTAssertTrue(portals.allSatisfy { $0.placements.count == layouts.count })
                XCTAssertEqual(portals.compactMap { $0.placements.last }, layout.strips)
            }
        }
        XCTAssertEqual(layouts, [tall, short, tall].map { LoomScrollBendLayout(size: $0) })
    }

    func testRemovalDisconnectsEveryPortalBeforeDetachingTheViewport() {
        let (strips, portals) = makeStrips()
        XCTAssertTrue(portals.allSatisfy { $0.connected })
        var detached = false
        strips.remove {
            XCTAssertTrue(portals.allSatisfy { !$0.connected })
            detached = true
        }
        XCTAssertTrue(detached)
    }
}
