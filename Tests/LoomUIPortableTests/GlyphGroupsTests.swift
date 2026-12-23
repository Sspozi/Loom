import Foundation
import XCTest
@testable import LoomCore

final class GlyphGroupsTests: XCTestCase {
    private func groups(_ indices: [Int], _ text: String) -> [LoomGlyphGroup] {
        Array(LoomGlyphGroups(indices, in: text as NSString))
    }

    func testGlyphsOfOneCharacterStayTogether() {
        let text = "ae\u{301}b"
        XCTAssertEqual(groups([0, 1, 2, 3], text), [
            LoomGlyphGroup(location: 0, glyphs: 0 ..< 1),
            LoomGlyphGroup(location: 1, glyphs: 1 ..< 3),
            LoomGlyphGroup(location: 3, glyphs: 3 ..< 4),
        ])
    }

    func testMarkBeforeItsBaseInRightToLeftRunStartsAtTheBase() {
        let text = "\u{5D0}\u{5B8}\u{5D1}"
        XCTAssertEqual(groups([2, 1, 0], text), [
            LoomGlyphGroup(location: 2, glyphs: 0 ..< 1),
            LoomGlyphGroup(location: 0, glyphs: 1 ..< 3),
        ])
    }

    func testIndicesOutsideTheTextStandAlone() {
        XCTAssertEqual(groups([-1, 0, 5], "a"), [
            LoomGlyphGroup(location: -1, glyphs: 0 ..< 1),
            LoomGlyphGroup(location: 0, glyphs: 1 ..< 2),
            LoomGlyphGroup(location: 5, glyphs: 2 ..< 3),
        ])
        XCTAssertEqual(groups([], "a"), [])
    }

    func testLigatureCoversTheTextUpToTheNextGroup() {
        let text = "office" as NSString
        let groups = Array(LoomGlyphGroups([0, 1, 4, 5], in: text))
        XCTAssertEqual(LoomGlyphGroup.ranges(of: groups, runEnd: 6, in: text),
                       [NSRange(location: 0, length: 1), NSRange(location: 1, length: 3), NSRange(location: 4, length: 1), NSRange(location: 5, length: 1)])
    }

    func testLastLigatureEndsWithItsRunInBothDirections() {
        let text = "xffi yy" as NSString
        XCTAssertEqual(LoomGlyphGroup.ranges(of: [LoomGlyphGroup(location: 0, glyphs: 0 ..< 1), LoomGlyphGroup(location: 1, glyphs: 1 ..< 2)], runEnd: 4, in: text),
                       [NSRange(location: 0, length: 1), NSRange(location: 1, length: 3)])
        XCTAssertEqual(LoomGlyphGroup.ranges(of: [LoomGlyphGroup(location: 1, glyphs: 0 ..< 1), LoomGlyphGroup(location: 0, glyphs: 1 ..< 2)], runEnd: 4, in: text),
                       [NSRange(location: 1, length: 3), NSRange(location: 0, length: 1)])
    }

    func testCharacterCutByItsRunKeepsAllItsText() {
        let text = "e\u{301}" as NSString
        XCTAssertEqual(LoomGlyphGroup.ranges(of: [LoomGlyphGroup(location: 0, glyphs: 0 ..< 1)], runEnd: 1, in: text), [NSRange(location: 0, length: 2)])
        XCTAssertEqual(LoomGlyphGroup.ranges(of: [LoomGlyphGroup(location: -1, glyphs: 0 ..< 3)], runEnd: 2, in: text), [NSRange(location: -1, length: 0)])
    }

    func testExtentCoversGlyphsInAnyOrder() {
        let positions = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 0), CGPoint(x: 12, y: 0)]
        let advances = [CGSize(width: 12, height: 0), CGSize(width: 5, height: 0), CGSize(width: 8, height: 0)]
        XCTAssertEqual(LoomLineExtent(of: 1 ..< 3, positions: positions, advances: advances), LoomLineExtent(minX: 12, maxX: 25))
        XCTAssertEqual(LoomLineExtent(of: 0 ..< 1, positions: positions, advances: advances), LoomLineExtent(minX: 0, maxX: 12))
    }
}
