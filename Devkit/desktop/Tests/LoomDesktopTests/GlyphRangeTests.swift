@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class GlyphRangeTests: XCTestCase {
    private func shot(_ body: String, scale: Double = 2) throws -> (picture: Data, texts: [Typesetter.Placed]) {
        let screen = try Screen(document: LoomCompiler.compile("ZStack(alignment: .topLeading) { \(body) }.font(size: 14).padding(20)"), title: "", size: CGSize(width: 320, height: 160), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["pieces.loom", "--scale", "\(scale)", "--shot", file.path])))
        var texts: [Typesetter.Placed] = []
        screen.change(0) { $0.root.forEachDescendant { if $0.kind == .text { texts.append(screen.type.placed($0)) } } }
        return (try Data(contentsOf: file), texts)
    }

    private func stacked(_ text: String, _ ranges: [Range<Int>], _ modifiers: String = "", line: UInt = #line) throws {
        let whole = try shot(text + modifiers)
        let block = try XCTUnwrap(whole.texts.first).block
        let body = ranges.map { "\(text).glyphRange(\($0.lowerBound), \($0.upperBound))\(modifiers)" }.joined(separator: "\n")
        let pieces = try shot(body)
        XCTAssertNotEqual(whole.picture, try shot("Text(\" \")").picture, line: line)
        XCTAssertEqual(pieces.picture, whole.picture, line: line)
        XCTAssertEqual(pieces.texts.count, ranges.count, line: line)
        let cached = try XCTUnwrap(pieces.texts.first).block
        for piece in pieces.texts {
            XCTAssertTrue(piece.block === cached, line: line)
            XCTAssertEqual(piece.block.size, block.size, line: line)
            XCTAssertEqual(piece.block.widths, block.widths, line: line)
            XCTAssertEqual(piece.block.baselines, block.baselines, line: line)
            XCTAssertEqual(piece.block.lines, block.lines, line: line)
            XCTAssertEqual(piece.block.truncated, block.truncated, line: line)
        }
    }

    func testStackedClustersMatchWholeTextAtEveryScale() throws {
        for value in ["AVATAR office fi", "مرحبا بالعالم", "AB שלום 12 مرحبا XY"] {
            let string = value as NSString
            var clusters: [NSRange] = [], next = 0
            while next < string.length {
                clusters.append(string.rangeOfComposedCharacterSequence(at: next))
                next = NSMaxRange(clusters[clusters.count - 1])
            }
            let body = clusters.map { "Text(\"\(value)\").glyphRange(\($0.location), \(NSMaxRange($0)))" }.joined(separator: "\n")
            for scale in [1, 1.25, 1.5, 2, 3] {
                XCTAssertEqual(try shot(body, scale: scale).picture, try shot("Text(\"\(value)\")", scale: scale).picture, "\(value) \(scale)")
            }
            let text = "Text(\"\(value)\")", underlined = text + ".underline().offset(x: 0.3)"
            XCTAssertEqual(try shot(body.replacingOccurrences(of: text, with: underlined), scale: 1.5).picture, try shot(underlined, scale: 1.5).picture, value)
        }
    }

    func testBoundsFallOnScalarsInsideOneCharacter() {
        let text = "A\n👩\u{200d}👧e\u{301}B"
        XCTAssertEqual(Typesetter.bytes(of: text, from: 1, to: 2), 1..<2)
        XCTAssertEqual(Typesetter.bytes(of: text, from: 2, to: 3), 2..<6)
        XCTAssertEqual(Typesetter.bytes(of: text, from: 3, to: 4), 6..<6)
        XCTAssertEqual(Typesetter.bytes(of: text, from: 4, to: 5), 6..<9)
        XCTAssertEqual(Typesetter.bytes(of: text, from: 5, to: 7), 9..<13)
        XCTAssertEqual(Typesetter.bytes(of: text, from: 7, to: 8), 13..<14)
        XCTAssertEqual(Typesetter.bytes(of: text, from: 8, to: 9), 14..<16)
        XCTAssertEqual(Typesetter.bytes(of: text, from: -1, to: 100), 0..<17)
    }

    func testEmptyAndReversedRangesDrawNothing() throws {
        let blank = try shot("Text(\" \")").picture
        let whole = try shot("Text(\"office\")")
        XCTAssertNotEqual(whole.picture, blank)
        for range in ["0, 0", "3, 3", "5, 2", "20, 30", "-1, 0"] {
            let empty = try shot("Text(\"office\").glyphRange(\(range))")
            XCTAssertEqual(empty.picture, blank, range)
            XCTAssertEqual(empty.texts.first?.block.size, whole.texts.first?.block.size, range)
        }
        XCTAssertEqual(try shot("Text(\"office\").glyphRange(0, 1048577)").picture, whole.picture)
        XCTAssertEqual(try shot("Text(\"office\").glyphRange(-1048577, 0)").picture, whole.picture)
    }

    func testSplitSurrogateAndCombiningCluster() throws {
        let text = "Text(\"A👋e\u{301}B\")"
        let blank = try shot("Text(\" \")").picture
        XCTAssertEqual(try shot(text + ".glyphRange(1, 2)").picture, try shot(text + ".glyphRange(1, 3)").picture)
        XCTAssertEqual(try shot(text + ".glyphRange(2, 3)").picture, blank)
        XCTAssertEqual(try shot(text + ".glyphRange(3, 4)").picture, try shot(text + ".glyphRange(3, 5)").picture)
        XCTAssertEqual(try shot(text + ".glyphRange(4, 5)").picture, blank)
        try stacked(text, [0..<1, 1..<2, 2..<3, 3..<4, 4..<5, 5..<6])
    }

    func testEllipsisHasNegativeIndex() throws {
        let text = "Text(\"A very long sentence that must be truncated\")"
        let modifiers = ".lineLimit(1).frame(width: 60)"
        let whole = try shot(text + modifiers)
        XCTAssertTrue(try XCTUnwrap(whole.texts.first).block.truncated)
        let token = try shot(text + ".glyphRange(-1, 0)" + modifiers)
        let letters = try shot(text + ".glyphRange(0, 100)" + modifiers)
        let blank = try shot("Text(\" \")").picture
        XCTAssertNotEqual(token.picture, blank)
        XCTAssertNotEqual(letters.picture, blank)
        XCTAssertNotEqual(token.picture, whole.picture)
        XCTAssertNotEqual(letters.picture, whole.picture)
        try stacked(text, [-1..<0, 0..<100], modifiers)
        XCTAssertEqual(try shot(text + ".glyphRange(-1, 100)" + modifiers).picture, whole.picture)
    }

    func testTwoLinesKeepTheirOriginsAndSize() throws {
        let text = "Text(\"AV office\\nمرحبا ABC\")"
        let whole = try shot(text)
        XCTAssertEqual(whole.texts.first?.block.lines, 2)
        try stacked(text, [0..<3, 3..<9, 9..<10, 10..<15, 15..<19])
        XCTAssertEqual(try shot(text + ".glyphRange(9, 10)").picture, try shot("Text(\" \")").picture)
        let second = try shot(text + ".glyphRange(10, 19)")
        XCTAssertNotEqual(second.picture, whole.picture)
        XCTAssertEqual(second.texts.first?.block.size, whole.texts.first?.block.size)
    }

    func testRightToLeftPiecesKeepTheUnderlineAndStrike() throws {
        let text = "Text(\"אבגדה\")"
        let plain = try shot(text).picture
        for bar in [".underline()", ".strikethrough()"] {
            let decorated = text + bar
            XCTAssertNotEqual(try shot(decorated).picture, plain)
            try stacked(decorated, [0..<2, 2..<5])
            XCTAssertNotEqual(try shot(decorated + ".glyphRange(0, 2)").picture, try shot(text + ".glyphRange(0, 2)").picture)
        }
    }

    func testMixedDirectionPieces() throws {
        let value = "ABC مرحبا 12 שלום XYZ"
        let text = "Text(\"\(value)\")"
        try stacked(text, (0..<value.utf16.count).map { $0..<$0 + 1 })
        let middle = try shot(text + ".glyphRange(5, 8)").picture
        XCTAssertNotEqual(middle, try shot(text).picture)
        XCTAssertNotEqual(middle, try shot("Text(\" \")").picture)
    }

    func testLinksAllowPiecesAndBackgroundsKeepTheWholeText() throws {
        let linked = "Text { Span(\"one \"); Span(\"two\").link(\"a\"); Span(\" three\") }"
        try stacked(linked, [0..<4, 4..<7, 7..<13])
        XCTAssertEqual(try shot(linked + ".glyphRange(0, 0)").picture, try shot("Text(\" \")").picture)
        let background = "Text { Span(\"accent\").background(.red) }"
        XCTAssertEqual(try shot(background + ".glyphRange(0, 0)").picture, try shot(background).picture)
        let quote = "Text(spans: [[\"text\": \"one\", \"quote\": [\"id\": \"q\", \"color\": \"#2481cc\"]]])"
        XCTAssertEqual(try shot(quote + ".glyphRange(0, 0)").picture, try shot(quote).picture)
    }

    func testWrappedPiecesKeepLineBreaks() throws {
        let text = "Text(\"A sentence with enough words to fill several lines\")"
        let modifiers = ".frame(width: 85)"
        let whole = try shot(text + modifiers)
        XCTAssertGreaterThan(try XCTUnwrap(whole.texts.first).block.lines, 1)
        try stacked(text, [0..<8, 8..<20, 20..<35, 35..<100], modifiers)
    }
}
