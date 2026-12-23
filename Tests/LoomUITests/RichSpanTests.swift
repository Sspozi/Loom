import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RichSpanTests: XCTestCase {
    func render(_ source: String, width: CGFloat = 400) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: width, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func texts(_ view: LoomView) -> [Element] {
        var out: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .text { out.append($0) } }
        return out
    }

    func testLinkRunBoundariesWithEscapesAndUnmatchedBrackets() {
        let input = "📚[broken] [e\u{301}\\]🐾](m\\)p)\r\n[](empty)[\u{301}]()["
        for keep in [true, false] {
            var runs: [String] = []
            var targets: [String?] = []
            LoomMarkdown.forEachLinkRun(input, keepUnmatchedBrackets: keep) { text, target in
                runs.append(text)
                targets.append(target)
            }
            let labels = ["e\u{301}]🐾", "\r\n", "", "\u{301}"]
            let expected = keep ? ["📚[broken] "] + labels + ["["] : ["📚", "broken] "] + labels
            XCTAssertEqual(runs.map { Array($0.utf8) }, expected.map { Array($0.utf8) })
            XCTAssertEqual(targets, keep ? [nil, "m)p", nil, "empty", "", nil] : [nil, nil, "m)p", nil, "empty", ""])
        }
    }

    func testBridgedLinkRunsKeepScalarBoundariesAndLiteralText() {
        let prefix = String(repeating: "旅📚\r\n", count: 128)
        let input = NSMutableString(string: prefix)
        var labels: [String] = []
        var targets: [String?] = []
        func collect(_ text: String, _ target: String?) {
            labels.append(text)
            targets.append(target)
        }
        LoomMarkdown.forEachLinkRun(input as String, collect)
        input.append("[\u{301}x\\\\\\]y](地\\\\\\)図)")
        LoomMarkdown.forEachLinkRun(input as String, collect)
        XCTAssertEqual(labels, [prefix, prefix, "\u{301}x\\]y"])
        XCTAssertEqual(targets, [nil, nil, "地\\)図"])
    }

    func testNoLinkSeparatorPreservesTheRequestedBracketPolicy() {
        let input = "旅[unfinished] 🥾["
        for keep in [true, false] {
            var runs: [String] = []
            LoomMarkdown.forEachLinkRun(input, keepUnmatchedBrackets: keep) { text, target in
                XCTAssertNil(target)
                runs.append(text)
            }
            XCTAssertEqual(runs, keep ? [input] : ["旅", "unfinished] 🥾"])
            LoomMarkdown.forEachLinkRun("", keepUnmatchedBrackets: keep) { _, _ in XCTFail() }
        }
    }

    func testRepeatedUnmatchedLinkStartsStillFindTheLastLabel() {
        let prefix = String(repeating: "[x]", count: 10_000)
        let result = LoomMarkdown.parse(prefix + "[🎨](paint)")
        XCTAssertEqual(result.string, prefix + "🎨")
        XCTAssertEqual(result.links.map(\.target), ["paint"])
        XCTAssertEqual(result.links.map(\.range), [NSRange(location: prefix.utf16.count, length: 2)])
    }

    func testLinkTargetsKeepBalancedParentheses() {
        let wiki = "https://en.wikipedia.org/wiki/Swift_(programming_language)"
        let cases = [("[a](\(wiki)) b", "a b", wiki), ("[a](x((y)z)) b", "a b", "x((y)z)"), ("[a](x(y) b", "a b", "x(y"), ("[a](x( y) :)", "a :)", "x( y")]
        for (source, string, target) in cases {
            let plain = LoomMarkdown.parse(source)
            XCTAssertEqual(plain.string, string)
            XCTAssertEqual(plain.links.map(\.target), [target])
            let rich = LoomRichMarkdown.parse(source)
            XCTAssertEqual(rich.string, string)
            XCTAssertEqual(rich.links.map(\.target), [target])
        }
    }

    func testUnterminatedLinkRunsRemainLiteral() {
        let text = String(repeating: "[", count: 50_000)
        let result = LoomRichMarkdown.parse(text)
        XCTAssertEqual(result.string, text)
        XCTAssertTrue(result.links.isEmpty)
    }

    func testMarkdownLinkWeightGivesLinksTheirOwnFont() throws {
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text("Subscribe to [Premium Plan]() to see who viewed").markdown(true)
            Text("Subscribe to [Premium Plan]() to see who viewed").markdown(["weight": "semibold", "link": "medium"])
            Text("Subscribe to **Premium Plan** to see who viewed").markdown(["weight": "semibold", "link": "medium"])
        }
        """, width: 600)
        let t = texts(view)
        func fonts(_ e: Element) -> [String: String] {
            guard let box = e.textLayout as? TextBox, let line = box.lines.first, let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return [:] }
            var out: [String: String] = [:]
            for run in runs {
                let range = CTRunGetStringRange(run)
                let text = box.string.substring(with: NSRange(location: range.location, length: range.length))
                let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                out[text.trimmingCharacters(in: .whitespaces)] = CTFontCopyPostScriptName(font) as String
            }
            return out
        }
        let plain = fonts(t[0]), weighted = fonts(t[1]), bold = fonts(t[2])
        XCTAssertEqual(plain["Premium Plan"], plain["Subscribe to"])
        XCTAssertNotEqual(weighted["Premium Plan"], weighted["Subscribe to"])
        XCTAssertEqual(weighted["Subscribe to"], plain["Subscribe to"])
        XCTAssertGreaterThan(t[1].frame.width, t[0].frame.width)
        XCTAssertNotEqual(bold["Premium Plan"], weighted["Premium Plan"])
        XCTAssertEqual((t[1].textLayout as? TextBox)?.links.count, 1)
        _ = window
    }

    func testPlainRichMarkdownPreservesUTF16RangesAndText() {
        XCTAssertTrue(LoomRichMarkdown.parse("").runs.isEmpty)
        for text in ["Plain label", "Cafe\u{301} 👩🏽‍💻", "line one\n行二", "left\u{0}right"] {
            let rich = LoomRichMarkdown.parse(text)
            XCTAssertEqual(Array(rich.string.utf8), Array(text.utf8))
            XCTAssertEqual(rich.runs, [LoomRun(location: 0, length: text.utf16.count)])
        }
    }

    func testRichMarkdownParsesCodeStrikeItalicBoldAndLinks() {
        let r = LoomRichMarkdown.parse("Use `a*b` and ~~old~~ *new* **bold** [x](y) \\*not\\* * lone")
        XCTAssertEqual(r.string, "Use a*b and old new bold x *not* * lone")
        let code = r.runs.first { $0.code }
        XCTAssertEqual(code?.range, NSRange(location: 4, length: 3))
        XCTAssertEqual(code?.mono, true)
        XCTAssertEqual(code?.background, LoomRichMarkdown.codeFill)
        XCTAssertEqual(r.runs.first { $0.strike }?.range, NSRange(location: 12, length: 3))
        XCTAssertEqual(r.runs.first { $0.italic }?.range, NSRange(location: 16, length: 3))
        XCTAssertEqual(r.runs.first { $0.weight == "bold" }?.range, NSRange(location: 20, length: 4))
        XCTAssertEqual(r.links.map { $0.target }, ["y"])
        XCTAssertEqual(r.links.first?.range, NSRange(location: 25, length: 1))
        XCTAssertEqual(LoomRichMarkdown.parse("a ** b ~~ c ` d").string, "a ** b ~~ c ` d")
    }

    func testRichMarkdownParsesLinkLabels() {
        for (source, label) in [("[**bold**](u)", "bold"), ("[Read [part 2]](u)", "Read [part 2]"), ("[a\\_b](u)", "a_b"), ("[x\\]y](u)", "x]y")] {
            let r = LoomRichMarkdown.parse(source)
            XCTAssertEqual(r.string, label)
            XCTAssertEqual(r.links.map(\.target), ["u"])
            XCTAssertEqual(r.links.first?.range, NSRange(location: 0, length: label.utf16.count))
        }
        XCTAssertEqual(LoomRichMarkdown.parse("[x](a\\)b)").links.map(\.target), ["a)b"])
        let styled = LoomRichMarkdown.parse("~~old [**new** `c`](u)~~")
        XCTAssertEqual(styled.string, "old new c")
        XCTAssertTrue(styled.runs.allSatisfy(\.strike))
        XCTAssertEqual(styled.runs.first { $0.weight == "bold" }?.range, NSRange(location: 4, length: 3))
        XCTAssertEqual(styled.runs.first { $0.code }?.range, NSRange(location: 8, length: 1))
    }

    func testRichMarkdownKeepsAsterisksNextToSpaces() {
        for text in ["* one\n* two", "Delete *.swift and *.loom files", "5 * 3 * 2", "2 ** 3 ** 4"] {
            let r = LoomRichMarkdown.parse(text)
            XCTAssertEqual(r.string, text)
            XCTAssertEqual(r.runs, [LoomRun(location: 0, length: text.utf16.count)])
        }
        XCTAssertEqual(LoomRichMarkdown.parse("*.swift in **src**").string, "*.swift in src")
        let globs = String(repeating: "*.o ", count: 40)
        XCTAssertEqual(LoomRichMarkdown.parse(globs + "`a`").string, globs + "a")
        let r = LoomRichMarkdown.parse("*a * b* **c ** d**")
        XCTAssertEqual(r.string, "a * b c ** d")
        XCTAssertEqual(r.runs.first { $0.italic }?.range, NSRange(location: 0, length: 5))
        XCTAssertEqual(r.runs.first { $0.weight == "bold" }?.range, NSRange(location: 6, length: 6))
    }

    func testRichMarkdownCodeSpanClosesAfterTrailingBackslash() {
        for (text, string, code) in [("`C:\\`", "C:\\", ["C:\\"]), ("`C:\\` and `D:\\`", "C:\\ and D:\\", ["C:\\", "D:\\"])] {
            let r = LoomRichMarkdown.parse(text)
            XCTAssertEqual(r.string, string)
            XCTAssertEqual(r.runs.filter(\.code).map { (r.string as NSString).substring(with: $0.range) }, code)
        }
    }

    func testSpansCompileToOneConstantProperty() throws {
        let doc = try LoomCompiler.compile("Text { Span(\"a\"); Span(\"b\").bold().color(.red, opacity: 0.5); Span(\"c\").code(); Span(\"d\").link(\"u\") }")
        let spans = doc.nodes.lazy.compactMap { $0.props.first { $0.key == .spans }?.value }.first
        guard case let .constant(.list(items))? = spans else { return XCTFail("spans fold to a constant list") }
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items[1], .record(["text": "b", "weight": "bold", "color": "red@0.5"]))
        XCTAssertEqual(doc.nodes.count, 1, "spans are not nodes")
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Text(\"a\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Span(\"a\").padding(4) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text { Span(\"a\", \"b\") }"))
    }

    func testBackgroundLineCullingMatchesIndividualFullScans() throws {
        let (view, window) = try render(#"VStack { Text("alpha\nbeta\ngamma\ndelta").font(size: 14) }"#)
        defer { window.contentView = nil }
        let source = try XCTUnwrap(texts(view).first?.textLayout as? TextBox)
        XCTAssertEqual(source.lines.count, 4)
        guard source.lines.count == 4 else { return }
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 0.6)
        let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 0.4)
        for order in [[0, 1, 2, 3], [0, 3], [3, 0, 1, 2], [0, 1, 1, 3]] {
            let box = TextBox(key: source.key, width: source.width, lines: order.map { source.lines[$0] },
                              origins: Array(source.origins.prefix(order.count)), size: source.size)
            box.backgrounds = [
                LoomSpanBackground(.badge, range: NSRange(location: 6, length: 4), color: red, padding: 0, ascent: 10, descent: 4),
                LoomSpanBackground(.plain, range: NSRange(location: 0, length: 6), color: blue, padding: 0, ascent: 10, descent: 4),
                LoomSpanBackground(.plain, range: NSRange(location: 2, length: 12), color: red, padding: 2, ascent: 10, descent: 4),
                LoomSpanBackground(.plain, range: NSRange(location: 17, length: 5), color: blue, padding: 0, ascent: 10, descent: 4),
                LoomSpanBackground(.plain, range: NSRange(location: 22, length: 3), color: red, padding: 0, ascent: 10, descent: 4),
                LoomSpanBackground(.plain, range: NSRange(location: 6, length: 0), color: red, padding: 0, ascent: 10, descent: 4),
                LoomSpanBackground(.block, range: NSRange(location: 6, length: 16), color: blue, padding: 0, ascent: 10, descent: 4)
            ]
            try assertBackgroundPixels(box, context: "\(order)")
        }
    }

    func testBackgroundsAcrossMiddleTruncation() throws {
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text {
                Span("Café 🌱 ").background(.accent)
                Span("שלום ").badge(.accent)
                Span("some longer text to span multiple lines and force truncation in the middle ").background(.accent)
                Span("نهاية").code()
            }.font(size: 14).lineLimit(2).lineBreak(.middle)
        }
        """, width: 172)
        defer { window.contentView = nil }
        let box = try XCTUnwrap(texts(view).first?.textLayout as? TextBox)
        XCTAssertEqual(box.lines.count, 2)
        XCTAssertTrue(box.truncated)
        XCTAssertGreaterThan(box.backgrounds.count, 1)
        try assertBackgroundPixels(box, context: "middle truncation")
    }

    private func assertBackgroundPixels(_ box: TextBox, context: String) throws {
        let backgrounds = box.backgrounds
        defer { box.backgrounds = backgrounds }
        func pixels(individual: Bool) throws -> Data {
            let bitmap = try XCTUnwrap(LoomBitmap(width: 256, height: 128, space: LoomRasterSpace.sRGB))
            if individual {
                for background in backgrounds {
                    box.backgrounds = [background]
                    box.drawBackgrounds(in: bitmap.context)
                }
            } else {
                box.drawBackgrounds(in: bitmap.context)
            }
            let image = try XCTUnwrap(bitmap.makeImage())
            return try XCTUnwrap(image.dataProvider?.data) as Data
        }
        let actual = try pixels(individual: false)
        XCTAssertTrue(actual.contains { $0 != 0 })
        XCTAssertEqual(actual, try pixels(individual: true), context)
    }

    func testSpansLayOutAsOneParagraphWithBackgroundsAndLinks() throws {
        let (view, window) = try render("""
        state n = 2
        VStack(alignment: .leading) {
            Text { Span("Run "); Span("npm i").code(); Span(" \\(n) times").bold(); Span(" docs").link("https://x") }.onLink { emit("link", url) }
            Text("Run npm i 2 times docs")
        }
        """)
        let t = texts(view)
        XCTAssertEqual(t[0].style.text, "Run npm i 2 times docs")
        let box = try XCTUnwrap(t[0].textLayout as? TextBox)
        XCTAssertEqual(box.lines.count, 1)
        XCTAssertEqual(box.backgrounds.count, 1)
        XCTAssertEqual(box.backgrounds.first?.range, NSRange(location: 4, length: 5))
        XCTAssertEqual(box.links.map { $0.target }, ["https://x"])
        XCTAssertGreaterThan(t[0].frame.width, t[1].frame.width, "code padding and bold make the span text wider")
        XCTAssertNil(t[0].renderObject.flatMap { ($0 as? CALayer)?.sublayers?.first { $0.name == "span" } })
        var emitted: [String] = []
        view.onEmit = { name, args in emitted.append(name + ":" + (args.first?.text ?? "")) }
        view.runtime.set("n", .int(3))
        view.updateNow()
        XCTAssertEqual(t[0].style.text, "Run npm i 3 times docs")
        _ = window
    }

    func testBadgeSpanFillsItsLineWithoutPaddingTheLayout() throws {
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text { Span("This tag "); Span(" Design").badge(.accent); Span(" is yours.") }
            Text { Span("This tag "); Span(" Design"); Span(" is yours.") }
            Text { Span("This tag "); Span(" Design").background(.accent); Span(" is yours.") }
        }
        """)
        let t = texts(view)
        let badge = try XCTUnwrap(t[0].textLayout as? TextBox)
        XCTAssertEqual(badge.backgrounds.count, 1)
        XCTAssertEqual(badge.backgrounds.first?.range, NSRange(location: 9, length: 7))
        XCTAssertEqual(badge.backgrounds.first?.shape, .badge)
        XCTAssertEqual(t[0].frame.width, t[1].frame.width, "a badge does not kern the run")
        XCTAssertGreaterThan(t[2].frame.width, t[1].frame.width, "a background pads the run")
        _ = window
    }

    func testRichMarkdownIsOptInAndPlainMarkdownStaysLegacy() throws {
        let (view, window) = try render("""
        VStack {
            Text("a `b` ~~c~~ *d*").markdown()
            Text("a `b` ~~c~~ *d*").markdown(.rich)
        }
        """)
        let t = texts(view)
        XCTAssertEqual((t[0].textLayout as? TextBox)?.string, "a `b` ~~c~~ *d*")
        XCTAssertEqual((t[1].textLayout as? TextBox)?.string, "a b c d")
        XCTAssertEqual((t[1].textLayout as? TextBox)?.backgrounds.count, 1)
        _ = window
    }

    func testTextsWithoutSpansKeepTheOldLayout() throws {
        let (view, window) = try render("VStack { Text(\"Hello **x**\").markdown(); Text(\"plain\") }")
        let t = texts(view)
        XCTAssertEqual((t[0].textLayout as? TextBox)?.backgrounds.isEmpty, true)
        XCTAssertEqual((t[1].textLayout as? TextBox)?.key.spans, .null)
        _ = window
    }

    func testBoldRangesCountUTF16AndMergeAdjacentRuns() {
        let result = LoomMarkdown.parse("📌 **Cafe\u{301}****🇫🇷** then **完了**.")
        XCTAssertEqual(Array(result.string.utf8), Array("📌 Cafe\u{301}🇫🇷 then 完了.".utf8))
        XCTAssertEqual(result.bold, [NSRange(location: 3, length: 9), NSRange(location: 18, length: 2)])
        XCTAssertTrue(result.links.isEmpty)
    }

    func testBoldMarkersKeepUnpairedTextAndSkipEmptyRuns() {
        let result = LoomMarkdown.parse("****one **two** and **three")
        XCTAssertEqual(result.string, "one two and three")
        XCTAssertEqual(result.bold, [NSRange(location: 4, length: 3)])
        XCTAssertEqual(LoomMarkdown.parse("******").string, "")
        XCTAssertEqual(LoomMarkdown.parse("**x**", bold: false).string, "**x**")
    }

    func testLinksUseRenderedUTF16Offsets() {
        let result = LoomMarkdown.parse("**[😀](go)**[x](go) [change]() [unfinished]")
        XCTAssertEqual(result.string, "😀x change [unfinished]")
        XCTAssertEqual(result.bold, [NSRange(location: 0, length: 2)])
        XCTAssertEqual(result.links.map(\.range), [NSRange(location: 0, length: 3), NSRange(location: 4, length: 6)])
        XCTAssertEqual(result.links.map(\.target), ["go", ""])
    }

    func testBoldAndLinkStartingWithACombiningMark() {
        let result = LoomMarkdown.parse("[\u{301}](guide) **go**")
        XCTAssertEqual(Array(result.string.utf8), Array("\u{301} go".utf8))
        XCTAssertEqual(result.bold, [NSRange(location: 2, length: 2)])
        XCTAssertEqual(result.links.map(\.range), [NSRange(location: 0, length: 1)])
        XCTAssertEqual(result.links.map(\.target), ["guide"])
    }

    func testBoldAcrossLinkLabelsKeepsTheLinkRange() {
        let result = LoomMarkdown.parse("**See [this](guide)** now")
        XCTAssertEqual(result.string, "See this now")
        XCTAssertEqual(result.bold, [NSRange(location: 0, length: 8)])
        XCTAssertEqual(result.links.map(\.range), [NSRange(location: 4, length: 4)])
        XCTAssertEqual(result.links.map(\.target), ["guide"])
    }

    func testLinkRangeSpansFormattingChangesInRegularAndHostedText() throws {
        let rich = TextSystem.spanText(.list([.record(["text": "[Read **more**](article)[!](other) [Again](article)"])]),
                                       markdown: "bold", boldInk: nil)
        XCTAssertEqual(rich.string, "Read more! Again")
        XCTAssertEqual(rich.runs.first { $0.weight == "bold" }?.range, NSRange(location: 5, length: 4))
        let hosted = try XCTUnwrap(LoomSpanShaper.attributed(rich, font: FontSpec(size: 13), color: nil, theme: .light, resolvesInk: false))
        for links in [rich.links, hosted.links] {
            XCTAssertEqual(links.map(\.target), ["article", "other", "article"])
            XCTAssertEqual(links.map(\.range), [NSRange(location: 0, length: 9), NSRange(location: 9, length: 1), NSRange(location: 11, length: 5)])
        }
    }

    func testInvalidTrailingSpanDoesNotExtendALinkPastTheText() {
        var label = LoomRun(location: 0, length: 4)
        label.link = "article"
        var extra = label
        extra.location = 4
        extra.length = 1
        let rich = LoomRichText(string: "Read", runs: [label, extra])
        XCTAssertEqual(rich.links.map(\.range), [label.range])
    }

    func testMarkdownAppliesInsideSpans() throws {
        let plain = TextSystem.spanText(.list([.record(["text": "Title\n", "size": 18]), .record(["text": "a **b** [c](u) d", "size": 13])]), markdown: "medium", boldInk: nil)
        XCTAssertEqual(plain.string, "Title\na b c d")
        XCTAssertEqual(plain.runs.first { $0.weight == "medium" }?.range, NSRange(location: 8, length: 1))
        XCTAssertEqual(plain.runs.first { $0.weight == "medium" }?.size, 13)
        XCTAssertEqual(plain.links.map { $0.target }, ["u"])
        XCTAssertEqual(plain.links.first?.range, NSRange(location: 10, length: 1))
        XCTAssertEqual(plain.runs.first?.size, 18)
        let untouched = TextSystem.spanText(.list([.record(["text": "a **b**"])]), markdown: "", boldInk: nil)
        XCTAssertEqual(untouched.string, "a **b**")
        let links = TextSystem.spanText(.list([.record(["text": "t***@g.com [x](y)"])]), markdown: LoomMarkdown.linksOnly, boldInk: nil)
        XCTAssertEqual(links.string, "t***@g.com x")
        let rich = TextSystem.spanText(.list([.record(["text": "a `b` ~~c~~", "color": "red"])]), markdown: LoomRichMarkdown.mode, boldInk: nil)
        XCTAssertEqual(rich.string, "a b c")
        XCTAssertEqual(rich.runs.first { $0.code }?.color, ColorRef(Value.string("red")))
        XCTAssertEqual(rich.runs.first { $0.strike }?.range, NSRange(location: 4, length: 1))

        let (view, window) = try render("""
        VStack { Text(spans: [["text": "Head\\n"], ["text": "x **y** z", "size": 13]]).markdown("medium") }
        """)
        let box = try XCTUnwrap(texts(view).first?.textLayout as? TextBox)
        XCTAssertEqual(box.string, "Head\nx y z")
        _ = window
    }
    func testLineBreakMiddleKeepsBothEnds() throws {
        let long = String(repeating: "abcdefghij", count: 20) + "END"
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text("\(long)").lineLimit(1)
            Text("\(long)").lineLimit(1).lineBreak(.middle)
            Text("\(long)").truncation(.head)
            Text("short").lineBreak(.middle)
        }
        """, width: 200)
        let t = texts(view)
        func edges(_ e: Element) -> (first: CGGlyph, last: CGGlyph, d: CGGlyph, a: CGGlyph) {
            guard let box = e.textLayout as? TextBox, let line = box.lines.first, let runs = CTLineGetGlyphRuns(line) as? [CTRun], let firstRun = runs.first, let lastRun = runs.last else { return (0, 0, 1, 1) }
            func glyphs(_ run: CTRun) -> [CGGlyph] {
                var g = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &g)
                return g
            }
            let font = (CTRunGetAttributes(firstRun) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var chars: [UniChar] = [68, 97]
            var out: [CGGlyph] = [0, 0]
            CTFontGetGlyphsForCharacters(font, &chars, &out, 2)
            return (glyphs(firstRun).first ?? 0, glyphs(lastRun).last ?? 0, out[0], out[1])
        }
        XCTAssertEqual((t[0].textLayout as? TextBox)?.lines.count, 1)
        XCTAssertNotEqual(edges(t[0]).last, edges(t[0]).d)
        XCTAssertEqual(edges(t[0]).first, edges(t[0]).a)
        XCTAssertEqual(edges(t[1]).last, edges(t[1]).d)
        XCTAssertEqual(edges(t[1]).first, edges(t[1]).a)
        XCTAssertNotEqual(edges(t[2]).first, edges(t[2]).a)
        XCTAssertEqual((t[2].textLayout as? TextBox)?.lines.count, 1)
        XCTAssertEqual(edges(t[2]).last, edges(t[2]).d)
        XCTAssertEqual((t[3].textLayout as? TextBox)?.string, "short")
        XCTAssertEqual(t[1].frame.height, t[0].frame.height)
        _ = window
    }

    func testLineBreakBalanceKeepsTheLineCountAndEvensTheLines() throws {
        let text = "Allow this app to connect to your wallet and see your address and balance"
        let (view, window) = try render("""
        VStack(alignment: .center) {
            Text("\(text)").textAlign(.center)
            Text("\(text)").textAlign(.center).lineBreak(.balance)
            Text("short").lineBreak(.balance)
            Text("\(text)").lineLimit(1).lineBreak(.balance)
        }
        """, width: 220)
        let t = texts(view)
        let plain = try XCTUnwrap(t[0].textLayout as? TextBox)
        let balanced = try XCTUnwrap(t[1].textLayout as? TextBox)
        func widths(_ box: TextBox) -> [CGFloat] {
            box.lines.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth($0)) }
        }
        XCTAssertGreaterThan(plain.lines.count, 1)
        XCTAssertEqual(balanced.lines.count, plain.lines.count)
        XCTAssertFalse(balanced.truncated)
        XCTAssertLessThan(t[1].frame.width, t[0].frame.width)
        XCTAssertEqual(t[1].frame.height, t[0].frame.height)
        let plainSpread = widths(plain).max()! - widths(plain).min()!
        let balancedSpread = widths(balanced).max()! - widths(balanced).min()!
        XCTAssertLessThan(balancedSpread, plainSpread)
        let ranges = balanced.lines.map { CTLineGetStringRange($0).length }
        XCTAssertEqual(ranges.reduce(0, +), (text as NSString).length)
        XCTAssertEqual(LoomTypesetter.Breaker(LoomTypesetter.Text("one line", font: NSFont.systemFont(ofSize: 13)).typesetter, length: 8).balancedWidth(300), 300)
        XCTAssertEqual((t[2].textLayout as? TextBox)?.string, "short")
        XCTAssertEqual((t[3].textLayout as? TextBox)?.lines.count, 1)
        _ = window
    }

    func testParsedSpansMatchListSpansAndKeepValueLayoutCompact() throws {
        XCTAssertLessThanOrEqual(MemoryLayout<Value>.size, 17)
        XCTAssertLessThanOrEqual(MemoryLayout<Value>.stride, 24)
        XCTAssertLessThanOrEqual(MemoryLayout<LoomRun>.stride, 32)
        var inlineStyled = LoomRun(location: 0, length: 5)
        inlineStyled.weight = "semibold"
        inlineStyled.size = 11
        inlineStyled.color = .rgba(0x112233ff)
        XCTAssertNil(inlineStyled.rare)
        XCTAssertEqual(inlineStyled.weight, "semibold")
        XCTAssertEqual(inlineStyled.size, 11)
        XCTAssertEqual(inlineStyled.color, .rgba(0x112233ff))
        XCTAssertFalse(inlineStyled.isPlain)
        let plainA = LoomParsedSpans(plain: "Hello world")
        let plainB = LoomParsedSpans(LoomRichText(string: "Hello world", runs: [LoomRun(location: 0, length: 11)]))
        XCTAssertTrue(plainA.isPlain)
        XCTAssertTrue(plainB.isPlain)
        XCTAssertEqual(plainA, plainB)
        XCTAssertEqual(plainA.cachedHash, plainB.cachedHash)
        XCTAssertEqual(plainA.count, 1)
        let list: Value = .list([
            .record(["text": "Hi 👋 ", "weight": "bold", "color": "#ff2233ff"]),
            .record(["text": "code", "mono": true, "code": true, "background": "secondary@0.12"]),
            .record(["text": " secret", "spoiler": true, "underline": true, "strike": true, "italic": true, "size": 15.0]),
            .record(["text": " link", "link": "https://example.com", "emoji": "42", "badge": true]),
        ])
        let richFromList = LoomSpans.parse(list)
        let parsed = LoomParsedSpans(richFromList)
        let spansValue: Value = .spans(parsed)
        XCTAssertEqual(LoomSpans.parse(spansValue), richFromList)
        XCTAssertEqual(LoomSpans.plainText(spansValue), LoomSpans.plainText(list))
        XCTAssertEqual(LoomSpans.hasEmoji(spansValue), true)
        XCTAssertEqual(LoomSpans.hasSpoiler(spansValue), true)
        XCTAssertEqual(LoomSpans.hasUnderline(spansValue), true)
        XCTAssertEqual(spansValue.isTruthy, true)
        XCTAssertEqual(Value.spans(.empty).isTruthy, false)
        XCTAssertEqual(LoomSpans.parse(parsed.asValueList()), richFromList)
        XCTAssertEqual(richFromList.runs[0].range, NSRange(location: 0, length: ("Hi 👋 " as NSString).length))

        let doc = try Document(data: LoomCompiler.compile("""
        state s = []
        VStack {
            if count(s) > 0 {
                Text(spans: s).font(size: 13)
            }
        }
        """).encoded())
        let listView = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        listView.runtime.set("s", list)
        listView.updateNow()
        let parsedView = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        parsedView.runtime.set("s", spansValue)
        parsedView.updateNow()
        let listText = try XCTUnwrap(texts(listView).first)
        let parsedText = try XCTUnwrap(texts(parsedView).first)
        XCTAssertEqual(parsedText.style.rawText, "")
        XCTAssertEqual(parsedText.style.text, listText.style.text)
        XCTAssertEqual(parsedText.frame, listText.frame)
        let boxA = try XCTUnwrap(listText.textLayout as? TextBox)
        let boxB = try XCTUnwrap(parsedText.textLayout as? TextBox)
        XCTAssertEqual(boxA.string, boxB.string)
        XCTAssertEqual(boxA.size, boxB.size)
        XCTAssertEqual(boxA.links.map(\.target), boxB.links.map(\.target))
        XCTAssertEqual(boxA.spoilers, boxB.spoilers)
        XCTAssertEqual(boxA.emojis.map(\.id), boxB.emojis.map(\.id))
        XCTAssertEqual(boxA.underlined, boxB.underlined)

        let second = LoomParsedSpans(LoomRichText(string: "Other", runs: [LoomRun(location: 0, length: 5)]))
        parsedView.runtime.set("s", .spans(second))
        parsedView.updateNow()
        let updatedBox = try XCTUnwrap(texts(parsedView).first?.textLayout as? TextBox)
        XCTAssertEqual(updatedBox.string, "Other")
        XCTAssertNotEqual(updatedBox.key, boxB.key)
    }

    func testLoomRunRoundTripsStyleAndCopiesRareOnWrite() {
        var a = LoomRun(location: 3, length: 4)
        a.size = 12.3
        a.weight = "500"
        a.link = "https://example.com/a"
        a.emoji = "77"
        a.background = .token("accent")
        a.color = .token("secondary")
        a.strike = true
        a.underline = true
        a.spoiler = true
        XCTAssertEqual(a.size, 12.3)
        XCTAssertEqual(a.weight, "500")
        XCTAssertEqual(a.color, .token("secondary"))
        a.color = .rgba(0x01020304)
        XCTAssertEqual(a.color, .rgba(0x01020304))
        XCTAssertTrue(a.strike && a.underline && a.spoiler)
        var b = a
        XCTAssertTrue(a.rare === b.rare)
        b.link = "https://example.com/b"
        b.weight = "bold"
        XCTAssertFalse(a.rare === b.rare)
        XCTAssertEqual(a.link, "https://example.com/a")
        XCTAssertEqual(a.weight, "500")
        XCTAssertEqual(b.link, "https://example.com/b")
        XCTAssertEqual(b.weight, "bold")
        XCTAssertEqual(b.emoji, "77")
        XCTAssertNotEqual(a, b)
        b.link = "https://example.com/a"
        b.weight = "500"
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
        var c = LoomRun(location: 3, length: 4)
        c.link = "x"
        c.link = nil
        XCTAssertEqual(c, LoomRun(location: 3, length: 4))
        XCTAssertEqual(c.hashValue, LoomRun(location: 3, length: 4).hashValue)
    }

    func testParseOffsetsMatchNSStringForSurrogatePairs() {
        let pieces = ["👨‍👩‍👧 a", "𝒳", "link", "🇺🇦é\u{301}", "z"]
        let list: Value = .list(pieces.enumerated().map { i, t in
            i == 2 ? .record(["text": .string(t), "link": "https://example.com"]) : .record(["text": .string(t), "emoji": i == 1 ? "5" : .null])
        })
        let rich = LoomSpans.parse(list)
        var location = 0
        for (run, piece) in zip(rich.runs, pieces) {
            let n = (piece as NSString).length
            XCTAssertEqual(run.range, NSRange(location: location, length: n))
            XCTAssertEqual((rich.string as NSString).substring(with: run.range), piece)
            location += n
        }
        XCTAssertEqual(rich.runs[2].link, "https://example.com")
        XCTAssertEqual(rich.runs[1].emoji, "5")
        XCTAssertEqual(LoomParsedSpans(rich).rich, rich)
    }

    func testMarkdownLinkColorOverridesTheLinkTokenInBothThemes() throws {
        for theme in [LoomTheme.light, LoomTheme.dark] {
            let source = """
            VStack(alignment: .leading) {
                Text("Allow [screen recording](x) in settings").markdown("links")
                Text("Allow [screen recording](x) in settings").markdown(["links": true, "linkColor": "#FF2D55"])
                Text { Span("Open "); Span("docs").link("x") }.markdown(["linkColor": "#FF2D55"])
            }
            """
            let doc = try Document(data: LoomCompiler.compile(source).encoded())
            let view = LoomView(document: doc, theme: theme, frame: NSRect(x: 0, y: 0, width: 500, height: 300))
            let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = view
            view.updateNow()
            let t = texts(view)
            func color(_ e: Element, _ word: String) -> NSColor? {
                guard let box = e.textLayout as? TextBox else { return nil }
                let range = box.string.range(of: word)
                guard range.location != NSNotFound else { return nil }
                for line in box.lines {
                    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                        let r = CTRunGetStringRange(run)
                        guard range.location >= r.location, range.location < r.location + r.length else { continue }
                        return LoomCoreTextBackend.foregroundColor(CTRunGetAttributes(run) as NSDictionary)?.native.usingColorSpace(.sRGB)
                    }
                }
                return nil
            }
            let themed = NSColor(cgColor: theme.color(.token("link"), default: "accent"))?.usingColorSpace(.sRGB)
            let red = NSColor(srgbRed: 1, green: 0x2D / 255.0, blue: 0x55 / 255.0, alpha: 1)
            XCTAssertEqual(color(t[0], "screen"), themed)
            XCTAssertEqual(color(t[1], "screen")?.redComponent ?? 0, red.redComponent, accuracy: 0.002)
            XCTAssertEqual(color(t[1], "screen")?.blueComponent ?? 0, red.blueComponent, accuracy: 0.002)
            XCTAssertEqual(color(t[2], "docs")?.blueComponent ?? 0, red.blueComponent, accuracy: 0.002)
            XCTAssertEqual(color(t[2], "docs")?.greenComponent ?? 0, red.greenComponent, accuracy: 0.002)
            XCTAssertEqual(color(t[1], "Allow"), color(t[0], "Allow"))
            XCTAssertEqual((t[1].textLayout as? TextBox)?.links.count, 1)
            _ = window
        }
    }

    func testMarkdownLinkColorTakesAThemeToken() throws {
        for theme in [LoomTheme.light, LoomTheme.dark] {
            var themed = theme
            themed.colors["accent"] = LoomTheme.rgb(0x11AA33)
            themed.colors["link"] = LoomTheme.rgb(0x2255EE)
            let doc = try Document(data: LoomCompiler.compile("VStack { Text(\"Allow [screen recording](x)\").markdown([\"links\": true, \"linkColor\": .accent]) }").encoded())
            let view = LoomView(document: doc, theme: themed, frame: NSRect(x: 0, y: 0, width: 500, height: 100))
            view.updateNow()
            let box = try XCTUnwrap(texts(view).first?.textLayout as? TextBox)
            let location = box.string.range(of: "screen").location
            var found: CGColor?
            for line in box.lines {
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    let r = CTRunGetStringRange(run)
                    if location >= r.location, location < r.location + r.length { found = LoomCoreTextBackend.foregroundColor(CTRunGetAttributes(run) as NSDictionary) }
                }
            }
            let color = try XCTUnwrap(found?.native.usingColorSpace(.sRGB))
            XCTAssertEqual(color.greenComponent, CGFloat(0xAA) / 255, accuracy: 0.01)
            XCTAssertEqual(color.blueComponent, CGFloat(0x33) / 255, accuracy: 0.01)
        }
    }

    func testABackgroundKeepsTheEmojiAtItsEdgesWhole() throws {
        for emoji in ["😀", "🇩🇪", "👨‍👩‍👧"] {
            let (view, window) = try render("""
            VStack(alignment: .leading) {
                Text(spans: [["text": "a "], ["text": "b \(emoji)", "background": "accent@0.2"], ["text": " c"]])
                Text(spans: [["text": "a "], ["text": "b \(emoji)"], ["text": " c"]])
                Text(spans: [["text": "a \(emoji)"], ["text": "b", "background": "accent@0.2"], ["text": " c"]])
                Text(spans: [["text": "a \(emoji)"], ["text": "b"], ["text": " c"]])
            }
            """)
            let boxes = texts(view).compactMap { $0.textLayout as? TextBox }
            XCTAssertEqual(boxes.count, 4)
            for (highlighted, plain) in [(boxes[0], boxes[1]), (boxes[2], boxes[3])] {
                XCTAssertEqual(CTLineGetGlyphCount(highlighted.lines[0]), CTLineGetGlyphCount(plain.lines[0]), emoji)
                XCTAssertEqual(CTLineGetTypographicBounds(highlighted.lines[0], nil, nil, nil),
                               CTLineGetTypographicBounds(plain.lines[0], nil, nil, nil) + 8, accuracy: 0.01, "4 pt on each side of the run with \(emoji)")
            }
            _ = window
        }
    }

    func testAnUnderlineCoversAWordThatRunsAgainstItsParagraph() throws {
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text(spans: [["text": "abc "], ["text": "שלום", "underline": true], ["text": " def"]]).font(size: 20)
            Text(spans: [["text": "שלום "], ["text": "word", "underline": true], ["text": " עולם"]]).font(size: 20)
        }
        """)
        for element in texts(view) {
            let box = try XCTUnwrap(element.textLayout as? TextBox)
            let word = try XCTUnwrap(box.lines[0].visualSpans(NSRange(location: box.string.length == 12 ? 4 : 5, length: 4)).first)
            let width = Int(ceil(box.size.width)), height = Int(ceil(box.size.height))
            let bitmap = try XCTUnwrap(LoomBitmap(width: width, height: height, space: CGColorSpaceCreateDeviceRGB()))
            bitmap.context.translateBy(x: 0, y: CGFloat(height))
            bitmap.context.scaleBy(x: 1, y: -1)
            box.draw(in: bitmap.context, color: CGColor(gray: 0, alpha: 1), height: CGFloat(height))
            let image = try XCTUnwrap(bitmap.makeImage())
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            let row = Int(box.origins[0].y) + 1
            let covered = (0..<width).filter { data[row * image.bytesPerRow + $0 * 4 + 3] > 200 }.count
            XCTAssertEqual(CGFloat(covered), word.upperBound - word.lowerBound, accuracy: 2, box.string as String)
        }
        _ = window
    }
}
