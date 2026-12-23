import LoomCoreAnimation
import LoomGeometry
import XCTest

final class PortableGeometryTests: XCTestCase {
    func testAffineCompositionAndBounds() {
        let transform = LoomTransform(scaleX: -2, y: 3).concatenating(LoomTransform(translationX: 4, y: 5))
        let point = LoomPoint(x: 3, y: 2)
        XCTAssertEqual(point.applying(transform), LoomPoint(x: -2, y: 11))
        XCTAssertEqual(point.applying(transform).applying(transform.inverted()).y, point.y, accuracy: 0.00001)
        let size = LoomSize(width: 5, height: 4)
        XCTAssertEqual(size.applying(transform), LoomSize(width: -10, height: 12))
        let rect = LoomRect(origin: point, size: size)
        XCTAssertEqual(rect.applying(transform), LoomRect(x: -12, y: 11, width: 10, height: 12))
        XCTAssertEqual(LoomRect.null.applying(transform), .null)
        XCTAssertTrue(rect.contains(point))
        XCTAssertFalse(rect.contains(LoomPoint(x: 8, y: 6)))
        let rotated = rect.applying(LoomTransform(rotationAngle: .pi / 2))
        XCTAssertEqual(rotated.minX, -6, accuracy: 0.00001)
        XCTAssertEqual(rotated.maxY, 8, accuracy: 0.00001)
        let stroke = LoomEllipseStroke(rect: rect.insetBy(dx: 1, dy: 1), width: 2)
        let layer = LoomStrokeLayer(bounds: rect, stroke: stroke, end: 1)
        XCTAssertEqual(layer.stroke.rect.size, LoomSize(width: 3, height: 2))
        XCTAssertEqual(LoomTransform3D(affine: transform).m41, 4)
    }

    func testFoundationValuesPreserveOriginAndSignedDimensions() {
        let rect = CGRect(x: 4.5, y: -2, width: -9, height: 7.25)
        let value = LoomRect(rect)
        XCTAssertEqual(value.origin, LoomPoint(x: 4.5, y: -2))
        XCTAssertEqual(value.size, LoomSize(width: -9, height: 7.25))
        XCTAssertEqual(value.cgRect.origin, rect.origin)
        XCTAssertEqual(value.cgRect.size, rect.size)
        XCTAssertTrue(LoomRect(CGRect.null).cgRect.isNull)
    }

    func testFoundationLayerInputs() {
        let bounds = CGRect(x: 2, y: 3, width: 40, height: 15)
        let stroke = LoomEllipseStroke(rect: bounds, width: 1)
        let layer = LoomStrokeLayer(bounds: bounds, stroke: stroke, end: 0.25)
        let end = CGPoint(x: 12.5, y: -3)
        let gradient = LoomLinearGradient(start: bounds.origin, end: end, colors: [1, 2])
        XCTAssertEqual(layer.bounds, LoomRect(bounds))
        XCTAssertEqual(layer.stroke.rect.cgRect, bounds)
        XCTAssertEqual(gradient.start.cgPoint, bounds.origin)
        XCTAssertEqual(gradient.end.cgPoint, end)
    }

    func testFoundationTransforms() {
        let rect = CGRect(x: 2, y: 3, width: 40, height: 15)
        let transform = CGAffineTransform(a: -2, b: 1, c: 1, d: 3, tx: 4, ty: 5)
        #if canImport(CoreGraphics)
        let t = LoomTransform(transform)
        XCTAssertEqual(t.cgAffineTransform, transform)
        #else
        let t = transform
        #endif
        XCTAssertEqual(LoomRect(rect).cgRect, rect)
        XCTAssertEqual(LoomPoint(rect.origin).applying(t).cgPoint, rect.origin.applying(transform))
        XCTAssertEqual(LoomSize(rect.size).applying(t).cgSize, rect.size.applying(transform))
        XCTAssertEqual(LoomRect(rect).applying(t).cgRect, rect.applying(transform))
    }
}
