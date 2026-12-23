import LoomCore
import LoomGeometry
import XCTest

final class ImageSamplingTests: XCTestCase {
    private func step(_ name: String, _ width: Int, _ height: Int, _ shown: CGSize) -> LoomImageSampling.Step? {
        LoomImageSampling(name).step(width: width, height: height, shown: shown)
    }

    func testNearestEnlargesAndTrilinearShrinks() {
        XCTAssertEqual(step("nearest", 2, 1, CGSize(width: 8, height: 4)), .enlarge(4))
        XCTAssertEqual(step("nearest", 2, 1, CGSize(width: 10, height: 1)), .enlarge(8))
        XCTAssertNil(step("nearest", 20, 20, CGSize(width: 20, height: 10)))
        XCTAssertEqual(step("trilinear", 100, 80, CGSize(width: 25, height: 20)), .halve(2))
        XCTAssertEqual(step("trilinear", 100, 80, CGSize(width: 40, height: 20)), .halve(1))
        XCTAssertNil(step("trilinear", 100, 80, CGSize(width: 60, height: 20)))
        XCTAssertEqual(step("trilinear", 8, 2, CGSize(width: 1, height: 0.25)), .halve(1))
        for name in ["", "linear", "cubic"] { XCTAssertNil(step(name, 2, 1, CGSize(width: 80, height: 40))) }
    }

    func testAHugePictureIsNotEnlargedWithoutBound() {
        XCTAssertEqual(step("nearest", 2048, 2048, CGSize(width: 1e6, height: 1e6)), .enlarge(2))
        XCTAssertEqual(step("nearest", 1, 1, CGSize(width: 1e6, height: 1e6)), .enlarge(64))
        XCTAssertNil(step("nearest", 8192, 8192, CGSize(width: 1e6, height: 1e6)))
        XCTAssertNil(step("nearest", 0, 4, CGSize(width: 10, height: 10)))
        XCTAssertNil(step("nearest", 4, 4, CGSize(width: CGFloat.infinity, height: 10)))
    }

    func testEveryPixelBecomesASquare() throws {
        let a: [UInt8] = [1, 2, 3, 4], b: [UInt8] = [5, 6, 7, 8]
        let made = try XCTUnwrap(LoomImageSampling.apply(.enlarge(2), to: a + b, width: 2, height: 1))
        XCTAssertEqual(made.width, 4)
        XCTAssertEqual(made.pixels, a + a + b + b + a + a + b + b)
        XCTAssertNil(LoomImageSampling.apply(.enlarge(2), to: a, width: 2, height: 1))
    }

    func testHalvingAveragesAndKeepsTheOddEdge() throws {
        let pixels: [UInt8] = [0, 10, 100, 40, 50].flatMap { [$0, $0, $0, 255] } + [20, 30, 100, 40, 51].flatMap { [$0, $0, $0, 255] }
        let made = try XCTUnwrap(LoomImageSampling.apply(.halve(1), to: pixels, width: 5, height: 2))
        XCTAssertEqual(made.width, 2)
        XCTAssertEqual(made.pixels, [15, 15, 15, 255, 64, 64, 64, 255])
        XCTAssertEqual(LoomImageSampling.apply(.halve(3), to: pixels, width: 5, height: 2)?.width, 2)
    }
}
