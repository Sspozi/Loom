import LoomCore
import XCTest
@testable import LoomUI

final class TextPieceLayoutTests: XCTestCase {
    private struct Run: LoomGlyphRun {
        var isRightToLeft = false
        var isToken = false
        var glyphs: [LoomRunGlyph]
    }

    private let word = Run(glyphs: [(0, 0, 8), (1, 8, 8), (1, 12, 0), (3, 16, 8), (4, 24, 8)].map { LoomRunGlyph(index: $0.0, x: $0.1, advance: $0.2) })
    private let arabic = Run(isRightToLeft: true, glyphs: [(3, 0, 10), (2, 10, 10), (2, 14, 0), (1, 20, 10), (0, 30, 10)].map { LoomRunGlyph(index: $0.0, x: $0.1, advance: $0.2) })

    func testARangeNeedsTwoBoundsWithinTheLimit() {
        XCTAssertEqual(TextPieceRange(.list([.int(2), .int(5)])), TextPieceRange(from: 2, to: 5))
        XCTAssertNotNil(TextPieceRange(.list([.int(0), .int(TextPieceRange.limit)])))
        for value: Value in [.null, .int(1), .list([.int(1)]), .list([.int(0), .int(TextPieceRange.limit + 1)])] {
            XCTAssertNil(TextPieceRange(value))
        }
    }

    func testARangeIgnoresTheSmallestInteger() {
        XCTAssertNil(TextPieceRange(.list([.int(.min), .int(3)])))
        XCTAssertNil(TextPieceRange(.list([.int(0), .int(.min)])))
        XCTAssertNil(TextPieceRange(.list([.int(-TextPieceRange.limit - 1), .int(3)])))
        XCTAssertEqual(TextPieceRange(.list([.int(-TextPieceRange.limit), .int(3)])), TextPieceRange(from: -TextPieceRange.limit, to: 3))
    }

    func testAPieceTakesNeighbouringGlyphsTogether() {
        XCTAssertEqual(TextPieceRange(from: 1, to: 4).parts(of: word), [1 ..< 4])
        XCTAssertEqual(TextPieceRange(from: 2, to: 3).parts(of: word), [])
        let reordered = Run(glyphs: [0, 5, 1, 2].enumerated().map { LoomRunGlyph(index: $1, x: CGFloat($0) * 8, advance: 8) })
        XCTAssertEqual(TextPieceRange(from: 0, to: 3).parts(of: reordered), [0 ..< 1, 2 ..< 4])
        XCTAssertEqual(TextPieceRange(from: 0, to: 9).parts(of: Run(glyphs: [])), [])
    }

    func testATokenBelongsToThePieceBeforeTheText() {
        var token = word
        token.isToken = true
        XCTAssertEqual(TextPieceRange(from: -1, to: 0).parts(of: token), [0 ..< 5])
        XCTAssertEqual(TextPieceRange(from: 0, to: 9).parts(of: token), [])
    }

    func testSlabsMeetAtGlyphEdgesAndTheOuterOnesStayOpen() {
        let edge = TextPieceSlab.edge
        XCTAssertEqual(TextPieceRange(from: 0, to: 1).slabs(of: arabic), [TextPieceSlab(minX: 30, maxX: edge)])
        XCTAssertEqual(TextPieceRange(from: 2, to: 3).slabs(of: arabic), [TextPieceSlab(minX: 10, maxX: 20)])
        XCTAssertEqual(TextPieceRange(from: 1, to: 3).slabs(of: arabic), [TextPieceSlab(minX: 10, maxX: 30)])
        XCTAssertEqual(TextPieceRange(from: 0, to: 4).slabs(of: arabic), [.whole])
        XCTAssertEqual(TextPieceRange(from: 7, to: 9).slabs(of: arabic), [])
    }
}
