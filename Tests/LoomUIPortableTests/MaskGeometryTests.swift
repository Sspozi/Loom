import LoomCore
@testable import LoomUI
import XCTest

final class MaskGeometryTests: XCTestCase {
    private func geometry(_ slice: String? = "slice 2 4 3 5", scale: Value? = .int(2), width: Int = 40, height: Int = 20) -> LoomSlicedMaskGeometry? {
        var fields: [String: Value] = [:]
        if let slice { fields["slice"] = .string(slice) }
        if let scale { fields["assetScale"] = scale }
        guard case let .record(mask) = Value.record(fields) else { return nil }
        return LoomSlicedMaskGeometry(mask, width: width, height: height)
    }

    func testTheCapsKeepTheirSizeAndOnePointBetweenThemStretches() throws {
        let sliced = try XCTUnwrap(geometry())
        XCTAssertEqual(sliced.scale, 2)
        XCTAssertEqual(sliced.center.minX * 20, 4.49, accuracy: 1e-9)
        XCTAssertEqual(sliced.center.width * 20, 10.02, accuracy: 1e-9)
        XCTAssertEqual(sliced.center.minY * 10, 2.49, accuracy: 1e-9)
        XCTAssertEqual(sliced.center.height * 10, 4.02, accuracy: 1e-9)
        XCTAssertEqual(geometry("slice\t2, 4,3\n5", scale: .double(2)), sliced)
        XCTAssertEqual(geometry("slice 0 4 0 5")?.center.height, 1)
        XCTAssertEqual(geometry("slice 0 0 0 0")?.center, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testTheCapsMustLeaveOnePointOfThePicture() {
        XCTAssertNotNil(geometry("slice 0 10 0 9"))
        XCTAssertNil(geometry("slice 0 10 0 9.5"))
        XCTAssertNotNil(geometry("slice 4 0 5 0"))
        XCTAssertNil(geometry("slice 5 0 5 0"))
        XCTAssertNil(geometry(scale: .int(4)))
        XCTAssertNil(geometry(width: 0))
        XCTAssertNil(geometry(height: 0))
    }

    func testAMaskWithoutFourWholeCapsIsNotSliced() {
        XCTAssertNil(geometry(nil))
        for slice in ["", "slice", "slice 2", "slice 2 4", "slice 2 4 3", "slice 2 4 3 5 6", "slice 2 4 3 x", "slice 2 4 -3 5", "slice 2 4 3 nan", "slice 2 4 3 inf", "nine 2 4 3 5", "slice2 4 3 5"] {
            XCTAssertNil(geometry(slice), slice)
        }
    }

    func testTheScaleOfThePictureMustBeAPositiveNumber() {
        for scale in [nil, .null, .string("2"), .bool(true), .int(0), .int(-2), .double(.nan), .double(.infinity)] as [Value?] {
            XCTAssertNil(geometry(scale: scale))
        }
        XCTAssertEqual(geometry(scale: .double(0.5))?.scale, 0.5)
    }

    func testACircleIsCenteredAndACapsuleFillsTheView() {
        XCTAssertEqual(LoomShapeMaskGeometry(circle: true, in: CGSize(width: 40, height: 20)).frame, CGRect(x: 10, y: 0, width: 20, height: 20))
        XCTAssertEqual(LoomShapeMaskGeometry(circle: true, in: CGSize(width: 10, height: 25)).frame, CGRect(x: 0, y: 7.5, width: 10, height: 10))
        XCTAssertEqual(LoomShapeMaskGeometry(circle: true, in: CGSize(width: 10, height: 25)).radius, 5)
        let capsule = LoomShapeMaskGeometry(circle: false, in: CGSize(width: 40, height: 20))
        XCTAssertEqual(capsule.frame, CGRect(x: 0, y: 0, width: 40, height: 20))
        XCTAssertEqual(capsule.radius, 10)
        XCTAssertEqual(LoomShapeMaskGeometry(circle: true, in: .zero).radius, 0)
    }
}
