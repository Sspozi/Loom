import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class WaveformTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(range: String = "from: lo, to: hi,") throws -> (LoomView, WaveformLayer) {
        let doc = try LoomCompiler.compile("""
        state peaks = []
        state lo = 0
        state hi = 0
        state progress = 0
        state alignment = "center"
        state width = 2
        state radius = 1
        ZStack(alignment: .topLeading) {
            Waveform(peaks, \(range) progress: progress, color: "#0000ffff", outside: "#ff0000ff", played: "#00ff00ff", bars: ["alignment": alignment, "width": width, "radius": radius]).frame(width: 30, height: 20).id("wave")
        }
        """)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 30, height: 20))
        let window = RetinaTestWindow(contentRect: NSRect(x: 0, y: 0, width: 30, height: 20), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.runtime.set("peaks", .list((0 ..< 10).map { .double($0 % 2 == 0 ? 1 : 0.5) }))
        view.runtime.set("lo", .double(6))
        view.runtime.set("hi", .double(24))
        view.updateNow()
        CATransaction.flush()
        let element = try XCTUnwrap(view.element(withId: "wave"))
        let layer = try XCTUnwrap(element.renderObject as? WaveformLayer)
        return (view, layer)
    }

    func testBottomAlignedWaveformKeepsEveryBarOnTheSameBaseline() {
        var drawing = WaveformLayer.Drawing()
        drawing.peaks = [1, 0.5]
        drawing.metrics = WaveformLayer.Metrics(.record(["width": .int(2), "gap": .int(2), "max": .int(10), "alignment": .string("bottom")]))
        drawing.trim = 0 ..< 4
        let bottom = WaveformLayer.bars(drawing, height: 20, width: 8)
        XCTAssertEqual(bottom.inside.boundingBox, CGRect(x: 0, y: 10, width: 2, height: 10))
        XCTAssertEqual(bottom.outside.boundingBox, CGRect(x: 4, y: 15, width: 2, height: 5))

        drawing.metrics.alignsToBottom = false
        let center = WaveformLayer.bars(drawing, height: 20, width: 8)
        XCTAssertEqual(center.inside.boundingBox, CGRect(x: 0, y: 5, width: 2, height: 10))
        XCTAssertEqual(center.outside.boundingBox, CGRect(x: 4, y: 7.5, width: 2, height: 5))
    }

    private func pixel(_ layer: CALayer, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        let scale: CGFloat = 2
        let w = Int(layer.bounds.width * scale), h = Int(layer.bounds.height * scale)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        layer.layoutIfNeeded()
        layer.render(in: ctx)
        let px = Int(x * scale), row = h - 1 - Int(y * scale)
        let i = (row * w + px) * 4
        return Array(data[i ..< i + 3])
    }

    func testBottomAlignedInkSurvivesDetachedRedraw() throws {
        let (view, layer) = try makeView()
        view.runtime.set("alignment", .string("bottom"))
        view.runtime.set("progress", .double(10))
        view.updateNow()
        let parent = try XCTUnwrap(layer.superlayer)
        for detached in [false, true] {
            if detached { layer.removeFromSuperlayer() }
            let played = try XCTUnwrap(layer.sublayers?.first?.sublayers?.first as? WaveformPlayedLayer)
            played.setNeedsDisplay()
            played.displayIfNeeded()
            layer.setNeedsDisplay()
            layer.displayIfNeeded()
            if detached { parent.addSublayer(layer) }
            for x: CGFloat in [1, 7, 13] {
                XCTAssertEqual(pixel(layer, x, 3), [0, 0, 0])
                XCTAssertNotEqual(pixel(layer, x, 18), [0, 0, 0])
            }
        }
    }

    private func bitmap(_ layer: CALayer) throws -> Data {
        let w = Int(layer.bounds.width * 2), h = Int(layer.bounds.height * 2)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.scaleBy(x: 2, y: 2)
        layer.render(in: ctx)
        return try XCTUnwrap(ctx.makeImage()?.dataProvider?.data as Data?)
    }

    func testBarsDrawnTogetherMatchBarsDrawnAlone() throws {
        let (view, layer) = try makeView()
        let played = try XCTUnwrap(layer.sublayers?.first?.sublayers?.first as? WaveformPlayedLayer)
        view.runtime.set("progress", .double(24))
        view.updateNow()
        for (alignment, width, radius) in [("bottom", 2.0, 1.0), ("center", 2.0, 1.0), ("center", 2.3, 1.0), ("center", 2.5, 0.4), ("bottom", 3.0, 0.0), ("center", 3.0, 1.5)] {
            let draws = (layer.draws, played.draws, layer.sharedDraws)
            view.runtime.set("alignment", .string(alignment))
            view.runtime.set("width", .double(width))
            view.runtime.set("radius", .double(radius))
            view.runtime.set("peaks", .list((0 ..< 10).map { .double(Double($0 * 37 % 100) / 100) }))
            view.updateNow()
            XCTAssertEqual(layer.draws, draws.0 + 1)
            XCTAssertEqual(played.draws, draws.1 + 1)
            XCTAssertEqual(layer.sharedDraws, draws.2 + 1)
            let together = try (bitmap(layer), bitmap(played))
            layer.setNeedsDisplay()
            layer.displayIfNeeded()
            played.setNeedsDisplay()
            played.displayIfNeeded()
            XCTAssertEqual(try bitmap(layer), together.0, "\(alignment) \(width)")
            XCTAssertEqual(try bitmap(played), together.1, "\(alignment) \(width)")
        }
    }

    func testAMaskUsedAgainDrawsTheBarsLikeTheirPaths() throws {
        WaveformLayer.Bars.masks.removeAll()
        let (view, layer) = try makeView()
        let played = try XCTUnwrap(layer.sublayers?.first?.sublayers?.first as? WaveformPlayedLayer)
        view.runtime.set("progress", .double(18))
        var seed: UInt64 = 7
        func pick<T>(_ options: [T]) -> T {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return options[Int(seed >> 33) % options.count]
        }
        for step in 0 ..< 150 {
            view.runtime.set("peaks", .list((0 ..< 10).map { [step = pick([0, 1, 2])] in .double(Double(($0 + step) * 37 % 100) / 100) }))
            view.runtime.set("lo", .double(pick([0, 6])))
            view.runtime.set("hi", .double(pick([20, 24])))
            view.runtime.set("alignment", .string(pick(["center", "bottom"])))
            view.runtime.set("width", .double(pick([2, 2.5])))
            view.updateNow()
            let masked = try (bitmap(layer), bitmap(played))
            for part in [layer, played] as [CALayer] {
                part.setNeedsDisplay()
                part.displayIfNeeded()
            }
            XCTAssertEqual(try bitmap(layer), masked.0, "step \(step)")
            XCTAssertEqual(try bitmap(played), masked.1, "step \(step)")
        }
        XCTAssertLessThanOrEqual(WaveformLayer.Bars.masks.count, 48)
        XCTAssertGreaterThan(layer.sharedDraws, 100)
    }

    func testEqualBarsShareOneMaskWhateverTheirColours() throws {
        WaveformLayer.Bars.masks.removeAll()
        let document = try LoomCompiler.compile("""
        state ink = "#0000ffff"
        HStack(spacing: 0) { for i in range(3) { Waveform([1, 0.5, 0.2], progress: 5, color: ink, played: "#00ff00ff").frame(width: 10, height: 20) } }
        """)
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 30, height: 20))
        let window = RetinaTestWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        XCTAssertEqual(WaveformLayer.Bars.masks.count, 1)
        view.runtime.set("ink", .string("#ff0000ff"))
        view.updateNow()
        XCTAssertEqual(WaveformLayer.Bars.masks.count, 1)
    }

    func testAWaveformWithoutFromAndToPlaysAcrossAllBars() throws {
        let (view, layer) = try makeView(range: "")
        view.runtime.set("progress", .double(10))
        view.updateNow()
        XCTAssertEqual(layer.drawing.trim, 0 ..< .greatestFiniteMagnitude)
        XCTAssertEqual(layer.playedWidth, 10)
        XCTAssertEqual(pixel(layer, 7, 10), [0, 255, 0])
        XCTAssertEqual(pixel(layer, 13, 10), [0, 0, 255])
    }

    func testBarsTakeTheirRangeColours() throws {
        let (_, layer) = try makeView()
        XCTAssertEqual(layer.drawing.peaks.count, 10)
        XCTAssertEqual(layer.drawing.trim, 6 ..< 24)
        XCTAssertEqual(pixel(layer, 1, 10), [255, 0, 0])
        XCTAssertEqual(pixel(layer, 7, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 25, 10), [255, 0, 0])
        XCTAssertEqual(pixel(layer, 1, 2), [0, 0, 0])
    }

    func testProgressRedrawsThePlayedPartOnly() throws {
        let (view, layer) = try makeView()
        view.runtime.set("progress", .double(10))
        view.updateNow()
        XCTAssertEqual(layer.drawing.progress, 10)
        XCTAssertEqual(pixel(layer, 7, 10), [0, 255, 0])
        XCTAssertEqual(pixel(layer, 9.5, 10), [0, 255, 0])
        XCTAssertEqual(pixel(layer, 10.5, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 13, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 1, 10), [255, 0, 0])
    }

    func testOnlyChangesInvalidateTheDrawing() throws {
        let (view, layer) = try makeView()
        layer.displayIfNeeded()
        let draws = layer.draws
        let before = layer.drawing
        view.runtime.set("lo", .double(6))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.drawing, before)
        XCTAssertEqual(layer.draws, draws)
        view.runtime.set("progress", .double(15))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.draws, draws, "the playhead only moves the played clip")
        XCTAssertEqual(layer.playedWidth, 9)
        view.runtime.set("hi", .double(12))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.draws, draws + 1)
        XCTAssertEqual(layer.drawing.trim, 6 ..< 12)
        XCTAssertEqual(layer.playedWidth, 6)
    }

    #if DEBUG && os(macOS)
    func testMirrorReusesWaveformPixelsUntilTheBarsChange() throws {
        let (view, layer) = try makeView()
        let mirror = GPUIMirror()
        let sink = GPUIRecordingSink()
        func record() {
            view.updateNow()
            CATransaction.flush()
            _ = mirror.frame(root: layer, size: layer.bounds.size, scale: 2, time: 1, sink: sink)
        }

        view.runtime.set("progress", .double(10))
        record()
        let first = sink.images.map(\.resource)
        let pixels = sink.uploads.map(\.bgra)
        let reads = mirror.resources.work.readbacks.count
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(sink.uploads.map(\.resource), first)
        XCTAssertEqual(reads, 2)
        let before = sink.items
        view.runtime.set("progress", .double(15))
        record()
        XCTAssertEqual(layer.playedWidth, 9)
        XCTAssertNotEqual(sink.items, before)
        XCTAssertEqual(sink.images.map(\.resource), first)
        XCTAssertTrue(sink.uploads.isEmpty)
        XCTAssertEqual(mirror.resources.work.readbacks.count, reads)

        view.runtime.set("peaks", .list(Array(repeating: .double(0.25), count: 10)))
        record()
        XCTAssertEqual(sink.uploads.count, 2)
        XCTAssertEqual(sink.uploads.map(\.resource), sink.images.map(\.resource))
        for (old, new) in zip(pixels, sink.uploads) {
            XCTAssertNotEqual(new.bgra, old)
        }
        let updated = mirror.resources.work.readbacks.count
        record()
        XCTAssertEqual(mirror.resources.work.readbacks.count, updated)

        view.runtime.set("peaks", .list([]))
        record()
        XCTAssertEqual(sink.uploads.count, 2)
        for upload in sink.uploads {
            XCTAssertTrue(upload.pixels.allSatisfy { $0 == 0 })
        }
    }
    #endif

    func testPeaksAndBarsSurviveTheBinaryRoundTrip() throws {
        let decoded = try Document(data: try LoomCompiler.compile("Waveform([0.5, 1], bars: [\"width\": 3]).frame(width: 10, height: 10)").encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.kind == .waveform && $0.prop(.peaks) != nil && $0.prop(.bars) != nil })
    }
}
