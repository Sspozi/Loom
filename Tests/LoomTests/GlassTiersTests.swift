import Foundation
import LoomCore
import XCTest

final class GlassTiersTests: XCTestCase {
    private struct Glass: Equatable {
        let name: String
        var tint = 0
    }

    private func frame(_ x: CGFloat, _ width: CGFloat = 20) -> CGRect { CGRect(x: x, y: 0, width: width, height: 20) }

    private func add(_ name: String, _ frame: CGRect, tint: Int = 0, capacity: Int = 16, to tiers: inout LoomGlassTiers<Glass>) -> Bool {
        tiers.add(Glass(name: name, tint: tint), frame: frame, capacity: capacity) { $0.tint == tint }
    }

    private func names(_ tiers: LoomGlassTiers<Glass>) -> [[String]] { tiers.tiers.map { $0.map(\.name) } }

    func testGlassOnGlassGoesToTheContainerAbove() {
        var tiers = LoomGlassTiers<Glass>()
        XCTAssertTrue(add("card", frame(0, 100), to: &tiers))
        XCTAssertTrue(add("pill", frame(70), to: &tiers))
        XCTAssertTrue(add("far", frame(200), to: &tiers))
        XCTAssertTrue(add("near", frame(220.4), to: &tiers))
        XCTAssertTrue(add("beside", frame(240.95), to: &tiers))
        XCTAssertEqual(names(tiers), [["card", "far", "beside"], ["pill", "near"]])
    }

    func testAGlassGoesAboveTheLastGlassItOverlaps() {
        var tiers = LoomGlassTiers<Glass>()
        XCTAssertTrue(add("a", frame(0), to: &tiers))
        XCTAssertTrue(add("b", frame(15), to: &tiers))
        XCTAssertTrue(add("c", frame(30), to: &tiers))
        XCTAssertFalse(add("d", frame(45), to: &tiers))
        XCTAssertTrue(add("e", frame(100), to: &tiers))
        XCTAssertEqual(names(tiers), [["a", "e"], ["b"], ["c"]])
    }

    func testAFourthGlassInAPileStaysAloneAndCoversTheNext() {
        var tiers = LoomGlassTiers<Glass>()
        for name in ["a", "b", "c"] { XCTAssertTrue(add(name, frame(0, 40), to: &tiers)) }
        XCTAssertFalse(add("d", frame(30, 40), to: &tiers))
        XCTAssertFalse(add("e", frame(60), to: &tiers))
        XCTAssertTrue(add("f", frame(80), to: &tiers))
        XCTAssertEqual(names(tiers), [["a", "f"], ["b"], ["c"]])
    }

    func testGlassOverEarlierContentStaysAlone() {
        var tiers = LoomGlassTiers<Glass>()
        tiers.cover(frame(0, 30))
        tiers.cover(CGRect(x: 100, y: 0, width: 0, height: 20))
        XCTAssertFalse(add("over", frame(20), to: &tiers))
        XCTAssertTrue(add("clear", frame(95), to: &tiers))
        tiers.cover(frame(90, 40))
        XCTAssertEqual(names(tiers), [["clear"]])
    }

    func testOnlyGlassThatSharesAPassSharesAContainer() {
        var tiers = LoomGlassTiers<Glass>()
        XCTAssertTrue(add("red", frame(0), tint: 1, to: &tiers))
        XCTAssertTrue(add("blue", frame(50), tint: 2, to: &tiers))
        XCTAssertTrue(add("red too", frame(100), tint: 1, to: &tiers))
        XCTAssertEqual(names(tiers), [["red", "red too"], ["blue"]])
        var full = LoomGlassTiers<Glass>()
        for index in 0..<7 { XCTAssertEqual(add("\(index)", frame(CGFloat(index) * 50), capacity: 2, to: &full), index < 6) }
        XCTAssertEqual(names(full), [["0", "1"], ["2", "3"], ["4", "5"]])
    }
}
