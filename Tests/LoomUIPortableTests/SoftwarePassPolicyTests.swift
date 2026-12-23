import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class SoftwarePassPolicyTests: XCTestCase {
    func testAcceptsOnlyIdentityBlurPasses() {
        let blur: Value = .record(["blur": .int(4)])
        XCTAssertTrue(LoomSoftwarePassPolicy.accepts(.record(["passes": .list([blur])]), name: "identity"))
        XCTAssertFalse(LoomSoftwarePassPolicy.accepts(.record(["passes": .list([.record(["shader": .string("copy")])])]), name: "identity"))
        XCTAssertFalse(LoomSoftwarePassPolicy.accepts(.record(["passes": .list([blur])]), name: "other"))
    }

    func testPixelAndRGBAConstraints() {
        XCTAssertTrue(LoomSoftwarePassPolicy.acceptsPixels(width: 4, height: 3, maxPixels: 12))
        XCTAssertFalse(LoomSoftwarePassPolicy.acceptsPixels(width: 0, height: 3, maxPixels: 12))
        XCTAssertFalse(LoomSoftwarePassPolicy.acceptsPixels(width: 5, height: 3, maxPixels: 12))
        XCTAssertTrue(LoomSoftwarePassPolicy.isReadableRGBA32(bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 20, width: 4, isPremultipliedLast: true, isDefaultByteOrder: true))
        XCTAssertFalse(LoomSoftwarePassPolicy.isReadableRGBA32(bitsPerComponent: 16, bitsPerPixel: 32, bytesPerRow: 20, width: 4, isPremultipliedLast: true, isDefaultByteOrder: true))
    }

    func testRadiusAndDownscalePolicy() {
        let passes = [LoomShaderPass(name: nil, radius: 2, radiusY: 7, args: [], scale: 1)]
        XCTAssertEqual(LoomSoftwarePassPolicy.largestRadius(passes), 7)
        XCTAssertNil(LoomSoftwarePassPolicy.downscaleTarget(width: 100, height: 80, factor: 1))
        XCTAssertEqual(LoomSoftwarePassPolicy.downscaleTarget(width: 100, height: 80, factor: 2)?.width, 50)
        XCTAssertEqual(LoomSoftwarePassPolicy.downscaleTarget(width: 100, height: 80, factor: 2)?.height, 40)
    }

    func testWorkKeepsOnlyLatestGeneration() {
        let work = LoomSoftwarePassWork()
        let first = work.next()
        let second = work.next()
        XCTAssertFalse(work.isLatest(first))
        XCTAssertTrue(work.isLatest(second))
    }
}
