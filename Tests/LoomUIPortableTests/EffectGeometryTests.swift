import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class EffectGeometryTests: XCTestCase {
    func testDrawnBoxContentsRectInsetsByOnePixelOnEachEdge() {
        let rect = LoomEffectGeometry.drawnBoxContentsRect(size: CGSize(width: 20, height: 10), scale: 2)
        XCTAssertEqual(rect.origin.x, 1.0 / 42.0, accuracy: 1e-6)
        XCTAssertEqual(rect.origin.y, 1.0 / 22.0, accuracy: 1e-6)
        XCTAssertEqual(rect.width, 40.0 / 42.0, accuracy: 1e-6)
        XCTAssertEqual(rect.height, 20.0 / 22.0, accuracy: 1e-6)
        XCTAssertEqual(LoomEffectGeometry.drawnBoxContentsRect(size: .zero, scale: 2), CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testFitCentersAndScalesAspectRatioAndHandlesDegenerateBoxes() {
        let fitted = LoomEffectGeometry.fit(CGRect(x: 10, y: 20, width: 40, height: 20), in: CGRect(x: 0, y: 0, width: 80, height: 80))
        XCTAssertEqual(fitted.a, 2, accuracy: 1e-6)
        XCTAssertEqual(fitted.d, 2, accuracy: 1e-6)
        XCTAssertEqual(fitted.tx, -20, accuracy: 1e-6)
        XCTAssertEqual(fitted.ty, -20, accuracy: 1e-6)

        let horizontalLine = LoomEffectGeometry.fit(CGRect(x: 5, y: 10, width: 20, height: 0), in: CGRect(x: 0, y: 0, width: 40, height: 20))
        XCTAssertEqual(horizontalLine.a, 2, accuracy: 1e-6)
        XCTAssertEqual(horizontalLine.d, 2, accuracy: 1e-6)
        XCTAssertEqual(horizontalLine.tx, -10, accuracy: 1e-6)
        XCTAssertEqual(horizontalLine.ty, -10, accuracy: 1e-6)

        XCTAssertEqual(LoomEffectGeometry.fit(.zero, in: CGRect(x: 0, y: 0, width: 40, height: 40)), .identity)
        XCTAssertEqual(LoomEffectGeometry.fit(CGRect(x: 0, y: 0, width: 10, height: 10), in: .zero), .identity)
        XCTAssertEqual(
            LoomEffectGeometry.pathTransform(boundingBox: CGRect(x: 0, y: 0, width: 10, height: 10), in: CGRect(x: 0, y: 0, width: 50, height: 50), contentMode: "original"),
            .identity
        )
        XCTAssertNotEqual(
            LoomEffectGeometry.pathTransform(boundingBox: CGRect(x: 0, y: 0, width: 10, height: 10), in: CGRect(x: 0, y: 0, width: 50, height: 50), contentMode: "fit"),
            .identity
        )
    }

    func testBorderSideRectsInsetVerticalEdgesBetweenTopAndBottom() {
        let sides: Value = .record([
            "top": .double(2),
            "bottom": .double(4),
            "leading": .double(3),
            "trailing": .double(5),
        ])
        let rects = LoomEffectGeometry.borderSideRects(sides, in: CGSize(width: 100, height: 40))
        XCTAssertEqual(rects, [
            CGRect(x: 0, y: 0, width: 100, height: 2),
            CGRect(x: 0, y: 36, width: 100, height: 4),
            CGRect(x: 0, y: 2, width: 3, height: 34),
            CGRect(x: 95, y: 2, width: 5, height: 34),
        ])

        let clamped = LoomEffectGeometry.borderSideRects(.record(["top": .double(30), "bottom": .double(30), "leading": .double(2), "trailing": .double(-5)]), in: CGSize(width: 50, height: 40))
        XCTAssertEqual(clamped, [
            CGRect(x: 0, y: 0, width: 50, height: 30),
            CGRect(x: 0, y: 10, width: 50, height: 30),
            CGRect(x: 0, y: 30, width: 2, height: 0),
        ])
        XCTAssertEqual(LoomEffectGeometry.borderSideRects(.null, in: CGSize(width: 50, height: 40)), [])
    }

    func testCaptureMaskBoundsUnionsPresentedFrameOnlyWhileAnimating() {
        let bounds = CGRect(x: 10, y: 20, width: 100, height: 50)
        let presented = CGRect(x: 0, y: 5, width: 80, height: 40)

        let still = LoomEffectGeometry.captureMaskBounds(bounds: bounds, presentedBounds: presented, animating: false)
        XCTAssertEqual(still.frame, bounds)
        XCTAssertEqual(still.local, CGRect(x: 0, y: 0, width: 100, height: 50))

        let moving = LoomEffectGeometry.captureMaskBounds(bounds: bounds, presentedBounds: presented, animating: true)
        XCTAssertEqual(moving.frame, CGRect(x: 0, y: 5, width: 110, height: 65))
        XCTAssertEqual(moving.local, CGRect(x: 10, y: 15, width: 100, height: 50))
    }

    func testBoundsKeyPathsAndStrokeClamping() {
        XCTAssertTrue(LoomEffectGeometry.isBoundsKeyPath("bounds"))
        XCTAssertTrue(LoomEffectGeometry.isBoundsKeyPath("bounds.size"))
        XCTAssertTrue(LoomEffectGeometry.isBoundsKeyPath("bounds.size.width"))
        XCTAssertFalse(LoomEffectGeometry.isBoundsKeyPath("position"))
        XCTAssertFalse(LoomEffectGeometry.isBoundsKeyPath("bounds.origin.x"))
        XCTAssertFalse(LoomEffectGeometry.isBoundsKeyPath(nil))

        let clamped = LoomEffectGeometry.clampedStrokeRange(start: -0.25, end: 1.5)
        XCTAssertEqual(clamped.start, 0)
        XCTAssertEqual(clamped.end, 1)
    }
}
