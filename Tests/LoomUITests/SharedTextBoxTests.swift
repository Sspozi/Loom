import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SharedTextBoxTests: XCTestCase {
    private let source = """
    VStack(spacing: 0) {
        Text("A shared title that wraps across the width of the card").frame(width: 120)
        Text("Second line of text")
    }
    """

    private func view(_ theme: LoomTheme = .light) throws -> LoomView {
        LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), theme: theme, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    }

    private func boxes(_ view: LoomView) -> [TextBox] {
        var found: [TextBox] = []
        view.runtime.root.forEachDescendant { if let b = $0.textLayout as? TextBox { found.append(b) } }
        return found
    }

    override func setUp() {
        super.setUp()
        LoomSharedTextBoxes.shared.removeAll()
    }

    private func comparison() throws -> (LoomView, TextLayer, TextLayer) {
        let doc = try LoomCompiler.compile("""
        state paragraph = ""
        ScrollView {
            HStack(spacing: 0, alignment: .top) {
                Text(paragraph).font(size: 16).frame(width: 280).selectable().id("left")
                Text(paragraph).font(size: 16).frame(width: 280).selectable().id("right")
            }
        }
        """, trust: .app)
        let paragraph = (1...245).map { "Section \($0). View details." }.joined(separator: "\n")
        let view = LoomView(document: doc, initialState: ["paragraph": .string(paragraph)],
                            frame: CGRect(x: 0, y: 0, width: 560, height: 320), trust: .app)
        view.updateNow()
        let left = try XCTUnwrap(view.element(id: "left")?.renderObject as? TextLayer)
        let right = try XCTUnwrap(view.element(id: "right")?.renderObject as? TextLayer)
        XCTAssertTrue(left.box === right.box)
        XCTAssertGreaterThan(right.bounds.height * right.contentsScale, CGFloat(LoomRuntimeLimits.bitmapSide))
        return (view, left, right)
    }

    private func waitForTiles(_ layer: TextLayer) {
        let deadline = Date().addingTimeInterval(2)
        while !layer.hasTiles && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(layer.hasTiles)
    }

    func testTallRepeatedParagraphsRemainVisibleInBothColumns() throws {
        let (view, left, right) = try comparison()
        let generation = right.generation
        for length in 1...7 {
            right.selection = (NSRange(location: 0, length: length), NSColor.systemBlue.cgColor)
        }
        XCTAssertEqual(right.generation, generation)
        waitForTiles(right)
        XCTAssertTrue(left.hasGlyphs)
        XCTAssertTrue(right.sublayers?.first is CAShapeLayer)
        right.selection = nil
        XCTAssertEqual(right.generation, generation)
        XCTAssertFalse(right.sublayers?.first is CAShapeLayer)
        let snapshot = view.renderedTextSnapshot()
        XCTAssertTrue(snapshot.isComplete)
        XCTAssertEqual(snapshot.matches("Section").count, 490)
    }

    func testParagraphTilesAreDroppedWhenLeavingAppTrust() throws {
        let (view, _, right) = try comparison()
        waitForTiles(right)
        view.trust = .user
        XCTAssertFalse(right.hasTiles)
        view.trust = .app
        waitForTiles(right)
    }

    func testAnEditSupersedesPendingParagraphTiles() throws {
        let (view, _, right) = try comparison()
        let generation = right.generation
        view.runtime.set("paragraph", .string("A short replacement"))
        view.updateNow()
        XCTAssertGreaterThan(right.generation, generation)
        XCTAssertFalse(right.hasTiles)
        let snapshot = view.renderedTextSnapshot()
        XCTAssertTrue(snapshot.isComplete)
        XCTAssertEqual(snapshot.matches("replacement").count, 2)
    }

    func testNativeTruncationCanReuseTheLocalLineAfterSharedEviction() throws {
        var theme = LoomTheme.light
        theme.nativeFonts["nativeCaption"] = NSFont.systemFont(ofSize: 13)
        let system = TextSystem(theme: theme)
        let shared = LoomSharedTextBoxes(limit: 1)
        system.sharedBoxes = shared
        let key = TextKey(text: "A label with several narrow sizes", font: FontSpec(style: "nativeCaption"), lineLimit: 1, align: .start, strike: false, underline: false)
        let natural = system.box(for: key)
        let line = try XCTUnwrap(natural.lines.first)
        let first = try XCTUnwrap(system.layout(key, width: 65, generation: nil))
        XCTAssertTrue(first.truncationSource === line)
        let second = try XCTUnwrap(system.layout(key, width: 49, generation: nil))
        XCTAssertTrue(second.truncationSource === line)
        XCTAssertEqual(shared.count, 1)
    }

    func testConstrainedNativeLabelReusesTheNaturalLineAndMatchesColdShaping() throws {
        var theme = LoomTheme.light
        theme.nativeFonts["nativeCaption"] = NSFont.systemFont(ofSize: 13)
        let warm = TextSystem(theme: theme)
        warm.sharedBoxes = LoomSharedTextBoxes(limit: 100)
        let cold = TextSystem(theme: theme)
        cold.sharedBoxes = nil
        func pixels(_ box: TextBox) throws -> Data {
            let bitmap = try XCTUnwrap(TextRasterizer.draw(box, color: LoomTheme.rgb(0x112233), size: CGSize(width: 240, height: 28), scale: 2, inset: Insets(), align: .start, space: LoomRasterSpace.sRGB))
            return try XCTUnwrap(bitmap.dataProvider?.data as Data?)
        }
        for text in ["Simple message preview   ", "مرحبا بالعالم 123", "🧑🏽‍🎨 with friends", "First\nSecond", "W"] {
            for kind: UInt8 in [0, 1, 2] {
                let key = TextKey(text: text, font: FontSpec(style: "nativeCaption"), lineLimit: 1, align: .start, strike: false, underline: false, truncation: kind)
                let natural = try XCTUnwrap(warm.layout(key, width: .greatestFiniteMagnitude, generation: nil))
                let source = try XCTUnwrap(natural.lines.first)
                XCTAssertEqual(natural.truncated, text.contains("\n"))
                defer { withExtendedLifetime(natural) {} }
                for width: CGFloat in [1, 10, 31.5, 56, natural.size.width - 0.25] {
                    let expected = try XCTUnwrap(cold.layout(key, width: width, generation: nil))
                    let actual = try XCTUnwrap(warm.layout(key, width: width, generation: nil))
                    XCTAssertEqual(actual.truncated, expected.truncated)
                    XCTAssertEqual(actual.size, expected.size)
                    XCTAssertEqual(actual.origins, expected.origins)
                    XCTAssertEqual(actual.lineHeight, expected.lineHeight)
                    XCTAssertEqual(try pixels(actual), try pixels(expected))
                    if actual.truncated {
                        let recorded = try XCTUnwrap(actual.truncationSource)
                        XCTAssertEqual(CTLineGetStringRange(recorded).length, text.utf16.count)
                        XCTAssertEqual(recorded === source, !natural.truncated)
                    }
                }
            }
        }
    }

    func testNativeTruncationKeepsTheRequestedUnicodeIndices() throws {
        var theme = LoomTheme.light
        theme.nativeFonts["nativeCaption"] = NSFont.systemFont(ofSize: 13)
        let system = TextSystem(theme: theme)
        system.sharedBoxes = LoomSharedTextBoxes(limit: 8)
        var key = TextKey(text: "Café with friends", font: FontSpec(style: "nativeCaption"), lineLimit: 1, align: .start, strike: false, underline: false)
        let natural = try XCTUnwrap(system.layout(key, width: .greatestFiniteMagnitude, generation: nil))
        defer { withExtendedLifetime(natural) {} }
        key.text = "Cafe\u{301} with friends"
        let narrow = try XCTUnwrap(system.layout(key, width: 44, generation: nil))
        let source = try XCTUnwrap(narrow.truncationSource)
        XCTAssertEqual(CTLineGetStringRange(source).length, key.text.utf16.count)
        XCTAssertEqual(narrow.string.length, key.text.utf16.count)
    }

    func testPlainTruncationReusesOnlyTheMatchingCompleteLine() throws {
        let warm = TextSystem(theme: .light)
        warm.sharedBoxes = LoomSharedTextBoxes(limit: 128)
        let cold = TextSystem(theme: .light)
        cold.sharedBoxes = nil
        func pixels(_ box: TextBox) throws -> Data {
            let image = try XCTUnwrap(TextRasterizer.draw(box, color: LoomTheme.rgb(0x113355), size: CGSize(width: 180, height: 36), scale: 2, inset: Insets(), align: .start, space: LoomRasterSpace.sRGB))
            return try XCTUnwrap(image.dataProvider?.data as Data?)
        }
        for text in ["Café with friends and colleagues   ", "رسالة رقم 28 — 團隊會議 👩🏽‍💻 مع الأصدقاء", "Long\tlabel with אבג and a tab"] {
            for kind: UInt8 in [0, 1, 2] {
                let key = TextKey(text: text, font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, truncation: kind)
                let natural = warm.box(for: key)
                let full = try XCTUnwrap(natural.lines.first)
                for width: CGFloat in [1, 38.5, 112, 155] {
                    let a = try XCTUnwrap(warm.layout(key, width: width, generation: nil))
                    let b = try XCTUnwrap(cold.layout(key, width: width, generation: nil))
                    XCTAssertEqual(a.size, b.size)
                    XCTAssertEqual(a.origins, b.origins)
                    XCTAssertEqual(a.truncated, b.truncated)
                    XCTAssertEqual(a.drawnGlyphs, b.drawnGlyphs)
                    XCTAssertEqual(a.drawnPositions, b.drawnPositions)
                    XCTAssertEqual(try pixels(a), try pixels(b))
                    if a.truncated { XCTAssertTrue(a.truncationSource === full) }
                }
            }
        }
        var key = TextKey(text: "Café with friends and colleagues   ", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false)
        let natural = warm.box(for: key)
        key.text = "Cafe\u{301} with friends and colleagues   "
        let narrow = try XCTUnwrap(warm.layout(key, width: 58, generation: nil))
        let source = try XCTUnwrap(narrow.truncationSource)
        XCTAssertFalse(source === natural.lines.first)
        XCTAssertEqual(CTLineGetStringRange(source).length, key.text.utf16.count)
    }

    func testWrappedAndTruncatedTextMatchesColdLayoutAfterMeasuringNaturalWidth() throws {
        let warmed = TextSystem(theme: .light)
        warmed.sharedBoxes = LoomSharedTextBoxes(limit: 64)
        let cold = TextSystem(theme: .light)
        cold.sharedBoxes = nil
        for string in ["The quick brown fox jumps over the lazy dog 123", "مرحبا بالعالم 123 — café 👩🏽‍💻", "Short   ", "First line\nSecond line"] {
            for (limit, truncation, indent) in [(0, 0, 0), (1, 0, 0), (1, 1, 0), (2, 2, 0), (2, 0, 20)] {
                var key = TextKey(text: string, font: FontSpec(size: 13, weight: nil), lineLimit: limit, align: .start, strike: false, underline: false)
                key.truncation = UInt8(truncation)
                key.firstLineIndent = CGFloat(indent)
                let natural = warmed.box(for: key)
                for width: CGFloat in [4, 44, 85.5, 145, natural.size.width - 1, natural.size.width - 0.25, natural.size.width] {
                    let actual = try XCTUnwrap(warmed.layout(key, width: width, generation: nil))
                    let expected = try XCTUnwrap(cold.layout(key, width: width, generation: nil))
                    XCTAssertEqual(actual.size, expected.size)
                    XCTAssertEqual(actual.origins, expected.origins)
                    XCTAssertEqual(actual.truncated, expected.truncated)
                    XCTAssertEqual(actual.wrapped, expected.wrapped)
                    XCTAssertEqual(actual.lines.count, expected.lines.count)
                    XCTAssertEqual(actual.truncationSource != nil, expected.truncationSource != nil)
                    for (a, b) in zip(actual.lines, expected.lines) {
                        XCTAssertEqual(CTLineGetStringRange(a).location, CTLineGetStringRange(b).location)
                        XCTAssertEqual(CTLineGetStringRange(a).length, CTLineGetStringRange(b).length)
                        XCTAssertEqual(CTLineGetTypographicBounds(a, nil, nil, nil), CTLineGetTypographicBounds(b, nil, nil, nil))
                    }
                }
            }
        }
    }

    func testFiniteWidthProbeMatchesNaturalAndWrappedText() throws {
        let reference = TextSystem(theme: .light)
        reference.sharedBoxes = LoomSharedTextBoxes(limit: 64)
        let direct = TextSystem(theme: .light)
        direct.sharedBoxes = nil
        func pixels(_ box: TextBox) throws -> Data {
            let image = try XCTUnwrap(TextRasterizer.draw(box, color: LoomTheme.rgb(0x123456), size: CGSize(width: 480, height: 80), scale: 2, inset: Insets(), align: .start, space: LoomRasterSpace.sRGB))
            return try XCTUnwrap(image.dataProvider?.data as Data?)
        }
        for text in ["", "A preview with trailing spaces   ", "نص عربي mixed 中文 42", "A\tB e\u{301} 👩🏽‍💻", "First\rSecond", "One\u{2028}Two", "Supercalifragilisticexpialidocious followed by more words to wrap"] {
            for align in [Align.start, .center, .end] {
                let key = TextKey(text: text, font: FontSpec(size: 13), lineLimit: 2, align: align, strike: false, underline: false)
                let natural = reference.box(for: key)
                for width: CGFloat in [52, 93, natural.size.width + 3] {
                    let expected = try XCTUnwrap(reference.layout(key, width: width, generation: nil))
                    let actual = try XCTUnwrap(direct.layout(key, width: width, generation: nil))
                    XCTAssertEqual(actual.size, expected.size, text)
                    XCTAssertEqual(actual.origins, expected.origins, text)
                    XCTAssertEqual(actual.truncated, expected.truncated, text)
                    XCTAssertEqual(actual.drawnGlyphs, expected.drawnGlyphs, text)
                    XCTAssertEqual(actual.drawnPositions, expected.drawnPositions, text)
                    XCTAssertEqual(try pixels(actual), try pixels(expected), text)
                }
            }
        }
    }

    func testTruncationTokenFollowsFontAndDecorationAcrossRepeatedLayouts() throws {
        var theme = LoomTheme.light
        theme.nativeFonts["nativeCaption"] = NSFont.systemFont(ofSize: 17)
        let system = TextSystem(theme: theme)
        system.sharedBoxes = nil
        let regular = FontSpec(size: 13)
        let bold = FontSpec(size: 21, weight: "bold")
        let native = FontSpec(style: "nativeCaption")
        for (font, limit, strike, underline) in [(regular, 2, false, false), (regular, 1, false, true), (bold, 1, false, false), (bold, 2, true, false), (native, 1, false, false), (regular, 1, false, false)] {
            for truncation: UInt8 in [0, 1, 2] {
                let key = TextKey(text: "This preview must be truncated even across two lines of type", font: font, lineLimit: limit, align: .start, strike: strike, underline: underline, truncation: truncation)
                let box = try XCTUnwrap(system.layout(key, width: 122, generation: nil))
                XCTAssertTrue(box.truncated)
                let line = try XCTUnwrap(box.lines.last)
                let runs = try XCTUnwrap(CTLineGetGlyphRuns(line) as? [CTRun])
                let token = try XCTUnwrap(runs.first {
                    (CTRunGetAttributes($0) as NSDictionary)[LoomCoreTextBackend.truncationTokenKey.rawValue] != nil
                })
                let attrs = CTRunGetAttributes(token) as NSDictionary
                let tokenFont = try XCTUnwrap(attrs[kCTFontAttributeName as String] as? NSFont)
                XCTAssertEqual(tokenFont.fontName, theme.font(font).fontName)
                XCTAssertEqual(tokenFont.pointSize, theme.font(font).pointSize)
                XCTAssertEqual(attrs[LoomCoreTextBackend.underlineKey.rawValue] != nil, underline)
                XCTAssertEqual(attrs[NSAttributedString.Key.strikethroughStyle.rawValue] != nil, strike)
                XCTAssertEqual(attrs[kCTForegroundColorFromContextAttributeName as String] as? Bool, true)
            }
        }
    }

    func testASecondViewReusesTheShapedBoxesWithoutShaping() throws {
        let first = try view()
        let second = try view()
        XCTAssertEqual(boxes(first).count, 2)
        XCTAssertEqual(second.textSystem.layouts, 0, "the second view shapes nothing")
        for (a, b) in zip(boxes(first), boxes(second)) { XCTAssertTrue(a === b) }
        XCTAssertEqual(boxes(first).map(\.size), boxes(second).map(\.size))
    }

    func testAnotherPaletteShapesItsOwnBoxes() throws {
        let light = try view(.light)
        let dark = try view(.dark)
        XCTAssertGreaterThan(dark.textSystem.layouts, 0)
        for (a, b) in zip(boxes(light), boxes(dark)) { XCTAssertFalse(a === b) }
    }

    func testThePaletteKeyFollowsColoursFontsAndAppearance() {
        let light = LoomSharedTextBoxes.palette(.light)
        XCTAssertEqual(LoomSharedTextBoxes.palette(.light), light)
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(.dark), light)
        var recoloured = LoomTheme.light
        recoloured.colors["text"] = LoomTheme.rgb(0x123456)
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(recoloured), light)
        var resized = LoomTheme.light
        resized.fontSizes["body"] = (21, "regular")
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(resized), light)
        XCTAssertEqual(LoomSharedTextBoxes.palette(.light), light)
    }

    func testThePoolIsBoundedAndPurged() throws {
        let pool = LoomSharedTextBoxes(limit: 3)
        let box = TextBox(key: TextKey(text: "x", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10, lines: [], origins: [], size: .zero)
        for i in 0..<5 {
            pool.set(LoomSharedTextBoxes.Key(palette: 1, text: TextKey(text: "\(i)", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10), box)
        }
        XCTAssertEqual(pool.count, 3)
        _ = try view()
        XCTAssertGreaterThan(LoomSharedTextBoxes.shared.count, 0)
        LoomCaches.purge()
        XCTAssertEqual(LoomSharedTextBoxes.shared.count, 0)
    }

    func testLocalCacheEvictsOneOfSeveralStylesOfTheSameLabel() {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        system.cacheLimit = 2
        let plain = TextKey(text: "Label", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
        var underlined = plain
        underlined.underline = true
        var struck = plain
        struck.strike = true
        let first = system.box(for: plain)
        let second = system.box(for: underlined)
        XCTAssertFalse(first === second)
        let third = system.box(for: struck)
        XCTAssertNil(system.cachedBox(plain, width: .greatestFiniteMagnitude))
        XCTAssertTrue(system.box(for: struck) === third)
        XCTAssertTrue(system.box(for: underlined) === second)
        XCTAssertFalse(system.box(for: plain) === first)
        XCTAssertNil(system.cachedBox(struck, width: .greatestFiniteMagnitude))
        XCTAssertTrue(system.box(for: underlined) === second)
    }

    func testThePoolChecksTextStylesWhenHashesMatch() {
        let pool = LoomSharedTextBoxes(limit: 2)
        let plain = TextKey(text: "Label", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
        var decorated = plain
        decorated.underline = true
        let first = LoomSharedTextBoxes.Key(palette: 1, text: plain, width: 60)
        let second = LoomSharedTextBoxes.Key(palette: 1, text: decorated, width: 60)
        let box = TextBox(key: plain, width: 60, lines: [], origins: [], size: .zero)
        pool.set(first, box)
        XCTAssertTrue(pool.get(first) === box)
        XCTAssertNil(pool.get(second))
        let other = TextBox(key: decorated, width: 60, lines: [], origins: [], size: .zero)
        pool.set(second, other)
        XCTAssertTrue(pool.get(second) === other)
        XCTAssertTrue(pool.get(first) === box)
        XCTAssertEqual(pool.count, 2)
        let third = LoomSharedTextBoxes.Key(palette: 2, text: plain, width: 60)
        pool.set(third, box)
        XCTAssertNil(pool.get(first))
        XCTAssertTrue(pool.get(second) === other)
        XCTAssertTrue(pool.get(third) === box)
    }

    func testThePoolDoesNotKeepReleasedBoxes() {
        let pool = LoomSharedTextBoxes(limit: 8)
        let key = LoomSharedTextBoxes.Key(palette: 1, text: TextKey(text: "gone", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10)
        var box: TextBox? = TextBox(key: key.text, width: 10, lines: [], origins: [], size: .zero)
        pool.set(key, box!)
        XCTAssertTrue(pool.get(key) === box)
        box = nil
        XCTAssertNil(pool.get(key))
        let replacement = TextBox(key: key.text, width: 10, lines: [], origins: [], size: .zero)
        pool.set(key, replacement)
        XCTAssertEqual(pool.count, 1)
        XCTAssertTrue(pool.get(key) === replacement)
    }
}

final class TextHighlightTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ state >> 29
        }
        mutating func pick<T>(_ values: [T]) -> T { values[Int.random(in: values.indices, using: &self)] }
    }

    private static let latin = ["the", "meeting", "To", "AVATAR", "office", "fi", "Wave,", "station", "(ok)", "12:45", "naïve", "it’s", "extraordinarily", "->", "привет", "завтра", "ТУ", "ǆə", "“q”", "·…·"]
    private static let mixed = latin + ["عندما", "نلتقي", "שלום", "🎉", "👍🏽", "👨‍👩‍👧", "日本語", "テスト", "한국어", "नमस्ते", "e\u{301}cole", "a\u{200D}b", "\n", "\t", "สวัสดี"]

    private func spans(_ text: String, _ highlight: Range<String.Index>, color: Value = "accent") -> Value {
        .list([
            .record(["text": .string(String(text[..<highlight.lowerBound]))]),
            .record(["text": .string(String(text[highlight])), "color": color, "background": "accent@0.15", "backgroundPadding": 0]),
            .record(["text": .string(String(text[highlight.upperBound...]))]),
        ])
    }

    private func key(_ spans: Value, _ font: FontSpec = FontSpec(size: 13), limit: Int = 3) -> TextKey {
        TextKey(text: "", font: font, lineLimit: limit, align: .start, strike: false, underline: false, ink: .token("secondary"), spans: spans)
    }

    private func pixels(_ box: TextBox, _ theme: LoomTheme) throws -> Data {
        let size = CGSize(width: min(box.size.width, 460) + 12, height: box.size.height + 8)
        let image = try XCTUnwrap(TextRasterizer.draw(box, color: theme.color(box.key.ink, default: "text"), size: size, scale: 2, inset: Insets(top: 4, leading: 4, bottom: 4, trailing: 4), align: .start, space: LoomRasterSpace.sRGB))
        return try XCTUnwrap(image.dataProvider?.data as Data?)
    }

    private func assertSameFills(_ actual: TextBox, _ expected: TextBox, _ label: String) {
        let actual = actual.backgroundFigures(), expected = expected.backgroundFigures()
        XCTAssertEqual(actual.map(\.color), expected.map(\.color), label)
        for (one, other) in zip(actual, expected) {
            guard case let .rounded(a, _) = one.figure, case let .rounded(b, _) = other.figure else { return XCTFail(label) }
            for (x, y) in [(a.minX, b.minX), (a.maxX, b.maxX), (a.minY, b.minY), (a.maxY, b.maxY)] { XCTAssertEqual(x, y, accuracy: 0.0001, label) }
        }
    }

    func testOnlyTextColoursAndTightFillsMakeAHighlight() {
        func highlights(_ fields: [String: Value], _ change: (inout TextKey) -> Void = { _ in }) -> Bool {
            var key = key(.list([.record(["text": "a"]), .record(LoomRecord(["text": "b"].merging(fields) { $1 }))]))
            change(&key)
            return key.highlights != nil
        }
        let fill: [String: Value] = ["background": "accent", "backgroundPadding": 0], paint = fill.merging(["color": "red"]) { $1 }
        XCTAssertTrue(highlights(fill))
        XCTAssertTrue(highlights(paint))
        XCTAssertFalse(highlights(["color": "red"]))
        XCTAssertFalse(highlights(["background": "accent"]))
        let others: [String: Value] = [
            "backgroundPadding": 2, "weight": "bold", "italic": true, "mono": true, "rounded": true, "code": true, "size": 12, "name": "Menlo-Regular", "style": "title", "kern": 1, "link": "x",
            "emoji": "1", "image": "x", "underline": true, "strike": true, "spoiler": true, "pill": true, "badge": true, "block": true, "quote": .record(["id": "1"]), "text": "",
        ]
        for (name, value) in others { XCTAssertFalse(highlights(paint.merging([name: value]) { $1 }), name) }
        let changes: [(inout TextKey) -> Void] = [{ $0.kern = 1 }, { $0.strike = true }, { $0.underline = true }, { $0.markdown = "bold" }, { $0.truncation = 1 }, { $0.truncation = 2 }, { $0.secret = true }]
        for change in changes { XCTAssertFalse(highlights(paint, change)) }
    }

    func testMovingAHighlightDoesNotShapeTheTextAgain() throws {
        let text = "The meeting near the station moved to Thursday عندما نلتقي 🎉 so please bring photos and coffee for everyone"
        for prepares in [false, true] {
            let system = TextSystem(theme: .light)
            system.sharedBoxes = LoomSharedTextBoxes(limit: 64)
            for word in ["me", "meet", "meeting", "s", "station", "Thursday", "photos and coffee", "The", "one"] {
                let key = key(spans(text, try XCTUnwrap(text.range(of: word))))
                if prepares { system.prepare([(key, [180])], exact: [0]) }
                let box = try XCTUnwrap(system.box(for: key, width: 180))
                XCTAssertGreaterThan(box.lines.count, 1)
                XCTAssertFalse(box.inkRanges.isEmpty)
            }
            XCTAssertEqual(system.layouts, 1)
        }
    }

    func testTypingInASearchShapesEachTextOnce() throws {
        let document = try LoomCompiler.compile("""
        state query = ""
        func at(text, q) = q == "" ? -1 : indexOf(lower(text), q)
        func marked(text, q) = at(text, q) < 0 ? [["text": text]] : [
            ["text": substring(text, 0, at(text, q))],
            ["text": substring(text, at(text, q), at(text, q) + count(q)), "color": "accent", "background": "accent@0.15", "backgroundPadding": 0],
            ["text": substring(text, at(text, q) + count(q))]
        ]
        VStack(alignment: .leading) {
            for text in ["Stations near the bridge", "The state of the station: they moved the meeting to Thursday, so please check your calendar"] {
                Text(spans: marked(text, query)).font(size: 13).color(.secondary).lineLimit(3)
            }
        }
        """)
        LoomSharedTextBoxes.shared.removeAll()
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 220, height: 200))
        view.updateNow()
        func boxes() -> [TextBox] {
            var found: [TextBox] = []
            view.runtime.root.forEachDescendant { if let box = $0.textLayout as? TextBox { found.append(box) } }
            return found
        }
        let shaped = view.textShapings
        for query in ["s", "st", "sta", "stat", "state", "stat", "station", ""] {
            view.runtime.set("query", .string(query))
            view.updateNow()
            XCTAssertEqual(boxes().map(\.backgrounds.isEmpty), [query == "" || query == "state", query == ""], query)
        }
        XCTAssertEqual(view.textShapings, shaped)
    }

    func testAHighlightedTextIsTheSameAsOneShapedWithItsColours() throws {
        var random = Seeded(state: 5), painted = 0, rounds = 0
        let highlight: [String: Value] = ["color": "accent", "background": "accent@0.15", "backgroundPadding": 0]
        let paints: [[String: Value]] = [
            highlight, highlight, highlight, highlight, highlight, highlight, ["background": "red", "backgroundPadding": 0], ["color": "red@0.4", "background": "#12345678", "backgroundPadding": 0],
            ["color": "clear", "background": "accent", "backgroundPadding": 0], ["color": "accent", "background": "accent"], ["color": "red"], ["color": "accent", "background": "accent", "backgroundPadding": 0, "weight": "bold"],
        ]
        let fonts = [FontSpec(size: 13), FontSpec(size: 14, weight: "medium"), FontSpec(size: 12), FontSpec(style: "title"), FontSpec(size: 13, monospaced: true)]
        for round in 0..<400 {
            let words = random.pick([Self.latin, Self.mixed, Self.mixed])
            let text = (0..<Int.random(in: 1...16, using: &random)).map { _ in random.pick(words) }.joined(separator: round % 9 == 0 ? "" : " ")
            let cuts = Set((0..<random.pick([2, 2, 2, 4, 5])).map { _ in random.pick(Array(text.indices) + [text.endIndex]) }).union([text.startIndex, text.endIndex]).sorted()
            let paint = random.pick(paints), theme = round.isMultiple(of: 2) ? LoomTheme.light : .dark
            let pieces = zip(cuts, cuts.dropFirst()).enumerated().map { index, piece -> Value in
                let fields = index.isMultiple(of: 2) ? [:] : index == 3 ? random.pick(paints) : paint
                return .record(LoomRecord(fields.merging(["text": .string(String(text[piece.0..<piece.1]))]) { $1 }))
            }
            var key = key(.list(pieces), random.pick(fonts), limit: random.pick([0, 1, 1, 2, 3]))
            key.truncation = random.pick([0, 0, 0, 0, 0, 1, 2, TextKey.balance, TextKey.clip])
            key.align = random.pick([.start, .start, .center, .end])
            key.naturalAlignment = random.pick([false, false, true])
            key.firstLineIndent = random.pick([0, 0, 0, 14.5])
            let warm = TextSystem(theme: theme), cold = TextSystem(theme: theme)
            warm.sharedBoxes = LoomSharedTextBoxes(limit: 64)
            cold.sharedBoxes = nil
            for width in [CGFloat.greatestFiniteMagnitude, CGFloat.random(in: 60...440, using: &random).rounded()] {
                if round.isMultiple(of: 3) { warm.prepare([(key, [width])], exact: [0]) }
                let actual = try XCTUnwrap(warm.box(for: key, width: width)), expected = try XCTUnwrap(cold.box(for: key, width: width))
                let label = "\(key.spans) \(key.font) limit \(key.lineLimit) truncation \(key.truncation) width \(width)"
                rounds += 1
                if !actual.inkRanges.isEmpty { painted += 1 }
                XCTAssertTrue(expected.inkRanges.isEmpty)
                XCTAssertEqual(actual.size, expected.size, label)
                XCTAssertEqual(actual.origins.map(\.y), expected.origins.map(\.y), label)
                for (one, other) in zip(actual.origins, expected.origins) { XCTAssertEqual(one.x, other.x, accuracy: 0.0001, label) }
                XCTAssertEqual(actual.truncated, expected.truncated, label)
                XCTAssertEqual(actual.lines.map(\.characterRange), expected.lines.map(\.characterRange), label)
                XCTAssertEqual(actual.drawnGlyphs, expected.drawnGlyphs, label)
                XCTAssertEqual(actual.string, expected.string, label)
                assertSameFills(actual, expected, label)
                XCTAssertTrue(actual.inkRanges.isEmpty || !actual.backgrounds.isEmpty, label)
                XCTAssertTrue(try pixels(actual, theme) == pixels(expected, theme) || pixels(actual, theme) == pixels(expected, theme), label)
            }
        }
        XCTAssertGreaterThan(painted * 10, rounds)
    }

    func testAHighlightFollowsTheTheme() throws {
        let text = "Bring photos to the station عندما نلتقي tomorrow, because everyone asked for them"
        let key = key(spans(text, try XCTUnwrap(text.range(of: "station")), color: "red"), limit: 2)
        let system = TextSystem(theme: .light), fresh = TextSystem(theme: .dark)
        system.sharedBoxes = LoomSharedTextBoxes(limit: 64)
        fresh.sharedBoxes = nil
        let light = try XCTUnwrap(system.box(for: key, width: 170)), before = try pixels(light, .light)
        system.theme = .dark
        let dark = try XCTUnwrap(system.box(for: key, width: 170))
        XCTAssertTrue(dark === light)
        XCTAssertEqual(try pixels(dark, .dark), try pixels(try XCTUnwrap(fresh.layout(key, width: 170, generation: nil)), .dark))
        XCTAssertNotEqual(try pixels(dark, .dark), before)
        var hidden = LoomTheme.dark
        hidden.colors["red"] = .clear
        system.theme = hidden
        XCTAssertFalse(system.adopt(dark))
        XCTAssertTrue(try XCTUnwrap(system.box(for: key, width: 170)).inkRanges.isEmpty)
    }

    func testAnEllipsisHasTheColourItHadBefore() throws {
        for (text, word, width) in [("👨‍👩‍👧 b завтра b to the 12:45", " завтра", 100), ("bring photos to the station", "station", 120), ("bring photos to the station", "photos to the station", 120), ("bring photos\n \nto the station", "photos\n \nto", 200),
                                    ("bring photos نلتقي\n \nto the station", "photos نلتقي\n \nto", 200),
                                    ("bring photos نلتقي\nto the station\n \nat ten", "photos نلتقي\nto", 200)] as [(String, String, CGFloat)] {
            for limit in 1...3 {
                let key = key(spans(text, try XCTUnwrap(text.range(of: word)), color: "red"), limit: limit), warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
                warm.sharedBoxes = LoomSharedTextBoxes(limit: 64)
                cold.sharedBoxes = nil
                let box = try XCTUnwrap(warm.box(for: key, width: width))
                XCTAssertFalse(box.inkRanges.isEmpty)
                XCTAssertEqual(try pixels(box, .light), try pixels(try XCTUnwrap(cold.box(for: key, width: width)), .light), "\(word) in \(limit)")
            }
        }
    }

    func testAnEllipsisFollowsTheTextColour() throws {
        let marked = Value.list([.record(["text": "bring photos to the ", "color": "red"]), .record(["text": "station", "color": "accent", "background": "accent@0.15", "backgroundPadding": 0])])
        var theme = LoomTheme.light
        theme.colors["secondary"] = theme.colors["blue"]
        for width in [120, 400] as [CGFloat] {
            let key = key(marked, limit: 1), warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
            warm.sharedBoxes = LoomSharedTextBoxes(limit: 64)
            cold.sharedBoxes = nil
            let box = try XCTUnwrap(warm.box(for: key, width: width)), expected = try XCTUnwrap(cold.box(for: key, width: width))
            XCTAssertFalse(box.inkRanges.isEmpty)
            XCTAssertEqual(box.truncated, width == 120)
            XCTAssertEqual(box.keepsColors(theme), expected.keepsColors(theme))
            XCTAssertEqual(box.keepsColors(theme), !box.truncated)
        }
    }

    func testAHighlightIsNotTakenFromAnotherSpellingOfTheText() throws {
        for (text, word) in [("Résumé final.pdf", "pdf"), ("한국어 photo.jpg", "photo"), ("é ok", "ok")] {
            let composed = (text: text.precomposedStringWithCanonicalMapping, word: word.precomposedStringWithCanonicalMapping)
            let decomposed = (text: text.decomposedStringWithCanonicalMapping, word: word.decomposedStringWithCanonicalMapping)
            for (first, second) in [(decomposed, composed), (composed, decomposed)] {
                let marked = key(spans(second.text, try XCTUnwrap(second.text.range(of: second.word)), color: "red"), limit: 1), warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
                warm.sharedBoxes = LoomSharedTextBoxes(limit: 64)
                cold.sharedBoxes = nil
                _ = warm.box(for: key(.list([.record(["text": .string(first.text)])]), limit: 1), width: 300)
                let box = try XCTUnwrap(warm.box(for: marked, width: 300)), expected = try XCTUnwrap(cold.box(for: marked, width: 300))
                XCTAssertTrue(box.string.isEqual(to: second.text), second.text)
                XCTAssertEqual(try pixels(box, .light), try pixels(expected, .light), second.text)
            }
        }
    }

    func testFillsStayInPlaceWhereverALineIsCut() throws {
        let text = "สวัสดี photos to the station near the bridge", warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
        warm.sharedBoxes = LoomSharedTextBoxes(limit: 64)
        cold.sharedBoxes = nil
        var painted = 0
        for word in ["photos", "station", " near", "the bridge"] {
            let key = key(spans(text, try XCTUnwrap(text.range(of: word))), limit: 1)
            for width in stride(from: CGFloat(40), through: 280, by: 1) {
                let box = try XCTUnwrap(warm.box(for: key, width: width)), label = "\(word) at \(width)"
                if !box.inkRanges.isEmpty { painted += 1 }
                assertSameFills(box, try XCTUnwrap(cold.box(for: key, width: width)), label)
            }
        }
        XCTAssertGreaterThan(painted, 800)
    }

    func testFillsKeepTheirExactEdges() throws {
        let paint: [String: Value] = ["color": "accent", "background": "accent@0.15", "backgroundPadding": 0], fill: [String: Value] = ["background": "red", "backgroundPadding": 0]
        let pieces: [(String, [String: Value])] = [("To", [:]), (" пр", fill), ("ивет ", [:]), ("привет テスト สวัสดี завт", paint), ("ра ", [:]), ("fi it’s завтра ·…· station ТУ ТУ ·…·", fill)]
        let key = key(.list(pieces.map { .record(LoomRecord($1.merging(["text": .string($0)]) { $1 })) }), FontSpec(style: "title"), limit: 0)
        let warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
        warm.sharedBoxes = LoomSharedTextBoxes(limit: 64)
        cold.sharedBoxes = nil
        let actual = warm.box(for: key), expected = cold.box(for: key)
        XCTAssertEqual(actual.inkRanges.count, 3)
        XCTAssertEqual(actual.backgroundFigures().map(\.figure), expected.backgroundFigures().map(\.figure))
    }

    func testOtherFontsAndClearColoursAreShapedWithTheirSpans() throws {
        func isShared(_ theme: LoomTheme, _ font: FontSpec = FontSpec(size: 13), color: Value = "accent") throws -> Bool {
            let system = TextSystem(theme: theme), text = "bring photos to the station"
            system.sharedBoxes = LoomSharedTextBoxes(limit: 64)
            let box = try XCTUnwrap(system.box(for: key(spans(text, try XCTUnwrap(text.range(of: "photos")), color: color), font), width: 200))
            XCTAssertEqual(box.backgrounds.count, 1)
            return !box.inkRanges.isEmpty
        }
        XCTAssertTrue(try isShared(.light))
        XCTAssertFalse(try isShared(.light, color: "clear"))
        var family = LoomTheme.light, native = LoomTheme.light
        family.fontFamily = LoomFontFamily(id: "Georgia", font: { size, _, _ in LoomFont.named("Georgia", size: size) ?? .systemFont(ofSize: size) })
        native.nativeFonts["nativeCaption"] = LoomFont.systemFont(ofSize: 13)
        XCTAssertFalse(try isShared(family))
        XCTAssertFalse(try isShared(native, FontSpec(style: "nativeCaption")))
        XCTAssertTrue(try isShared(native))
    }

    func testHighlightsOfOneTextDoNotContinueEachOther() throws {
        let text = "Bring photos to the station tomorrow, because everyone asked for them and we forgot them last weekend"
        let system = TextSystem(theme: .light)
        system.sharedBoxes = LoomSharedTextBoxes(limit: 64)
        let boxes = try ["photos", "station", "weekend"].map { word in try XCTUnwrap(system.box(for: key(spans(text, try XCTUnwrap(text.range(of: word))), limit: 0), width: 120)) }
        XCTAssertGreaterThan(boxes[0].lines.count, 2)
        for (old, next) in zip(boxes, boxes.dropFirst()) {
            XCTAssertTrue(next.lines[0] === old.lines[0])
            XCTAssertFalse(next.continues(old))
            XCTAssertNil(next.unchangedHeight(since: old))
        }
    }
}
