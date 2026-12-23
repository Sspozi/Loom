import AppKit
import Metal
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class MetalGlassTests: XCTestCase {
    private var saved: (Bool, () -> Bool, CGColorSpace?) = (false, { false }, nil)

    override func setUp() {
        saved = (LoomMetalGlass.enabled, LoomMetalGlass.reduceTransparency, LoomMetalGlass.workingSpace)
        LoomMetalGlass.enabled = true
        LoomMetalGlass.reduceTransparency = { false }
        LoomMetalGlass.workingSpace = nil
    }

    override func tearDown() {
        LoomMetalGlass.enabled = saved.0
        LoomMetalGlass.reduceTransparency = saved.1
        LoomMetalGlass.workingSpace = saved.2
    }

    func testShapedGlassFallbackUsesAnIndependentGaussianBlur() throws {
        let glass = LoomGlass()
        glass.configure(key: LoomGlassKey(dark: false, tint: [0, 0, 0, 1], shaped: true),
                        tint: LoomTheme.rgb(0), border: LoomTheme.rgb(0))
        let filter = try XCTUnwrap(glass.root.backgroundFilters?.first as? CIFilter)
        XCTAssertEqual(filter.name, "CIGaussianBlur")
        XCTAssertEqual(filter.value(forKey: kCIInputRadiusKey) as? CGFloat, 20)
    }

    private func requireGPU() throws {
        guard LoomShaders.isAvailable else { throw XCTSkip("Metal device and LoomUI shader library required") }
        guard #available(macOS 10.14, *), LoomMetalGlassPipelines.shared != nil else { throw XCTSkip("Metal glass pipelines unavailable") }
    }

    private static let stripes = """
    state glass = true
    state wide = false
    ZStack(alignment: .topLeading) {
        HStack(spacing: 0) {
            for i in range(20) key i {
                Rect().fill(i % 2 == 0 ? "#000000" : "#FFFFFF").frame(width: 20, height: 300)
            }
        }
        if glass {
            ZStack {}.frame(width: wide ? 240 : 200, height: 150).glass(radius: 12).offset(x: 100, y: 75).id("glass")
        }
    }.frame(width: 400, height: 300)
    """

    private func view(_ source: String = MetalGlassTests.stripes) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    private func layer(_ view: LoomView, id: String) -> LoomLayer? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found?.renderObject as? LoomLayer
    }

    func testPyramidBlurKeepsDriverScratchSmall() throws {
        try requireGPU()
        guard #available(macOS 11.0, *) else { throw XCTSkip("Apple GPU families required") }
        let pipelines = try XCTUnwrap(LoomMetalGlassPipelines.shared)
        guard pipelines.device.supportsFamily(.apple7) else { throw XCTSkip("measured on Apple silicon") }
        let blur = try XCTUnwrap(pipelines.compute("lg_copy_blur"))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 64, height: 64, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        let source = try XCTUnwrap(pipelines.device.makeTexture(descriptor: descriptor))
        let target = try XCTUnwrap(pipelines.device.makeTexture(descriptor: descriptor))
        let before = try XCTUnwrap(footprintBytes())
        let parameters: [Int32] = [0, 0, 63, 63, 32, 32, 1, 0, 64]
        for _ in 0..<8 {
            let commands = try XCTUnwrap(pipelines.queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(commands.makeComputeCommandEncoder())
            encoder.setComputePipelineState(blur)
            encoder.setTexture(source, index: 0)
            encoder.setTexture(target, index: 1)
            encoder.setBytes(parameters, length: parameters.count * 4, index: 0)
            encoder.dispatchThreadgroups(MTLSize(width: 2, height: 2, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
        }
        let after = try XCTUnwrap(footprintBytes())
        XCTAssertLessThan(after - before, 50 << 20)
    }

    func testSourceStringMatchesTheMetalFiles() throws {
        let shaders = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LoomUI/Shaders")
        XCTAssertEqual(try String(contentsOf: shaders.appendingPathComponent("LoomMetalGlass.metal"), encoding: .utf8), LoomMetalGlassSource.program)
        XCTAssertEqual(try String(contentsOf: shaders.appendingPathComponent("LoomMetalGlassPyramid.metal"), encoding: .utf8), LoomMetalGlassSource.pyramid)
        let defines = LoomMetalGlassSource.program.split(separator: "\n").filter { $0.hasPrefix("#define U_") }.map(String.init)
        let expected = MetalGlassUniforms.fields.map { "#define U_\($0.0) \($0.1)" }
        XCTAssertEqual(defines, expected)
    }

    func testSwitchingToLegacyAndThenRemovingGlassDetachesUnusedLayers() throws {
        LoomMetalGlass.enabled = false
        let (view, window) = try view()
        defer { window.close() }
        view.renderer.glassFactory = nil
        let element = try XCTUnwrap(view.element(id: "glass"))
        let layer = LoomLayer()
        layer.frame = CGRect(x: 0, y: 0, width: 200, height: 150)
        let metal = LoomMetalGlass(layer: layer)
        metal.own.mount(on: layer)
        let baked = CALayer()
        layer.addSublayer(baked)
        let surface = layer.surfaceIfNeeded()
        surface.metalGlass = metal
        surface.baked = baked
        view.renderer.applyGlass(layer, element)
        XCTAssertNil(surface.metalGlass)
        XCTAssertNil(metal.own.output.superlayer)
        XCTAssertNil(surface.baked)
        XCTAssertNil(baked.superlayer)
        let legacy = try XCTUnwrap(surface.glass)
        XCTAssertTrue(legacy.root.superlayer === layer)
        view.renderer.applyGlass(layer, view.runtime.root)
        XCTAssertNil(surface.glass)
        XCTAssertNil(legacy.root.superlayer)
    }

    func testMixedOutlineGroupMapsIntoTheCaptureAndFallsBackPerMember() throws {
        let root = CALayer(), owner = LoomLayer(), left = LoomLayer(), right = LoomLayer()
        root.bounds = CGRect(x: 0, y: 0, width: 520, height: 340)
        owner.frame = root.bounds
        root.addSublayer(owner)
        left.frame = CGRect(x: 100, y: 110, width: 80, height: 40)
        right.frame = CGRect(x: 210, y: 120, width: 110, height: 80)
        owner.addSublayer(left)
        owner.addSublayer(right)
        let shape = LoomMetalGlass(layer: left), rounded = LoomMetalGlass(layer: right)
        left.surfaceIfNeeded().metalGlass = shape
        right.surfaceIfNeeded().metalGlass = rounded
        shape.path = CGPath(ellipseIn: left.bounds, transform: nil)
        shape.look.dark = true
        shape.look.contentLensing = true
        rounded.look.radius = 72
        let group = LoomMetalGlassGroup(spacing: 48)
        group.add(shape)
        group.add(rounded)
        group.mount(on: owner)
        func plan() -> LoomMetalGlassGroup.Plan? {
            group.plan(root: root, scale: 2, live: false, gamma: 2.2)
        }
        let mixed = try XCTUnwrap(plan())
        XCTAssertEqual(mixed.root.elements.map(\.frame), [[100, 110, 220, 90]])
        XCTAssertTrue(mixed.sdfDark)
        XCTAssertNil(mixed.lensed)
        let dx = -mixed.canvas.minX, dy = -mixed.canvas.minY
        XCTAssertEqual(mixed.sdfRect, CGRect(x: 52, y: 62, width: 316, height: 186).offsetBy(dx: dx, dy: dy))
        XCTAssertEqual(mixed.sdfGroup.count, 2)
        XCTAssertEqual(mixed.sdfGroup.first?.path.boundingBoxOfPath, left.frame.offsetBy(dx: dx, dy: dy))
        XCTAssertNil(mixed.sdfGroup.first?.rounded)
        XCTAssertEqual(mixed.sdfGroup.last?.rounded?.cornerRadius, 40)
        rounded.path = CGPath(rect: CGRect(x: 0, y: 0, width: 0.5, height: 8), transform: nil)
        let fallback = try XCTUnwrap(plan())
        XCTAssertTrue(fallback.sdfGroup.isEmpty)
        XCTAssertEqual(fallback.root.elements.map(\.cornerRadius), [0, 40])
        right.frame.size.width = 0.5
        let tiny = try XCTUnwrap(plan())
        XCTAssertEqual(tiny.root.elements.count, 1)
        XCTAssertNil(tiny.sdfPath)
        XCTAssertNil(tiny.lensed)
        right.isHidden = true
        let lone = try XCTUnwrap(plan())
        XCTAssertNotNil(lone.sdfPath)
        XCTAssertTrue(lone.sdfGroup.isEmpty)
        XCTAssertTrue(lone.lensed?.layer === left)
        left.isHidden = true
        XCTAssertNil(plan())
        left.isHidden = false
        owner.removeFromSuperlayer()
        XCTAssertNil(plan())
    }

    func testMountUnmountAndReuse() throws {
        try requireGPU()
        let (view, window) = try view()
        defer { window.close() }
        let owner = try XCTUnwrap(layer(view, id: "glass"))
        let glass = try XCTUnwrap(owner.surface?.metalGlass)
        XCTAssertTrue(owner.sublayers?.first === glass.own.output)
        XCTAssertNil(owner.surface?.glass)
        XCTAssertNil(owner.surface?.hostedGlass)
        XCTAssertEqual(view.renderer.drawMetalGlass(still: true), 1)
        XCTAssertNotNil(glass.own.output.contents)
        XCTAssertGreaterThan(glass.own.output.frame.width, 200)
        XCTAssertEqual(view.renderer.drawMetalGlass(still: false), 1)
        XCTAssertEqual(view.renderer.drawMetalGlass(still: false), 0)
        view.runtime.set("wide", .bool(true))
        view.updateNow()
        XCTAssertTrue(owner.surface?.metalGlass === glass)
        XCTAssertEqual(view.renderer.drawMetalGlass(still: false), 1)
        view.runtime.set("glass", .bool(false))
        view.updateNow()
        XCTAssertNil(glass.own.output.superlayer)
        XCTAssertTrue(view.renderer.metalGlass.isEmpty)
        view.runtime.set("glass", .bool(true))
        view.updateNow()
        let again = try XCTUnwrap(layer(view, id: "glass"))
        XCTAssertNotNil(again.surface?.metalGlass)
        XCTAssertFalse(view.renderer.metalGlass.isEmpty)
    }

    func testFallsBackWhenTransparencyIsReduced() throws {
        try requireGPU()
        LoomMetalGlass.reduceTransparency = { true }
        let (view, window) = try view()
        defer { window.close() }
        let owner = try XCTUnwrap(layer(view, id: "glass"))
        XCTAssertNil(owner.surface?.metalGlass)
        XCTAssertTrue(view.renderer.metalGlass.isEmpty)
    }

    func testRimRefractsTheStripes() throws {
        try requireGPU()
        let image: CGImage = try LoomView.withSoftwareSnapshot {
            let (view, window) = try view()
            defer { window.close() }
            return try XCTUnwrap(view.snapshotImage(scale: 2))
        }
        let w = image.width, h = image.height
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: LoomRasterSpace.sRGB,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = try XCTUnwrap(ctx.makeImage()?.dataProvider?.data as Data?)
        func red(_ x: Int, _ y: Int) -> Int { Int(px[(y * w + x) * 4]) }
        let y = 300
        XCTAssertEqual(red(20, y), 0)
        XCTAssertEqual(red(60, y), 255)
        let inside = (230...570).map { red($0, y) }
        XCTAssertGreaterThan(inside.min() ?? 0, 120)
        XCTAssertLessThan(inside.max() ?? 255, 255)
        let rim = (202...232).map { red($0, y) }
        let core = (380...410).map { red($0, y) }
        XCTAssertGreaterThan((rim.max() ?? 0) - (rim.min() ?? 0), 10)
        XCTAssertGreaterThan((core.max() ?? 0) - (core.min() ?? 0), 5)
        let flatBand = (202...232).map { x -> Int in ((x / 2) / 20) % 2 == 0 ? 0 : 255 }
        XCTAssertNotEqual(rim.map { $0 > 200 }, flatBand.map { $0 > 200 })
    }
}

final class MetalGlassCostTests: XCTestCase {
    func testFrameCost() throws {
        guard LoomShaders.isAvailable, #available(macOS 10.14, *), LoomMetalGlassPipelines.shared != nil else { throw XCTSkip("Metal glass pipelines unavailable") }
        let enabled = LoomMetalGlass.enabled, reduce = LoomMetalGlass.reduceTransparency
        LoomMetalGlass.enabled = true
        LoomMetalGlass.reduceTransparency = { false }
        defer {
            LoomMetalGlass.enabled = enabled
            LoomMetalGlass.reduceTransparency = reduce
        }
        for rows in [0, 400] {
            let doc = try Document(data: LoomCompiler.compile("""
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    for i in range(\(rows)) key i {
                        HStack(spacing: 2) { Rect().fill(.accent).frame(width: 30, height: 1); Text("row \\(i)").font(.caption) }
                    }
                }
                HStack(spacing: 0) {
                    for i in range(20) key i { Rect().fill(i % 2 == 0 ? "#000000" : "#FFFFFF@0.5").frame(width: 20, height: 300) }
                }
                ZStack {}.frame(width: 200, height: 150).glass(radius: 12).offset(x: 100, y: 75).id("glass")
            }.frame(width: 400, height: 300)
            """).encoded())
            let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.updateNow()
            defer { window.close() }
            let group = try XCTUnwrap(view.renderer.metalGlass.groups.values.first)
            view.renderer.drawMetalGlass(still: false)
            let n = 60
            var capture = 0.0, gpu = 0.0, total = 0.0, idle = 0.0, unchangedRedraws = 0
            for _ in 0..<n {
                group.dirty = true
                let t = CACurrentMediaTime()
                XCTAssertEqual(view.renderer.drawMetalGlass(still: false), 1)
                total += CACurrentMediaTime() - t
                let deadline = Date().addingTimeInterval(2)
                while group.inFlight > 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
                capture += group.lastCaptureSeconds
                gpu += group.lastGPUSeconds
                let i = CACurrentMediaTime()
                unchangedRedraws += view.renderer.drawMetalGlass(still: false)
                idle += CACurrentMediaTime() - i
            }
            XCTAssertLessThanOrEqual(unchangedRedraws, n / 10)
            print(String(format: "metal glass cost rows=%d copied=%d layers: redraw %.2f ms (capture %.2f ms, glass passes %.2f ms), unchanged-frame check %.3f ms",
                         rows, group.lastCopiedLayers, total * 1000 / Double(n), capture * 1000 / Double(n), gpu * 1000 / Double(n), idle * 1000 / Double(n)))
        }
    }
}

final class MetalLensTests: XCTestCase {
    func testBackdropStopsBelowTheHostAndDoesNotRetainTheLens() throws {
        let view = LoomView(document: try LoomCompiler.compile("Rect()"), frame: CGRect(x: 0, y: 0, width: 120, height: 40))
        let backing = try XCTUnwrap(view.layer)
        let root = CALayer()
        let child = CALayer()
        root.addSublayer(child)
        XCTAssertTrue(LoomMetalGlassLayer.captureRoot(for: child) === root)
        backing.addSublayer(root)
        XCTAssertTrue(LoomMetalGlassLayer.captureRoot(for: child) === root)
        XCTAssertTrue(LoomMetalGlassLayer.captureRoot(for: root) === root)
        weak var observed: LoomMetalLens?
        do {
            let lens = LoomMetalLens(in: child)
            observed = lens
            XCTAssertTrue(lens.output.superlayer === child)
            XCTAssertTrue(lens.pill.superlayer === child)
            XCTAssertTrue(observed === lens)
        }
        XCTAssertNil(observed)
    }

    func testSegmentsLensLiftsAMetalGlassLens() throws {
        guard LoomShaders.isAvailable, #available(macOS 10.14, *), LoomMetalGlassPipelines.shared != nil else { throw XCTSkip("Metal glass pipelines unavailable") }
        let saved = (LoomMetalGlass.enabled, LoomMetalGlass.reduceTransparency, LoomSegmentsLens.enabled, LoomSelectionLens.reduceMotion)
        LoomMetalGlass.enabled = true
        LoomMetalGlass.reduceTransparency = { false }
        LoomSegmentsLens.enabled = { true }
        LoomSelectionLens.reduceMotion = { false }
        defer {
            LoomMetalGlass.enabled = saved.0
            LoomMetalGlass.reduceTransparency = saved.1
            LoomSegmentsLens.enabled = saved.2
            LoomSelectionLens.reduceMotion = saved.3
        }
        let source = """
        state tab = 0
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                for i in range(24) key i { Rect().fill(i % 2 == 0 ? "#1E6FD9" : "#F2B705").frame(width: 20, height: 160) }
            }
            HStack {
                Segments(titles: ["Chats", "Calls", "Saved"], binding: $tab).id("tabs")
            }.padding(8).glass(radius: 22).offset(x: 60, y: 50)
        }.frame(width: 480, height: 160)
        """
        let view = LoomView(document: try LoomCompiler.compile(source), theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 480, height: 160))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        let segments = try XCTUnwrap(view.element(id: "tabs")?.renderObject as? SegmentsLayer)
        let layers = try XCTUnwrap(segments.lens.layers)
        XCTAssertFalse(layers.hasSurface)
        let slot = segments.slotFrames[1]
        segments.lens.render(selection: slot, lifted: true, animation: .immediate)
        let metal = try XCTUnwrap(layers.metal)
        func settle() {
            metal.draw()
            let deadline = Date().addingTimeInterval(2)
            while metal.inFlight > 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        }
        settle()
        XCTAssertTrue(layers.hasSurface)
        XCTAssertGreaterThan(metal.draws, 0)
        XCTAssertNotNil(metal.output.contents)
        XCTAssertEqual(metal.output.opacity, 1)
        XCTAssertEqual(metal.progress, 1)
        XCTAssertGreaterThan(metal.output.frame.width, slot.width)
        segments.lens.render(selection: slot, lifted: false, animation: .immediate)
        settle()
        XCTAssertEqual(metal.progress, 0)
        XCTAssertNotNil(metal.output.contents)
        XCTAssertFalse(layers.hasSurface)
        if let dir = ProcessInfo.processInfo.environment["LOOM_METAL_GLASS_DEMO"] {
            let image: CGImage? = LoomView.withSoftwareSnapshot {
                segments.lens.render(selection: slot, lifted: true, animation: .immediate)
                return view.snapshotImage(scale: 2)
            }
            let url = URL(fileURLWithPath: dir).appendingPathComponent("segments-lens.png")
            if let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) { try png.write(to: url) }
        }
    }
}

final class MetalGlassPipelineTests: XCTestCase {
    private static func entryPoints(_ source: String) -> [String] {
        let pattern = try? NSRegularExpression(pattern: "^(?:fragment|vertex|kernel)\\s+\\w+\\s+(\\w+)\\(", options: [.anchorsMatchLines])
        let range = NSRange(source.startIndex..., in: source)
        return (pattern?.matches(in: source, range: range) ?? []).compactMap { Range($0.range(at: 1), in: source).map { String(source[$0]) } }
    }

    func testLayerOpacityRoundsLikeAHalfFloat() throws {
        #if arch(arm64)
        guard #available(macOS 11.0, *) else { throw XCTSkip("Float16 needs macOS 11") }
        for step in 0...1020 {
            let opacity = Double(step) / 1020
            let expected = Double(Float16(Float((opacity * 255).rounded() / 255)))
            XCTAssertEqual(MetalGlassVibrant.layerOpacity(opacity), expected, "opacity \(opacity)")
        }
        #else
        throw XCTSkip("Float16 is not available on this architecture")
        #endif
    }

    func testEveryGlassEntryPointIsInternal() {
        let names = Self.entryPoints(LoomMetalGlassSource.program) + Self.entryPoints(LoomMetalGlassSource.pyramid)
        XCTAssertGreaterThanOrEqual(names.count, 16)
        for name in names {
            XCTAssertTrue(LoomShaders.internalFunctions.contains(name), name)
            XCTAssertNil(LoomShaders.shared.pipeline(name), name)
        }
    }

    private static func bytes(_ image: CGImage?) -> (data: Data, row: Int)? {
        guard let image, let data = image.dataProvider?.data as Data? else { return nil }
        return (data, image.bytesPerRow)
    }

    func testOverlayOverBackdropEqualsTheComposite() throws {
        guard LoomShaders.isAvailable, #available(macOS 10.14, *), let pipelines = LoomMetalGlassPipelines.shared else { throw XCTSkip("Metal glass pipelines unavailable") }
        for dark in [false, true] {
            var scene = MetalGlassRecipe(dark: dark, tint: dark ? MetalGlassRecipe.systemBlueTint(dark: true) : nil)
                .scene(canvas: [400, 300], scale: 2, elements: [([100, 75, 200, 150], 12)])
            scene.renderOptions.targetGamma = 2.2
            let plan = try XCTUnwrap(LoomMetalGlassGroup.plan(scene, pad: 8))
            let w = plan.width, h = plan.height
            var pixels = [UInt8](repeating: 255, count: w * h * 4)
            for y in 0..<h {
                for x in 0..<w where ((x + plan.originPixels[0]) / 20) % 2 == 0 {
                    let i = (y * w + x) * 4
                    pixels[i] = UInt8((x * 7) % 256)
                    pixels[i + 1] = UInt8((y * 3) % 256)
                    pixels[i + 2] = 40
                }
            }
            let d = LoomMetalGlassPipelines.surfaceDescriptor(w, h)
            d.storageMode = .managed
            let backdrop = try XCTUnwrap(pipelines.device.makeTexture(descriptor: d))
            backdrop.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: pixels, bytesPerRow: w * 4)
            let (surface, overlay) = try XCTUnwrap(LoomShaders.shared.makeStillTarget(width: w, height: h))
            XCTAssertEqual(surface.width, w)
            let composite = try XCTUnwrap(pipelines.render(plan, backdrop: backdrop, overlay: overlay, keepComposite: true))
            let o = try XCTUnwrap(Self.bytes(LoomShaders.readBack(overlay)))
            let c = try XCTUnwrap(Self.bytes(LoomShaders.readBack(composite)))
            var worst = 0, over1 = 0, covered = 0
            for y in 0..<h {
                for x in 0..<w {
                    let oa = Int(o.data[y * o.row + x * 4 + 3])
                    if oa > 0 { covered += 1 }
                    for k in 0..<3 {
                        let b = Int(pixels[(y * w + x) * 4 + k])
                        let expected = min(255, Int(o.data[y * o.row + x * 4 + k]) + (b * (255 - oa) + 127) / 255)
                        let e = abs(expected - Int(c.data[y * c.row + x * 4 + k]))
                        worst = max(worst, e)
                        if e > 1 { over1 += 1 }
                    }
                }
            }
            XCTAssertGreaterThan(covered, w * h / 4)
            XCTAssertLessThanOrEqual(worst, 1, "dark \(dark)")
            XCTAssertEqual(over1, 0, "dark \(dark)")
        }
    }
}

extension MetalGlassTests {
    func testSegmentsWithoutFramebufferFetchMatchTheFetchPath() throws {
        try requireGPU()
        let pipelines = try XCTUnwrap(LoomMetalGlassPipelines.shared)
        let stripped = MetalGlassFetchFree.program(LoomMetalGlassSource.program)
        XCTAssertFalse(stripped.contains("[[color(0)]]"))
        let lib = try pipelines.device.makeLibrary(source: stripped, options: nil)
        XCTAssertNil(lib.makeFunction(name: "gc_vibrant_frag"))
        XCTAssertNotNil(lib.makeFunction(name: "gc_vibrant_frag_tex"))
        XCTAssertNotNil(lib.makeFunction(name: "gc_mix_frag_tex"))
        let savedClock = LoomMetalGlassSettings.clock
        defer {
            LoomMetalGlassSettings.forceNoFramebufferFetch = false
            LoomMetalGlassSettings.clock = savedClock
        }
        func shot(fetchFree: Bool) throws -> Data {
            LoomMetalGlassSettings.forceNoFramebufferFetch = fetchFree
            var now = 100.0
            LoomMetalGlassSettings.clock = { now }
            let source = """
            state tab = 0
            ZStack(alignment: .topLeading) {
                Rect().fill("#FFFFFF").frame(width: 420, height: 160)
                Segments(titles: ["One", "Two", "Three"], binding: $tab, glassSize: "xl").offset(x: 100, y: 40).id("seg")
            }.frame(width: 420, height: 160)
            """
            let doc = try Document(data: LoomCompiler.compile(source).encoded())
            let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 420, height: 160))
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.close() }
            view.updateNow()
            let seg = try XCTUnwrap(layer(view, id: "seg") as? SegmentsLayer)
            let native = try XCTUnwrap(seg.native)
            seg.press(at: CGPoint(x: native.layout.pillFrames[1].midX, y: 18))
            now = 100.15
            let image = try XCTUnwrap(LoomView.withSoftwareSnapshot { view.snapshotImage(scale: 2) })
            return try XCTUnwrap(image.dataProvider?.data as Data?)
        }
        let a = try shot(fetchFree: false), b = try shot(fetchFree: true)
        XCTAssertEqual(a.count, b.count)
        var worst = 0
        for i in 0..<min(a.count, b.count) { worst = max(worst, abs(Int(a[i]) - Int(b[i]))) }
        print("fetch-free worst \(worst)")
        XCTAssertLessThanOrEqual(worst, 1)
    }

    func testNativeSegmentsDrawTheToolbarControlAndSelectOnRelease() throws {
        try requireGPU()
        let source = """
        state tab = 0
        ZStack(alignment: .topLeading) {
            Rect().fill("#FFFFFF").frame(width: 420, height: 160)
            Segments(titles: ["One", "Two", "Three"], binding: $tab, glassSize: "xl").offset(x: 100, y: 40).id("seg")
        }.frame(width: 420, height: 160)
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 420, height: 160))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        let seg = try XCTUnwrap(layer(view, id: "seg") as? SegmentsLayer)
        let native = try XCTUnwrap(seg.native)
        XCTAssertEqual(seg.bounds.height, 36)
        XCTAssertEqual(seg.bounds.width, native.layout.controlSize.width, accuracy: 0.5)
        let shot = LoomView.withSoftwareSnapshot { view.snapshotImage(scale: 2) }
        let image = try XCTUnwrap(shot)
        let px = (data: try XCTUnwrap(image.dataProvider?.data as Data?), row: image.bytesPerRow)
        let pill = native.layout.pillFrames[0]
        let x = Int((100 + pill.midX) * 2), y = Int((40 + 18) * 2)
        XCTAssertLessThan(Int(px.data[y * px.row + x * 4]), 250)
        func move(_ p: CGPoint) throws -> Int {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(p, to: nil), modifierFlags: [], timestamp: CACurrentMediaTime(),
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            view.mouseMoved(with: event)
            return native.model.state(at: CACurrentMediaTime() + 1).pillLayers
        }
        XCTAssertEqual(try move(CGPoint(x: 100 + pill.midX, y: 58)), 2)
        XCTAssertEqual(try move(CGPoint(x: 100 + native.layout.pillFrames[1].midX, y: 58)), 1)
        XCTAssertEqual(try move(CGPoint(x: 100 + pill.midX, y: 58)), 2)
        XCTAssertEqual(try move(CGPoint(x: 20, y: 140)), 1)
        let target = native.layout.pillFrames[2]
        seg.press(at: CGPoint(x: target.midX, y: 18))
        let pick = try XCTUnwrap(seg.release(at: CGPoint(x: target.midX, y: 18)))
        XCTAssertEqual(pick.index, 2)
        XCTAssertTrue(pick.changed)
        XCTAssertEqual(native.model.releasedSelection, 2)
        window.close()
    }
}

extension MetalGlassTests {
    func testInteractivePressScalesTheGlassAndDrawsTheGlowInsteadOfStretching() throws {
        try requireGPU()
        let source = """
        ZStack(alignment: .topLeading) {
            Rect().fill("#808080").frame(width: 400, height: 300)
            ZStack {}.frame(width: 200, height: 60).glass(radius: 30, interactive: true).onTap {}.offset(x: 100, y: 120).id("press")
        }.frame(width: 400, height: 300)
        """
        let (view, window) = try self.view(source)
        defer { window.close() }
        let l = try XCTUnwrap(layer(view, id: "press"))
        let m = try XCTUnwrap(l.surface?.metalGlass)
        var clock = 100.0
        LoomMetalGlass.clock = { clock }
        defer { LoomMetalGlass.clock = nil }
        view.renderer.metalPress(l, local: CGPoint(x: 100, y: 30), tracking: true)
        view.renderer.metalPress(l, local: CGPoint(x: 160, y: 30), tracking: true)
        clock = 100.3
        view.renderer.tickMetalPress(m, layer: l)
        XCTAssertEqual(l.transform.m11, 1 + 2.25 / 200, accuracy: 2e-3)
        XCTAssertEqual(l.transform.m11, l.transform.m22, accuracy: 1e-9)
        XCTAssertEqual(l.pressTransform == nil, true)
        let st = try XCTUnwrap(m.pressState)
        XCTAssertGreaterThan(st.glowOpacity, 0)
        XCTAssertEqual(st.glowCenter.x, 160, accuracy: 0.05)
        view.renderer.metalPress(l, local: CGPoint(x: 160, y: 30), tracking: false)
        clock = 103
        view.renderer.tickMetalPress(m, layer: l)
        XCTAssertNil(m.pressState)
        XCTAssertTrue(CATransform3DEqualToTransform(l.transform, CATransform3DIdentity) || l.transform.m11 == 1)
    }
}

extension MetalGlassTests {
    private static func half(_ b: UInt16) -> Double {
        let e = Int((b >> 10) & 0x1f), m = Double(b & 0x3ff)
        let v = e == 0 ? m / 1024 * pow(2, -14) : (1 + m / 1024) * pow(2, Double(e - 15))
        return b & 0x8000 != 0 ? -v : v
    }

    func testGPUIOutlineAndMetalFieldShareTheSameLocalCoordinates() throws {
        guard #available(macOS 10.14, *) else { throw XCTSkip("Glass paths need macOS 10.14") }
        let rect = CGRect(x: -4, y: 10, width: 32, height: 24)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -2, y: 12))
        path.addLine(to: CGPoint(x: 20, y: 12))
        path.addQuadCurve(to: CGPoint(x: 20, y: 28), control: CGPoint(x: 26, y: 18))
        path.addCurve(to: CGPoint(x: 0, y: 28), control1: CGPoint(x: 18, y: 32), control2: CGPoint(x: 4, y: 32))
        path.closeSubpath()
        let outline = try XCTUnwrap(GlassProgramOutline(path, rect: rect, scale: 2))
        XCTAssertEqual(outline.steps.first, .move([-2, 12]))
        XCTAssertEqual(outline.localSteps.first, .move([2, 22]))
        XCTAssertEqual(outline.localSteps, LoomMetalGlassPipelines.steps(path, rect: rect))
        let mask = try XCTUnwrap(outline.coverage?(64, 48))
        XCTAssertEqual(mask.count, 64 * 48)
        XCTAssertEqual(mask[0], 0)
        XCTAssertEqual(mask[24 * 64 + 32], 255)
    }

    func testPathFieldOfACircleIsItsExactDistanceClampedAtTheImageMargin() throws {
        try checkCircleField(CGPath(ellipseIn: CGRect(x: 30, y: 30, width: 100, height: 100), transform: nil), accuracy: 0.05)
    }

    func testOutlinesPastTheSegmentLimitFallBackToTheJumpFlood() throws {
        let points = (0..<3000).map { i -> CGPoint in
            let a = Double(i) / 3000 * 2 * Double.pi
            return CGPoint(x: 80 + 50 * cos(a), y: 80 + 50 * sin(a))
        }
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        XCTAssertNil(MetalGlassPathSDF.segments(LoomMetalGlassPipelines.steps(path, rect: CGRect(x: 0, y: 0, width: 160, height: 160))))
        try checkCircleField(path, accuracy: 0.35)
    }

    private func fieldDistances(_ path: CGPath, side: Int) throws -> [Double]? {
        let pipelines = try XCTUnwrap(LoomMetalGlassPipelines.shared)
        let cb = try XCTUnwrap(pipelines.queue.makeCommandBuffer())
        guard let field = pipelines.field(path, rect: CGRect(x: 0, y: 0, width: side, height: side), scale: 1, distances: (40, -40), commandBuffer: cb) else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: side, height: side, mipmapped: false)
        d.storageMode = .shared
        let copy = try XCTUnwrap(pipelines.device.makeTexture(descriptor: d))
        XCTAssertTrue(pipelines.copy(cb, from: field, to: copy))
        cb.commit()
        cb.waitUntilCompleted()
        XCTAssertNil(cb.error)
        var raw = [UInt16](repeating: 0, count: side * side * 4)
        copy.getBytes(&raw, bytesPerRow: side * 8, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        return (0..<(side * side)).map { Self.half(raw[$0 * 4]) }
    }

    func testOpenSubpathsFillAsCoreGraphicsFillsThem() throws {
        try requireGPU()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 10, y: 10))
        path.addLine(to: CGPoint(x: 90, y: 14))
        path.addLine(to: CGPoint(x: 50, y: 80))
        path.move(to: CGPoint(x: 30, y: 90))
        path.addQuadCurve(to: CGPoint(x: 110, y: 90), control: CGPoint(x: 70, y: 10))
        path.addLine(to: CGPoint(x: 100, y: 120))
        path.move(to: CGPoint(x: 5, y: 60))
        path.addLine(to: CGPoint(x: 60, y: 100))
        XCTAssertNotNil(MetalGlassPathSDF.segments(LoomMetalGlassPipelines.steps(path, rect: CGRect(x: 0, y: 0, width: 128, height: 128))))
        let distances = try XCTUnwrap(fieldDistances(path, side: 128))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.addPath(path)
        ctx.fillPath()
        let image = try XCTUnwrap(ctx.makeImage()?.dataProvider?.data as Data?)
        var compared = 0
        for i in 0..<(128 * 128) where abs(distances[i]) > 1.5 {
            compared += 1
            XCTAssertEqual(distances[i] < 0, image[i] > 127, "row \(i / 128) column \(i % 128)")
        }
        XCTAssertGreaterThan(compared, 12000)
    }

    func testHostileOutlinesNeitherTrapNorExceedTheWorkLimit() throws {
        try requireGPU()
        let pipelines = try XCTUnwrap(LoomMetalGlassPipelines.shared)
        let huge = CGMutablePath()
        huge.move(to: .zero)
        huge.addQuadCurve(to: CGPoint(x: 100, y: 100), control: CGPoint(x: 1e40, y: 0))
        let many = CGMutablePath()
        func rim(_ i: Double) -> CGPoint { CGPoint(x: 50 + 40 * cos(i / 5000 * 2 * Double.pi), y: 50 + 40 * sin(i / 5000 * 2 * Double.pi)) }
        many.move(to: rim(0))
        for i in 0..<5000 { many.addQuadCurve(to: rim(Double(i) + 1), control: rim(Double(i) + 0.5)) }
        for path in [huge, many, CGMutablePath()] { _ = try fieldDistances(path, side: 100) }
        for bad in [CGFloat.nan, .infinity, 1e40] {
            let cb = try XCTUnwrap(pipelines.queue.makeCommandBuffer())
            XCTAssertNil(pipelines.field(many, rect: CGRect(x: 0, y: 0, width: bad, height: 100), scale: 2, commandBuffer: cb))
            XCTAssertNil(LoomMetalGlassGroup.pathShape(huge, bounds: CGRect(x: 0, y: 0, width: 100, height: 100), frame: CGRect(x: 0, y: 0, width: 100, height: 100)))
            XCTAssertNil(pipelines.groupField([], rect: CGRect(x: bad, y: 0, width: 100, height: 100), smoothness: 0, clamp: 10, scale: 1, commandBuffer: cb))
        }
        let fan = CGMutablePath()
        fan.addLines(between: (0..<2000).map { i in
            let a = Double(i) / 2000 * 2 * Double.pi, r = i % 2 == 0 ? 1900.0 : 1500.0
            return CGPoint(x: 2000 + r * cos(a), y: 2000 + r * sin(a))
        })
        fan.closeSubpath()
        let rect = CGRect(x: 0, y: 0, width: 4000, height: 4000)
        let segments = try XCTUnwrap(MetalGlassPathSDF.segments(LoomMetalGlassPipelines.steps(fan, rect: rect)))
        XCTAssertFalse(MetalGlassPathSDF.affordable(width: 4000, height: 4000, segments: segments.count / 4))
        let cb = try XCTUnwrap(pipelines.queue.makeCommandBuffer())
        XCTAssertNotNil(pipelines.field(fan, rect: rect, scale: 1, commandBuffer: cb))
        cb.commit()
        cb.waitUntilCompleted()
        XCTAssertNil(cb.error)
    }

    private func checkCircleField(_ path: CGPath, accuracy: Double) throws {
        try requireGPU()
        let pipelines = try XCTUnwrap(LoomMetalGlassPipelines.shared)
        let rect = CGRect(x: 0, y: 0, width: 160, height: 160)
        let cb = try XCTUnwrap(pipelines.queue.makeCommandBuffer())
        let field = try XCTUnwrap(pipelines.field(path, rect: rect, scale: 2, commandBuffer: cb))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: field.width, height: field.height, mipmapped: false)
        d.storageMode = .shared
        let copy = try XCTUnwrap(pipelines.device.makeTexture(descriptor: d))
        XCTAssertTrue(pipelines.copy(cb, from: field, to: copy))
        cb.commit()
        cb.waitUntilCompleted()
        XCTAssertEqual(field.width, 320)
        var raw = [UInt16](repeating: 0, count: 320 * 320 * 4)
        copy.getBytes(&raw, bytesPerRow: 320 * 8, from: MTLRegionMake2D(0, 0, 320, 320), mipmapLevel: 0)
        func sample(_ x: Double, _ y: Double) -> (d: Double, nx: Double, ny: Double) {
            let col = Int(x * 2), row = 319 - Int(y * 2)
            let i = (row * 320 + col) * 4
            return (Self.half(raw[i]), Self.half(raw[i + 1]), Self.half(raw[i + 2]))
        }
        for (x, y) in [(80.25, 80.25), (80.25, 40.25), (140.25, 80.25), (80.25, 150.25), (110.25, 110.25)] {
            let s = sample(x, y)
            let dx = x - 80, dy = y - 80, r = (dx * dx + dy * dy).squareRoot()
            XCTAssertEqual(s.d, min(r - 50, MetalGlassPathSDF.margin(m: 100)), accuracy: accuracy, "\(x),\(y)")
            if r > 5 {
                XCTAssertEqual(s.nx, dx / r, accuracy: 0.05, "\(x),\(y)")
                XCTAssertEqual(s.ny, dy / r, accuracy: 0.05, "\(x),\(y)")
            }
        }
    }

    func testPathGlassDrawsTheTextureSDFGlassWithItsShadowInsteadOfMaskingTheOutline() throws {
        try requireGPU()
        let star = "M100 0 L124.687 66.021 L195.106 69.098 L139.944 112.979 L158.779 180.902 L100 142 L41.221 180.902 L60.056 112.979 L4.894 69.098 L75.313 66.021 Z"
        let source = """
        ZStack(alignment: .topLeading) {
            Rect().fill("#808080").frame(width: 400, height: 300)
            Rect("\(star)").frame(width: 200, height: 190).glass().offset(x: 100, y: 55).id("star")
        }.frame(width: 400, height: 300)
        """
        let (view, window) = try self.view(source)
        defer { window.close() }
        let group = try XCTUnwrap(layer(view, id: "star")?.surface?.metalGlass?.group)
        XCTAssertNil(group.output.mask)
        let root = view.renderer.root
        let plan = try XCTUnwrap(group.plan(root: root, scale: 2, live: false, gamma: 2.2))
        XCTAssertNotNil(plan.sdfPath)
        XCTAssertEqual(plan.sdfRect.width, 276)
        XCTAssertEqual(plan.sdfRect.height, 266)
        XCTAssertEqual(plan.scene.elements.count, 1)
        for isKey in [true, false] {
            view.renderer.metalGlass.follow(keyWindow: isKey)
            let image = try XCTUnwrap(LoomView.withSoftwareSnapshot { view.snapshotImage(scale: 2) })
            let w = image.width, h = image.height
            let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: LoomRasterSpace.sRGB,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let px = try XCTUnwrap(ctx.makeImage()?.dataProvider?.data as Data?)
            func red(_ x: Double, _ y: Double) -> Int { Int(px[(Int(y * 2) * w + Int(x * 2)) * 4]) }
            XCTAssertGreaterThan(red(200, 150), 160)
            XCTAssertEqual(red(20, 20), 128)
            XCTAssertEqual(red(105, 60), red(20, 20), accuracy: 2)
            if isKey {
                XCTAssertLessThan(red(200, 236 + 10), 128)
            } else {
                XCTAssertEqual(red(200, 236 + 10), 128)
            }
        }
    }

    func testRestingSegmentsDrawTheEdgeHighlightOfTheDisplayScale() throws {
        try requireGPU()
        let layout = MetalGlassSegmentedLayout(labels: ["One", "Two"], advances: [30, 30], size: .extraLarge)
        let state = MetalGlassSegmentedLens(layout: layout, selected: 0).state(at: 0)
        let frame = LoomGlassSegmentedFrame(layout: layout, state: state, dark: false, key: true, origin: CGPoint(x: 100, y: 100))
        for (scale, height) in [(1.0, 1.0), (2.0, 0.5), (3.0, 1.6 / 3)] {
            let (_, platter) = try XCTUnwrap(LoomGlassSegmentedRenderer.shared.plan(frame, canvas: [400, 300], scale: scale, gamma: 2.2))
            XCTAssertEqual(platter.inputs.numbers["KeyFillHighlightHeight"] ?? 0, height, accuracy: 1e-9)
            XCTAssertEqual(platter.inputs.numbers["KeyFillHighlightEffectOffset"] ?? 0, -height, accuracy: 1e-9)
        }
    }

    private static func crossing(_ curves: Int) -> String {
        var seed: UInt64 = 1
        func r() -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 40) % 100
        }
        return (0..<curves).reduce("M\(r()) \(r())") { s, _ in s + "C\(r()) \(r()) \(r()) \(r()) \(r()) \(r())" } + "Z"
    }

    private static func gear(_ teeth: Int) -> String {
        (0..<teeth * 2).reduce("") { s, i in
            let a = Double(i) * .pi / Double(teeth), r = i % 2 == 0 ? 48.0 : 42.0
            return s + String(format: "%@%.3f %.3f", i == 0 ? "M" : "L", 50 + r * cos(a), 50 + r * sin(a))
        } + "Z"
    }

    private static let heart = "M100 45 C100 20 75 0 50 0 C20 0 0 25 0 55 C0 105 60 140 100 180 C140 140 200 105 200 55 C200 25 180 0 150 0 C125 0 100 20 100 45 Z"

    private func outlineScene(_ path: String, width: Int, height: Int, glass: String = ".glass()") -> String {
        """
        ZStack(alignment: .topLeading) {
            Rect().fill("#808080").frame(width: 400, height: 300)
            Rect("\(path)").frame(width: \(width), height: \(height))\(glass).id("shape")
        }.frame(width: 400, height: 300)
        """
    }

    private func group(_ view: LoomView) throws -> LoomMetalGlassGroup {
        try XCTUnwrap(layer(view, id: "shape")?.surface?.metalGlass?.group)
    }

    private func maskElements(_ group: LoomMetalGlassGroup) -> Int {
        LoomSurfaceValues.elementCount((group.output.mask as? CAShapeLayer)?.path)
    }

    func testAHostileOutlineNeverReachesCoreGraphics() throws {
        try requireGPU()
        for (curves, glass) in [(200, ".glass()"), (1024, ".glass()"), (1024, ".glass(clip: true)")] {
            let (view, window) = try self.view(outlineScene(Self.crossing(curves), width: 276, height: 276, glass: glass))
            defer { window.close() }
            let start = CACurrentMediaTime()
            view.renderer.markMetalGlassDirty()
            view.renderer.drawMetalGlass(still: false)
            XCTAssertNotNil(view.snapshotImage(scale: 2))
            XCTAssertLessThan(CACurrentMediaTime() - start, 2)
            let group = try self.group(view)
            XCTAssertFalse(group.usesField)
            XCTAssertLessThanOrEqual(maskElements(group), 16)
        }
    }

    func testAClippedOutlineWithManyCrossingsButFewSegmentsKeepsItsFieldAndClipsToTheRoundedRect() throws {
        try requireGPU()
        let lines = (0..<300).reduce("M0 0") { s, i in s + "L\((i * 37) % 101) \((i * 61) % 97)" } + "Z"
        let (view, window) = try self.view(outlineScene(lines, width: 60, height: 60, glass: ".glass(clip: true)"))
        defer { window.close() }
        view.renderer.drawMetalGlass(still: true)
        let group = try self.group(view)
        XCTAssertTrue(group.usesField)
        XCTAssertLessThanOrEqual(maskElements(group), 16)
    }

    func testOrdinaryOutlinesKeepTheirFieldAndTheirClip() throws {
        try requireGPU()
        for (path, side) in [(Self.gear(500), 200), (Self.gear(1000), 276), (Self.heart, 200), (Self.heart, 800)] {
            let (view, window) = try self.view(outlineScene(path, width: side, height: side * 9 / 10, glass: ".glass(clip: true)"))
            defer { window.close() }
            view.renderer.drawMetalGlass(still: true)
            let group = try self.group(view)
            XCTAssertTrue(group.usesField)
            XCTAssertEqual(maskElements(group), LoomSurfaceValues.elementCount(LoomPathData.path(path)))
        }
    }

    func testAGroupWithAHostileOutlineDrawsRoundedGlassWithoutFields() throws {
        try requireGPU()
        for (curves, members, elements) in [(8, 2, 1), (400, 0, 2)] {
            let source = """
            ZStack(alignment: .topLeading) {
                Rect("\(Self.crossing(curves))").frame(width: 120, height: 120).glass().offset(x: 40, y: 80).id("shape")
                ZStack {}.frame(width: 120, height: 120).glass().offset(x: 220, y: 80)
            }.frame(width: 400, height: 300).glassGroup(spacing: 8)
            """
            let (view, window) = try self.view(source)
            defer { window.close() }
            view.renderer.drawMetalGlass(still: true)
            let group = try self.group(view)
            XCTAssertEqual(group.current.count, 2)
            let plan = try XCTUnwrap(group.plan(root: view.renderer.root, scale: 2, live: false, gamma: 2.2))
            XCTAssertEqual(plan.sdfGroup.count, members)
            XCTAssertEqual(plan.scene.elements.count, elements)
        }
    }

    func testFieldsOfAnAnimatedOutlineStayBounded() throws {
        try requireGPU()
        let pipelines = try XCTUnwrap(LoomMetalGlassPipelines.shared)
        pipelines.purge()
        defer { pipelines.purge() }
        let path = CGMutablePath()
        for i in 0..<60 {
            path.addEllipse(in: CGRect(x: 0, y: 0, width: 80, height: 80))
            let cb = try XCTUnwrap(pipelines.queue.makeCommandBuffer())
            XCTAssertNotNil(pipelines.field(path.copy()!, rect: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 1, commandBuffer: cb))
            cb.commit()
            cb.waitUntilCompleted()
            XCTAssertLessThanOrEqual(pipelines.fields.values.joined().count, MetalGlassPathSDF.cachedFields, "\(i)")
        }
    }

    func testContentLensingDrawsTheChildrenRefractedIntoTheGlassAboveThem() throws {
        try requireGPU()
        func shot(_ lensing: Bool) throws -> (CGImage, LoomMetalGlassGroup) {
            let source = """
            ZStack(alignment: .topLeading) {
                Rect().fill("#808080").frame(width: 400, height: 300)
                ZStack(alignment: .topLeading) {
                    Rect().fill("#FF0000").frame(width: 200, height: 20).offset(x: 0, y: 20)
                    Rect().fill("#0000FF").frame(width: 200, height: 6).offset(x: 0, y: 3)
                }.frame(width: 200, height: 150).glass(radius: 12\(lensing ? ", contentLensing: true" : "")).offset(x: 100, y: 75).id("glass")
            }.frame(width: 400, height: 300)
            """
            let (view, window) = try self.view(source)
            defer { window.close() }
            let image = try XCTUnwrap(LoomView.withSoftwareSnapshot { view.snapshotImage(scale: 2) })
            return (image, try XCTUnwrap(layer(view, id: "glass")?.surface?.metalGlass?.group))
        }
        let (plain, plainGroup) = try shot(false)
        let (lensed, lensedGroup) = try shot(true)
        XCTAssertFalse(plainGroup.onTop)
        XCTAssertTrue(lensedGroup.onTop)
        XCTAssertTrue(lensedGroup.output.superlayer?.sublayers?.last === lensedGroup.output)
        func px(_ image: CGImage) throws -> Data {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return try XCTUnwrap(ctx.makeImage()?.dataProvider?.data as Data?)
        }
        let a = try px(plain), b = try px(lensed)
        let w = plain.width
        func rgb(_ d: Data, _ x: Double, _ y: Double) -> [Int] { let i = (Int(y * 2) * w + Int(x * 2)) * 4; return [Int(d[i]), Int(d[i + 1]), Int(d[i + 2])] }
        XCTAssertEqual(rgb(a, 200, 105)[0], 255)
        XCTAssertGreaterThan(rgb(b, 200, 105)[0], 200)
        XCTAssertLessThan(rgb(b, 200, 105)[1], 60)
        var differs = 0
        for y in stride(from: 75.0, through: 90.0, by: 0.5) where rgb(a, 200, y) != rgb(b, 200, y) { differs += 1 }
        XCTAssertGreaterThan(differs, 4)
        XCTAssertEqual(rgb(b, 200, 30), rgb(a, 200, 30))
    }

    func testContentChangesOutsideARenderPassRedrawTheIdleGlass() throws {
        try requireGPU()
        let savedStills = LoomMetalGlass.stills
        LoomMetalGlass.stills = true
        defer { LoomMetalGlass.stills = savedStills }
        let source = """
        ZStack(alignment: .topLeading) {
            Rect().fill("#808080").frame(width: 400, height: 300).id("back")
            ZStack {}.frame(width: 200, height: 150).glass(radius: 12).offset(x: 100, y: 75).id("glass")
        }.frame(width: 400, height: 300)
        """
        let (view, window) = try self.view(source)
        defer { window.close() }
        func spin() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15)) }
        spin()
        let group = try XCTUnwrap(layer(view, id: "glass")?.surface?.metalGlass?.group)
        let back = try XCTUnwrap(layer(view, id: "back"))
        let before = group.draws
        XCTAssertGreaterThan(before, 0)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: LoomRasterSpace.sRGB,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        back.contents = ctx.makeImage()
        CATransaction.commit()
        spin()
        XCTAssertEqual(group.draws, before)
        LoomMetalGlass.contentsChanged()
        spin()
        XCTAssertEqual(group.draws, before + 1)
    }

    func testSegmentsFollowTheValueBackAfterATapOnTheSelectedSegment() {
        let savedStills = LoomMetalGlass.stills
        LoomMetalGlass.stills = true
        defer { LoomMetalGlass.stills = savedStills }
        let control = LoomGlassSegmentedControl(labels: ["One", "Two"], size: .extraLarge, selected: 0)
        let point = CGPoint(x: control.layout.pillFrames[0].midX, y: 18)
        control.press(at: point)
        XCTAssertEqual(control.release(at: point), 0)
        for selected in [1, 0] {
            control.configure(labels: ["One", "Two"], size: .extraLarge, selected: selected, dark: false, key: true)
            XCTAssertEqual(control.model.selected, selected)
        }
    }

    func testContentMovedByStateRedrawsTheIdleGlass() throws {
        try requireGPU()
        let savedStills = LoomMetalGlass.stills
        LoomMetalGlass.stills = true
        defer { LoomMetalGlass.stills = savedStills }
        let source = """
        state x = 0
        ZStack(alignment: .topLeading) {
            Rect().fill("#FF0000").frame(width: 100, height: 300).offset(x: x)
            ZStack {}.frame(width: 200, height: 150).glass(radius: 12).offset(x: 100, y: 75).id("glass")
        }.frame(width: 400, height: 300)
        """
        let (view, window) = try self.view(source)
        defer { window.close() }
        func spin() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15)) }
        spin()
        let group = try XCTUnwrap(layer(view, id: "glass")?.surface?.metalGlass?.group)
        let before = group.draws, motions = view.renderer.motionRenders
        XCTAssertGreaterThan(before, 0)
        view.runtime.set("x", .int(150))
        view.updateNow()
        spin()
        XCTAssertGreaterThan(view.renderer.motionRenders, motions)
        XCTAssertEqual(group.draws, before + 1)
        view.runtime.set("x", .int(160))
        view.updateNow()
        spin()
        XCTAssertEqual(group.draws, before + 2)
    }

    func testAReleasedSegmentedControlStopsDrawing() throws {
        try requireGPU()
        let frames = LoomScreenFrames.shared
        let saved = (LoomMetalGlass.stills, frames.hostTime)
        var host = CACurrentMediaTime() + 1000
        LoomMetalGlass.stills = false
        frames.hostTime = { host }
        defer { (LoomMetalGlass.stills, frames.hostTime) = saved }
        let source = "ZStack { Segments(titles: [\"One\", \"Two\"], selected: 0, glassSize: \"xl\").id(\"seg\") }.frame(width: 300, height: 60)"
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 300, height: 60))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        var found: Element?
        view.runtime.root.forEachDescendant { if $0.style.id == "seg" { found = $0 } }
        let control = try XCTUnwrap((found?.renderObject as? SegmentsLayer)?.native)
        func draw(at t: Double) -> Int {
            host = t
            let before = control.draws
            view.renderer.drawMetalControl(control)
            for _ in 0..<200 where control.inFlightDraws > 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
            return control.draws - before
        }
        func settle(at t: Double) {
            for _ in 0..<4 {
                _ = draw(at: t)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
        }
        let t = host, p = CGPoint(x: control.layout.pillFrames[0].midX, y: 18)
        settle(at: t)
        control.press(at: p)
        XCTAssertGreaterThan(draw(at: t + 0.1), 0)
        settle(at: t + 6)
        XCTAssertEqual(draw(at: t + 6.1), 0)
        _ = control.release(at: p)
        XCTAssertGreaterThan(draw(at: t + 6.2), 0)
        settle(at: t + 9)
        XCTAssertEqual(draw(at: t + 9.1), 0)
    }

    func testSharedCaptureDrawsEveryGlassAsItsOwnCaptureDoes() throws {
        try requireGPU()
        let savedStills = LoomMetalGlass.stills
        LoomMetalGlass.stills = false
        defer {
            LoomMetalGlass.stills = savedStills
            LoomMetalGlass.sharesCaptures = true
        }
        let source = """
        state x = 0
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) { for i in range(20) key i { Rect().fill(i % 2 == 0 ? "#1E6FD9" : "#F2B705").frame(width: 20, height: 300) } }.offset(x: x)
            ZStack { Text("Under") }.frame(width: 120, height: 80).glass(radius: 20).offset(x: 20, y: 20).id("a")
            ZStack {}.frame(width: 120, height: 80).glass(radius: 20).offset(x: 150, y: 20).id("b")
            ZStack {}.frame(width: 120, height: 80).glass(radius: 20).offset(x: 180, y: 110).id("c")
            Rect().fill("#101010").frame(width: 60, height: 30).offset(x: 40, y: 200)
            ZStack {}.frame(width: 120, height: 80).glass(radius: 20).offset(x: 20, y: 190).id("d")
            ZStack {}.frame(width: 100, height: 60).glass(radius: 20).offset(x: 60, y: 60).id("e")
            ZStack(alignment: .topLeading) { ZStack {}.frame(width: 120, height: 80).glass(radius: 20).offset(x: 30, y: 30).id("f") }.frame(width: 90, height: 80).clip().offset(x: 230, y: 180)
            ZStack {}.frame(width: 90, height: 50).glass(radius: 20).offset(x: 300, y: 230).id("g")
        }.frame(width: 400, height: 300)
        """
        func pictures(shared: Bool) throws -> (pictures: [Data], batched: Int) {
            LoomMetalGlass.sharesCaptures = shared
            let (view, window) = try self.view(source)
            defer { window.close() }
            let groups = try ["a", "b", "c", "d", "e", "f", "g"].map { try XCTUnwrap(layer(view, id: $0)?.surface?.metalGlass?.group) }
            for x in [0, 7, 30] {
                view.runtime.set("x", .int(x))
                view.updateNow()
                for _ in 0..<200 {
                    let drawn = view.renderer.drawMetalGlass(still: false)
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
                    if drawn == 0, groups.allSatisfy({ $0.inFlight == 0 }) { break }
                }
            }
            let data = try groups.map { g in try XCTUnwrap(LoomShaders.readBack(try XCTUnwrap(g.latest?.texture))?.dataProvider?.data) as Data }
            return (data, groups.filter { $0.contentKey != nil }.count)
        }
        let own = try pictures(shared: false), shared = try pictures(shared: true)
        XCTAssertEqual(own.batched, 0)
        XCTAssertEqual(shared.batched, 5)
        for (i, name) in ["a", "b", "c", "d", "e", "f", "g"].enumerated() { XCTAssertEqual(own.pictures[i], shared.pictures[i], name) }
    }

    @available(macOS 10.14, *)
    func testOverlappingGlassesOfOneSizeInOneBufferKeepTheirOwnComposite() throws {
        try requireGPU()
        let savedStills = LoomMetalGlass.stills
        LoomMetalGlass.stills = false
        defer {
            LoomMetalGlass.stills = savedStills
            LoomMetalGlass.sharesCaptures = true
        }
        let source = """
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) { for i in range(20) key i { Rect().fill(i % 2 == 0 ? "#1E6FD9" : "#F2B705").frame(width: 20, height: 300) } }
            ZStack {}.frame(width: 160, height: 100).glass(radius: 20).offset(x: 60, y: 40).id("a")
            ZStack {}.frame(width: 160, height: 100).glass(radius: 20).offset(x: 100, y: 80).id("b")
            ZStack {}.frame(width: 160, height: 100).glass(radius: 20).offset(x: 140, y: 120).id("c")
        }.frame(width: 400, height: 300)
        """
        func pictures(shared: Bool) throws -> (pictures: [Data], batched: Int) {
            LoomMetalGlass.sharesCaptures = shared
            let (view, window) = try self.view(source)
            defer { window.close() }
            let groups = try ["a", "b", "c"].map { try XCTUnwrap(layer(view, id: $0)?.surface?.metalGlass?.group) }
            for _ in 0..<200 {
                let drawn = view.renderer.drawMetalGlass(still: false)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
                if drawn == 0, groups.allSatisfy({ $0.inFlight == 0 }) { break }
            }
            let data = try groups.map { g in try XCTUnwrap(LoomShaders.readBack(try XCTUnwrap(g.latest?.texture))?.dataProvider?.data) as Data }
            return (data, groups.filter { $0.contentKey != nil }.count)
        }
        let own = try pictures(shared: false)
        let pipelines = try XCTUnwrap(LoomMetalGlassPipelines.shared)
        pipelines.purge()
        let shared = try pictures(shared: true)
        XCTAssertEqual(pipelines.textures.entries.keys.filter { $0.hasPrefix("composite/") }.count, 1)
        XCTAssertEqual(shared.batched, 3)
        XCTAssertNotEqual(own.pictures[0], own.pictures[1])
        for i in 0..<3 { XCTAssertEqual(own.pictures[i], shared.pictures[i], "\(i)") }
    }

    func testClipTrueMasksTheMetalOutputToTheShape() throws {
        try requireGPU()
        let source = """
        ZStack(alignment: .topLeading) {
            Rect().fill("#808080").frame(width: 400, height: 300)
            ZStack {}.frame(width: 200, height: 100).glass(radius: 20, clip: true).offset(x: 100, y: 100).id("clipped")
            ZStack {}.frame(width: 100, height: 60).glass(radius: 20).offset(x: 20, y: 20).id("free")
        }.frame(width: 400, height: 300)
        """
        let (view, window) = try self.view(source)
        defer { window.close() }
        _ = LoomView.withSoftwareSnapshot { view.snapshotImage(scale: 2) }
        let clipped = try XCTUnwrap(layer(view, id: "clipped")?.surface?.metalGlass?.group?.output)
        let free = try XCTUnwrap(layer(view, id: "free")?.surface?.metalGlass?.group?.output)
        XCTAssertNotNil(clipped.mask)
        XCTAssertNil(free.mask)
    }
}

extension MetalGlassTests {
    private func mouse(_ type: NSEvent.EventType, _ view: LoomView, _ window: NSWindow, _ p: CGPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: CACurrentMediaTime(),
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }

    func testDisablingPressedNativeSegmentsLeavesTheSelection() throws {
        try requireGPU()
        let (view, window) = try self.view("""
        state locked = false
        state tab = 0
        ZStack(alignment: .topLeading) {
            Segments(titles: ["One", "Two", "Three"], binding: $tab, glassSize: "xl").disabled(locked).offset(x: 100, y: 40).id("seg")
        }.frame(width: 400, height: 300)
        """)
        defer { window.close() }
        let native = try XCTUnwrap((layer(view, id: "seg") as? SegmentsLayer)?.native)
        let p = CGPoint(x: 100 + native.layout.pillFrames[2].midX, y: 58)
        view.mouseDown(with: try mouse(.leftMouseDown, view, window, p))
        XCTAssertTrue(native.model.pressing)
        view.runtime.set("locked", .bool(true))
        view.updateNow()
        XCTAssertFalse(native.model.pressing)
        view.mouseUp(with: try mouse(.leftMouseUp, view, window, p))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "tab"), .int(0))
        XCTAssertEqual(native.model.selected, 0)
    }

    func testThemeSwitchesReachTheGlassAndTheNativeSegments() throws {
        try requireGPU()
        let (view, window) = try self.view("""
        state tab = 0
        ZStack(alignment: .topLeading) {
            Segments(titles: ["One", "Two"], binding: $tab, glassSize: "xl").offset(x: 100, y: 40).id("seg")
            ZStack {}.frame(width: 200, height: 60).glass(radius: 30).offset(x: 100, y: 120).id("glass")
        }.frame(width: 400, height: 300)
        """)
        defer { window.close() }
        func dark() throws -> [Bool] {
            [try XCTUnwrap(layer(view, id: "glass")?.surface?.metalGlass).look.dark, try XCTUnwrap((layer(view, id: "seg") as? SegmentsLayer)?.native).dark]
        }
        XCTAssertEqual(try dark(), [false, false])
        view.theme = .dark
        view.updateNow()
        XCTAssertEqual(try dark(), [true, true])
        view.replaceTheme(.light)
        view.updateNow()
        XCTAssertEqual(try dark(), [false, false])
        view.update(context: LoomUIContext(theme: .dark, localize: { $0 }))
        view.updateNow()
        XCTAssertEqual(try dark(), [true, true])
    }
}
