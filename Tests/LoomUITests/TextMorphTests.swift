import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomBench) @testable import LoomUI

final class TextMorphTests: XCTestCase {
    override func tearDown() {
        TextLayer.reducesMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        LoomHostText.shared.removeAll()
        super.tearDown()
    }

    private func letters(_ s: String, _ pairs: [Int: Int]) -> Int {
        let ns = s as NSString
        return pairs.keys.filter { TextMorphDiff.kind(ns.substring(with: ns.rangeOfComposedCharacterSequence(at: $0))) == .word }.count
    }

    func testWindowKeepsSurrogatesTogetherAcrossChunkBoundaries() {
        for length in [255, 256, 257, 511, 512] {
            let side = String(repeating: " ", count: length)
            let diff = TextMorphDiff.window((side + "😃" + side) as NSString, (side + "😄" + side) as NSString)
            XCTAssertEqual(diff.a, NSRange(location: length, length: 2))
            XCTAssertEqual(diff.b, diff.a)
        }
    }

    func testAWordEditKeepsTheUnchangedLettersPaired() {
        let a = "Hello wrold, see you at 5" as NSString
        let b = "Hello world, see you at 6 tomorrow" as NSString
        let pairs = TextMorphDiff.pairs(a, b)
        for i in 0..<5 { XCTAssertEqual(pairs[i], i) }
        XCTAssertEqual(pairs[6], 6, "the w of the corrected word stays")
        XCTAssertEqual(pairs[a.range(of: ",").location], b.range(of: ",").location)
        XCTAssertEqual(pairs[a.range(of: "see").location], b.range(of: "see").location)
        XCTAssertNil(pairs[a.range(of: "5").location], "a replaced digit fades")
        XCTAssertEqual(letters(a as String, pairs), 5 + 4 + 3 + 3 + 2)
    }

    func testATranslationPairsNoLetters() {
        let a = "Good morning, how are you doing today?"
        let b = "Buenos días, ¿cómo estás hoy?"
        let pairs = TextMorphDiff.pairs(a as NSString, b as NSString)
        XCTAssertEqual(letters(a, pairs), 0)
        XCTAssertEqual(TextMorphDiff.pairs("online" as NSString, "typing" as NSString).count, 0)
    }

    func testPairsAreMonotonicAndInsideBothStrings() {
        let a = "The quick brown fox jumps over the lazy dog. The quick brown fox jumps again." as NSString
        let b = "A quick red fox jumped over the lazy dogs, and the quick brown fox jumps again!" as NSString
        let pairs = TextMorphDiff.pairs(a, b).sorted { $0.key < $1.key }
        XCTAssertFalse(pairs.isEmpty)
        var last = -1
        for (from, to) in pairs {
            XCTAssertLessThan(from, a.length)
            XCTAssertLessThan(to, b.length)
            XCTAssertGreaterThan(to, last)
            XCTAssertEqual(a.substring(with: a.rangeOfComposedCharacterSequence(at: from)), b.substring(with: b.rangeOfComposedCharacterSequence(at: to)))
            last = to
        }
    }

    func testLongTokenListsStayBounded() {
        let words = (0..<3000).map { "w\($0 % 97)" }
        let a = words.joined(separator: " ") as NSString
        let b = words.reversed().joined(separator: " ") as NSString
        let start = CFAbsoluteTimeGetCurrent()
        _ = TextMorphDiff.pairs(a, b)
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 0.5)
    }

    private func view(_ text: String, width: Int = 220, modifiers: String = ".contentTransition(\"textMorph\")") throws -> LoomView {
        let source = """
        state t = ""
        ZStack(alignment: .topLeading) {
            Text(t).font(size: 13).frame(width: \(width))\(modifiers).id("t")
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), initialState: ["t": .string(text)], frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView) throws -> TextLayer {
        try XCTUnwrap(view.element(id: "t")?.renderObject as? TextLayer)
    }

    private func pixels(_ layer: CALayer) -> Data? {
        func display(_ l: CALayer) {
            l.displayIfNeeded()
            l.sublayers?.forEach(display)
        }
        display(layer)
        let scale = max(1, layer.contentsScale)
        let w = Int(ceil(layer.bounds.width * scale)) + 8, h = Int(ceil(layer.bounds.height * scale)) + 8
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 4, y: CGFloat(h) - 4)
        ctx.scaleBy(x: scale, y: -scale)
        layer.render(in: ctx)
        return ctx.makeImage()?.dataProvider?.data as Data?
    }

    func testAChangedTextMorphsAndCollapsesToTheStaticRender() throws {
        let v = try view("Hello wrold, see you at five")
        let l = try layer(v)
        let before = l.box
        v.runtime.set("t", .string("Hello world, see you at six or a little after that"))
        v.updateNow()
        let morph = try XCTUnwrap(l.morph)
        XCTAssertTrue(morph.container.superlayer === l)
        XCTAssertNil(l.contents)
        let counts = try XCTUnwrap(v.textMorph(try XCTUnwrap(v.element(id: "t"))))
        XCTAssertGreaterThan(counts.moved, 15)
        XCTAssertGreaterThan(counts.inserted, 10)
        XCTAssertGreaterThan(counts.removed, 0)
        XCTAssertFalse(l.box === before)
        l.endMorph()
        XCTAssertNil(l.morph)
        XCTAssertNil(morph.container.superlayer)
        XCTAssertTrue(l.hasGlyphs)
        let fresh = try view("Hello world, see you at six or a little after that")
        let s = try layer(fresh)
        XCTAssertEqual(l.bounds, s.bounds)
        let a = try XCTUnwrap(pixels(l)), b = try XCTUnwrap(pixels(s))
        XCTAssertGreaterThan(a.contains { $0 != 0 } ? 1 : 0, 0)
        XCTAssertEqual(a, b)
    }

    func testColoursWithTheSameHashStillDiffer() throws {
        func style(_ color: String) throws -> Int {
            let document = try LoomCompiler.compile("Text { Span(\"a\").color(\"\(color)\") }.id(\"t\")")
            let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 40, height: 40))
            view.updateNow()
            let box = try XCTUnwrap(layer(view).box)
            let atlas = LoomGlyphAtlas.make(box: box, color: .black, bounds: CGRect(origin: .zero, size: box.size), scale: 2, inset: Insets(), align: .start, space: LoomRasterSpace.sRGB, limit: 4)
            return try XCTUnwrap(atlas?.glyphs.first).style
        }
        for (one, other) in [("#000000", "#feb24c"), ("#ffffff", "#a36935"), ("#2481cc", "#e81594")] {
            XCTAssertNotEqual(try style(one), try style(other), other)
            XCTAssertEqual(try style(one), try style(one), one)
        }
    }

    func testAMorphOutlivesNothing() throws {
        let v = try view("One")
        let l = try layer(v)
        weak var gone: TextMorph?
        autoreleasepool {
            v.runtime.set("t", .string("Two"))
            v.updateNow()
            gone = l.morph
            XCTAssertNotNil(gone)
            gone?.end()
        }
        XCTAssertNil(l.morph)
        XCTAssertNil(gone)
        XCTAssertTrue(l.sublayers?.contains { $0 is LetterLayer } != true)
    }

    func testAMorphEndsByItself() throws {
        let v = try view("Alpha beta")
        let l = try layer(v)
        v.runtime.set("t", .string("Alpha gamma"))
        v.updateNow()
        XCTAssertNotNil(l.morph)
        let deadline = Date().addingTimeInterval(5)
        while l.morph != nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(l.morph)
        XCTAssertTrue(l.hasGlyphs)
    }

    func testAReplayedMorphEndsOnTheSceneClock() throws {
        TextLayer.reducesMotion = { false }
        SnapshotReplay.begin(7)
        defer { SnapshotReplay.end() }
        let v = try view("18 selected")
        v.runtime.set("t", .string("19 selected"))
        v.updateNow()
        let l = try layer(v)
        let total = try XCTUnwrap(l.morph).total
        RunLoop.main.run(until: Date().addingTimeInterval(total + 0.4))
        XCTAssertNotNil(l.morph)
        SnapshotReplay.advance(total + 0.01)
        XCTAssertNil(l.morph)
    }

    func testUnchangedTextAndOtherTransitionsDoNotMorph() throws {
        let v = try view("Same text")
        let l = try layer(v)
        v.runtime.set("t", .string("Same text"))
        v.updateNow()
        XCTAssertNil(l.morph)
        let push = try view("First", modifiers: ".contentTransition(\"push\")")
        let p = try layer(push)
        push.runtime.set("t", .string("Second"))
        push.updateNow()
        XCTAssertNil(p.morph)
        XCTAssertNotNil(p.animation(forKey: kCATransition))
    }

    func testStreamKeepsTheLeadingWordsAndMasksTheOutgoingSuffix() throws {
        TextLayer.reducesMotion = { false }
        let v = try view("Installing dependencies", modifiers: ".contentTransition(\"stream\")")
        let l = try layer(v)
        XCTAssertNil(l.mask)
        v.runtime.set("t", .string("Installing the agent"))
        v.updateNow()
        let cover = try XCTUnwrap(l.mask)
        let solid = try XCTUnwrap(cover.sublayers?.first)
        let grow = try XCTUnwrap(solid.animation(forKey: "loom.stream.grow") as? CABasicAnimation)
        let suffix = try XCTUnwrap(l.superlayer?.sublayers?.first { $0.name == "loom.stream.outgoing" })
        let start = try XCTUnwrap(grow.fromValue as? CGFloat)
        XCTAssertGreaterThan(start, 0)
        XCTAssertEqual(try XCTUnwrap(suffix.mask).frame.minX, cover.frame.minX + start, accuracy: 0.5)
        XCTAssertNil(l.animation(forKey: kCATransition))
        XCTAssertEqual(suffix.animation(forKey: "loom.stream.leave")?.duration, 0.12)
        XCTAssertNotNil(cover.sublayers?.last?.animation(forKey: "loom.stream.show"))

        v.runtime.set("t", .string("Installing plugins"))
        v.updateNow()
        XCTAssertNil(suffix.superlayer)
        XCTAssertFalse(l.mask === cover)
        XCTAssertNil(l.mask?.sublayers?.last?.animation(forKey: "loom.stream.show"))
        let deadline = Date().addingTimeInterval(2)
        while l.mask != nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(l.mask)
        XCTAssertTrue(l.hasGlyphs)
    }

    func testNumericPushFollowsTheIntegerDirectionAcrossLocalizedDigits() throws {
        TextLayer.reducesMotion = { false }
        let v = try view("٩", modifiers: ".contentTransition(\"pushNumeric\")")
        let label = try layer(v)
        XCTAssertNil(label.animation(forKey: kCATransition))

        for (value, direction) in [("١٠", CATransitionSubtype.fromTop), ("٨", .fromBottom)] {
            v.runtime.set("t", .string(value))
            v.updateNow()
            let push = try XCTUnwrap(label.animation(forKey: kCATransition) as? CATransition)
            XCTAssertEqual(push.type, .push)
            XCTAssertEqual(push.subtype, direction)
            XCTAssertEqual(push.duration, 0.2)
        }

        label.removeAnimation(forKey: kCATransition)
        TextLayer.reducesMotion = { true }
        v.runtime.set("t", .string("١٢"))
        v.updateNow()
        XCTAssertNil(label.animation(forKey: kCATransition))
    }

    func testStreamFadesNumericUpdatesAndRespectsReduceMotion() throws {
        TextLayer.reducesMotion = { false }
        let v = try view("Downloading 42 MB, 1:03 left", modifiers: ".contentTransition(\"stream\")")
        let l = try layer(v)
        v.runtime.set("t", .string("Downloading 43 MB, 1:02 left"))
        v.updateNow()
        let tick = try XCTUnwrap(l.animation(forKey: kCATransition) as? CATransition)
        XCTAssertEqual(tick.duration, 0.14)
        XCTAssertEqual(tick.type, .fade)
        XCTAssertNil(l.mask)
        XCTAssertFalse(l.superlayer?.sublayers?.contains { $0.name == "loom.stream.outgoing" } ?? true)
        XCTAssertTrue(LoomStreamedText.isNumericUpdate("بقي ١٢:٣٤", "بقي ١٢:٣٥"))
        XCTAssertTrue(LoomStreamedText.isNumericUpdate("بقي ۱۲:۳۴", "بقي ۱۲:۳۵"))
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("Downloading 42 MB", "Installing 42 MB"))
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("Saved.", "Saved:"))
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("Wait...", "Wait."))
        XCTAssertTrue(LoomStreamedText.isNumericUpdate("Total: 9.5.", "Total: 1,204."))

        TextLayer.reducesMotion = { true }
        v.runtime.set("t", .string("Unpacking"))
        v.updateNow()
        XCTAssertNil(l.animation(forKey: kCATransition))
        XCTAssertNil(l.mask)
        XCTAssertEqual(l.box?.string as String?, "Unpacking")
    }

    func testALongTextMorphsLineByLineAndCollapsesToTheStaticRender() throws {
        let paragraph = "Длинное сообщение на русском языке, которое переводится целиком и занимает много строк в пузыре. "
        let long = String(repeating: paragraph, count: 8)
        let english = String(repeating: "A long message in Russian that is translated as a whole and takes many lines in the bubble. ", count: 8)
        let v = try view(long, width: 290)
        let l = try layer(v)
        v.runtime.set("t", .string(english))
        v.updateNow()
        XCTAssertNil(l.animation(forKey: kCATransition))
        let counts = try XCTUnwrap(v.textMorph(try XCTUnwrap(v.element(id: "t"))))
        XCTAssertEqual(counts.moved, 0)
        XCTAssertGreaterThan(counts.lines, 10)
        XCTAssertGreaterThan(counts.removed, 10)
        XCTAssertGreaterThan(counts.inserted, 10)
        XCTAssertLessThan(counts.duration, 0.75)
        l.endMorph()
        XCTAssertNil(l.morph)
        let fresh = try view(english, width: 290)
        let a = try XCTUnwrap(pixels(l)), b = try XCTUnwrap(pixels(try layer(fresh)))
        XCTAssertEqual(a, b)
    }

    func testReducedMotionFadesInstead() throws {
        TextLayer.reducesMotion = { true }
        let r = try view("Online")
        let rl = try layer(r)
        r.runtime.set("t", .string("Typing"))
        r.updateNow()
        XCTAssertNil(rl.morph)
        XCTAssertNotNil(rl.animation(forKey: kCATransition))
    }

    func testANewTextDuringAMorphRestartsFromTheLastTarget() throws {
        let v = try view("Version one")
        let l = try layer(v)
        v.runtime.set("t", .string("Version two"))
        v.updateNow()
        let first = try XCTUnwrap(l.morph)
        v.runtime.set("t", .string("Version three"))
        v.updateNow()
        let second = try XCTUnwrap(l.morph)
        XCTAssertFalse(first === second)
        XCTAssertTrue(first.ended)
        XCTAssertNil(first.container.superlayer)
    }

    private func hostLayout(_ text: String, width: CGFloat = 200) throws -> LoomHostTextLayout {
        let font = NSFont.systemFont(ofSize: 13)
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)])
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        let lineHeight = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        var lines: [CTLine] = []
        var origins: [CGPoint] = []
        var start = 0
        var maxWidth: CGFloat = 0
        while start < string.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            origins.append(CGPoint(x: 0, y: CGFloat(lines.count + 1) * lineHeight - 3))
            maxWidth = max(maxWidth, ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))))
            lines.append(line)
            start += count
        }
        return try XCTUnwrap(LoomHostTextLayout(lines: lines, origins: origins, size: CGSize(width: maxWidth, height: CGFloat(lines.count) * lineHeight),
                                                lineHeight: lineHeight, string: string, paletteIdentity: LoomTheme.light.identity, supported: true))
    }

    func testHostLaidOutBubbleTextMorphsAcrossLines() throws {
        let original = "Привет! Как дела? Увидимся завтра в кафе на углу"
        let translated = "Hi! How are you? See you tomorrow at the cafe on the corner"
        LoomHostText.shared.register("chat/m1.v1", try hostLayout(original))
        LoomHostText.shared.register("chat/m1.v2", try hostLayout(translated))
        let source = """
        state s = []
        ZStack(alignment: .topLeading) {
            Text(spans: s).offset(x: 10, y: 6).contentTransition("textMorph").id("t")
        }
        """
        let v = LoomView(document: try LoomCompiler.compile(source), initialState: ["s": .list([.record(["text": .string(original), "host": .string("chat/m1.v1")])])],
                         frame: NSRect(x: 0, y: 0, width: 300, height: 300), trust: .app)
        v.updateNow()
        let l = try layer(v)
        XCTAssertNotNil(l.box?.key.host)
        v.runtime.set("s", .list([.record(["text": .string(translated), "host": .string("chat/m1.v2")])]))
        v.updateNow()
        let counts = try XCTUnwrap(v.textMorph(try XCTUnwrap(v.element(id: "t"))))
        XCTAssertGreaterThan(counts.inserted, 30)
        XCTAssertGreaterThan(counts.removed, 30)
        XCTAssertLessThan(counts.moved, 6)
        l.endMorph()
        XCTAssertNil(l.morph)
        XCTAssertTrue(l.hasGlyphs)
    }

    private func replaceCharacter(_ s: String, at offset: Int, with replacement: Character) -> String {
        var chars = Array(s)
        chars[offset] = replacement
        return String(chars)
    }

    private func morphSublayerCount(_ morph: TextMorph) -> Int {
        (morph.container.sublayers ?? []).reduce(0) { $0 + ($1.sublayers?.count ?? 0) }
    }

    func testPairsStripsCommonPrefixAndSuffixOnLongText() throws {
        let sentence = "The quick brown fox jumps over the lazy dog and runs through the forest every single morning. "
        let base = String(repeating: sentence, count: 55)
        XCTAssertGreaterThan(base.count, 5000)
        let totalLetters = base.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count

        let midRange = try XCTUnwrap(base.range(of: "forest", range: base.index(base.startIndex, offsetBy: base.count / 2)..<base.endIndex))
        let midEdited = base.replacingCharacters(in: midRange, with: "forast")
        let midPairs = TextMorphDiff.pairs(base as NSString, midEdited as NSString)
        XCTAssertEqual(letters(base, midPairs), totalLetters - 1)

        let startEdited = replaceCharacter(base, at: 6, with: "a")
        let startPairs = TextMorphDiff.pairs(base as NSString, startEdited as NSString)
        XCTAssertEqual(letters(base, startPairs), totalLetters - 1)

        let endEdited = replaceCharacter(base, at: base.count - 12, with: "a")
        let endPairs = TextMorphDiff.pairs(base as NSString, endEdited as NSString)
        XCTAssertEqual(letters(base, endPairs), totalLetters - 1)

        let spacedBase = "The  quick" + String(base.dropFirst("The quick".count))
        let spacedAndEndEdited = replaceCharacter(base, at: base.count - 12, with: "a")
        let tokenStripPairs = TextMorphDiff.pairs(spacedBase as NSString, spacedAndEndEdited as NSString)
        XCTAssertEqual(letters(spacedBase, tokenStripPairs), totalLetters - 1)
    }

    func testOneLetterEditInMiddleOfLongTextMorphsOnlyEditedToken() throws {
        let sentence = "The quick brown fox jumps over the lazy dog and runs through the forest every single morning. "
        let original = String(repeating: sentence, count: 32)
        XCTAssertGreaterThan(original.count, 3000)
        let targetRange = try XCTUnwrap(original.range(of: "forest", range: original.index(original.startIndex, offsetBy: 1450)..<original.endIndex))
        let edited = original.replacingCharacters(in: targetRange, with: "forast")

        let v = try view(original, width: 320)
        let l = try layer(v)
        v.runtime.set("t", .string(edited))
        v.updateNow()

        let morph = try XCTUnwrap(l.morph)
        let counts = try XCTUnwrap(v.textMorph(try XCTUnwrap(v.element(id: "t"))))
        XCTAssertEqual(counts.removed, 1)
        XCTAssertEqual(counts.inserted, 1)
        XCTAssertGreaterThan(counts.moved, 0)
        XCTAssertLessThanOrEqual(counts.moved, 12)
        XCTAssertGreaterThan(counts.lines, 40)
        XCTAssertLessThan(morphSublayerCount(morph), 25)

        l.endMorph()
        XCTAssertNil(l.morph)
        let fresh = try view(edited, width: 320)
        XCTAssertEqual(try XCTUnwrap(pixels(l)), try XCTUnwrap(pixels(try layer(fresh))))
    }

    func testOneLetterEditNearStartAndEndOfLongTextMorphsOnlyEditedToken() throws {
        let sentence = "The quick brown fox jumps over the lazy dog and runs through the forest every single morning. "
        let original = String(repeating: sentence, count: 32)

        let startRange = try XCTUnwrap(original.range(of: "quick"))
        let startEdited = original.replacingCharacters(in: startRange, with: "quack")
        let vStart = try view(original, width: 320)
        let lStart = try layer(vStart)
        vStart.runtime.set("t", .string(startEdited))
        vStart.updateNow()
        let startMorph = try XCTUnwrap(lStart.morph)
        let startCounts = try XCTUnwrap(vStart.textMorph(try XCTUnwrap(vStart.element(id: "t"))))
        XCTAssertEqual(startCounts.removed, 1)
        XCTAssertEqual(startCounts.inserted, 1)
        XCTAssertGreaterThan(startCounts.moved, 0)
        XCTAssertLessThanOrEqual(startCounts.moved, 20)
        XCTAssertLessThan(morphSublayerCount(startMorph), 30)
        lStart.endMorph()
        XCTAssertEqual(try XCTUnwrap(pixels(lStart)), try XCTUnwrap(pixels(try layer(try view(startEdited, width: 320)))))

        let reflowEdited = original.replacingCharacters(in: startRange, with: "quicks")
        let vReflow = try view(original, width: 290)
        let lReflow = try layer(vReflow)
        vReflow.runtime.set("t", .string(reflowEdited))
        vReflow.updateNow()
        let reflowMorph = try XCTUnwrap(lReflow.morph)
        let reflowCounts = try XCTUnwrap(vReflow.textMorph(try XCTUnwrap(vReflow.element(id: "t"))))
        XCTAssertEqual(reflowCounts.removed, 0)
        XCTAssertEqual(reflowCounts.inserted, 1)
        XCTAssertGreaterThan(reflowCounts.moved, 0)
        XCTAssertLessThan(morphSublayerCount(reflowMorph), TextMorph.maxGlyphs + 20)
        lReflow.endMorph()
        XCTAssertEqual(try XCTUnwrap(pixels(lReflow)), try XCTUnwrap(pixels(try layer(try view(reflowEdited, width: 290)))))

        let endRange = try XCTUnwrap(original.range(of: "morning", options: .backwards))
        let endEdited = original.replacingCharacters(in: endRange, with: "marning")
        let vEnd = try view(original, width: 320)
        let lEnd = try layer(vEnd)
        vEnd.runtime.set("t", .string(endEdited))
        vEnd.updateNow()
        let endMorph = try XCTUnwrap(lEnd.morph)
        let endCounts = try XCTUnwrap(vEnd.textMorph(try XCTUnwrap(vEnd.element(id: "t"))))
        XCTAssertEqual(endCounts.removed, 1)
        XCTAssertEqual(endCounts.inserted, 1)
        XCTAssertGreaterThan(endCounts.moved, 0)
        XCTAssertLessThanOrEqual(endCounts.moved, 12)
        XCTAssertLessThan(morphSublayerCount(endMorph), 25)
        lEnd.endMorph()
        XCTAssertEqual(try XCTUnwrap(pixels(lEnd)), try XCTUnwrap(pixels(try layer(try view(endEdited, width: 320)))))
    }

    func testWholeTextRewriteOfLongTextStillMorphsFully() throws {
        let original = String(repeating: "The quick brown fox jumps over the lazy dog and runs through the forest every single morning. ", count: 32)
        let rewritten = String(repeating: "A fast silver wolf leaps across the sleepy bear and darts beneath the valley each quiet night. ", count: 32)
        let v = try view(original, width: 320)
        let l = try layer(v)
        v.runtime.set("t", .string(rewritten))
        v.updateNow()

        let counts = try XCTUnwrap(v.textMorph(try XCTUnwrap(v.element(id: "t"))))
        XCTAssertEqual(counts.moved, 0)
        XCTAssertGreaterThan(counts.lines, 40)
        XCTAssertGreaterThan(counts.removed, 40)
        XCTAssertGreaterThan(counts.inserted, 40)
        l.endMorph()
        XCTAssertNil(l.morph)
        XCTAssertEqual(try XCTUnwrap(pixels(l)), try XCTUnwrap(pixels(try layer(try view(rewritten, width: 320)))))
    }

    func testOneLetterEditInLongHostedBubbleTextMorphsOnlyEditedToken() throws {
        let sentence = "The quick brown fox jumps over the lazy dog and runs through the forest every single morning. "
        let original = String(repeating: sentence, count: 32)
        let targetRange = try XCTUnwrap(original.range(of: "forest", range: original.index(original.startIndex, offsetBy: 1450)..<original.endIndex))
        let edited = original.replacingCharacters(in: targetRange, with: "forast")
        LoomHostText.shared.register("chat/long.v1", try hostLayout(original, width: 320))
        LoomHostText.shared.register("chat/long.v2", try hostLayout(edited, width: 320))
        let source = """
        state s = []
        ZStack(alignment: .topLeading) {
            Text(spans: s).offset(x: 10, y: 6).contentTransition("textMorph").id("t")
        }
        """
        let v = LoomView(document: try LoomCompiler.compile(source),
                         initialState: ["s": .list([.record(["text": .string(original), "host": .string("chat/long.v1")])])],
                         frame: NSRect(x: 0, y: 0, width: 400, height: 1400), trust: .app)
        v.updateNow()
        let l = try layer(v)
        v.runtime.set("s", .list([.record(["text": .string(edited), "host": .string("chat/long.v2")])]))
        v.updateNow()
        let counts = try XCTUnwrap(v.textMorph(try XCTUnwrap(v.element(id: "t"))))
        XCTAssertEqual(counts.removed, 1)
        XCTAssertEqual(counts.inserted, 1)
        XCTAssertGreaterThan(counts.moved, 0)
        XCTAssertLessThanOrEqual(counts.moved, 12)
        l.endMorph()
        XCTAssertNil(l.morph)
        XCTAssertTrue(l.hasGlyphs)
    }

    func testPureInsertionAndDeletionInLongTextMorphOnlyChangedWord() throws {
        let paragraph = "The quick brown fox jumps over the lazy dog and runs through the forest every single morning.\n"
        let original = String(repeating: paragraph, count: 32)
        let midRange = try XCTUnwrap(original.range(of: "the forest", range: original.index(original.startIndex, offsetBy: 1450)..<original.endIndex))
        let insertedText = original.replacingCharacters(in: midRange, with: "the deep forest")

        let vIns = try view(original, width: 320)
        let lIns = try layer(vIns)
        vIns.runtime.set("t", .string(insertedText))
        vIns.updateNow()
        let insCounts = try XCTUnwrap(vIns.textMorph(try XCTUnwrap(vIns.element(id: "t"))))
        XCTAssertEqual(insCounts.removed, 0)
        XCTAssertEqual(insCounts.inserted, 4)
        lIns.endMorph()

        let vDel = try view(insertedText, width: 320)
        let lDel = try layer(vDel)
        vDel.runtime.set("t", .string(original))
        vDel.updateNow()
        let delCounts = try XCTUnwrap(vDel.textMorph(try XCTUnwrap(vDel.element(id: "t"))))
        XCTAssertEqual(delCounts.removed, 4)
        XCTAssertEqual(delCounts.inserted, 0)
        lDel.endMorph()
    }

    func testOneLetterEditInUnderlinedLongTextKeepsUnchangedLinesStatic() throws {
        let sentence = "The quick brown fox jumps over the lazy dog and runs through the forest every single morning. "
        let original = String(repeating: sentence, count: 32)
        let targetRange = try XCTUnwrap(original.range(of: "forest", range: original.index(original.startIndex, offsetBy: 1450)..<original.endIndex))
        let edited = original.replacingCharacters(in: targetRange, with: "forast")

        let v = try view(original, width: 320, modifiers: ".underline().contentTransition(\"textMorph\")")
        let l = try layer(v)
        v.runtime.set("t", .string(edited))
        v.updateNow()

        let counts = try XCTUnwrap(v.textMorph(try XCTUnwrap(v.element(id: "t"))))
        XCTAssertEqual(counts.removed, 1)
        XCTAssertEqual(counts.inserted, 1)
        XCTAssertGreaterThan(counts.lines, 40)
        l.endMorph()
        XCTAssertNil(l.morph)
        XCTAssertEqual(try XCTUnwrap(pixels(l)), try XCTUnwrap(pixels(try layer(try view(edited, width: 320, modifiers: ".underline().contentTransition(\"textMorph\")")))))
    }
}
