import Foundation
@testable import LoomUI
import XCTest

final class FindGlyphsTests: XCTestCase {
    private func ends(_ indices: [Int], in run: Range<Int>) -> [Int?] {
        let clusters = LoomGlyphClusters(indices, in: run)
        return indices.indices.map(clusters.end(ofGlyph:))
    }

    private func glyph(_ text: String, without ranges: [NSRange] = [], from start: Int, to end: Int?, x: CGFloat = 0, advance: CGFloat = 10, ascent: CGFloat = 8) -> LoomFindGlyph? {
        LoomFindGlyphSource(text as NSString, without: ranges)
            .glyph(from: start, to: end, ink: .init(position: CGPoint(x: x, y: 1), advance: advance, ascent: ascent, descent: 2), origin: CGPoint(x: 100, y: 50), line: 3)
    }

    func testAGlyphEndsWhereTheNextClusterStarts() {
        XCTAssertEqual(ends([4, 5, 7], in: 4..<9), [5, 7, 9])
        XCTAssertEqual(ends([7, 5, 4], in: 4..<9), [9, 7, 5])
        XCTAssertEqual(ends([4, 4, 6], in: 4..<9), [6, 6, 9])
        XCTAssertEqual(ends([], in: 0..<0), [])
    }

    func testTheRectStandsOnTheBaseline() {
        XCTAssertEqual(glyph("abc", from: 1, to: 2, x: 20)?.rect, CGRect(x: 120, y: 41, width: 10, height: 10))
        XCTAssertEqual(glyph("abc", from: 1, to: 2, x: 20, advance: -10)?.rect, CGRect(x: 110, y: 41, width: 10, height: 10))
        XCTAssertEqual(glyph("abc", from: 1, to: 3)?.range, NSRange(location: 1, length: 2))
        XCTAssertEqual(glyph("abc", from: 1, to: 3)?.line, 3)
    }

    func testGlyphsOutsideTheTextOrWithoutInkAreSkipped() {
        for (start, end) in [(-1, 1), (1, 1), (2, 1), (2, 4)] { XCTAssertNil(glyph("abc", from: start, to: end), "\(start)..<\(end)") }
        XCTAssertNil(glyph("abc", from: 0, to: nil))
        XCTAssertNil(glyph("abc", from: 0, to: 1, ascent: -2))
        XCTAssertNil(glyph("abc", from: 0, to: 1, x: .infinity))
    }

    func testHiddenRangesAndPicturesAreNotFound() {
        let spoiler = [NSRange(location: 2, length: 2), NSRange(location: 90, length: 5)]
        XCTAssertNotNil(glyph("abcdef", without: spoiler, from: 0, to: 2))
        XCTAssertNil(glyph("abcdef", without: spoiler, from: 1, to: 3))
        XCTAssertNil(glyph("abcdef", without: spoiler, from: 3, to: 4))
        XCTAssertNotNil(glyph("abcdef", without: spoiler, from: 4, to: 5))
        XCTAssertNil(glyph("a\u{fffc}b", from: 1, to: 2))
        XCTAssertNil(glyph("a\u{fffc}b", from: 0, to: 2))
        XCTAssertNotNil(glyph("a\u{fffc}b", from: 2, to: 3))
    }
}
