@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class SpanBackgroundTests: XCTestCase {
    private func open(_ body: String) throws -> Screen {
        try Screen(document: LoomCompiler.compile("ZStack(alignment: .topLeading) { \(body) }.font(size: 14).padding(20)"), title: "", size: CGSize(width: 320, height: 160), state: [:])
    }

    private func shot(_ body: String) throws -> (picture: Data, texts: [Typesetter.Placed]) {
        let screen = try open(body)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["spans.loom", "--scale", "2", "--shot", file.path])))
        var texts: [Typesetter.Placed] = []
        screen.change(0) { $0.root.forEachDescendant { if $0.kind == .text { texts.append(screen.type.placed($0)) } } }
        return (try Data(contentsOf: file), texts)
    }

    private func assertPicture(_ spans: String, _ plain: String, _ modifiers: String = "", _ line: UInt = #line, boxes: (TextBlock) -> [(CGRect, radius: Double)]) throws {
        let bare = try shot(plain + modifiers)
        let block = try XCTUnwrap(bare.texts.first).block
        let shapes = boxes(block).map { box, radius in
            "Rectangle().fill(.red).cornerRadius(\(radius)).frame(width: \(Double(box.width)), height: \(Double(box.height))).offset(x: \(Double(box.minX)), y: \(Double(box.minY)))"
        }
        let expected = try shot(shapes.joined(separator: "\n") + "\n" + plain + modifiers).picture
        XCTAssertNotEqual(expected, bare.picture, line: line)
        XCTAssertEqual(try shot(spans + modifiers).picture, expected, line: line)
    }

    func testBackgroundsAreDrawnWhereLoomUIDrawsThem() throws {
        try assertPicture("Text { Span(\"accent\").background(.red) }", "Text(\"accent\")") { block in
            [(CGRect(x: 0, y: block.baselines[0] - block.ascent - 1, width: block.widths[0] + 4, height: block.ascent + block.descent + 2), 4)]
        }
        try assertPicture("Text { Span(\"accent\").badge(.red) }", "Text(\"accent\")") { block in
            let height = block.ascent + block.descent + 2
            return [(CGRect(x: 0, y: block.baselines[0] - (block.ascent - block.descent) / 2 - height / 2, width: block.widths[0] + 3, height: height), height / 2)]
        }
        for modifiers in ["", ".lineLimit(1).frame(width: 60)"] {
            try assertPicture("Text { Span(\"Hiking club\").pill(.red) }", "Text(\"Hiking club\")", modifiers) { block in
                let glyphs = (block.ascent + block.descent).rounded(.down), width = block.widths[0].rounded(.up) + 20
                let top = block.baselines[0] - (glyphs - (glyphs * 0.12).rounded(.down) * 2) - 2
                return [(CGRect(x: (block.widths[0] - width) / 2, y: top, width: width, height: glyphs + 5), (glyphs + 5) / 2)]
            }
        }
        try assertPicture("Text(spans: [[\"text\": \"One line\", \"background\": \"red\", \"block\": true]])", "Text(\"One line\")") { block in
            let height = (block.ascent + block.descent).rounded(.down) + 5
            return [(CGRect(x: -5, y: block.baselines[0] - block.ascent.rounded(.down) - 1, width: block.widths[0] + 10, height: height), height / 2)]
        }
    }

    private func laidOut(_ body: String) throws -> (screen: Screen, label: Element, placed: Typesetter.Placed) {
        _ = try shot("Text(\"a\")")
        let screen = try open(body)
        screen.frame(CGSize(width: 320, height: 160), scale: 1, time: 0)
        var label: Element?
        screen.change(0) { $0.root.forEachDescendant { if $0.kind == .text { label = $0 } } }
        let element = try XCTUnwrap(label)
        return (screen, element, screen.type.placed(element))
    }

    func testPaddingMovesTheTextWithItsLinksAndSelection() throws {
        func spans(_ background: String) -> String { "Text { Span(\"one \"); Span(\"two\")\(background).link(\"a\"); Span(\" three\") }" }
        let bare = try laidOut(spans("")), plain = bare.placed.block, link = try XCTUnwrap(bare.screen.type.links(bare.label).first).frame
        for (background, padding) in [(".background(.red)", 4.0), (".background(.red, padding: 10)", 10), (".background(.red, padding: 0)", 0), (".badge(.red)", 0), (".pill(.red)", 0)] {
            let padded = try laidOut(spans(background)), block = padded.placed.block
            XCTAssertEqual(block.widths[0], plain.widths[0] + padding * 2, accuracy: 0.01, background)
            XCTAssertEqual(block.size.width, plain.size.width + padding * 2, accuracy: 1, background)
            let moved = try XCTUnwrap(padded.screen.type.links(padded.label).first).frame
            XCTAssertEqual(moved.minX, link.minX + padding, accuracy: 0.01, background)
            XCTAssertEqual(moved.maxX, link.maxX + padding * 2, accuracy: 0.01, background)
            for byte in 0...block.end(0) { XCTAssertEqual(block.byte(0, block.x(0, byte)), byte, background) }
        }
    }

    func testAWrappedBackgroundHasOneBoxOnEachLine() throws {
        let block = try laidOut("Text { Span(\"See \"); Span(\"this background runs over several lines\").background(.red); Span(\", then text\") }.frame(width: 110)").placed
        let boxes = block.backgrounds.compactMap { if case let .rounded(rect, _) = $0.figure { rect } else { nil } }
        XCTAssertGreaterThan(boxes.count, 2)
        XCTAssertEqual(boxes.count, block.backgrounds.count)
        for line in 0..<block.block.lines { XCTAssertLessThanOrEqual(block.block.widths[line], 110.5) }
        for (line, box) in boxes.enumerated() {
            XCTAssertEqual(box.midY, CGFloat(block.block.baselines[line] - (block.block.ascent - block.block.descent) / 2), accuracy: 0.01)
            XCTAssertEqual(box.minX, line == 0 ? CGFloat(block.block.x(0, 4)) - 4 : 0, accuracy: 0.01)
        }
    }

    func testNeighbouringBlockLinesShareOneShape() throws {
        let lines = ["General\\n", "A much longer second line\\n", "A much longer second one"].map { "[\"text\": \"\($0)\", \"background\": \"red\", \"block\": true]" }
        let made = try laidOut("Text(spans: [\(lines.joined(separator: ", "))])").placed.backgrounds
        guard made.count == 1, case let .block(rects) = made[0].figure else { return XCTFail("\(made)") }
        XCTAssertEqual(rects.count, 3)
        for (above, below) in zip(rects, rects.dropFirst()) { XCTAssertGreaterThanOrEqual(above.maxY, below.minY) }
        XCTAssertLessThan(rects[0].width, rects[1].width)
        XCTAssertEqual(rects[1].width, rects[2].width)
    }

    func testABackgroundCoversItsRightToLeftWords() throws {
        let words = try laidOut("Text(\"עולם טוב\")").placed.block.widths[0], last = try laidOut("Text(\" לכולם\")").placed.block.widths[0]
        let made = try laidOut("Text { Span(\"שלום \"); Span(\"עולם טוב\").background(.red); Span(\" לכולם\") }").placed.backgrounds
        guard made.count == 1, case let .rounded(rect, _) = made[0].figure else { return XCTFail("\(made)") }
        XCTAssertEqual(rect.minX, CGFloat(last), accuracy: 0.5)
        XCTAssertEqual(rect.width, CGFloat(words) + 8, accuracy: 0.5)
    }

    func testABackgroundInsideAQuoteStaysUnderItsLetters() throws {
        func span(_ text: String, _ background: String = "") -> String { "[\"text\": \"\(text)\", \"quote\": [\"id\": \"q\", \"header\": \"Swift\"]\(background)]" }
        for (shape, before, after) in [("", 4.0, 0.0), (", \"badge\": true", 0, 3)] {
            let background = ", \"background\": \"red\"" + shape
            for align in ["start", "center", "end"] {
                let spans = ["[\"text\": \"before\\n\"]", span("one "), span("two", background), span("\\n"), span("three", background)].joined(separator: ", ")
                let placed = try laidOut("Text(spans: [\(spans)]).textAlign(\"\(align)\").fillWidth()").placed, name = align + shape
                let quote = try XCTUnwrap(placed.block.quotes.first).frame.offsetBy(dx: placed.corner.x, dy: placed.corner.y)
                let boxes = placed.backgrounds.compactMap { if case let .rounded(rect, _) = $0.figure { rect.offsetBy(dx: placed.origin.x, dy: placed.origin.y) } else { nil } }
                let letters = placed.rects(11..<14) + placed.rects(15..<20)
                XCTAssertEqual(boxes.count, 2, name)
                XCTAssertEqual(letters.count, 2, name)
                for (box, letters) in zip(boxes, letters) {
                    XCTAssertEqual(Double(box.minX), Double(letters.minX) - before, accuracy: 0.01, name)
                    XCTAssertEqual(Double(box.maxX), Double(letters.maxX) + after, accuracy: 0.01, name)
                    XCTAssertEqual(box.minY, letters.minY - 1, accuracy: 0.01, name)
                    XCTAssertEqual(box.maxY, letters.maxY + 1, accuracy: 0.01, name)
                    XCTAssertTrue(quote.contains(box), "\(name) \(box) \(quote)")
                }
                XCTAssertEqual(Double(try XCTUnwrap(boxes.last).minX), Double(quote.minX) + 8 - before, accuracy: 0.01, name)
            }
        }
    }

    func testABackgroundCoversANumberInARightToLeftLine() throws {
        let number = try laidOut("Text(\"12\")").placed.block.widths[0], last = try laidOut("Text(\" דהו\")").placed.block.widths[0]
        let made = try laidOut("Text { Span(\"אבג \"); Span(\"12\").background(.red); Span(\" דהו\") }").placed.backgrounds
        guard made.count == 1, case let .rounded(rect, _) = made[0].figure else { return XCTFail("\(made)") }
        XCTAssertEqual(rect.minX, CGFloat(last), accuracy: 0.5)
        XCTAssertEqual(rect.width, CGFloat(number) + 8, accuracy: 0.5)
    }
}
