@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class QuoteTests: XCTestCase {
    private let code = "[\"text\": \"site\", \"quote\": [\"id\": \"c\", \"code\": true, \"header\": \"Swift\", \"link\": \"copy\"]]"

    private func run(_ source: String, _ steps: [String] = [], drawn: @escaping (Screen) -> Void = { _ in }) throws -> (screen: Screen, pictures: [String: CGRect], events: [String]) {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 200, height: 200), state: [:])
        var pictures: [String: CGRect] = [:], events: [String] = []
        screen.draw { [unowned screen] name, _, rect in
            pictures[name] = rect
            drawn(screen)
            return true
        }
        screen.emitted = { events.append(([$0] + $1.map(\.text)).joined(separator: " ")); return true }
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: shot) }
        XCTAssertTrue(try Desktop.run(screen, Options(["quote.loom"] + steps + ["--shot", shot.path])))
        return (screen, pictures, events)
    }

    private func text(_ spans: String, _ modifiers: String = "") -> String {
        "VStack { Text(spans: [\(spans)]).font(size: 13)\(modifiers).fillWidth() }.onLink { emit(\"open\", url) }"
    }

    private func span(_ text: String, quote id: String? = nil) -> String {
        "[\"text\": \"\(text)\"" + (id.map { ", \"quote\": [\"id\": \"\($0)\"]" } ?? "") + "]"
    }

    private func layout(_ spans: String, _ modifiers: String = "", read: @escaping (TextBlock) -> Void = { _ in }) throws -> TextBlock {
        var block: TextBlock?
        _ = try run("ZStack { Text(spans: [\(spans)]).font(size: 13)\(modifiers).fillWidth() Image(\"probe\").frame(width: 1, height: 1) }") { screen in
            block = screen.hit(CGPoint(x: 100, y: 100)) { $0.kind == .text }.map { screen.type.block($0.element, width: $0.element.frame.width) }
            block.map(read)
        }
        return try XCTUnwrap(block)
    }

    private func boxes(_ block: TextBlock) -> [CGRect] { block.quotes.map(\.frame) }

    func testAQuoteMovesItsLinesInAndTakesRoomAroundThem() throws {
        func rows(_ quote: String) throws -> [CGPoint] {
            let pictures = try run(text("""
            ["image": "a", "text": "*"], ["text": "\\n"], ["image": "b", "text": "*"\(quote)], ["text": "\\n"\(quote)], ["image": "c", "text": "*"\(quote)], ["text": "\\n"], ["image": "d", "text": "*"]
            """)).pictures
            let rects = try ["a", "b", "c", "d"].map { try XCTUnwrap(pictures[$0]) }
            return rects.map { CGPoint(x: $0.minX, y: $0.minY - rects[0].minY) }
        }
        let plain = try rows(""), narrow = try rows(", \"quote\": [\"id\": \"q\", \"space\": 4]"), wide = try rows(", \"quote\": [\"id\": \"q\", \"space\": 10]")
        XCTAssertEqual(plain.map(\.x), [0, 0, 0, 0])
        XCTAssertEqual(narrow.map(\.x), [0, 8, 8, 0])
        XCTAssertEqual(wide.map(\.x), [0, 20, 20, 0])
        XCTAssertEqual(narrow[2].y - narrow[1].y, plain[2].y - plain[1].y)
        XCTAssertEqual(narrow[3].y - narrow[2].y, plain[3].y - plain[2].y + 6)
        XCTAssertEqual(zip(wide, narrow).map { $0.y - $1.y }, [0, 6, 6, 15])
    }

    func testOneBoxHoldsEveryWrappedLineOfAQuote() throws {
        let words = String(repeating: "ab ", count: 60)
        var rects: [CGRect] = [], before: [CGRect] = []
        let plain = try layout(span(words)), quoted = try layout(span("before\\n") + ", " + span(words, quote: "q") + ", " + span("\\nafter")) { block in
            rects = block.rects(7, 7 + words.utf8.count) { CGPoint(x: block.lead($0, width: 200, align: .start), y: 0) }
            before = block.rects(0, 6)
        }
        let box = try XCTUnwrap(boxes(quoted).first)
        XCTAssertEqual(boxes(quoted).count, 1)
        XCTAssertTrue(plain.widths.contains { $0 > 172 })
        XCTAssertLessThanOrEqual(box.maxX, 200)
        XCTAssertTrue(quoted.widths.allSatisfy { $0 + 28 <= Double(box.width) })
        XCTAssertEqual(rects.count, quoted.lines - 2)
        XCTAssertTrue(rects.allSatisfy(box.contains))
        XCTAssertEqual(before.count, 1)
        XCTAssertFalse(before.contains(where: box.intersects))
    }

    func testEveryQuoteKeepsItsOwnBoxOfTheSameWidth() throws {
        var starts: [Int] = []
        let block = try layout([span("one", quote: "a"), span("\\n"), span("a longer line", quote: "b"), span("\\n\\nplain\\n"), span("three\\n\\n", quote: "c")].joined(separator: ", ")) { block in
            starts = (0..<block.lines).map { block.start($0) }
        }
        XCTAssertEqual(block.lines, 6)
        XCTAssertEqual(boxes(block).count, 3)
        XCTAssertEqual(Set(boxes(block).map(\.width)).count, 1)
        XCTAssertEqual((0..<block.lines).map { block.lead($0, width: 200, align: .start) }, [8, 8, 0, 0, 8, 8])
        XCTAssertEqual(starts, [0, 4, 18, 19, 25, 31])
    }

    func testTheLastAllowedLineHasNoBox() throws {
        let spans = [span("before\\n"), span("one\\ntwo\\nthree", quote: "q"), span("\\nafter")].joined(separator: ", ")
        let whole = try layout(spans)
        XCTAssertEqual([whole.lines, boxes(whole).count], [5, 1])
        XCTAssertFalse(whole.truncated)
        for (limit, count) in [(1, 0), (2, 0), (3, 1), (4, 1)] {
            let block = try layout(spans, ".lineLimit(\(limit))")
            XCTAssertEqual([block.lines, boxes(block).count], [limit, count], "limit \(limit)")
            XCTAssertTrue(block.truncated, "limit \(limit)")
        }
        let last = try layout(spans, ".lineLimit(2)")
        XCTAssertGreaterThan(last.widths[1], whole.widths[1])
        XCTAssertEqual([Align.start, .end].map { last.lead(1, width: 200, align: $0) }, [8, 200 - last.widths[1]])
    }

    func testAPointBelongsToTheNearestLine() throws {
        let block = try layout([span("before\\n"), span("one\\ntwo", quote: "q"), span("\\nafter")].joined(separator: ", "))
        let gaps = zip(block.baselines, block.baselines.dropFirst()).map { $1 - $0 }
        XCTAssertGreaterThan(gaps[0], gaps[1])
        XCTAssertGreaterThan(gaps[2], gaps[1])
        XCTAssertEqual(block.baselines.map { block.line(at: $0 - block.ascent / 2) }, [0, 1, 2, 3])
        XCTAssertEqual([-10, block.size.height + 10].map { block.line(at: $0) }, [0, 3])
        let plain = try layout(span("one\\ntwo\\nthree"))
        XCTAssertEqual([0, 1, 2].map { plain.line(at: $0 * plain.height) }, [0, 1, 2])
        XCTAssertEqual([1, 2, 3].map { plain.line(at: $0 * plain.height - 0.01) }, [0, 1, 2])
    }

    func testAMeasuredQuoteMatchesTheLaidOutOne() throws {
        let pictures = try run("""
        import text
        let spans = [\(code), \(span("\\nafter"))]
        VStack {
            Text(spans: spans).font(size: 13)
            Image("probe").frame(width: text.measure(spans, ["size": 13], 200)[0], height: text.measure(spans, ["size": 13], 200)[1])
        }
        """).pictures
        let measured = try XCTUnwrap(pictures["probe"]?.size), plain = try layout(span("site\\nafter")).size
        XCTAssertEqual(measured, try layout(code + ", " + span("\\nafter")).size)
        XCTAssertGreaterThan(measured.width, plain.width)
        XCTAssertGreaterThan(measured.height, plain.height + TextQuoteMetrics.headerSpace)
    }

    func testATallLineIsHitWhereItsLettersAre() throws {
        let block = try layout([span("one\\ntwo\\n"), span("three\\nfour", quote: "q")].joined(separator: ", "), ".lineHeight(points: 80)")
        XCTAssertEqual(block.baselines.map { block.line(at: $0 - block.ascent) }, [0, 1, 2, 3])
        XCTAssertEqual(block.baselines.map { block.line(at: $0 + block.descent) }, [0, 1, 2, 3])
    }

    func testAQuoteWithoutRoomForALineIsLaidOutAgainInAWiderPlace() throws {
        var kept: [Bool?] = [], lines: [Int?] = []
        _ = try run("ZStack { Text(spans: [\(span("word", quote: "q"))]).font(size: 13).fillWidth() Image(\"probe\").frame(width: 1, height: 1) }") { screen in
            guard kept.isEmpty, let text = screen.hit(CGPoint(x: 100, y: 100), { $0.kind == .text })?.element else { return }
            for width in [20, 200] as [CGFloat] {
                _ = screen.type.measureText(text, maxWidth: width)
                lines.append((text.textLayout as? TextBlock)?.lines)
                kept.append(screen.type.textBrokeLines(text))
            }
        }
        XCTAssertEqual(lines, [0, 1])
        XCTAssertEqual(kept, [nil, false])
    }

    func testALinkInAQuoteOpensWhereItIsDrawn() throws {
        let source = text("[\"text\": \"site\", \"link\": \"home\", \"quote\": [\"id\": \"q\"]]")
        XCTAssertEqual(try run(source, ["--click", "5,100"]).events, [])
        XCTAssertEqual(try run(source, ["--click", "12,100"]).events, ["open home"])
    }

    func testTheHeaderOfACodeBlockOpensItsLink() throws {
        for (side, x) in [("start", 20), ("center", 100), ("end", 180)] {
            let source = text(code, ".textAlign(\"\(side)\")")
            let opened = try run(source, ["--click", "\(x),90"])
            XCTAssertEqual(opened.events, ["open copy"], side)
            XCTAssertEqual(try run(source, ["--click", "\(x),112"]).events, [], side)
            let link = try XCTUnwrap(opened.screen.accessNodes().first { $0.role == .link })
            XCTAssertEqual([link.label, link.link], ["Swift", "copy"])
            XCTAssertTrue(link.frame.contains(CGPoint(x: x, y: 90)), side)
            XCTAssertEqual(link.frame.height, 22)
        }
    }

    func testAPressOnTheHeaderLeavesTheCodeUnselected() throws {
        let source = text(code, ".selectable()"), linked = source.replacingOccurrences(of: "\"text\": \"site\"", with: "\"text\": \"site\", \"link\": \"copy\"")
        XCTAssertNil(try run(source, ["--select", "20,90,20,90,2"]).screen.selectedText)
        XCTAssertEqual(try run(source, ["--select", "20,112,20,112,2"]).screen.selectedText, "site")
        XCTAssertEqual(try run(source, ["--mouse-down", "10,90", "--mouse-drag", "13,90", "--mouse-up", "13,90"]).events, ["open copy"])
        XCTAssertNil(try run(linked, ["--menu", "20,90"]).screen.selectedText)
        XCTAssertEqual(try run(linked, ["--menu", "20,112"]).screen.selectedText, "site")
    }

    func testAHeaderStaysReachableBesideALinkOverTheWholeText() throws {
        let linked = code.replacingOccurrences(of: "\"text\": \"site\"", with: "\"text\": \"site\", \"link\": \"home\"")
        var links: [String] = []
        _ = try run("ZStack { \(text(linked)) Image(\"probe\").frame(width: 1, height: 1) }") { links = $0.accessNodes().compactMap(\.link) }
        XCTAssertEqual(links, ["copy", "home"])
    }

    func testAHeaderStaysInsideATextWithTallLines() throws {
        let block = try layout(code, ".lineHeight(points: 80)")
        let box = try XCTUnwrap(block.quotes.first), header = try XCTUnwrap(box.header)
        XCTAssertGreaterThanOrEqual(header.minY, 0)
        XCTAssertLessThan(header.maxY, block.size.height)
        XCTAssertEqual(box.frame.height, 108)
    }

    func testTheLastQuoteOfALineIsShown() throws {
        let first = "[\"text\": \"one \", \"quote\": [\"id\": \"a\", \"header\": \"First\", \"link\": \"first\"]]"
        let second = "[\"text\": \"two\", \"quote\": [\"id\": \"b\", \"header\": \"Second\", \"link\": \"second\"]]"
        let source = text(first + ", " + second)
        let links = try run(source).screen.accessNodes().filter { $0.role == .link }
        XCTAssertEqual(links.map(\.label), ["Second"])
        let header = try XCTUnwrap(links.first).frame
        XCTAssertEqual(try run(source, ["--click", "\(header.midX),\(header.midY)"]).events, ["open second"])
    }

    func testAnIconSitsInTheCornerOfAQuoteOrInItsHeader() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), page = folder.appendingPathComponent("quote.loom")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"6\"><path d=\"M0 0h10v6H0z\"/></svg>".write(to: folder.appendingPathComponent("glyph.svg"), atomically: true, encoding: .utf8)
        func place(_ quote: String) throws -> CGPoint? {
            try "ZStack { Text(spans: [[\"text\": \"site\", \"quote\": [\"id\": \"q\", \(quote)]]]).font(size: 13).fillWidth() }".write(to: page, atomically: true, encoding: .utf8)
            let options = try Options([page.path, "--icons", folder.path, "--size", "200x200", "--shot", folder.appendingPathComponent("quote.png").path])
            let screen = try Screen(options)
            var place: CGPoint?
            screen.draw { [unowned screen] _, _, rect in
                guard let text = screen.hit(CGPoint(x: 100, y: 100), { $0.kind == .text })?.element else { return false }
                let placed = screen.type.placed(text)
                place = placed.block.quotes.first.map { CGPoint(x: placed.corner.x + $0.frame.maxX - rect.maxX, y: rect.minY - placed.corner.y - $0.frame.minY) }
                return true
            }
            XCTAssertTrue(try Desktop.run(screen, options))
            return place
        }
        XCTAssertEqual(try place("\"icon\": \"glyph\""), CGPoint(x: 4, y: 4))
        XCTAssertEqual(try place("\"code\": true, \"header\": \"A title\", \"icon\": \"glyph\""), CGPoint(x: 3, y: 8))
        XCTAssertNil(try place("\"icon\": \"absent\""))
    }

    func testEveryStyleOfTheBarHasItsOwnStripes() throws {
        func shot(_ colors: String) throws -> Data {
            let source = "Text(spans: [[\"text\": \"one\\ntwo\", \"quote\": [\"id\": \"q\", \"color\": \"#2481cc\"\(colors)]]]).font(size: 13)"
            let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 80, height: 60), state: [:])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertTrue(try Desktop.run(screen, Options(["quote.loom", "--shot", file.path])))
            return try Data(contentsOf: file)
        }
        let red = ", \"secondary\": \"#ff0000\"", faint = ", \"secondary\": \"#2481cc33\"", green = ", \"tertiary\": \"#00aa00\"", plain = try shot("")
        XCTAssertEqual(Set([plain, try shot(red), try shot(faint), try shot(red + green), try shot(faint + green)]).count, 5)
        XCTAssertEqual(try shot(green), plain)
    }

    func testTheBarOfATurnedQuoteStaysAtItsEdge() throws {
        func shot(_ color: String, _ stripes: String, covered: Bool) throws -> Data {
            let quote = "[\"id\": \"q\", \"code\": true, \"color\": \"\(color)\", \"tertiary\": \"#808080\"\(stripes)]"
            let cover = covered ? "Rect().fill(\"#000000\").frame(width: 5, height: 70).offset(x: -1, y: 0)" : ""
            let source = "ZStack(alignment: .leading) { Text(spans: [[\"text\": \"one\\ntwo\", \"quote\": \(quote)]]).font(size: 13) \(cover) }.rotation(30)"
            let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 120, height: 120), state: [:])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertTrue(try Desktop.run(screen, Options(["quote.loom", "--shot", file.path])))
            return try Data(contentsOf: file)
        }
        for stripes in ["", ", \"secondary\": \"#00ff00\""] {
            XCTAssertNotEqual(try shot("#ff0000", stripes, covered: false), try shot("#0000ff", stripes, covered: false))
            XCTAssertEqual(try shot("#ff0000", stripes, covered: true), try shot("#0000ff", stripes, covered: true))
        }
    }

    func testStripesStayInsideTheRoundedBar() {
        for (height, radius) in [(4, 2), (25, 3), (40, 3)] as [(CGFloat, CGFloat)] {
            let bar = CGRect(x: 10, y: 20, width: 3, height: height)
            for (alpha, hasTertiary) in [(1, false), (0.2, false), (1, true), (0.2, true)] as [(CGFloat, Bool)] {
                let stripes = TextQuoteStripes(secondaryAlpha: alpha, hasTertiary: hasTertiary)
                let shapes = (stripes.tops(in: bar) + stripes.tops(in: bar, isTertiary: true)).map { stripes.shape($0, in: bar) }
                XCTAssertLessThanOrEqual(shapes.map(\.count).max() ?? 0, 11)
                for point in shapes.joined() {
                    XCTAssertLessThanOrEqual(point.x, bar.maxX + 1e-9)
                    let across = min(0, point.x - bar.minX - radius), along = point.y - min(max(point.y, bar.minY + radius), bar.maxY - radius)
                    XCTAssertLessThanOrEqual(hypot(across, along), radius + 1e-9)
                }
            }
        }
        let stripes = TextQuoteStripes(secondaryAlpha: 0.2, hasTertiary: false), low = CGRect(x: 10, y: 20, width: 3, height: 4), tall = CGRect(x: 10, y: 20, width: 3, height: 60)
        XCTAssertEqual(stripes.shape(16, in: low).map(\.x).min(), 10)
        XCTAssertEqual(stripes.shape(34, in: tall), [CGPoint(x: 10, y: 37), CGPoint(x: 13, y: 34), CGPoint(x: 13, y: 43), CGPoint(x: 10, y: 46)])
    }

    func testSelectionFollowsAQuoteInEveryAlignment() throws {
        for (side, x) in [("start", 20), ("center", 94), ("end", 168)] {
            let source = text(span("word", quote: "q"), ".textAlign(\"\(side)\").selectable()")
            XCTAssertEqual(try run(source, ["--select", "\(x),100,\(x),100,2"]).screen.selectedText, "word", side)
        }
    }

    func testSelectionCrossesTheEdgesOfAQuote() throws {
        let source = text([span("before\\n"), span("quoted", quote: "q"), span("\\nafter")].joined(separator: ", "), ".selectable()")
        XCTAssertEqual(try run(source, ["--select", "1,70,199,130,1"]).screen.selectedText, "before\nquoted\nafter")
        XCTAssertEqual(try run(source, ["--select", "20,100,20,100,3"]).screen.selectedText, "quoted")
    }
}
