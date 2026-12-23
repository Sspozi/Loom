import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TextQuoteTests: XCTestCase {
    private func box(_ spans: String, limit: Int = 0, width: Int = 240) throws -> TextBox {
        let line = limit > 0 ? ".lineLimit(\(limit))" : ""
        let view = LoomView(document: try LoomCompiler.compile("ZStack { Text(spans: \(spans)).font(size: 13)\(line).frame(maxWidth: \(width)).id(\"t\") }"), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.trust = .app
        view.updateNow()
        return try XCTUnwrap(view.element(id: "t")?.textLayout as? TextBox)
    }

    private let quote = "[\"id\": \"q\", \"color\": \"accent\"]"

    func testQuotedLinesAreIndentedAndBrokenNarrowerInsideOneBlock() throws {
        let long = "A quoted paragraph that is long enough to wrap onto a few lines inside the block"
        let quoted = try box("[[\"text\": \"Before\\n\"], [\"text\": \"\(long)\", \"quote\": \(quote)], [\"text\": \"\\nAfter\"]]")
        let plain = try box("[[\"text\": \"Before\\n\(long)\\nAfter\"]]")
        XCTAssertGreaterThan(quoted.lines.count, plain.lines.count - 1)
        XCTAssertEqual(quoted.origins.first?.x, 0)
        XCTAssertEqual(quoted.origins.last?.x, 0)
        let inner = quoted.origins.dropFirst().dropLast()
        XCTAssertFalse(inner.isEmpty)
        XCTAssertTrue(inner.allSatisfy { $0.x == 8 }, "quote lines start after the 2 x 4 pt space")
        for (line, o) in zip(quoted.lines, quoted.origins) where o.x == 8 {
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            XCTAssertLessThanOrEqual(w, 240 - 28, "quote lines break 28 pt narrower")
        }
        XCTAssertEqual(quoted.quotes.count, 1, "the line rects merge into one block")
        let block = try XCTUnwrap(quoted.quotes.first).frame
        XCTAssertEqual(block.minX, 0)
        XCTAssertLessThan(block.minY, inner.first!.y)
        XCTAssertGreaterThan(block.maxY, inner.last!.y)
        XCTAssertLessThan(block.maxY, quoted.origins.last!.y - quoted.lineHeight / 2)
        let spacing = floor(quoted.lineHeight * 0.12)
        XCTAssertEqual(quoted.size.height, CGFloat(quoted.lines.count) * (quoted.lineHeight + spacing) + 4 + spacing + 6, "space + spacing before the block, 1.5 x space after")
    }

    func testOneLineLimitIndentsWithoutABlock() throws {
        let b = try box("[[\"text\": \"A quote truncated to one line in the reply panel, which is long\", \"quote\": \(quote)]]", limit: 1)
        XCTAssertEqual(b.lines.count, 1)
        XCTAssertEqual(b.origins.first?.x, 8)
        XCTAssertTrue(b.quotes.isEmpty, "TextViewLayout's last allowed line adds no block")
        XCTAssertTrue(b.truncated)
        let spacing = floor(b.lineHeight * 0.12)
        XCTAssertEqual(b.size.height, 4 + spacing + b.lineHeight + spacing)
    }

    func testATruncatedQuoteStaysInsideTheWidth() throws {
        let b = try box("[[\"text\": \"A quote truncated to two lines in the reply panel, which is much longer than both of the lines\", \"quote\": \(quote)]]", limit: 2)
        XCTAssertEqual(b.lines.count, 2)
        XCTAssertTrue(b.truncated)
        XCTAssertLessThanOrEqual(b.size.width, 240)
        let last = try XCTUnwrap(b.lines.last)
        XCTAssertLessThanOrEqual(CGFloat(CTLineGetTypographicBounds(last, nil, nil, nil)), 240 - 28, "the last line breaks 28 pt narrower too")
    }

    func testTwoColourBarAndIconResolveFromTheSpan() throws {
        let b = try box("[[\"text\": \"Quoted\", \"quote\": [\"id\": \"q\", \"color\": \"accent\", \"secondary\": \"#ff9500\", \"icon\": \"missing\"]]]")
        let q = try XCTUnwrap(b.quotes.first)
        XCTAssertNotNil(q.secondary)
        XCTAssertNil(q.tertiary)
        XCTAssertNil(q.icon)
        XCTAssertEqual(q.frame.width, b.size.width)
        XCTAssertFalse(b.recolorable, "a theme switch reshapes quoted text")
    }

    func testCodeBlockHeaderReservesItsBarWidensTheBlockAndTapsItsLink() throws {
        let code = "[\"id\": \"c\", \"color\": \"accent\", \"tertiary\": \"#000000\", \"code\": true, \"header\": \"swift\", \"link\": \"copy:0\"]"
        let plainCode = "[\"id\": \"c\", \"color\": \"accent\", \"tertiary\": \"#000000\", \"code\": true]"
        let headed = try box("[[\"text\": \"let x = 1\", \"mono\": true, \"quote\": \(code)]]")
        let bare = try box("[[\"text\": \"let x = 1\", \"mono\": true, \"quote\": \(plainCode)]]")
        XCTAssertEqual(headed.size.height, bare.size.height + TextQuoteMetrics.headerSpace, "the header adds 20 pt above the first line")
        XCTAssertEqual(headed.origins.first?.y, (bare.origins.first?.y ?? 0) + TextQuoteMetrics.headerSpace)
        let q = try XCTUnwrap(headed.quotes.first)
        XCTAssertTrue(q.code)
        XCTAssertNotNil(q.header)
        XCTAssertNotNil(q.tertiary)
        let bar = try XCTUnwrap(q.headerFrame)
        XCTAssertEqual(bar.minY, q.frame.minY)
        XCTAssertEqual(bar.height, TextSystem.quoteHeaderBar)
        XCTAssertEqual(q.frame.height, try XCTUnwrap(bare.quotes.first).frame.height + TextQuoteMetrics.headerSpace)
        XCTAssertEqual(headed.link(at: CGPoint(x: bar.midX, y: bar.midY)), "copy:0")
        XCTAssertNil(headed.link(at: CGPoint(x: bar.midX, y: bar.maxY + 6)))
        XCTAssertNil(try XCTUnwrap(bare.quotes.first).headerFrame)

        let narrow = try box("[[\"text\": \"x\", \"mono\": true, \"quote\": [\"id\": \"c\", \"color\": \"accent\", \"code\": true, \"header\": \"a long language title\"]]]")
        let title = try XCTUnwrap(narrow.quotes.first?.header)
        let titleWidth = ceil(CGFloat(CTLineGetTypographicBounds(title, nil, nil, nil)))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(narrow.quotes.first).frame.width, titleWidth + 28, "a block is at least as wide as its header title")

        let parsed = LoomQuote.parse(.record(["id": "c", "color": "accent", "code": true, "header": "swift", "link": "copy:0"]))
        XCTAssertEqual(parsed?.code, true)
        XCTAssertEqual(parsed?.header, "swift")
        XCTAssertEqual(parsed?.link, "copy:0")
        let rich = LoomSpans.parse(.list([.record(["text": "x", "quote": .record(["id": "c", "color": "accent", "code": true, "header": "swift", "link": "copy:0"])])]))
        XCTAssertEqual(LoomSpans.parse(LoomParsedSpans(rich).asValueList()), rich)
    }

    func testCollapsibleQuoteSurvivesTheValueListRoundTrip() {
        let rich = LoomSpans.parse(.list([.record(["text": "x", "quote": .record(["id": "q", "color": "accent", "collapsible": true])])]))
        XCTAssertEqual(rich.runs.first?.quote?.collapsible, true)
        XCTAssertEqual(LoomSpans.parse(LoomParsedSpans(rich).asValueList()), rich)
    }

    func testConsecutiveCodeBlocksKeepIndependentHeadersAndCopyTargets() throws {
        let spans = #"""
        [["text": "let x = 42", "quote": ["id": "1", "code": true, "header": "Swift", "link": "first"]],
         ["text": "\n"],
         ["text": "print(x)", "quote": ["id": "2", "code": true, "header": "Python", "link": "second"]]]
        """#
        let blocks = try box(spans)
        XCTAssertEqual(blocks.quotes.map(\.headerText), ["Swift", "Python"])
        let first = try XCTUnwrap(blocks.quotes.first)
        let second = try XCTUnwrap(blocks.quotes.last)
        XCTAssertLessThanOrEqual(first.frame.maxY, second.frame.minY)
        for (block, link) in zip(blocks.quotes, ["first", "second"]) {
            let bar = try XCTUnwrap(block.headerFrame)
            XCTAssertEqual(blocks.link(at: CGPoint(x: bar.midX, y: bar.midY)), link)
        }
        let preview = try box(spans, limit: 1)
        XCTAssertTrue(preview.quotes.isEmpty)
        XCTAssertEqual(preview.size.height, try box(#"[["text": "let x = 42", "quote": ["id": "1"]]]"#, limit: 1).size.height)
    }

    func testCodeBlockHeaderDrawsItsBarTitleAndFill() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        ZStack(alignment: .topLeading) {
            Text(spans: [["text": "let x = 1", "mono": true, "quote": ["id": "c", "color": "#2481cc", "tertiary": "#2481cc", "code": true, "header": "swift"]]]).font(size: 13).id("t")
        }.background("#ffffff")
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        view.trust = .app
        view.updateNow()
        let box = try XCTUnwrap(view.element(id: "t")?.textLayout as? TextBox)
        let q = try XCTUnwrap(box.quotes.first)
        let bar = try XCTUnwrap(q.headerFrame)
        let width = Int(ceil(box.size.width)), height = Int(ceil(box.size.height))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        box.drawQuotes(in: ctx)
        let image = try XCTUnwrap(ctx.makeImage())
        let rep = NSBitmapImageRep(cgImage: image)
        func blue(_ x: CGFloat, _ y: CGFloat) -> CGFloat { rep.colorAt(x: Int(x), y: Int(y))?.blueComponent ?? 0 }
        func red(_ x: CGFloat, _ y: CGFloat) -> CGFloat { rep.colorAt(x: Int(x), y: Int(y))?.redComponent ?? 1 }
        let barRed = red(bar.maxX - 4, bar.maxY - 3)
        let bodyRed = red(bar.maxX - 4, q.frame.maxY - 3)
        XCTAssertLessThan(barRed, bodyRed, "the header bar draws over the block fill")
        XCTAssertLessThan(bodyRed, 0.95, "the code fill is drawn")
        XCTAssertGreaterThan(blue(bar.maxX - 4, bar.maxY - 3), 0.5)
    }

    func testSpansWithoutQuotesKeepTheirLayout() throws {
        let a = try box("[[\"text\": \"Plain \"], [\"text\": \"text\", \"weight\": \"bold\"]]")
        XCTAssertTrue(a.quotes.isEmpty)
        XCTAssertEqual(a.origins.first?.x, 0)
        XCTAssertEqual(LoomSpans.parse(.list([.record(["text": .string("x"), "quote": .record(["id": .string("1"), "space": .int(6)])])])).quotes.first?.quote.space, 6)
    }
}
