import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class CoreTextBackendTests: XCTestCase {
    private let font = FontSpec(size: 13, weight: "regular")

    func testDocumentSpansKeepNativeDefaultsAndRunBoundaries() {
        typealias Label = LoomCoreTextBackend.Label
        var first = Label.Span("a", font: nil)
        first.identity = 1
        var second = first.replacingText("b")
        second.identity = 2
        var last = Label.Span("😎", font: .systemFont(ofSize: 16))
        last.underlineStyle = NSUnderlineStyle.double.rawValue
        last.strikeStyle = NSUnderlineStyle.thick.rawValue
        last.alignment = .right
        last.inkFromContext = true
        let label = Label(spans: [first, second, last], color: nil)
        XCTAssertNil(label.firstFont)
        XCTAssertNil(label.firstColor)
        XCTAssertEqual(CFArrayGetCount(CTLineGetGlyphRuns(label.line)), 3)
        let fields = label.bridged.attributes(at: 2, effectiveRange: nil)
        XCTAssertEqual(fields[.underlineStyle] as? Int, last.underlineStyle)
        XCTAssertEqual(fields[.strikethroughStyle] as? Int, last.strikeStyle)
        XCTAssertEqual((fields[.paragraphStyle] as? NSParagraphStyle)?.alignment, .right)
        XCTAssertEqual(fields[.init(kCTForegroundColorFromContextAttributeName as String)] as? Bool, true)
        XCTAssertEqual(CTTypesetterSuggestLineBreak(CTFramesetterGetTypesetter(label.framesetter), 0, 200), 4)
    }

    func testSpacersReserveTheirOwnExtent() throws {
        typealias Label = LoomCoreTextBackend.Label
        func spaced(_ spacers: [Label.Spacer?]) -> Label {
            Label(spans: spacers.enumerated().map { index, spacer in
                var span = Label.Span(" ", font: .systemFont(ofSize: 13))
                span.spacer = spacer
                span.identity = index
                return span
            }, color: nil)
        }
        let first = Label.Spacer(width: 21.5, ascent: 30, descent: 4), second = Label.Spacer(width: 48, ascent: 10, descent: 40)
        func measure(_ label: Label) -> (width: Double, ascent: CGFloat, descent: CGFloat) {
            var ascent: CGFloat = 0, descent: CGFloat = 0
            return (CTLineGetTypographicBounds(label.line, &ascent, &descent, nil), ascent, descent)
        }
        let label = spaced([first, second, first]), extent = measure(label)
        XCTAssertEqual(extent.width, 91, accuracy: 0.001)
        XCTAssertEqual(extent.ascent, 30, accuracy: 0.001)
        XCTAssertEqual(extent.descent, 40, accuracy: 0.001)
        XCTAssertEqual(CTLineGetOffsetForStringIndex(label.line, 1, nil), 21.5, accuracy: 0.001)
        XCTAssertEqual(CTLineGetOffsetForStringIndex(label.line, 2, nil), 69.5, accuracy: 0.001)
        XCTAssertLessThan(measure(spaced([nil])).ascent, 30)
        XCTAssertEqual(measure(spaced([.init(width: 0, ascent: 0, descent: 0)])).width, 0, accuracy: 0.001)
    }

    func testStreamedTailKeepsEveryLineOfAFreshLayout() throws {
        func glyphs(_ box: TextBox) -> [[String]] {
            box.lines.map { line in
                let range = CTLineGetStringRange(line)
                let runs = (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).map { run -> String in
                    let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: count)
                    var ids = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count), indices = [CFIndex](repeating: 0, count: count)
                    CTRunGetGlyphs(run, all, &ids)
                    CTRunGetPositions(run, all, &places)
                    CTRunGetStringIndices(run, all, &indices)
                    let font = (CTRunGetAttributes(run) as NSDictionary)[NSAttributedString.Key.font] as? NSFont
                    return "\(font?.fontName ?? "") \(font?.pointSize ?? 0) \(ids) \(places) \(indices)"
                }
                return ["\(range.location) \(range.length)"] + runs
            }
        }
        let words = ["AVATAR", "office", "naïve", "漢字かな交じり", "👩‍👩‍👧 family", "שלום", "مرحبا", "words", "in", "order", "well-known", "https://example.org/a/long/path"]
        for width in [CGFloat(120), 290, 611] {
            let streamed = TextSystem(theme: .light)
            streamed.sharedBoxes = nil
            var key = TextKey(text: "", font: FontSpec(size: 14), lineLimit: 0, align: .start, strike: false, underline: false)
            var spans: [Value] = (0..<60).map { index in
                .record(["text": .string("Part \(index) keeps every word in its place. "), "bold": .bool(index % 3 == 0), "italic": .bool(index % 4 == 0)])
            }
            var previous: TextBox?
            for step in 0..<40 {
                spans.append(.record(["text": .string(words[step % words.count] + (step % 5 == 4 ? "" : " ")), "italic": .bool(step % 4 == 1), "code": .bool(step % 7 == 3)]))
                key.spans = .list(spans)
                let box = try XCTUnwrap(streamed.layout(key, width: width, generation: nil))
                let cold = TextSystem(theme: .light)
                cold.sharedBoxes = nil
                let fresh = try XCTUnwrap(cold.layout(key, width: width, generation: nil))
                if let previous { XCTAssertTrue(box.lines.first === previous.lines.first) }
                XCTAssertEqual(glyphs(box), glyphs(fresh), "width \(width), step \(step)")
                XCTAssertEqual(box.origins, fresh.origins)
                XCTAssertEqual(box.size, fresh.size)
                previous = box
            }
        }
    }

    func testItalicFacesAreMadeOnceAndKeepTheirSize() {
        let font = LoomFont.systemFont(ofSize: 15), bold = LoomFont.boldSystemFont(ofSize: 15), large = LoomFont.systemFont(ofSize: 21)
        XCTAssertTrue(font.italicized() === font.italicized())
        for face in [font, bold, large] {
            let descriptor = (face as NSFont).fontDescriptor
            let expected = NSFont(descriptor: descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic)), size: face.pointSize)
            XCTAssertEqual(face.italicized() as NSFont, expected)
        }
        XCTAssertEqual(large.italicized().pointSize, 21)
        XCTAssertNotEqual(font.italicized().fontName, bold.italicized().fontName)
    }

    func testLabelFontAndColorRunsListPlainRunsAndRejectOtherAttributes() throws {
        let font = NSFont.systemFont(ofSize: 13)
        let bold = NSFont.boldSystemFont(ofSize: 13)
        let text = NSMutableAttributedString(string: "abc", attributes: [.font: font, .foregroundColor: NSColor.red])
        text.addAttribute(.font, value: bold, range: NSRange(location: 2, length: 1))
        let runs = try XCTUnwrap(LoomCoreTextBackend.Label(input: text).fontAndColorRuns)
        XCTAssertEqual(runs.map(\.font), [font, bold])
        XCTAssertEqual(runs.map(\.color), [.red, .red])
        XCTAssertEqual(LoomCoreTextBackend.Label.empty.fontAndColorRuns?.count, 0)
        XCTAssertNil(LoomCoreTextBackend.Label("x", font: font).fontAndColorRuns)
        text.addAttribute(.link, value: "https://telegram.org", range: NSRange(location: 0, length: 1))
        XCTAssertNil(LoomCoreTextBackend.Label(input: text).fontAndColorRuns)
    }

    func testLabelForegroundAtIndexReadsEachRunAndRejectsOutOfRange() {
        let text = NSMutableAttributedString(string: "ab", attributes: [.foregroundColor: NSColor.red])
        text.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 1, length: 1))
        let label = LoomCoreTextBackend.Label(input: text)
        XCTAssertEqual(label.foreground(at: 0), .red)
        XCTAssertEqual(label.foreground(at: 1), .blue)
        XCTAssertNil(label.foreground(at: 2))
        XCTAssertNil(label.foreground(at: -1))
        XCTAssertNil(LoomCoreTextBackend.Label("x", font: .systemFont(ofSize: 13)).foreground(at: 0))
    }

    func testLabelPreservesHostDecorations() throws {
        let label = LoomCoreTextBackend.Label("abc", font: .systemFont(ofSize: 13))
        let rect = CGRect(x: 1, y: 2, width: 8, height: 13)
        let range = NSRange(location: 0, length: 1)
        let host = try XCTUnwrap(label.hostLayout(lines: [label.line], origins: [.zero], size: label.size, lineHeight: 16,
                                                  paletteIdentity: 0, spoilers: [(range, rect)], spoilerColor: NSColor.gray.cgColor,
                                                  emojis: [(range, "123", rect)], lineFills: [[(rect, NSColor.red.cgColor)]]))
        XCTAssertEqual(host.lineFills.first?.first?.rect, rect)
        XCTAssertEqual(host.emojis.first?.id, "123")
        XCTAssertEqual(host.spoilers.first?.range, range)
    }

    func testDetachedMeasurementUsesContextStringsAndFonts() {
        var context = LoomUIContext(theme: .light, localize: { "translated " + $0 })
        context.format = { key, args in key + args[0].text }
        let environment = context.makeEnvironment()
        XCTAssertEqual(environment.localized("title"), "translated title")
        XCTAssertEqual(environment.formatted("name", [.string("Alice")]), "nameAlice")
        XCTAssertTrue(environment is LoomTextFontProvider)
        XCTAssertTrue(environment is LoomSpanTextLayout)
    }

    private func attributedShape(_ text: String, width: CGFloat, alignment: LoomTextAlignment = .natural, lineLimit: Int? = nil) -> LoomHostTextLayout? {
        let string = NSAttributedString(string: text, attributes: [.font: LoomTextMetrics.font(font)])
        return TextSystem.shapeAttributedText(string, maxWidth: width, alignment: alignment, lineLimit: lineLimit)
    }

    private func assertSameGeometry(_ a: LoomHostTextLayout?, _ b: LoomHostTextLayout?, file: StaticString = #filePath, line: UInt = #line) {
        guard let a, let b else { return XCTFail("missing layout", file: file, line: line) }
        XCTAssertEqual(a.size, b.size, file: file, line: line)
        XCTAssertEqual(a.lineHeight, b.lineHeight, file: file, line: line)
        XCTAssertEqual(a.origins, b.origins, file: file, line: line)
        XCTAssertEqual(a.lines.map { CTLineGetStringRange($0).location }, b.lines.map { CTLineGetStringRange($0).location }, file: file, line: line)
        XCTAssertEqual(a.lines.map { CTLineGetGlyphCount($0) }, b.lines.map { CTLineGetGlyphCount($0) }, file: file, line: line)
        XCTAssertEqual(a.string, b.string, file: file, line: line)
    }

    func testLineModesAndNativeStylesDoNotShareLayouts() throws {
        let backend = LoomCoreTextBackend()
        let native = NSFont.systemFont(ofSize: 13)
        var request = LoomTextRequest("First line\nSecond line with more text", font: font, maxWidth: 120, lineLimit: 1)
        let standard = try XCTUnwrap(backend.coreLayout(request, theme: .light))
        request.lineMode = .compact
        let compact = try XCTUnwrap(backend.coreLayout(request, theme: .light, nativeFont: native, nativeInk: .systemBlue))
        XCTAssertEqual(compact.host.lines.count, 1)
        XCTAssertTrue(compact.truncated)
        XCTAssertLessThanOrEqual(compact.lineGeometry[0].width, 120.5)
        XCTAssertTrue(backend.coreLayout(request, theme: .light, nativeFont: native, nativeInk: .systemBlue) === compact)
        XCTAssertFalse(backend.coreLayout(request, theme: .light, nativeFont: native, nativeInk: .red) === compact)
        XCTAssertFalse(backend.coreLayout(request, theme: .light, nativeFont: .boldSystemFont(ofSize: 13), nativeInk: .systemBlue) === compact)
        XCTAssertFalse(backend.coreLayout(request, theme: .light) === standard)
        request.lineMode = .textView
        let paragraph = try XCTUnwrap(backend.coreLayout(request, theme: .light, nativeFont: native, nativeInk: .systemBlue))
        XCTAssertFalse(paragraph === compact)
        var options = TextSystem.AttributedParagraphOptions()
        options.rules = .textView
        options.lineLimit = 1
        let reference = TextSystem.AttributedParagraph(try XCTUnwrap(compact.selectionText)).shape(width: 120, options: options)
        XCTAssertEqual(paragraph.size, reference.size)
        XCTAssertEqual(paragraph.host.origins, reference.glyphOrigins())
    }

    func testCompactKeepsFirstRunDirectionAndUnadjustedBaseline() throws {
        let backend = LoomCoreTextBackend()
        let native = try XCTUnwrap(NSFont(name: "Georgia", size: 14))
        for text in ["abc שלום", "שלום abc", "שלום", "a\tb  ", "🎨"] {
            var request = LoomTextRequest(text, font: font, maxWidth: 310)
            request.lineMode = .compact
            let layout = try XCTUnwrap(backend.coreLayout(request, theme: .light, nativeFont: native, nativeInk: .red))
            let height = floor(CTFontGetAscent(native) + CTFontGetDescent(native))
            let line = try XCTUnwrap(layout.host.lines.first)
            let first = try XCTUnwrap((CTLineGetGlyphRuns(line) as? [CTRun])?.first)
            let flush = CTRunGetStatus(first).contains(.rightToLeft) ? 1.0 : 0.0
            XCTAssertEqual(layout.host.origins.first?.x, CGFloat(CTLineGetPenOffsetForFlush(line, flush, layout.size.width)))
            XCTAssertEqual(layout.host.origins.first?.y, height - 2 * floor(height * 0.12))
            request.lineMode = .singleLine
            request.maxWidth = 2
            let narrow = try XCTUnwrap(backend.coreLayout(request, theme: .light))
            XCTAssertTrue(narrow.truncated)
            XCTAssertEqual(narrow.host.lines.count, 1)
        }
    }

    func testSingleLineFollowsTheBaselinePolicyOfPrepareSingleLine() throws {
        let backend = LoomCoreTextBackend()
        let native = try XCTUnwrap(NSFont(name: "Georgia", size: 14))
        for text in ["12:45", "Today", "שלום abc"] {
            let attributed = NSAttributedString(string: text, attributes: [.font: native, .foregroundColor: NSColor.red])
            let legacy = try XCTUnwrap(TextSystem.prepareSingleLine(attributed, maxWidth: 400, centered: false))
            var request = LoomTextRequest(text, font: font, maxWidth: 400, lineLimit: 1, alignment: .leading)
            request.lineMode = .singleLine
            let lifted = try XCTUnwrap(backend.coreLayout(request, theme: .light, nativeFont: native, nativeInk: .red))
            XCTAssertEqual(lifted.host.origins, legacy.origins)
            XCTAssertEqual(lifted.size, legacy.size)
            request.alignsToSystemBaseline = false
            let unlifted = try XCTUnwrap(backend.coreLayout(request, theme: .light, nativeFont: native, nativeInk: .red))
            let height = floor(CTFontGetAscent(native) + CTFontGetDescent(native))
            XCTAssertEqual(unlifted.host.origins.first?.y, height - 2 * floor(height * 0.12))
        }
    }

    func testPlainSpansLayOutAsTheAttributedStringTheyReplace() {
        let backend = LoomCoreTextBackend()
        for text in ["Hello", "A longer caption that wraps across several lines of the row", "כותרת ארוכה מאוד שנשברת לשורות", "🤡 General 東京 News   "] {
            for width: CGFloat in [40, 120, 400] {
                for limit in [0, 1, 2] {
                    for alignment in [LoomTextAlignment.natural, .center, .trailing, .naturalTrailing] {
                        let request = LoomTextRequest(text, font: font, maxWidth: width, lineLimit: limit, alignment: alignment)
                        let layout = backend.coreLayout(request, theme: .light)
                        assertSameGeometry(layout?.host, attributedShape(text, width: width, alignment: alignment, lineLimit: limit == 0 ? nil : limit))
                    }
                }
            }
        }
    }

    func testRichSpansKeepFontsLinksAndEmojiPlacement() throws {
        var bold = LoomRun(location: 0, length: 4)
        bold.weight = "semibold"
        var link = LoomRun(location: 5, length: 4)
        link.link = "https://telegram.org"
        var emoji = LoomRun(location: 10, length: 2)
        emoji.emoji = "5368324170671202286"
        let rich = LoomRichText(string: "Bold link 🙂 tail", runs: [bold, LoomRun(location: 4, length: 1), link, LoomRun(location: 9, length: 1), emoji, LoomRun(location: 12, length: 5)])
        let backend = LoomCoreTextBackend()
        let layout = try XCTUnwrap(backend.coreLayout(LoomTextRequest(rich, font: font, maxWidth: 300), theme: .light))
        let attributed = try XCTUnwrap(LoomSpanShaper.attributed(rich, font: font, color: nil, theme: .light, resolvesInk: true))
        let expected = TextSystem.shapeAttributedText(attributed.text, maxWidth: 300, alignment: .natural)
        assertSameGeometry(layout.host, expected)
        XCTAssertEqual(layout.host.links.map(\.target), ["https://telegram.org"])
        XCTAssertEqual(layout.host.links.map(\.range), [NSRange(location: 5, length: 4)])
        XCTAssertEqual(layout.host.emojis.map(\.id), ["5368324170671202286"])
        XCTAssertEqual(layout.host.emojis.first?.rect, expected?.embeddedRect(for: NSRange(location: 10, length: 2)))
        let runFonts = (CTLineGetGlyphRuns(layout.host.lines[0]) as! [CTRun]).compactMap { (CTRunGetAttributes($0) as NSDictionary)[NSAttributedString.Key.font] as? NSFont }
        XCTAssertTrue(runFonts.contains { $0.fontDescriptor.symbolicTraits.contains(.bold) })
    }

    func testEqualSpansShareOneCachedLayout() {
        let backend = LoomCoreTextBackend()
        var run = LoomRun(location: 0, length: 5)
        run.italic = true
        let first = backend.coreLayout(LoomTextRequest(LoomRichText(string: "Hello world", runs: [run, LoomRun(location: 5, length: 6)]), font: font, maxWidth: 200), theme: .light)
        let second = backend.coreLayout(LoomTextRequest(LoomRichText(string: "Hello world", runs: [run, LoomRun(location: 5, length: 6)]), font: font, maxWidth: 200), theme: .light)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
        XCTAssertEqual(backend.shapedCount, 1)
        let narrower = backend.coreLayout(LoomTextRequest(LoomRichText(string: "Hello world", runs: [run, LoomRun(location: 5, length: 6)]), font: font, maxWidth: 30), theme: .light)
        XCTAssertFalse(first === narrower)
        let night = backend.coreLayout(LoomTextRequest("Hello world", font: font, maxWidth: 200), theme: .dark)
        let day = backend.coreLayout(LoomTextRequest("Hello world", font: font, maxWidth: 200), theme: .light)
        XCTAssertFalse(night === day)
        XCTAssertEqual(backend.shapedCount, 4)
    }

    func testCanonicalEquivalencePreservesUTF16Positions() throws {
        let backend = LoomCoreTextBackend()
        let a = try XCTUnwrap(backend.coreLayout(LoomTextRequest("é", font: font), theme: .light))
        let b = try XCTUnwrap(backend.coreLayout(LoomTextRequest("e\u{301}", font: font), theme: .light))
        XCTAssertEqual(a.lineGeometry.first?.range.length, 1)
        XCTAssertEqual(b.lineGeometry.first?.range.length, 2)
        XCTAssertNil(a.offset(ofCharacter: -1))
        XCTAssertNil(a.offset(ofCharacter: 2))
        XCTAssertNotNil(b.offset(ofCharacter: 2))
    }

    func testBaselinePolicyParticipatesInCacheIdentity() throws {
        let backend = LoomCoreTextBackend()
        var request = LoomTextRequest("Body", font: FontSpec(size: 15))
        let aligned = try XCTUnwrap(backend.coreLayout(request, theme: .light))
        request.alignsToSystemBaseline = false
        let native = try XCTUnwrap(backend.coreLayout(request, theme: .light))
        XCTAssertFalse(aligned === native)
        XCTAssertEqual(native.lineGeometry.first?.origin.y, native.lineHeight - 2 * floor(native.lineHeight * 0.12))
    }

    func testWrappingBeforeTruncationPreservesLineLimitAndGlyphCount() throws {
        let backend = LoomCoreTextBackend()
        var request = LoomTextRequest("A", font: FontSpec(size: 13), maxWidth: 155, lineLimit: 2)
        request.wrapsBeforeTruncating = true
        let short = try XCTUnwrap(backend.coreLayout(request, theme: .light))
        XCTAssertEqual(short.lineGeometry.first?.glyphCount, 1)
        XCTAssertFalse(short.truncated)
        request.text = LoomParsedSpans(plain: String(repeating: "Read more about this story. ", count: 10))
        let long = try XCTUnwrap(backend.coreLayout(request, theme: .light))
        XCTAssertEqual(long.lineGeometry.count, 2)
        XCTAssertTrue(long.truncated)
        XCTAssertLessThanOrEqual(long.size.width, request.maxWidth)
        request.wrapsBeforeTruncating = false
        XCTAssertFalse(long === backend.coreLayout(request, theme: .light))
    }

    func testDisabledCacheRetainsNoLayouts() {
        let backend = LoomCoreTextBackend(layoutLimit: 0)
        XCTAssertNotNil(backend.coreLayout(LoomTextRequest("Hello", font: font), theme: .light))
        XCTAssertEqual(backend.cachedLayouts, 0)
    }

    func testCacheStaysBounded() {
        let backend = LoomCoreTextBackend(layoutLimit: 4, costLimit: .max, widthLimit: 4)
        for index in 0 ..< 40 {
            XCTAssertNotNil(backend.coreLayout(LoomTextRequest("Row \(index)", font: font, maxWidth: 200), theme: .light))
            _ = backend.width("Row \(index)", font: font, trailingWhitespace: true, palette: LoomTheme.light)
        }
        XCTAssertLessThanOrEqual(backend.cachedLayouts, 8)
        XCTAssertNotNil(backend.coreLayout(LoomTextRequest("Row 39", font: font, maxWidth: 200), theme: .light))
        XCTAssertEqual(backend.shapedCount, 40)
        let small = LoomCoreTextBackend(layoutLimit: 1000, costLimit: 1, widthLimit: 4)
        for index in 0 ..< 10 { _ = small.coreLayout(LoomTextRequest("Row \(index)", font: font, maxWidth: 200), theme: .light) }
        XCTAssertLessThanOrEqual(small.cachedLayouts, 2)
    }

    func testTruncationGeometryAndHitTesting() throws {
        let backend = LoomCoreTextBackend()
        let text = "A caption that is much too long for its row"
        let layout = try XCTUnwrap(backend.coreLayout(LoomTextRequest(text, font: font, maxWidth: 80, lineLimit: 1), theme: .light))
        XCTAssertTrue(layout.truncated)
        XCTAssertEqual(layout.lineGeometry.count, 1)
        XCTAssertLessThanOrEqual(layout.lineGeometry[0].width, 80)
        XCTAssertFalse(layout.lineGeometry[0].rightToLeft)
        XCTAssertEqual(layout.characterIndex(at: CGPoint(x: -5, y: 0)), 0)
        XCTAssertEqual(layout.offset(ofCharacter: 0)?.x, layout.lineGeometry[0].origin.x)

        let wrapped = try XCTUnwrap(backend.coreLayout(LoomTextRequest(text, font: font, maxWidth: 80), theme: .light))
        XCTAssertFalse(wrapped.truncated)
        XCTAssertGreaterThan(wrapped.lineGeometry.count, 2)
        let second = wrapped.lineGeometry[1]
        XCTAssertEqual(wrapped.offset(ofCharacter: second.range.location), second.origin)
        XCTAssertEqual(wrapped.characterIndex(at: CGPoint(x: 0, y: second.origin.y)), second.range.location)
        XCTAssertEqual(wrapped.lineGeometry.map(\.range.length).reduce(0, +), (text as NSString).length)

        let rtl = try XCTUnwrap(backend.coreLayout(LoomTextRequest("כותרת", font: font, maxWidth: 200), theme: .light))
        XCTAssertTrue(rtl.lineGeometry[0].rightToLeft)
    }

    func testDrawingPaintsTheLines() throws {
        let layout = try XCTUnwrap(LoomCoreTextBackend().coreLayout(LoomTextRequest("Ink", font: font, color: .rgba(0x000000ff), maxWidth: 100), theme: .light))
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        layout.draw(in: context, at: CGPoint(x: 0, y: 4))
        let image = try XCTUnwrap(context.makeImage())
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertTrue(pixels.contains { $0 != 0 })
    }

    func testHostSizeAndWidthMatchCoreText() {
        for text in ["Badge", "12 345", "Night mode  "] {
            let attributed = NSAttributedString(string: text, attributes: [.font: LoomTextMetrics.font(font)])
            let line = CTLineCreateWithAttributedString(attributed)
            XCTAssertEqual(LoomTextMetrics.width(text, font: font), CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
            XCTAssertEqual(LoomTextMetrics.width(text, font: font, trailingWhitespace: false),
                           CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
            XCTAssertEqual(LoomTextMetrics.hostSize(text, font: font, maxWidth: 60, lineLimit: 2),
                           TextSystem.shapeAttributedText(attributed, maxWidth: 60, alignment: .natural, lineLimit: 2)?.size)
        }
    }

    func testNativeFacesStyleRunsWithTheHostFontsAndInks() throws {
        let backend = LoomCoreTextBackend()
        let base = NSFont.systemFont(ofSize: 13)
        let faces = LoomCoreTextBackend.NativeFaces(bold: .boldSystemFont(ofSize: 13), italic: NSFont(name: "Georgia-Italic", size: 13)!,
                                                    boldItalic: NSFont(name: "Georgia-BoldItalic", size: 13)!, mono: .monospacedSystemFont(ofSize: 13, weight: .regular),
                                                    inks: ["link": .systemRed, "code": .systemGreen])
        var bold = LoomRun(location: 0, length: 4)
        bold.weight = "bold"
        var both = LoomRun(location: 5, length: 4)
        both.weight = "bold"
        both.italic = true
        both.underline = true
        var link = LoomRun(location: 10, length: 4)
        link.link = "l0"
        var code = LoomRun(location: 15, length: 4)
        code.mono = true
        code.color = .token("code")
        let spans = LoomParsedSpans(LoomRichText(string: "bold both link code", runs: [bold, both, link, code]))
        let request = LoomTextRequest(text: spans, font: font, maxWidth: 400)
        XCTAssertNil(backend.coreLayout(request, theme: .light, nativeFont: base, nativeInk: .black))
        let layout = try XCTUnwrap(backend.coreLayout(request, theme: .light, nativeFont: base, nativeInk: .black, nativeFaces: faces))
        let text = try XCTUnwrap(layout.selectionText)
        XCTAssertEqual(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, faces.bold)
        XCTAssertEqual(text.attribute(.font, at: 5, effectiveRange: nil) as? NSFont, faces.boldItalic)
        XCTAssertNotNil(text.attribute(.underlineStyle, at: 5, effectiveRange: nil))
        var struck = LoomRun(location: 0, length: 4)
        struck.strike = true
        let strikes = LoomParsedSpans(LoomRichText(string: "bold", runs: [struck]))
        let native = try XCTUnwrap(backend.coreLayout(LoomTextRequest(text: strikes, font: font, maxWidth: 400), theme: .light, nativeFont: base, nativeInk: .black, nativeFaces: faces))
        XCTAssertNil(native.selectionText?.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
        let drawn = try XCTUnwrap(backend.coreLayout(LoomTextRequest(text: strikes, font: font, maxWidth: 400), theme: .light, nativeFont: base, nativeInk: .black))
        XCTAssertNotNil(drawn.selectionText?.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
        XCTAssertEqual((text.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? NSColor)?.cgColor, .systemRed)
        XCTAssertEqual(text.attribute(.font, at: 15, effectiveRange: nil) as? NSFont, faces.mono)
        XCTAssertEqual((text.attribute(.foregroundColor, at: 15, effectiveRange: nil) as? NSColor)?.cgColor, .systemGreen)
        XCTAssertEqual(text.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor, .black)
        XCTAssertEqual(layout.host.links.map(\.target), ["l0"])
        let filled = layout.host.withFills([(CGRect(x: 0, y: 0, width: 4, height: 1), NSColor.black.cgColor)],
                                           backgroundFills: [(CGRect(x: 0, y: 2, width: 4, height: 1), NSColor.black.cgColor)])
        XCTAssertEqual(filled.fills.map(\.rect), [CGRect(x: 0, y: 0, width: 4, height: 1)])
        XCTAssertEqual(filled.backgroundFills.map(\.rect), [CGRect(x: 0, y: 2, width: 4, height: 1)])
        let title = NSFont.systemFont(ofSize: 15, weight: .medium)
        let named = LoomCoreTextBackend.NativeFaces(bold: faces.bold, italic: faces.italic, boldItalic: faces.boldItalic, mono: faces.mono, named: ["title": title])
        var titled = LoomRun(location: 0, length: 5)
        titled.fontName = "title"
        titled.weight = "bold"
        var unknown = LoomRun(location: 6, length: 4)
        unknown.fontName = "missing"
        unknown.weight = "bold"
        let mixed = LoomParsedSpans(LoomRichText(string: "Title body", runs: [titled, unknown]))
        let shaped = try XCTUnwrap(backend.coreLayout(LoomTextRequest(text: mixed, font: font, maxWidth: 400), theme: .light, nativeFont: base, nativeInk: .black, nativeFaces: named))
        XCTAssertEqual(shaped.selectionText?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, title)
        XCTAssertEqual(shaped.selectionText?.attribute(.font, at: 6, effectiveRange: nil) as? NSFont, faces.bold)
    }
}

final class PreparedTextSharingTests: XCTestCase {
    private func renderPixels(_ box: TextBox, width: CGFloat = 240, height: CGFloat = 64) throws -> Data {
        let image = try XCTUnwrap(TextRasterizer.draw(
            box,
            color: LoomTheme.rgb(0x112233),
            size: CGSize(width: width, height: height),
            scale: 2,
            inset: Insets(),
            align: .start,
            space: LoomRasterSpace.sRGB
        ))
        return try XCTUnwrap(image.dataProvider?.data as Data?)
    }

    private func assertBoxParity(_ actual: TextBox, _ expected: TextBox, width: CGFloat = 240, height: CGFloat = 64, label: String) throws {
        XCTAssertEqual(actual.size, expected.size, label)
        XCTAssertEqual(actual.origins, expected.origins, label)
        XCTAssertEqual(actual.truncated, expected.truncated, label)
        XCTAssertEqual(actual.wrapped, expected.wrapped, label)
        XCTAssertEqual(actual.lineHeight, expected.lineHeight, label)
        XCTAssertEqual(actual.lines.count, expected.lines.count, label)
        XCTAssertEqual(actual.drawnGlyphs, expected.drawnGlyphs, label)
        XCTAssertEqual(actual.drawnPositions, expected.drawnPositions, label)
        XCTAssertEqual(actual.inks, expected.inks, label)
        XCTAssertEqual(actual.backgroundInks, expected.backgroundInks, label)
        XCTAssertEqual(actual.emojis.count, expected.emojis.count, label)
        XCTAssertEqual(try renderPixels(actual, width: width, height: height), try renderPixels(expected, width: width, height: height), label)
    }

    private func richSpans() -> Value {
        .list([
            .record(["text": .string("Match ")]),
            .record(["text": .string("highlighted"), "color": .string("accent"), "weight": .string("semibold"), "background": .string("accent")]),
            .record(["text": .string(" preview with ")]),
            .record(["text": .string("link"), "link": .string("https://telegram.org")]),
            .record(["text": .string(" and trailing words that wrap or truncate nicely")]),
        ])
    }

    private func emojiSpans() -> Value {
        .list([
            .record(["text": .string("Hello ")]),
            .record(["text": .string("🔥"), "emoji": .string("emoji:1")]),
            .record(["text": .string(" world with ")]),
            .record(["text": .string("✨"), "emoji": .string("emoji:2")]),
            .record(["text": .string(" custom emoji and ")]),
            .record(["text": .string("bold"), "weight": .string("bold"), "color": .string("accent")]),
            .record(["text": .string(" ")]),
            .record(["text": .string("🚀"), "emoji": .string("emoji:3")]),
            .record(["text": .string(" across lines")]),
        ])
    }

    func testPrepareWithSharedGroupsMatchesSerialLayoutAndMergesDuplicateWidths() throws {
        let prepared = TextSystem(theme: .light)
        prepared.sharedBoxes = nil
        let direct = TextSystem(theme: .light)
        direct.sharedBoxes = nil

        let spans = richSpans()
        let emojis = emojiSpans()
        let keys: [TextKey] = [
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, ink: .token("text"), spans: spans),
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 2, align: .start, strike: false, underline: false, ink: .token("text"), spans: spans),
            TextKey(text: "", font: FontSpec(size: 15), lineLimit: 0, align: .start, strike: false, underline: false, ink: .token("text"), spans: emojis),
            TextKey(text: "**Bold** and [a link](https://telegram.org) in a long preview sentence", font: FontSpec(size: 13), lineLimit: 1, align: .start, strike: false, underline: false, markdown: "bold", ink: .token("text"), boldInk: .token("accent")),
            TextKey(text: "**Bold** and [a link](https://telegram.org) in a long wrapped sentence", font: FontSpec(size: 13), lineLimit: 2, align: .center, strike: false, underline: false, markdown: "bold", ink: .token("text"), boldInk: .token("accent")),
            TextKey(text: "مرحبا بالعالم 123 — café 👩🏽‍💻 with trailing words", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, naturalAlignment: true),
            TextKey(text: "First line\nSecond line with extra words to wrap", font: FontSpec(size: 13), lineLimit: 2, align: .start, strike: false, underline: false),
            TextKey(text: "Short", font: FontSpec(size: 13), lineLimit: 1, align: .end, strike: false, underline: false),
        ]

        var jobs: [(key: TextKey, widths: [CGFloat])] = keys.map { ($0, [140]) }
        jobs.append((keys[0], [140, 84]))
        jobs.append((keys[1], [96]))
        jobs.append((keys[3], [72]))

        prepared.prepare(jobs)

        let checkWidths: [Int: [CGFloat]] = [
            0: [.greatestFiniteMagnitude, 140, 84],
            1: [.greatestFiniteMagnitude, 140, 96],
            2: [.greatestFiniteMagnitude, 140],
            3: [.greatestFiniteMagnitude, 140, 72],
            4: [.greatestFiniteMagnitude, 140],
            5: [.greatestFiniteMagnitude, 140],
            6: [.greatestFiniteMagnitude, 140],
            7: [.greatestFiniteMagnitude, 140],
        ]

        for (index, widths) in checkWidths.sorted(by: { $0.key < $1.key }) {
            let key = keys[index]
            for width in widths {
                let actual = try XCTUnwrap(prepared.cachedBox(key, width: width), "missing prepared box \(index) @\(width)")
                let expected = try XCTUnwrap(direct.layout(key, width: width, generation: nil))
                try assertBoxParity(actual, expected, width: 240, height: 120, label: "key \(index) @\(width)")
            }
        }
    }

    func testTruncateNaturalMatchesColdShapingAcrossRichSpansAlignmentsAndThemeRecolor() throws {
        let warm = TextSystem(theme: .light)
        warm.sharedBoxes = nil
        let cold = TextSystem(theme: .light)
        cold.sharedBoxes = nil

        let spans = richSpans()
        let cases: [TextKey] = [
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, ink: .token("text"), spans: spans, truncation: 0),
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 1, align: .center, strike: false, underline: false, ink: .token("text"), spans: spans, truncation: 1),
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 1, align: .end, strike: false, underline: false, ink: .token("text"), spans: spans, truncation: 2),
            TextKey(text: "**Bold** headline with a [link](https://telegram.org) that truncates", font: FontSpec(size: 13), lineLimit: 1, align: .start, strike: false, underline: false, markdown: "bold", ink: .token("text"), boldInk: .token("accent"), truncation: 0),
            TextKey(text: "مرحبا بالعالم 123 — long arabic title for truncation", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, naturalAlignment: true),
        ]

        for (i, key) in cases.enumerated() {
            let natural = warm.box(for: key)
            let fullLine = try XCTUnwrap(natural.lines.first)
            for width: CGFloat in [12, 48, 96, 150] {
                let actual = try XCTUnwrap(warm.layout(key, width: width, generation: nil))
                let expected = try XCTUnwrap(cold.layout(key, width: width, generation: nil))
                try assertBoxParity(actual, expected, label: "truncateNatural \(i) @\(width)")
                if width >= 48 && actual.truncated {
                    XCTAssertTrue(actual.truncationSource === fullLine, "expected fast truncation reuse for case \(i) @\(width)")
                }
            }
        }

        let themedKey = cases[0]
        _ = warm.box(for: themedKey)
        warm.theme = .dark
        let recoloredNatural = try XCTUnwrap(warm.cachedBox(themedKey, width: .greatestFiniteMagnitude))
        XCTAssertNotNil(recoloredNatural.inkColors)
        let darkWarm = try XCTUnwrap(warm.layout(themedKey, width: 88, generation: nil))
        let darkCold = TextSystem(theme: .dark)
        darkCold.sharedBoxes = nil
        let darkExpected = try XCTUnwrap(darkCold.layout(themedKey, width: 88, generation: nil))
        try assertBoxParity(darkWarm, darkExpected, label: "recolored dark truncation")
    }

    func testRichLabelEmojiInternedAttributesMatchOverlappingFallback() throws {
        let theme = LoomTheme.light
        let font = theme.font(FontSpec(size: 15))
        let style = LoomCoreTextBackend.Style(font: font)
        let key = TextKey(text: "", font: FontSpec(size: 15), lineLimit: 0, align: .start, strike: false, underline: false, ink: .token("text"), spans: emojiSpans())
        let rich = TextSystem.spanText(key.spans, markdown: "", boldInk: nil)
        let built = LoomCoreTextBackend.richLabel(rich, key, style, font, theme: theme, scale: 2)
        let storage = built.label.bridged
        for emoji in rich.emojis {
            let attrs = storage.attributes(at: emoji.range.location, effectiveRange: nil)
            XCTAssertEqual(LoomCoreTextBackend.foregroundColor(attrs as NSDictionary), .clear)
            XCTAssertNil(attrs[LoomCoreTextBackend.inkKey])
            XCTAssertEqual((attrs[.font] as? NSFont)?.pointSize, font.pointSize)
        }
        let plainAttrs = storage.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual(LoomCoreTextBackend.foregroundColor(plainAttrs as NSDictionary), theme.colors["text"])
        XCTAssertEqual(plainAttrs[LoomCoreTextBackend.inkKey] as? Int, 0)

        var styledEmoji = LoomRun(location: 0, length: 2)
        styledEmoji.emoji = "emoji:styled"
        styledEmoji.weight = "bold"
        styledEmoji.underline = true
        let styledRich = LoomRichText(string: "🔥x", runs: [styledEmoji])
        let styledBuilt = LoomCoreTextBackend.richLabel(styledRich, key, style, font, theme: theme, scale: 2)
        let styledAttrs = styledBuilt.label.bridged.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual(LoomCoreTextBackend.foregroundColor(styledAttrs as NSDictionary), .clear)
        XCTAssertNil(styledAttrs[LoomCoreTextBackend.inkKey])
        XCTAssertEqual(styledAttrs[LoomCoreTextBackend.underlineKey] as? Bool, true)
    }

    func testColouredRunsDrawLikeNativeColoursWithoutMakingAColourPerRun() throws {
        var light = LoomTheme.light
        light.colors["accent"] = CGColor(colorSpace: try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)), components: [0.1234567, 0.4, 0.9, 0.7])
        light.colors["link"] = CGColor(gray: 0.4, alpha: 0.6)
        let colors: [Value] = [.null, .null, "accent", "red", "text@0.3", "accent@0.35", "#12345678", "#2e73b8", "clear"]
        let font = FontSpec(size: 13)
        for (index, theme) in [light, LoomTheme.dark].enumerated() {
            let base = theme.font(font), style = LoomCoreTextBackend.Style(font: base)
            for step in 0..<60 {
                let spans = Value.list((0..<6).map { word in
                    let pick = step * 7 + word * 5 + index
                    var span: [String: Value] = ["text": .string(["Aa ", "fi ", "Щ ", "שלום ", "12 ", "🔥"][(step + word) % 6]), "color": colors[pick % colors.count]]
                    if pick % 11 == 0 { span["link"] = "x" }
                    if pick % 13 == 0 { span["emoji"] = "5" }
                    if pick % 5 == 0 { span["weight"] = "bold" }
                    if pick % 4 == 0 { span["strike"] = true }
                    return .record(LoomRecord(span))
                })
                let key = TextKey(text: "", font: font, lineLimit: 0, align: .start, strike: false, underline: false, ink: .token("accent"), spans: spans)
                let label = LoomCoreTextBackend.richLabel(TextSystem.spanText(spans, markdown: "", boldInk: nil), key, style, base, theme: theme, scale: 2).label
                let native = NSMutableAttributedString(attributedString: label.bridged)
                label.bridged.enumerateAttributes(in: NSRange(location: 0, length: label.length)) { attributes, range, _ in
                    guard let color = LoomCoreTextBackend.foregroundColor(attributes as NSDictionary) else { return }
                    XCTAssertTrue(color === LoomCoreTextBackend.foregroundColor(attributes as NSDictionary), "a run hands out one colour, not a new one each time")
                    XCTAssertNil(attributes[.foregroundColor])
                    native.removeAttribute(LoomCoreTextBackend.colorKey, range: range)
                    native.addAttribute(.foregroundColor, value: color.native, range: range)
                }
                XCTAssertEqual(try pixels(label.line), try pixels(CTLineCreateWithAttributedString(native)), "\(spans)")
            }
        }
    }

    private func pixels(_ line: CTLine) throws -> Data {
        let context = try XCTUnwrap(LoomRasterSpace.context(width: 400, height: 40, space: LoomRasterSpace.sRGB))
        context.scaleBy(x: 2, y: 2)
        context.textPosition = CGPoint(x: 2, y: 5)
        CTLineDraw(line, context)
        return try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)
    }

    func testRichLabelsNameTheirInksHiddenBackgroundsAndPicturePlaceholders() throws {
        var theme = LoomTheme.light
        theme.colors["wash"] = LoomTheme.rgb(0xff0000, 0)
        let font = FontSpec(size: 13), base = theme.font(font), style = LoomCoreTextBackend.Style(font: base)
        func built(_ spans: [[String: Value]]) -> (label: LoomCoreTextBackend.Label, inks: [TextInk], used: Set<Int>, hidden: Bool) {
            let spans = Value.list(spans.map { .record(LoomRecord($0)) })
            let key = TextKey(text: "", font: font, lineLimit: 0, align: .start, strike: false, underline: false, ink: .token("text"), spans: spans)
            let made = LoomCoreTextBackend.richLabel(TextSystem.spanText(spans, markdown: "", boldInk: nil), key, style, base, theme: theme, scale: 2)
            var used = Set<Int>()
            made.label.collectInks(&used, limit: made.inks.count)
            return (made.label, made.inks, used, made.hiddenBackground)
        }
        for (background, hidden) in [("wash", true), ("#ff000000", false), ("red", false)] {
            XCTAssertEqual(built([["text": "a", "background": .string(background)]]).hidden, hidden, background)
        }
        let coloured = built([["text": "ab", "color": "red"], ["text": "c", "color": "blue"]])
        XCTAssertEqual(Set(coloured.used.map { coloured.inks[$0].ref }), [.token("red"), .token("blue")])
        let picture = built([["text": "#", "image": "none"], ["text": "c", "color": "blue"]])
        XCTAssertEqual(LoomCoreTextBackend.foregroundColor(picture.label.bridged.attributes(at: 0, effectiveRange: nil) as NSDictionary), .clear)

        let key = TextKey(text: "", font: font, lineLimit: 0, align: .start, strike: false, underline: false, markdown: "bold", ink: .token("text"), boldInk: .token("red"))
        var inks: [TextInk] = []
        let bold = LoomCoreTextBackend.markdown(LoomMarkdown.parse("a **b**"), key: key, style: style, theme: theme, inks: &inks).bridged.attributes(at: 2, effectiveRange: nil)
        XCTAssertEqual(LoomCoreTextBackend.foregroundColor(bold as NSDictionary), theme.colors["red"])
        XCTAssertEqual((bold[LoomCoreTextBackend.inkKey] as? Int).map { inks[$0].ref }, .token("red"))
    }

    func testANewForegroundReplacesEitherKindOfColour() throws {
        let font = NSFont.systemFont(ofSize: 20), all = NSRange(location: 0, length: 2)
        let marked = NSAttributedString.Key("mark")
        for key in [NSAttributedString.Key.foregroundColor, LoomCoreTextBackend.colorKey] {
            let label = LoomCoreTextBackend.Label(input: NSAttributedString(string: "Ab", attributes: [
                .font: font, key: key == .foregroundColor ? NSColor.red as Any : CGColor.red, marked: NSColor.blue,
            ]))
            let blue = NSAttributedString(string: "Ab", attributes: [.font: font, .foregroundColor: NSColor.blue])
            XCTAssertEqual(try pixels(label.replacingForeground(.blue).line), try pixels(CTLineCreateWithAttributedString(blue)))
            XCTAssertEqual(try pixels(label.replacingForeground(withAttribute: "mark").line), try pixels(CTLineCreateWithAttributedString(blue)))
            XCTAssertFalse(try pixels(label.hidingGlyphs(in: [all]).line).contains { $0 != 0 })
        }
    }

    func testLabelFastASCIIAndNewlinePredicates() {
        let font = NSFont.systemFont(ofSize: 13)
        XCTAssertTrue(LoomCoreTextBackend.Label("Hello", font: font).startsWithLetter)
        XCTAssertTrue(LoomCoreTextBackend.Label("Привет", font: font).startsWithLetter)
        XCTAssertFalse(LoomCoreTextBackend.Label("123", font: font).startsWithLetter)
        XCTAssertFalse(LoomCoreTextBackend.Label("", font: font).startsWithLetter)
        XCTAssertFalse(LoomCoreTextBackend.Label("Single line", font: font).containsNewline)
        XCTAssertTrue(LoomCoreTextBackend.Label("Line 1\nLine 2", font: font).containsNewline)
        XCTAssertTrue(LoomCoreTextBackend.Label("Line 1\rLine 2", font: font).containsNewline)
        XCTAssertTrue(LoomCoreTextBackend.Label("Line 1\u{2028}Line 2", font: font).containsNewline)
        for unit in (UInt16(0)...0x3000).filter({ $0 < 0x100 || $0 > 0x2000 }) + [0xFEFF, 0xFFFF] {
            guard let scalar = Unicode.Scalar(unit) else { continue }
            XCTAssertEqual(LoomCoreTextBackend.Label("a\(scalar)b", font: font).containsNewline, CharacterSet.newlines.contains(scalar), "\(unit)")
        }
        XCTAssertFalse(LoomCoreTextBackend.Label("a\u{1000A}😀b", font: font).containsNewline)
        XCTAssertFalse(LoomCoreTextBackend.Label("", font: font).containsNewline)
    }

    func testPrepareDeferredLearnsWrappedWidthsExceptDuringLiveResize() throws {
        let doc = try Document(data: LoomCompiler.compile("""
        VStack(alignment: .leading) {
            Text("A sufficiently long sentence that definitely wraps when constrained to a narrow column").id("long")
            Text("Hi").id("short")
        }.frame(width: 120)
        """).encoded())
        let view = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 120, height: 200))
        view.updateNow()
        let long = try XCTUnwrap(view.element(id: "long"))
        let short = try XCTUnwrap(view.element(id: "short"))
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        let longKey = TextSystem.key(text: long.style.text, like: long)
        let shortKey = TextSystem.key(text: short.style.text, like: short)

        system.setLiveResizing(true)
        system.prepare([(longKey, [90]), (shortKey, [90])], exact: Set([0, 1]))
        system.learnWrappedWidth(long.node, longKey, 90)
        system.learnWrappedWidth(short.node, shortKey, 90)
        XCTAssertEqual(system.learnedWidths(long.node), [])
        XCTAssertEqual(system.learnedWidths(short.node), [])

        system.setLiveResizing(false)
        system.learnWrappedWidth(long.node, longKey, 90)
        system.learnWrappedWidth(short.node, shortKey, 90)
        XCTAssertEqual(system.learnedWidths(long.node), [90])
        XCTAssertEqual(system.learnedWidths(short.node), [])
    }

    func testPlainEllipsisCacheHandlesManyFontsAndReset() throws {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        for step in 0..<72 {
            let size = CGFloat(10 + step)
            let key = TextKey(
                text: "A long preview string that always truncates across every font size in this test",
                font: FontSpec(size: size, weight: step.isMultiple(of: 2) ? "regular" : "semibold"),
                lineLimit: 1,
                align: .start,
                strike: false,
                underline: false
            )
            let box = try XCTUnwrap(system.layout(key, width: 80, generation: nil))
            XCTAssertTrue(box.truncated)
            let line = try XCTUnwrap(box.lines.first)
            let runs = try XCTUnwrap(CTLineGetGlyphRuns(line) as? [CTRun])
            let token = try XCTUnwrap(runs.first { (CTRunGetAttributes($0) as NSDictionary)[LoomCoreTextBackend.truncationTokenKey.rawValue] != nil })
            let tokenFont = try XCTUnwrap((CTRunGetAttributes(token) as NSDictionary)[kCTFontAttributeName as String] as? NSFont)
            XCTAssertEqual(tokenFont.pointSize, size, accuracy: 0.01)
        }
        system.reset()
        let afterResetKey = TextKey(text: "A long preview string that truncates after reset", font: FontSpec(size: 16), lineLimit: 1, align: .start, strike: false, underline: false)
        let box = try XCTUnwrap(system.layout(afterResetKey, width: 60, generation: nil))
        XCTAssertTrue(box.truncated)
    }

    func testCoreTextBackendForegroundColorAndFieldMetrics() throws {
        let cg = CGColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.8)
        let ns = NSColor(srgbRed: 0.7, green: 0.3, blue: 0.1, alpha: 1.0)
        let cgAttrs: NSDictionary = [kCTForegroundColorAttributeName as NSString: cg]
        let nsAttrs: NSDictionary = [NSAttributedString.Key.foregroundColor.rawValue as NSString: ns]
        XCTAssertEqual(LoomCoreTextBackend.foregroundColor(cgAttrs), cg)
        XCTAssertEqual(LoomCoreTextBackend.foregroundColor(nsAttrs), ns.cgColor)
        XCTAssertNil(LoomCoreTextBackend.foregroundColor([:]))

        let font = LoomTheme.light.font(FontSpec(size: 14))
        let metrics = try XCTUnwrap(TextSystem.fieldMetrics(font))
        XCTAssertGreaterThan(metrics.height, 0)
        XCTAssertGreaterThan(metrics.baseline, 0)
        XCTAssertLessThanOrEqual(metrics.baseline, metrics.height)
    }

    func testPrepareKeepsTheRequestedUnicodeIndices() throws {
        var theme = LoomTheme.light
        theme.nativeFonts["nativeCaption"] = NSFont.systemFont(ofSize: 13)
        let system = TextSystem(theme: theme)
        system.sharedBoxes = nil
        var key = TextKey(text: "Caf\u{e9} with friends", font: FontSpec(style: "nativeCaption"), lineLimit: 1, align: .start, strike: false, underline: false)
        let natural = system.box(for: key)
        defer { withExtendedLifetime(natural) {} }
        key.text = "Cafe\u{301} with friends"
        system.prepare([(key: key, widths: [44])])
        let source = try XCTUnwrap(system.cachedBox(key, width: 44)?.truncationSource)
        XCTAssertEqual(CTLineGetStringRange(source).length, key.text.utf16.count)
    }
}

final class CaretOffsetTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ state >> 29
        }
        mutating func pick<T>(_ values: [T]) -> T { values[Int.random(in: values.indices, using: &self)] }
        mutating func chance(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &self) < share }
    }

    private static let latin = ["the", "meeting", "To", "AVATAR", "office", "fi", "Wave,", "y.", "(ok)", "12:45", "naïve", "Zoë", "—", "…", "it’s", "«да»", "L’Oréal", "x=1;", "->"]
    private static let cyrillic = ["привет", "завтра", "в", "девять", "Где", "ТУ", "Ёж", "Україна", "р.", "к,"]
    private static let marks = ["e\u{301}clair", "a\u{308}\u{323}b", "и\u{306}", "o\u{338}", "\u{301}", "x\u{20DD}", "е\u{483}"]
    private static let emoji = ["🙂", "👨‍👩‍👧", "🇧🇷", "🇺🇦🇧🇷", "👍🏽", "❤️", "🏳️‍🌈", "1️⃣", "☺︎", "🏴󠁧󠁢󠁥󠁮󠁧󠁿"]
    private static let rightToLeft = ["عندما", "نلتقي", "السلام", "שלום", "שָׁלוֹם", "مُحَمَّد", "٣٤٥"]
    private static let indic = ["नमस्ते", "क्षत्रिय", "ক্ষমা", "தமிழ்", "മലയാളം", "สวัสดี", "น้ำ", "ພາສາລາວ", "ខ្មែរ"]
    private static let eastAsian = ["日本語", "テスト", "「引用」", "。", "한국어", "\u{1112}\u{1161}\u{11AB}", "か\u{3099}", "（全角）", "中文，标点。"]
    private static let controls = ["\t", "\n", "\r\n", "\u{2028}", "\u{AD}", "\u{200B}", "\u{200D}", "\u{200E}", "\u{200F}", "\u{A0}", "\u{FEFF}", "\u{202B}abc\u{202C}", "\u{FFFC}"]
    private static let pools = [[latin], [latin, cyrillic], [latin, marks], [latin, emoji], [latin, rightToLeft], [rightToLeft], [latin, indic], [latin, eastAsian], [latin, controls], [latin, cyrillic, marks, emoji, rightToLeft, indic, eastAsian, controls]]

    private static let fonts: [LoomFont] = {
        let sizes: [CGFloat] = [9, 11, 12, 13, 13.3, 14, 15.75, 17, 24]
        let system = sizes.flatMap { size -> [LoomFont] in
            let font = LoomFont.systemFont(ofSize: size), bold = LoomFont.systemFont(ofSize: size, weight: .bold)
            return [font, bold, font.italicized(), font.loomRounded(size: size) ?? font, NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), NSFont.userFixedPitchFont(ofSize: size) ?? font]
        }
        let named = ["Helvetica", "HelveticaNeue-Bold", "TimesNewRomanPSMT", "Georgia", "Menlo-Regular", "HoeflerText-Regular", "Zapfino", "Avenir-Book", "GeezaPro", "PingFangSC-Regular", "Skia-Regular"]
        return system + named.compactMap { NSFont(name: $0, size: 13) }
    }()

    private func randomText(_ random: inout Seeded) -> NSMutableAttributedString {
        let isTracked = random.chance(0.1)
        let pool = isTracked ? [Self.latin] : random.pick(Self.pools), font = random.pick(Self.fonts)
        let text = NSMutableAttributedString()
        for _ in 0..<Int.random(in: 1...10, using: &random) {
            text.append(NSAttributedString(string: random.pick(random.pick(pool)) + (random.chance(0.85) ? " " : ""), attributes: [.font: font]))
        }
        func part(_ random: inout Seeded) -> NSRange {
            let start = Int.random(in: 0..<text.length, using: &random)
            return NSRange(location: start, length: Int.random(in: 1...text.length - start, using: &random))
        }
        func character(_ random: inout Seeded) -> NSRange { NSRange(location: Int.random(in: 0..<text.length, using: &random), length: 1) }
        if random.chance(0.5) { text.addAttribute(.foregroundColor, value: NSColor.red, range: part(&random)) }
        if random.chance(0.2) { text.addAttribute(.font, value: random.pick(Self.fonts), range: part(&random)) }
        if random.chance(0.15) { text.addAttribute(.kern, value: random.pick([-0.4, 0.5, 2.3] as [CGFloat]), range: part(&random)) }
        if random.chance(0.4) { for _ in 0..<2 { text.addAttribute(.kern, value: random.pick([4, 4, 10, 3.3, -20, 0] as [CGFloat]), range: character(&random)) } }
        if isTracked { text.addAttribute(NSAttributedString.Key(kCTTrackingAttributeName as String), value: random.pick([-0.4, 1] as [CGFloat]), range: part(&random)) }
        if random.chance(0.1) { text.addAttribute(.ligature, value: random.pick([0, 2]), range: part(&random)) }
        if random.chance(0.05) { text.addAttribute(.superscript, value: 1, range: part(&random)) }
        if random.chance(0.1), let attachment = Self.attachment(width: random.pick([0, 16, 21.5])) {
            text.insert(NSAttributedString(string: "\u{FFFC}", attributes: [.font: font, NSAttributedString.Key(kCTRunDelegateAttributeName as String): attachment]), at: character(&random).location)
        }
        if random.chance(0.1) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.baseWritingDirection = random.pick([.rightToLeft, .leftToRight])
            text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        }
        return text
    }

    private static func attachment(width: CGFloat) -> CTRunDelegate? {
        let widths: [CGFloat: CTRunDelegateGetWidthCallback] = [0: { _ in 0 }, 16: { _ in 16 }, 21.5: { _ in 21.5 }]
        guard let getWidth = widths[width] else { return nil }
        var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { _ in }, getAscent: { _ in 10 }, getDescent: { _ in 2 }, getWidth: getWidth)
        return CTRunDelegateCreate(&callbacks, nil)
    }

    private func ellipsis(_ token: String = "…", like text: NSAttributedString) -> CTLine {
        var attributes = text.attributes(at: 0, effectiveRange: nil)
        attributes[LoomCoreTextBackend.truncationTokenKey] = true
        attributes[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = nil
        return CTLineCreateWithAttributedString(NSAttributedString(string: token, attributes: attributes))
    }

    private func wrapped(_ text: NSAttributedString, width: Double) -> [CTLine] {
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        var lines: [CTLine] = [], start = 0
        while start < text.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, width))
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: min(count, text.length - start))))
            start += count
        }
        return lines
    }

    private func compare(_ line: CTLine, _ text: NSAttributedString, _ random: inout Seeded, file: StaticString = #filePath, line place: UInt = #line) -> (asked: Int, answered: Int) {
        let units = CTLineGetStringRange(line), end = units.location + units.length
        var pairs: [(start: Int, end: Int, answer: (start: CGFloat, end: CGFloat)?)] = []
        for start in units.location..<end {
            let stop = Int.random(in: start + 1...end, using: &random)
            pairs.append((start, stop, GlyphCarets(line, text: text.string as NSString).offsets(from: start, to: stop)))
        }
        var answered = 0
        for pair in pairs {
            guard let answer = pair.answer else { continue }
            answered += 1
            XCTAssertEqual(answer.start.bitPattern, CTLineGetOffsetForStringIndex(line, pair.start, nil).bitPattern, "\(pair) of \(units) in \(text)", file: file, line: place)
            XCTAssertEqual(answer.end.bitPattern, CTLineGetOffsetForStringIndex(line, pair.end, nil).bitPattern, "\(pair) of \(units) in \(text)", file: file, line: place)
        }
        return (pairs.count, answered)
    }

    func testOffsetsReadFromGlyphsAreTheOnesCoreTextReturns() {
        var random = Seeded(state: 11)
        var asked = 0, answered = 0
        for _ in 0..<600 {
            let text = randomText(&random)
            let whole = CTLineCreateWithAttributedString(text)
            let width = CTLineGetTypographicBounds(whole, nil, nil, nil)
            var lines = [whole] + wrapped(text, width: max(20, width * Double.random(in: 0.1...1, using: &random)))
            for mode in [CTLineTruncationType.end, .middle, .start] {
                CTLineCreateTruncatedLine(whole, width * Double.random(in: 0.2...1, using: &random), mode, ellipsis(like: text)).map { lines.append($0) }
            }
            for line in lines {
                let counts = compare(line, text, &random)
                asked += counts.asked
                answered += counts.answered
            }
        }
        XCTAssertGreaterThan(answered, asked / 10)
    }

    func testUnusualLinesKeepTheOffsetsOfCoreText() {
        var random = Seeded(state: 3)
        func text(_ string: String, _ font: LoomFont, _ attributes: [NSAttributedString.Key: Any] = [:], at range: NSRange? = nil) -> NSAttributedString {
            let text = NSMutableAttributedString(string: string, attributes: [.font: font])
            text.addAttributes(attributes, range: range ?? NSRange(location: 0, length: text.length))
            return text
        }
        let system = LoomFont.systemFont(ofSize: 13), rightToLeft = NSMutableParagraphStyle()
        rightToLeft.baseWritingDirection = .rightToLeft
        let samples = [
            text("To AVATAR Wave, fi", system),
            text("kerned to nothing", system, [.kern: CGFloat(-20)], at: NSRange(location: 9, length: 1)),
            text("a\u{200B}b \u{FEFF}c", system, [.kern: CGFloat(3)]),
            text("AVATAR To", NSFont(name: "Helvetica", size: 12) ?? system, [NSAttributedString.Key(kCTTrackingAttributeName as String): 0.5]),
            text("office fi ffi", NSFont(name: "HoeflerText-Regular", size: 14) ?? system, [.ligature: 2]),
            text("Yo ffi and", NSFont(name: "LaoMN-Bold", size: 9) ?? system, [.foregroundColor: NSColor.red], at: NSRange(location: 5, length: 5)),
            text("\u{1112}\u{1161}\u{11AB} and more", system, [.font: LoomFont.systemFont(ofSize: 15, weight: .bold)], at: NSRange(location: 2, length: 1)),
            text("fluffy \u{202B}abc\u{202C} \n more words here", system),
            text("only latin words ", system, [.paragraphStyle: rightToLeft]),
            text("ffi Trey \u{301} 12:45 a", NSFont(name: "Georgia", size: 13.3) ?? system, [.paragraphStyle: rightToLeft]),
            text("عندما the meeting moved ", system),
            text(" ", system, [.paragraphStyle: rightToLeft]),
            text("שלום  12:45 the word", system),
        ]
        for sample in samples {
            let whole = CTLineCreateWithAttributedString(sample), token = ellipsis(like: sample), typesetter = CTTypesetterCreateWithAttributedString(sample)
            var lines = (0..<sample.length).map { CTTypesetterCreateLine(typesetter, CFRange(location: $0, length: sample.length - $0)) }
            lines += (1...sample.length).map { CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: $0)) }
            for width in stride(from: 8.0, through: CTLineGetTypographicBounds(whole, nil, nil, nil), by: 3) {
                lines += wrapped(sample, width: width) + [CTLineCreateTruncatedLine(whole, width, .end, token) ?? token]
            }
            for line in lines { _ = compare(line, sample, &random) }
        }
    }

    func testLinesCutWithATokenOfSeveralCharactersKeepTheirOffsets() {
        var random = Seeded(state: 7)
        for sample in ["Notes", "To AVATAR Wave", "The meeting 🎉 moved", "Привет, завтра в девять"] {
            let text = NSAttributedString(string: sample, attributes: [.font: LoomFont.systemFont(ofSize: 13)]), whole = CTLineCreateWithAttributedString(text)
            for token in ["...", "… more", " (12)"].map({ ellipsis($0, like: text) }) {
                for type in [CTLineTruncationType.start, .middle, .end] {
                    for width in stride(from: 4.0, through: CTLineGetTypographicBounds(whole, nil, nil, nil), by: 2) {
                        guard let line = CTLineCreateTruncatedLine(whole, width, type, token) else { continue }
                        _ = compare(line, text, &random)
                    }
                }
            }
        }
    }

    func testLinesCutAtEveryWidthKeepTheirOffsets() {
        var random = Seeded(state: 5)
        let samples = ["Meeting notes: the office moved to Friday, please check your calendar", "Привет, завтра в девять встреча у станции", "The meeting 🎉 moved 👍🏽 to Thursday, عندما نلتقي at the station", "日本語 テスト with some words"]
        for (index, sample) in samples.enumerated() {
            for size in [13, 15.75] as [CGFloat] {
                let text = NSMutableAttributedString(string: sample, attributes: [.font: LoomFont.systemFont(ofSize: size)])
                text.addAttribute(.kern, value: CGFloat(4), range: NSRange(location: 3 + index, length: 1))
                text.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 8, length: 5))
                let whole = CTLineCreateWithAttributedString(text), token = ellipsis(like: text)
                for width in stride(from: 12.0, through: CTLineGetTypographicBounds(whole, nil, nil, nil) + 4, by: 5) {
                    for line in wrapped(text, width: width) + [CTLineCreateTruncatedLine(whole, width, .end, token) ?? token] { _ = compare(line, text, &random) }
                }
            }
        }
    }

    func testHighlightsOfLaidOutTextKeepTheirSpans() throws {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        for (text, padding) in [("station near the bridge, bring photos", 0), ("station near the bridge, bring photos", 4), ("station عندما نلتقي near", 0), ("station", 4)] {
            var key = TextKey(text: "", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
            key.spans = .list([
                .record(["text": .string("The meeting moved to the ")]),
                .record(["text": .string(text), "background": .string("accent@0.15"), "backgroundPadding": .int(padding)]),
                .record(["text": .string(" and coffee for everyone عندما نلتقي at the weekend")]),
            ])
            for width in stride(from: CGFloat(60), through: 420, by: 20) {
                let box = try XCTUnwrap(system.layout(key, width: width, generation: nil))
                let highlight = try XCTUnwrap(box.backgrounds.first).range
                for line in box.lines {
                    let part = NSIntersectionRange(highlight, line.characterRange)
                    guard part.length > 0 else { continue }
                    if padding == 0, !line.containsRightToLeft { XCTAssertNotNil(GlyphCarets(line, text: box.string).offsets(from: part.location, to: NSMaxRange(part))) }
                    XCTAssertEqual(box.visualSpans(part, in: line), line.visualSpans(part))
                }
            }
        }
    }

    func testColoursThatChangeBetweenPlainCharactersMoveNoGlyph() {
        func glyphs(_ line: CTLine) -> [(name: [Int], place: [CGFloat])] {
            line.glyphRuns.flatMap { run in
                var names = [CGGlyph](repeating: 0, count: run.glyphCount)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &names)
                return zip(names, run.glyphs).map { ([Int($0), $1.index], [$1.x, $1.advance]) }
            }
        }
        var random = Seeded(state: 17), kept = 0, refused = 0
        let fonts = Self.fonts.filter { $0.fontName.hasPrefix(".") }
        XCTAssertGreaterThan(fonts.count, 20)
        for _ in 0..<1_500 {
            let pool = random.pick(Self.pools)
            let string = (0..<Int.random(in: 1...12, using: &random)).map { _ in random.pick(random.pick(pool)) }.joined(separator: random.chance(0.9) ? " " : "")
            let plain = NSAttributedString(string: string, attributes: [.font: random.pick(fonts)]), text = string as NSString
            let borders = [Int.random(in: 0...plain.length, using: &random), Int.random(in: 0...plain.length, using: &random)].sorted()
            guard borders[0] < borders[1] else { continue }
            let painted = NSMutableAttributedString(attributedString: plain)
            painted.addAttribute(LoomCoreTextBackend.colorKey, value: CGColor(gray: 0, alpha: 1), range: NSRange(location: 0, length: plain.length))
            painted.addAttribute(LoomCoreTextBackend.colorKey, value: CGColor(gray: 1, alpha: 1), range: NSRange(location: borders[0], length: borders[1] - borders[0]))
            let inside = borders.filter { $0 > 0 && $0 < plain.length }, width = Double.random(in: 40...400, using: &random)
            guard LoomGlyphCaretRules.keepsGlyphs(recoloredAt: inside, in: string) else { refused += 1; continue }
            let lines = wrapped(plain, width: width), expected = wrapped(painted, width: width)
            guard lines.allSatisfy({ $0.keepsGlyphs(recoloredAt: inside, in: text) }) else { refused += 1; continue }
            kept += 1
            let label = "\(borders) of \(string.debugDescription) at \(width)", drawn = lines.flatMap(glyphs), colored = expected.flatMap(glyphs)
            XCTAssertEqual(lines.map(\.characterRange), expected.map(\.characterRange), label)
            XCTAssertEqual(drawn.map(\.name), colored.map(\.name), label)
            for (one, other) in zip(drawn.flatMap(\.place), colored.flatMap(\.place)) { XCTAssertEqual(one, other, accuracy: 0.0001, label) }
        }
        XCTAssertGreaterThan(kept, 300)
        XCTAssertGreaterThan(refused, 200)
    }

    func testColoursThatWouldBreakALigatureAreRefused() throws {
        let helvetica = try XCTUnwrap(NSFont(name: "Helvetica", size: 14))
        let line = LoomTypesetter.line("office", font: helvetica), text = "office" as NSString
        XCTAssertLessThan(line.glyphCount, 6)
        XCTAssertTrue(line.keepsGlyphs(recoloredAt: [1, 5], in: text))
        XCTAssertFalse(line.keepsGlyphs(recoloredAt: [3], in: text))
        let time = "meeting 12:45 ok" as NSString, whole = CTTypesetterCreateWithAttributedString(NSAttributedString(string: time as String, attributes: [.font: LoomFont.systemFont(ofSize: 14)]))
        for (start, kept) in [(0, true), (8, true), (10, false), (14, true)] {
            XCTAssertEqual(CTTypesetterCreateLine(whole, CFRange(location: start, length: 16 - start)).keepsGlyphs(recoloredAt: [15], in: time), kept, "\(start)")
        }
        XCTAssertTrue(LoomGlyphCaretRules.keepsGlyphs(recoloredAt: [1, 3], in: "office 👨‍👩‍👧 שלום\ntwo テスト"))
        for (string, border) in [("a👍🏽", 1), ("שלום", 2), ("テスト", 1), ("e\u{301}x", 1), ("a\u{200D}b", 2), ("x\ny", 1), ("a", 0), ("a", 1), ("office\u{AD}", 1), ("office \u{FEFF}", 1), ("office\t", 1), ("office \u{301}", 1), ("office\u{200D}", 1), ("office \u{200D}🎉", 1), ("🎉 שלום office", 9), ("office\n1 שלום", 1)] {
            XCTAssertFalse(LoomGlyphCaretRules.keepsGlyphs(recoloredAt: [border], in: string), string)
        }
    }

    func testAWiderWidthIsServedUntilAnotherWordFits() throws {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        func box(_ text: String, _ width: CGFloat) throws -> TextBox {
            let key = TextKey(text: text, font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
            return try XCTUnwrap(system.layout(key, width: width, generation: nil))
        }
        for width in stride(from: CGFloat(80), through: 300, by: 20) {
            let box = try box("The meeting moved to Thursday so please bring photos and coffee for everyone", width)
            let limits = zip(box.lines, box.lines.dropFirst()).map { line, next in
                let start = next.characterRange.location
                let word = box.string.substring(from: start).prefix { $0 != " " }.utf16.count
                return floor(line.metrics.width + CTLineGetOffsetForStringIndex(next, start + word, nil) - 2)
            }
            let limit = try XCTUnwrap(limits.min())
            for wider in stride(from: width + 1, through: width + 90, by: 1) { XCTAssertEqual(box.serves(wider), wider < limit) }
        }
        var lines = 0
        for width in stride(from: CGFloat(60), through: 260, by: 10) {
            let box = try box("عندما the meeting moved to Thursday نلتقي now", width)
            guard box.lines.dropFirst().contains(where: { CTLineGetOffsetForStringIndex($0, $0.characterRange.location, nil) >= 1 }) else { continue }
            XCTAssertFalse(box.serves(width + 1))
            lines += 1
        }
        XCTAssertGreaterThan(lines, 3)
    }

    func testCommonLinesAreAnsweredFromTheirGlyphs() {
        func answers(_ string: String, _ word: String, width: Double? = nil) -> Bool {
            let text = NSMutableAttributedString(string: string, attributes: [.font: LoomFont.systemFont(ofSize: 13)])
            let range = (string as NSString).range(of: word)
            text.addAttribute(.foregroundColor, value: NSColor.red, range: range)
            let whole = CTLineCreateWithAttributedString(text)
            let line = width.flatMap { CTLineCreateTruncatedLine(whole, $0, .end, ellipsis(like: text)) } ?? whole
            return GlyphCarets(line, text: string as NSString).offsets(from: range.location, to: NSMaxRange(range)) != nil
        }
        XCTAssertTrue(answers("the meeting moved to Thursday so please check your calendar", "Thursday"))
        XCTAssertTrue(answers("the meeting moved to Thursday so please check your calendar", "the"))
        XCTAssertTrue(answers("встреча завтра в девять", "завтра"))
        XCTAssertTrue(answers("bring 🎉 and 👨‍👩‍👧 to the station today", "station"))
        XCTAssertTrue(answers("the meeting عندما نلتقي", "meeting"))
        XCTAssertTrue(answers("the meeting moved to Thursday so please check your calendar", "meeting", width: 120))
        XCTAssertTrue(answers("the meeting moved to Thursday so please check your calendar", "please", width: 120))
    }
}
