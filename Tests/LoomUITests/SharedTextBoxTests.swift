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
