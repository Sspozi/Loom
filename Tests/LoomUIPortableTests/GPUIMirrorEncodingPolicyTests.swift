import XCTest
@testable import LoomUI

final class GPUIMirrorEncodingPolicyTests: XCTestCase {
    func testRGBA() {
        XCTAssertEqual(GPUIColor.pack([1.5, -1, 0.5, 1]), 0xFF0080FF)
        XCTAssertEqual(GPUIColor.pack([Double.nan, .infinity, 1, 0.5]), 0x0000FF80)
        XCTAssertEqual(GPUIColor.pack([1.0, 1, 1, 0.001]), 0)
        XCTAssertEqual(GPUIColor.pack([1.0, 1, 1]), 0)
        let c = GPUIColor.channels(0x10203040)
        XCTAssertEqual([c.r, c.g, c.b, c.a], [16.0, 32, 48, 64].map { $0 / 255 })
        XCTAssertEqual(GPUIColor.faded(0x102030FF, 0.5), 0x10203080)
        XCTAssertEqual(GPUIColor.faded(0x102030FF, -1), 0x10203000)
        XCTAssertEqual(GPUIColor.faded(0x10203040, 1.5), 0x10203040)
    }

    func testPayloadOrder() {
        let parts = GPUIDisplaySegments.segments([(2, [9]), (3, []), (4, [8])], count: 6, isEmpty: { $0.isEmpty }) { Array($0) }
        XCTAssertEqual(parts, [[0, 1], [9], [2], [3], [8], [4, 5]])
    }
}
