import AppKit
import IOSurface
import Metal
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class GlassWaveTests: XCTestCase {
    private var active = true
    private var reduced = false

    override func setUp() {
        super.setUp()
        GlassWaveLayer.isActive = { [unowned self] in self.active }
        GlassWaveLayer.reducesMotion = { [unowned self] in self.reduced }
    }

    override func tearDown() {
        GlassWaveLayer.isActive = { NSApp?.isActive ?? false }
        GlassWaveLayer.reducesMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        LoomGlassWaves.enabled = { LoomControlLens.enabled() }
        LoomFrameClock.assumeVisible = false
        super.tearDown()
    }

    private struct Pixels {
        let bytes: [UInt8]
        func worst(_ other: Pixels) -> Int { zip(bytes, other.bytes).map { abs(Int($0) - Int($1)) }.max() ?? 255 }
        func splitAtDiagonals(side: Int) -> (diagonal: Pixels, rest: Pixels) {
            var diagonal: [UInt8] = [], rest: [UInt8] = []
            for y in 0 ..< side {
                for x in 0 ..< side {
                    let pixel = bytes[(y * side + x) * 4 ..< (y * side + x) * 4 + 4]
                    if x == y || x + y == side - 1 { diagonal += pixel } else { rest += pixel }
                }
            }
            return (Pixels(bytes: diagonal), Pixels(bytes: rest))
        }
        var isBlank: Bool { bytes.allSatisfy { $0 == 0 } }
        var asAdditiveLight: Pixels {
            Pixels(bytes: stride(from: 0, to: bytes.count, by: 4).flatMap { (start: Int) -> [UInt8] in
                let color = Array(bytes[start ..< start + 3])
                return color + [color.max() ?? 0]
            })
        }
    }

    private func read(_ texture: MTLTexture, _ buffer: MTLCommandBuffer) throws -> () -> Pixels {
        if texture.storageMode == .managed {
            let blit = try XCTUnwrap(buffer.makeBlitCommandEncoder())
            blit.synchronize(resource: texture)
            blit.endEncoding()
        }
        return {
            var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
            texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            return Pixels(bytes: bytes)
        }
    }

    private static let passes: [(name: String, narrow: Bool)] = [("Content", false), ("Multiply", false), ("Mask", true), ("Displacement", true)]

    private func reference(_ parameters: [Float], disc: Bool = false, colors: [Float], size: CGSize, scale: CGFloat, mode: Int32, dark: Bool) throws -> [Pixels] {
        let device = try XCTUnwrap(LoomShaders.shared.device), queue = try XCTUnwrap(LoomShaders.shared.queue)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/liquid-glass-shapes.metal")
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        let kernel = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: disc ? "liquidGlassRadialKernel" : "liquidGlassCrestKernel")))
        let heights = try XCTUnwrap(device.makeBuffer(length: 3 * 256 * 4, options: .storageModePrivate))
        let buffer = try XCTUnwrap(queue.makeCommandBuffer())
        let compute = try XCTUnwrap(buffer.makeComputeCommandEncoder())
        compute.setComputePipelineState(kernel)
        compute.setBytes(parameters, length: parameters.count * 4, index: 0)
        compute.setBuffer(heights, offset: 0, index: 1)
        compute.dispatchThreadgroups(MTLSize(width: 3, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(disc ? 256 : 128, kernel.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
        compute.endEncoding()
        var results: [() -> Pixels] = []
        for pass in Self.passes {
            let constants = MTLFunctionConstantValues()
            var kind: Int32 = disc ? 1 : 0
            constants.setConstantValue(&kind, type: .int, index: 0)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "liquidGlassShapesVertex")
            d.fragmentFunction = try library.makeFunction(name: "liquidGlassShapes\(pass.name)Fragment", constantValues: constants)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            let pipeline = try device.makeRenderPipelineState(descriptor: d)
            let width = Int(ceil(size.width * (pass.narrow && !disc ? 1 : scale))), height = Int(ceil(size.height * scale))
            let target = try XCTUnwrap(LoomShaders.shared.makeTexture(width: width, height: height, renderTarget: true))
            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = target
            descriptor.colorAttachments[0].loadAction = .clear
            descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            descriptor.colorAttachments[0].storeAction = .store
            let uniforms: [Float] = colors + [0.35, 0.5, 0, 0, 0.55, 0.5, 0, 0, 1, 0, 1, disc ? (dark ? 0.82 : 0.685) : 0.3] + (disc ? [0.3, 1, 0.15, 0, 0.3, 1, 0.3, 0, 0.3, 1, 1, 0] : [0.3, 1, 0.35, 0, 0.3, 1, 0.55, 0, 0.3, 1, 1, 0]) + [
                Float(size.width), Float(size.height), Float(width), Float(height), 0, Float(size.width * 2), Float(size.width / 127),
                disc && mode != 1 ? 0 : 0.07, 6, 2, dark ? 0.45 : 1, 1, 20, 10, 32, Float(bitPattern: UInt32(bitPattern: mode)), Float(size.width / 2), Float(size.height / 2), 0, 0,
            ]
            XCTAssertEqual(uniforms.count, 52)
            let encoder = try XCTUnwrap(buffer.makeRenderCommandEncoder(descriptor: descriptor))
            let rect: [Float] = [0, 0, 1, 1]
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(rect, length: 16, index: 0)
            encoder.setFragmentBytes(uniforms, length: uniforms.count * 4, index: 0)
            encoder.setFragmentBuffer(heights, offset: 0, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            encoder.endEncoding()
            results.append(try read(target, buffer))
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        XCTAssertNil(buffer.error)
        return results.map { $0() }
    }

    private func ours(_ parameters: [Float], disc: Bool = false, colors: [Float], size: CGSize, scale: CGFloat, mode: LoomGlassWaveMode, dark: Bool) throws -> [Pixels] {
        let device = try XCTUnwrap(LoomShaders.shared.device), queue = try XCTUnwrap(LoomShaders.shared.queue), p = try XCTUnwrap(LoomShaders.shared.glassWave)
        let heights = try XCTUnwrap(device.makeBuffer(length: 3 * 256 * 4, options: .storageModePrivate))
        let buffer = try XCTUnwrap(queue.makeCommandBuffer())
        let layout = LoomGlassWaveLayout.atlasLayout(Self.passes.map { (Int(ceil(size.width * ($0.narrow && !disc ? 1 : scale))), Int(ceil(size.height * scale))) })
        let texture = try XCTUnwrap(LoomShaders.shared.makeTexture(width: layout.width, height: layout.height, renderTarget: true)), slots = layout.slots[1]
        let drawing = GlassWaveDrawing([.content, .multiply, .mask, .displacement], in: slots, parameters: parameters, colors: colors, size: size, mode: mode, dark: dark, crests: 3, disc: disc, clears: true)
        XCTAssertTrue(p.encode(drawing, on: buffer, heights: heights, into: texture))
        let atlas = try read(texture, buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        XCTAssertNil(buffer.error)
        return slots.map { crop(atlas(), width: texture.width, $0) }
    }

    private func crop(_ pixels: Pixels, width: Int, _ slot: LoomGlassWaveSlot) -> Pixels {
        Pixels(bytes: (slot.y ..< slot.y + slot.height).flatMap { (row: Int) -> ArraySlice<UInt8> in
            let start: Int = (row * width + slot.x) * 4
            return pixels.bytes[start ..< start + slot.width * 4]
        })
    }

    func testEveryLayerShowsItsOwnSlotUprightAndKeepsItsSurface() throws {
        guard LoomShaders.isAvailable else { throw XCTSkip("Metal device and LoomUI shader library required") }
        LoomGlassWaves.enabled = { true }
        let (view, _, wave) = try stage()
        set(view, "l", .double(1))
        let queue = try XCTUnwrap(LoomShaders.shared.queue)
        var seen = Set<CGFloat>(), surface: AnyObject?
        for step in 0 ..< 4 {
            for _ in 0 ..< 8 { wave.step(1.0 / 60) }
            let atlas = try XCTUnwrap(wave.state.atlas?.target), width = atlas.texture.width
            if let surface { XCTAssertTrue(surface === atlas.surface, "one surface for every frame") }
            surface = atlas.surface
            seen.insert(wave.content.contentsRect.minY)
            let buffer = try XCTUnwrap(queue.makeCommandBuffer()), finish = try read(atlas.texture, buffer)
            buffer.commit()
            buffer.waitUntilCompleted()
            let all = finish()
            for (i, layer) in [wave.content, wave.multiply, wave.backdrop?.mask, wave.backdrop?.displacement].enumerated() {
                guard let layer else { continue }
                XCTAssertTrue(layer.contents as AnyObject? === atlas.surface)
                let r = layer.contentsRect, h = CGFloat(atlas.texture.height)
                let slot = LoomGlassWaveSlot(x: Int((r.minX * CGFloat(width)).rounded()), y: Int((r.minY * h).rounded()), width: Int((r.width * CGFloat(width)).rounded()), height: Int((r.height * h).rounded()))
                let expected = crop(all, width: width, slot)
                let drawn = try composite(atlas.surface, r, width: slot.width, height: slot.height)
                XCTAssertFalse(expected.isBlank)
                XCTAssertLessThanOrEqual(drawn.worst(expected), 1, "layer \(i) frame \(step)")
            }
        }
        XCTAssertEqual(seen.count, LoomGlassWaveLayout.phases)
    }

    private func composite(_ surface: IOSurface, _ rect: CGRect, width: Int, height: Int) throws -> Pixels {
        let queue = try XCTUnwrap(LoomShaders.shared.queue), target = try XCTUnwrap(LoomShaders.shared.makeTexture(width: width, height: height, renderTarget: true))
        let clear = MTLRenderPassDescriptor()
        clear.colorAttachments[0].texture = target
        clear.colorAttachments[0].loadAction = .clear
        clear.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        clear.colorAttachments[0].storeAction = .store
        let first = try XCTUnwrap(queue.makeCommandBuffer())
        try XCTUnwrap(first.makeRenderCommandEncoder(descriptor: clear)).endEncoding()
        first.commit()
        let canvas = LoomShaderSource(), holder = LoomShaderSource(), layer = LoomShaderSource(), box = CGRect(x: 0, y: 0, width: width, height: height)
        canvas.anchorPoint = .zero
        canvas.sublayerTransform = CATransform3DScale(CATransform3DMakeTranslation(0, CGFloat(height), 0), 1, -1, 1)
        holder.isGeometryFlipped = true
        for part in [canvas, holder, layer] { part.frame = box }
        layer.contents = surface
        layer.contentsRect = rect
        holder.addSublayer(layer)
        canvas.addSublayer(holder)
        let space = IOSurfaceCopyValue(surface, kIOSurfaceColorSpace).flatMap { CGColorSpace(propertyListPlist: $0) } ?? LoomRasterSpace.sRGB
        let renderer = CARenderer(mtlTexture: target, options: [kCARendererColorSpace: space, kCARendererMetalCommandQueue: queue])
        renderer.layer = canvas
        renderer.bounds = box
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(box)
        renderer.render()
        renderer.endFrame()
        let last = try XCTUnwrap(queue.makeCommandBuffer()), finish = try read(target, last)
        last.commit()
        last.waitUntilCompleted()
        return finish()
    }

    func testTheDiscMatchesTheReferenceShaderInEveryMode() throws {
        guard LoomShaders.isAvailable else { throw XCTSkip("Metal device and LoomUI shader library required") }
        let colors: [Float] = [0.2, 0.56, 0.93, 1, 0.2, 0.56, 0.93, 1]
        for (disc, scale) in [(60, 2.0), (40, 1)] as [(CGFloat, CGFloat)] {
            let side = LoomGlassDiscModel.side(disc: disc), size = CGSize(width: side, height: side)
            var model = LoomGlassDiscModel(seed: 11)
            model.setActive(true)
            for frame in 0 ..< 90 {
                if frame == 20 { model.setLevel(0.9) }
                model.advance(by: 1.0 / 60)
                guard frame % 30 == 29 else { continue }
                for mode in [LoomGlassWaveMode.plain, .glass, .flat] {
                    let parameters = model.parameters(disc: disc, flat: mode == .flat)
                    for dark in [false, true] {
                        let a = try ours(parameters, disc: true, colors: colors, size: size, scale: scale, mode: mode, dark: dark)
                        let b = try reference(parameters, disc: true, colors: colors, size: size, scale: scale, mode: Int32(mode.rawValue), dark: dark)
                        for (i, pass) in Self.passes.enumerated() {
                            let expected = i == 0 && mode == .glass ? b[i].asAdditiveLight : b[i]
                            let pixels = Int((side * scale).rounded()), name = "\(pass.name) \(mode) dark \(dark) frame \(frame) scale \(scale)"
                            XCTAssertEqual(a[i].bytes.count, pixels * pixels * 4, name)
                            let drawn = a[i].splitAtDiagonals(side: pixels), wanted = expected.splitAtDiagonals(side: pixels)
                            XCTAssertLessThanOrEqual(drawn.rest.worst(wanted.rest), 1, name)
                            XCTAssertLessThanOrEqual(drawn.diagonal.worst(wanted.diagonal), 2, "\(name): pixels on a seam between two ring samples")
                        }
                        XCTAssertFalse(a[0].isBlank)
                    }
                }
            }
        }
    }

    func testASnapshotOfTheGlassIsThePlainWave() throws {
        for shape in ["", ", disc: 60"] {
            let pictures = try [true, false].map { glass -> Pixels in
                LoomGlassWaves.enabled = { glass }
                let (view, _, wave) = try stage(shape)
                XCTAssertEqual(wave.backdrop != nil, glass && LoomGlassWaveBackdrop.available)
                set(view, "l", .double(1))
                for _ in 0 ..< 60 { wave.step(1.0 / 60) }
                let image = try XCTUnwrap(view.snapshot(id: "wave"))
                return Pixels(bytes: [UInt8](try XCTUnwrap(image.dataProvider?.data as Data?)))
            }
            XCTAssertGreaterThan(Set(pictures[1].bytes).count, 8, "the wave is drawn")
            XCTAssertEqual(pictures[0].worst(pictures[1]), 0, "shape \(shape)")
        }
    }

    func testTheDiscRestsWhenItStopsAndIgnoresAppFocus() throws {
        active = false
        let (view, _, wave) = try stage(", disc: 60, animated: l > 0")
        XCTAssertEqual(wave.bounds.height, LoomGlassDiscModel.side(disc: 60))
        XCTAssertFalse(wave.framesRunning)
        set(view, "l", .double(1))
        XCTAssertTrue(wave.framesRunning)
        for _ in 0 ..< 60 { wave.step(1.0 / 60) }
        XCTAssertEqual(try XCTUnwrap(wave.state.shapes.disc).presence, 1)
        XCTAssertGreaterThan(try XCTUnwrap(wave.state.shapes.disc).level, 0.6)
        XCTAssertNil(wave.stack.mask)
        set(view, "l", .double(0))
        for _ in 0 ..< 12 { wave.step(1.0 / 60) }
        XCTAssertEqual(try XCTUnwrap(wave.state.shapes.disc).presence, 0.75)
        XCTAssertFalse(wave.framesRunning, "a resting disc needs no frames")
        reduced = true
        set(view, "l", .double(1))
        XCTAssertFalse(wave.framesRunning, "Reduce Motion keeps it still")
    }

    func testEveryPassMatchesTheReferenceShaderInEveryMode() throws {
        guard LoomShaders.isAvailable else { throw XCTSkip("Metal device and LoomUI shader library required") }
        let colors: [Float] = [0.2, 0.78, 0.35, 1, 0, 0.47, 1, 1]
        for (width, scale) in [(300.5, 2.0), (420, 1)] as [(CGFloat, CGFloat)] {
            var spec = LoomGlassWaveSpec()
            let size = CGSize(width: width, height: spec.height)
            var model = LoomGlassWaveModel(seed: 11)
            for frame in 0 ..< 90 {
                if frame == 20 { model.setLevel(0.9) }
                model.advance(by: 1.0 / 60)
                guard frame % 30 == 29 else { continue }
                for mode in [LoomGlassWaveMode.plain, .glass, .flat] {
                    spec.flat = mode == .flat
                    let parameters = model.parameters(width: width, spec: spec)
                    for dark in [false, true] {
                        let a = try ours(parameters, colors: colors, size: size, scale: scale, mode: mode, dark: dark)
                        let b = try reference(parameters, colors: colors, size: size, scale: scale, mode: Int32(mode.rawValue), dark: dark)
                        for (i, pass) in Self.passes.enumerated() {
                            let expected = i == 0 && mode == .glass ? b[i].asAdditiveLight : b[i]
                            XCTAssertLessThanOrEqual(a[i].worst(expected), 1, "\(pass.name) \(mode) dark \(dark) frame \(frame) scale \(scale)")
                        }
                        XCTAssertFalse(a[0].isBlank)
                    }
                }
            }
        }
    }

    private func stage(_ arguments: String = "") throws -> (LoomView, NSWindow, GlassWaveLayer) {
        LoomFrameClock.assumeVisible = true
        let source = "state l = 0.0\nstate flat = false\nstate hot = false\nVStack { GlassWave(level: l, colors: hot ? [\"#ff0000\", \"#ff8800\"] : [\"#33c659\", \"#0078ff\"], flat: flat, seed: 5\(arguments)).frame(width: 300).id(\"wave\") }"
        let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 120), trust: .app, rendersInitially: false)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        addTeardownBlock { window.close() }
        view.updateNow()
        return (view, window, try XCTUnwrap(view.element(id: "wave")?.renderObject as? GlassWaveLayer))
    }

    private func set(_ view: LoomView, _ name: String, _ value: Value) {
        view.runtime.set(name, value)
        view.updateNow()
    }

    func testFramesStopWhenHiddenInactiveFlatOrUnderReduceMotion() throws {
        guard LoomShaders.isAvailable else { throw XCTSkip("Metal device and LoomUI shader library required") }
        let (view, window, wave) = try stage()
        XCTAssertEqual(wave.bounds.height, LoomGlassWaveSpec().height)
        XCTAssertTrue(wave.framesRunning)
        XCTAssertNotNil(wave.content.contents)
        view.isHidden = true
        XCTAssertFalse(wave.framesRunning)
        XCTAssertNil(wave.content.contents, "surfaces are freed out of sight")
        let draws = wave.state.draws
        set(view, "l", .double(1))
        XCTAssertEqual(wave.state.draws, draws, "nothing is drawn while hidden")
        view.isHidden = false
        XCTAssertTrue(wave.framesRunning)
        XCTAssertGreaterThan(wave.state.draws, draws)
        active = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertFalse(wave.framesRunning)
        active = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(wave.framesRunning)
        reduced = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertFalse(wave.framesRunning)
        let still = wave.state.shapes.model?.parameters(width: 300, spec: wave.state.spec)
        set(view, "hot", .bool(true))
        XCTAssertFalse(wave.framesRunning, "a colour changes at once under Reduce Motion")
        XCTAssertEqual(wave.state.shapes.model?.parameters(width: 300, spec: wave.state.spec), still)
        reduced = false
        wave.refreshFrames()
        XCTAssertTrue(wave.framesRunning)
        set(view, "flat", .bool(true))
        XCTAssertFalse(wave.framesRunning)
        XCTAssertNil(wave.backdrop)
        window.contentView = nil
        XCTAssertFalse(wave.framesRunning)
        LoomFrameClock.assumeVisible = false
        window.contentView = view
        XCTAssertFalse(view.frameClockRunning, "a covered window runs no frames")
    }

    func testAColourChangeRunsOver300Milliseconds() throws {
        guard LoomShaders.isAvailable else { throw XCTSkip("Metal device and LoomUI shader library required") }
        let (view, _, wave) = try stage(", animated: false")
        XCTAssertFalse(wave.framesRunning)
        set(view, "hot", .bool(true))
        XCTAssertTrue(wave.framesRunning)
        for _ in 0 ..< 5 { wave.step(0.05) }
        XCTAssertTrue(wave.framesRunning)
        for _ in 0 ..< 2 { wave.step(0.05) }
        XCTAssertFalse(wave.framesRunning)
    }

    func testGlassLayersAreTheReferenceOnesAndFallBackToPlain() throws {
        guard LoomShaders.isAvailable else { throw XCTSkip("Metal device and LoomUI shader library required") }
        LoomGlassWaves.enabled = { true }
        let (view, _, wave) = try stage()
        guard LoomGlassWaveBackdrop.available else {
            XCTAssertNil(wave.backdrop)
            throw XCTSkip("Liquid glass needs macOS 26 on Apple silicon")
        }
        let glass = try XCTUnwrap(wave.backdrop)
        XCTAssertTrue(wave.stack.sublayers?.first === glass.container)
        XCTAssertEqual(glass.backdrop.value(forKey: "scale") as? Double, 1)
        let blur = try XCTUnwrap(glass.backdrop.filters?.first as? NSObject)
        XCTAssertEqual(blur.value(forKey: "name") as? String, "gaussianBlur")
        XCTAssertEqual(blur.value(forKey: "inputRadius") as? Double, 1)
        XCTAssertTrue(glass.backdrop.mask === glass.mask)
        let displace = try XCTUnwrap(glass.container.filters?.first as? NSObject)
        XCTAssertEqual(displace.value(forKey: "name") as? String, "displacementMap")
        XCTAssertEqual(displace.value(forKey: "inputAmount") as? Double, -32)
        XCTAssertEqual((displace.value(forKey: "inputOffset") as? NSValue)?.pointValue, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(displace.value(forKey: "inputSourceSublayerName") as? String, glass.displacement.name)
        XCTAssertEqual(glass.displacement.zPosition, -1)
        XCTAssertEqual(wave.multiply?.compositingFilter as? String, "multiplyBlendMode")
        XCTAssertEqual(wave.content.compositingFilter as? String, "plusL")
        for surface in [glass.mask, glass.displacement] { XCTAssertNotNil(surface.contents) }
        LoomGlassWaves.enabled = { false }
        set(view, "hot", .bool(true))
        XCTAssertNil(wave.backdrop)
        XCTAssertNil(wave.multiply)
        XCTAssertNil(wave.content.compositingFilter)
        XCTAssertFalse(wave.stack.sublayers?.contains { $0 === glass.container } ?? true)
    }

    func testTheShapeMaskIsTheBarAndItsFadedOverflow() throws {
        let mask = LoomGlassWaveMask()
        let spec = LoomGlassWaveSpec()
        mask.layout(CGRect(x: 0, y: 0, width: 300, height: 80), LoomGlassWaveMaskLayout(size: CGSize(width: 300, height: 80), spec: spec))
        XCTAssertEqual(mask.bar.path, CGPath(roundedRect: CGRect(x: 0, y: 0, width: 300, height: 35), cornerWidth: 17.5, cornerHeight: 17.5, transform: nil))
        XCTAssertEqual(mask.overflow.frame, CGRect(x: 0, y: 35, width: 300, height: 45))
        let edge = 17.5 / 300
        XCTAssertEqual(try XCTUnwrap(mask.overflow.locations).map(\.doubleValue), [0, edge * 0.5, edge, 1 - edge, 1 - edge * 0.5, 1])
    }
}
