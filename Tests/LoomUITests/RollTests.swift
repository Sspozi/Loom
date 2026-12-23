import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RollTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, hostTextRegistry: LoomHostText? = nil) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 200), trust: hostTextRegistry == nil ? .untrusted : .app,
                            hostTextRegistry: hostTextRegistry)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func text(_ view: LoomView) throws -> TextLayer {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .text { found = $0 } }
        return try XCTUnwrap(found?.renderObject as? TextLayer)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    private let source = """
    state pending = true
    state at = 0.0
    state value = "+12.5 GRAM"
    VStack { Text(value).font(size: 32, weight: "bold").roll(pending: pending, at: at, duration: 0.2) }
    """

    func testPendingBuildsColumnsFromZeroAndHidesTheText() throws {
        let view = try makeView(source)
        let layer = try text(view)
        let roll = try XCTUnwrap(layer.roll)
        XCTAssertTrue(roll.container.superlayer === layer)
        XCTAssertEqual(layer.glyphs?.opacity, 0)
        let cells = roll.container.sublayers ?? []
        XCTAssertEqual(cells.count, 1 + 2 + 13 + 26)
        XCTAssertEqual(cells.filter { $0.opacity > 0 }.count, 1 + 3)
    }

    func testPlayRunsOnceAndRestoresTheText() throws {
        let view = try makeView(source)
        let layer = try text(view)
        let start = CACurrentMediaTime()
        view.runtime.set("pending", .bool(false))
        view.runtime.set("at", .double(start))
        view.updateNow()
        let roll = try XCTUnwrap(layer.roll)
        XCTAssertFalse((roll.container.sublayers ?? []).compactMap { $0.animationKeys() }.isEmpty)
        waitUntil { layer.roll == nil }
        XCTAssertNil(layer.roll)
        XCTAssertNil(roll.container.superlayer)
        XCTAssertNotEqual(layer.glyphs?.opacity ?? 1, 0)
        view.runtime.set("value", .string("+12.5 GRAM"))
        view.updateNow()
        XCTAssertNil(layer.roll, "the same at doesn't play again")
    }

    func testTextChangeOrZeroAtRemovesTheRoll() throws {
        let view = try makeView(source)
        let layer = try text(view)
        XCTAssertNotNil(layer.roll)
        view.runtime.set("pending", .bool(false))
        view.updateNow()
        XCTAssertNil(layer.roll)
        view.runtime.set("pending", .bool(true))
        view.updateNow()
        XCTAssertNotNil(layer.roll)
        view.runtime.set("value", .string("–3 GRAM"))
        view.updateNow()
        XCTAssertEqual(layer.roll?.string, "–3 GRAM", "a pending roll follows the new text")
        view.runtime.set("pending", .bool(false))
        view.runtime.set("at", .double(CACurrentMediaTime() - 5))
        view.updateNow()
        XCTAssertNil(layer.roll, "a roll that already ended doesn't play")
    }

    func testAColorChangeRebuildsAPendingRoll() throws {
        let view = try makeView("""
        state tint = "#ff0000"
        VStack { Text("+12").font(size: 32).color(tint).roll(pending: true, at: 0) }
        """)
        let layer = try text(view)
        let first = try XCTUnwrap(layer.roll)
        view.runtime.set("tint", .string("#0000ff"))
        view.updateNow()
        let second = try XCTUnwrap(layer.roll)
        XCTAssertFalse(second === first)
        XCTAssertNil(first.container.superlayer)
        XCTAssertEqual(layer.glyphs?.opacity, 0)
    }

    func testTextWithoutRollTakesNoRollPath() throws {
        let view = try makeView("VStack { Text(\"12\").font(size: 20) }")
        let layer = try text(view)
        XCTAssertNil(layer.roll)
        XCTAssertNil(layer.glyphs)
    }

    func testLongDigitRunsAndNonFiniteStartsDoNotRoll() throws {
        let view = try makeView("VStack { Text(\"\(String(repeating: "7", count: 40))\").roll(pending: true, at: 0) }")
        XCTAssertNil(try text(view).roll)
        XCTAssertEqual(TextRollSpec(.record(["at": .double(.infinity)]))?.at, 0)
        XCTAssertEqual(TextRollSpec(.record(["at": .double(.nan)]))?.at, 0)
    }

    private func inkBounds(_ image: CGImage) -> CGRect? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where data[(y * w + x) * 4 + 3] > 40 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    func testFinalColumnsDrawWhereTheTextDraws() throws {
        let view = try makeView(source)
        let layer = try text(view)
        let roll = try XCTUnwrap(layer.roll)
        let box = try XCTUnwrap(layer.box)
        let scale = layer.contentsScale
        let size = layer.bounds.size
        let o = TextLayer.outset
        let pw = Int((size.width + o.width * 2) * scale), ph = Int((size.height + o.height * 2) * scale)
        let text = try XCTUnwrap(TextRasterizer.draw(box, color: layer.color, size: size, scale: scale, inset: layer.inset, align: layer.align, space: CGColorSpaceCreateDeviceRGB()))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var columns: [[CALayer]] = []
        var current: [CALayer] = []
        var lastFrame: CGRect?
        for cell in (roll.container.sublayers ?? []).dropFirst() {
            if let f = lastFrame, f != cell.frame { columns.append(current); current = [] }
            current.append(cell)
            lastFrame = cell.frame
        }
        columns.append(current)
        XCTAssertEqual(columns.map(\.count), [2, 13, 26])
        func draw(_ l: CALayer) {
            guard let c = l.contents else { return }
            let image = c as! CGImage
            let f = l.frame.offsetBy(dx: roll.container.frame.minX + o.width, dy: roll.container.frame.minY + o.height)
            ctx.draw(image, in: CGRect(x: f.minX * scale, y: CGFloat(ph) - f.maxY * scale, width: f.width * scale, height: f.height * scale))
        }
        draw(try XCTUnwrap(roll.container.sublayers?.first))
        for column in columns { draw(try XCTUnwrap(column.last)) }
        let rolled = try XCTUnwrap(ctx.makeImage())
        let a = try XCTUnwrap(inkBounds(text)), b = try XCTUnwrap(inkBounds(rolled))
        XCTAssertEqual(a.minX, b.minX, accuracy: 1 * scale)
        XCTAssertEqual(a.maxX, b.maxX, accuracy: 1 * scale)
        XCTAssertEqual(a.minY, b.minY, accuracy: 1 * scale)
        XCTAssertEqual(a.maxY, b.maxY, accuracy: 1 * scale)
    }

    func testRollingDigitsKeepTheColourOfTheirSpan() throws {
        let view = try makeView("VStack { Text { Span(\"+ \").color(.red); Span(\"12\").color(.accent) }.font(size: 32).roll(pending: true, at: 0) }")
        let layer = try text(view)
        XCTAssertNotNil(layer.roll)
        let box = try XCTUnwrap(layer.box)
        let source = LoomCoreTextBackend.DigitSource(box: box, line: box.lines[0], color: layer.color)
        func colors(_ line: CTLine) -> [CGColor?] {
            (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).map { run in
                let attributes = CTRunGetAttributes(run) as NSDictionary
                XCTAssertNil(attributes[NSAttributedString.Key.foregroundColor.rawValue])
                return LoomCoreTextBackend.foregroundColor(attributes)
            }
        }
        let theme = view.theme
        XCTAssertEqual(colors(source.excluding([2, 3])), [theme.colors["red"], .clear])
        for line in source.variants(at: 2, through: 9).lines { XCTAssertEqual(colors(line), [theme.colors["accent"]]) }
    }

    func testRollingDigitsKeepTheColourOfAHighlight() throws {
        let view = try makeView("VStack { Text(spans: [[\"text\": \"+ \"], [\"text\": \"12\", \"color\": \"accent\", \"background\": \"accent@0.2\", \"backgroundPadding\": 0]]).font(size: 32).color(.red).roll(pending: true, at: 0) }")
        let layer = try text(view), box = try XCTUnwrap(layer.box)
        XCTAssertNotNil(layer.roll)
        XCTAssertEqual(box.inkRanges.count, 2)
        let source = LoomCoreTextBackend.DigitSource(box: box, line: box.lines[0], color: layer.color)
        func colors(_ line: CTLine) -> [CGColor?] { line.glyphRuns.map { LoomCoreTextBackend.foregroundColor($0.attributes) } }
        XCTAssertEqual(colors(source.excluding([2, 3])), [view.theme.colors["red"], .clear])
        for line in source.variants(at: 2, through: 9).lines { XCTAssertEqual(colors(line), [view.theme.colors["accent"]]) }
    }

    func testMorphMatchesCounterLayerAcrossDistancesAndClamps() {
        let height: CGFloat = 20
        let distances: [CGFloat] = [-2.5, -1, -0.5, 0, 0.5, 1, 2.5]
        for distance in distances {
            let roll = TextRoll.morph(distance, height: height)
            let counter = CounterLayer.morph(distance, height: height)
            XCTAssertTrue(CATransform3DEqualToTransform(roll.0, counter.transform))
            XCTAssertEqual(roll.1, counter.opacity, accuracy: 1e-6)
        }
        let rest = TextRoll.morph(0, height: height)
        XCTAssertTrue(CATransform3DEqualToTransform(rest.0, CATransform3DIdentity))
        XCTAssertEqual(rest.1, 1, accuracy: 1e-6)

        let half = TextRoll.morph(0.5, height: height)
        XCTAssertEqual(half.0.m42, 0.5 * height * 0.6, accuracy: 1e-6)
        XCTAssertEqual(half.0.m11, 0.65, accuracy: 1e-6)
        XCTAssertEqual(half.0.m22, 0.65, accuracy: 1e-6)
        XCTAssertEqual(half.1, 0.5, accuracy: 1e-6)

        let clamped = TextRoll.morph(-2.5, height: height)
        XCTAssertEqual(clamped.0.m42, -height * 0.6, accuracy: 1e-6)
        XCTAssertEqual(clamped.0.m11, 0.3, accuracy: 1e-6)
        XCTAssertEqual(clamped.0.m22, 0.3, accuracy: 1e-6)
        XCTAssertEqual(clamped.1, 0, accuracy: 1e-6)
    }

    func testRollingDigitsStandWhereTheyEndInRightToLeftText() throws {
        for text in ["57 הודעות", "הודעות 57"] {
            let view = try makeView("VStack { Text(\"\(text)\").font(size: 32).roll(pending: true, at: 0) }")
            let layer = try self.text(view)
            let roll = try XCTUnwrap(layer.roll)
            let box = try XCTUnwrap(layer.box)
            let digits = (box.string as String).utf16.enumerated().filter { (48...57).contains($0.element) }.map(\.offset)
            let expected = digits.map { index -> CGFloat in
                let span = box.lines[0].visualSpans(NSRange(location: index, length: 1))[0]
                return box.origins[0].x + (span.lowerBound + span.upperBound) / 2
            }
            var centres: [CGFloat] = []
            for cell in (roll.container.sublayers ?? []).dropFirst() where !centres.contains(cell.frame.midX) { centres.append(cell.frame.midX) }
            XCTAssertEqual(centres.count, 2, "each digit has a column of its own in \(text)")
            for (centre, digit) in zip(centres, expected) { XCTAssertEqual(centre, digit, accuracy: 1, text) }
        }
    }
}
