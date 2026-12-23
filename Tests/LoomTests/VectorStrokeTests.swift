import LoomCore
import XCTest

final class VectorStrokeTests: XCTestCase {
    func testNamesPickTheCapAndTheJoin() {
        XCTAssertEqual(["butt", "round", "square", "", "flat"].map { LoomStrokeCap(named: $0) }, [.butt, .round, .square, .butt, .butt])
        XCTAssertEqual(["miter", "round", "bevel", "", "sharp"].map { LoomStrokeJoin(named: $0) }, [.miter, .round, .bevel, .miter, .miter])
    }

    func testANameReplacesTheStoredStyle() {
        XCTAssertEqual((0 ... 2).map { LoomStrokeCap(stored: $0, override: "") }, [.butt, .round, .square])
        XCTAssertEqual((0 ... 2).map { LoomStrokeJoin(stored: $0, override: "") }, [.miter, .round, .bevel])
        XCTAssertEqual(LoomStrokeCap(stored: 1, override: "square"), .square)
        XCTAssertEqual(LoomStrokeJoin(stored: 2, override: "miter"), .miter)
    }

    func testAnUnknownStoredStyleIsTheDefault() {
        XCTAssertEqual(LoomStrokeCap(stored: 7, override: ""), .butt)
        XCTAssertEqual(LoomStrokeJoin(stored: -1, override: ""), .miter)
    }

    func testARevealTakesAsLongAsASlidingStrip() {
        XCTAssertEqual(LoomRevealMotion.duration, LoomSlideMotion.stripDuration)
        XCTAssertEqual(LoomRevealMotion.flashOpacity, 0.5)
    }
}
