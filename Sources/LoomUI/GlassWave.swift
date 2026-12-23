import LoomCore
import LoomCoreAnimationCA

public enum LoomGlassWaves {
    public static var enabled: () -> Bool = { LoomControlLens.enabled() }
}

struct LoomGlassWavePipelines {
    let crests: MTLComputePipelineState
    let radii: MTLComputePipelineState
    let content: MTLRenderPipelineState
    let multiply: MTLRenderPipelineState
    let mask: MTLRenderPipelineState
    let displacement: MTLRenderPipelineState
}

enum LoomGlassWaveDrawing {
    typealias Slot = LoomGlassWaveSlot
    static let sampleCount = LoomGlassWaveLayout.sampleCount
    static let displacementAmount = LoomGlassWaveLayout.displacementAmount
    static let style = LoomGlassWaveLayout.style
    static let rim = LoomGlassWaveLayout.rim
    static let discRim = LoomGlassWaveLayout.discRim

    static func uniforms(colors: [Float], size: CGSize, slot: Slot, mode: LoomGlassWaveMode, dark: Bool, crests: Int, disc: Bool = false) -> [Float] {
        LoomGlassWaveLayout.uniforms(colors: colors, size: size, slot: slot, mode: mode, dark: dark, crests: crests, disc: disc)
    }

    static func encode(_ buffer: MTLCommandBuffer, pipelines: LoomGlassWavePipelines, heights: MTLBuffer, parameters: [Float], disc: Bool = false, texture: MTLTexture, fresh: Bool,
                       draws: [(pipeline: MTLRenderPipelineState, slot: Slot)], uniforms: (Slot) -> [Float]) -> Bool {
        guard let kernel = buffer.makeComputeCommandEncoder() else { return false }
        let shape = disc ? pipelines.radii : pipelines.crests
        kernel.setComputePipelineState(shape)
        kernel.setBytes(parameters, length: parameters.count * MemoryLayout<Float>.size, index: 0)
        kernel.setBuffer(heights, offset: 0, index: 1)
        let threads = min(disc ? LoomGlassDiscModel.sampleCount : sampleCount, shape.maxTotalThreadsPerThreadgroup)
        kernel.dispatchThreadgroups(MTLSize(width: 3, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
        kernel.endEncoding()
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = fresh ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setFragmentBuffer(heights, offset: 0, index: 1)
        let edge = LoomGlassWaveAtlas.edge
        for (pipeline, slot) in draws {
            let values = uniforms(slot)
            encoder.setViewport(MTLViewport(originX: Double(slot.x - edge), originY: Double(slot.y - edge), width: Double(slot.width + 2 * edge), height: Double(slot.height + 2 * edge), znear: 0, zfar: 1))
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(values, length: values.count * MemoryLayout<Float>.size, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        return true
    }
}

final class LoomGlassWaveAtlas {
    static let edge = LoomGlassWaveLayout.edge
    static let phases = LoomGlassWaveLayout.phases
    static let largestSide = LoomGlassWaveLayout.largestSide

    let surface: LoomGlassSurface
    let texture: MTLTexture
    let sizes: [(width: Int, height: Int)]
    let space: CGColorSpace
    private var cycle: LoomGlassWaveCycle
    var fresh: Bool { cycle.isFresh }

    static func layout(_ sizes: [(width: Int, height: Int)]) -> (width: Int, height: Int, slots: [[LoomGlassWaveDrawing.Slot]]) {
        LoomGlassWaveLayout.atlasLayout(sizes)
    }

    init?(_ sizes: [(width: Int, height: Int)], space: CGColorSpace) {
        let layout = Self.layout(sizes)
        guard layout.width <= Self.largestSide, layout.height <= Self.largestSide,
              let made = LoomShaders.shared.makeStillTarget(width: layout.width, height: layout.height, space: space.copyPropertyList()) else { return nil }
        (surface, texture) = made
        self.sizes = sizes
        self.space = space
        cycle = LoomGlassWaveCycle(layout.slots)
    }

    func fits(_ sizes: [(width: Int, height: Int)], space: CGColorSpace) -> Bool {
        space === self.space && LoomGlassWaveLayout.sizesMatch(self.sizes, sizes)
    }

    func next() -> [LoomGlassWaveDrawing.Slot] { cycle.current }

    func advance() { cycle.advance() }

    func show(_ slot: LoomGlassWaveDrawing.Slot, in layer: CALayer) {
        if layer.contents as AnyObject? !== surface { layer.contents = surface }
        layer.contentsRect = rect(slot)
    }

    func rect(_ slot: LoomGlassWaveDrawing.Slot) -> CGRect {
        LoomGlassWaveLayout.slotRect(slot, textureWidth: texture.width, textureHeight: texture.height)
    }
}

final class LoomGlassWaveBackdrop {
    static let sourceName = LoomGlassWaveRuntimePlan.sourceName
    let container = LoomShaderSource()
    let backdrop: CALayer
    let mask = LoomShaderSource()
    let displacement = LoomShaderSource()

    static var available: Bool {
        #if arch(arm64)
        if #available(macOS 26.0, *) { return LoomGlassTemplates.available }
        #endif
        return false
    }

    init?() {
        guard let filter = LoomVariableBlur.filter("displacementMap"), let backdrop = LoomVariableBlur.backdropClass?.init() else { return nil }
        self.backdrop = backdrop
        backdrop.delegate = LoomActionlessDelegate.shared
        backdrop.setValue(1.0, forKey: "scale")
        backdrop.rasterizationScale = 1
        if let blur = LoomVariableBlur.filter("gaussianBlur") {
            blur.setValue(1.0, forKey: "inputRadius")
            backdrop.filters = [blur]
        }
        mask.magnificationFilter = .linear
        backdrop.mask = mask
        container.addSublayer(backdrop)
        displacement.name = Self.sourceName
        displacement.zPosition = -1
        displacement.magnificationFilter = .linear
        container.addSublayer(displacement)
        filter.setValue(Self.sourceName, forKey: "inputSourceSublayerName")
        filter.setValue(-LoomGlassWaveDrawing.displacementAmount, forKey: "inputAmount")
        filter.setValue(NSValue(point: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
        container.filters = [filter]
    }

    func layout(_ bounds: CGRect, scale: CGFloat) {
        container.rasterizationScale = scale
        for layer in [container, backdrop, mask, displacement] { layer.frame = bounds }
    }
}

final class LoomGlassWaveMask {
    let layer = LoomShaderSource()
    let bar = CAShapeLayer()
    let overflow = CAGradientLayer()

    init() {
        let clear = CGColor(gray: 0, alpha: 0), white = CGColor(gray: 1, alpha: 1)
        bar.fillColor = white
        overflow.colors = [clear, clear, white, white, clear, clear]
        overflow.startPoint = CGPoint(x: 0, y: 0.5)
        overflow.endPoint = CGPoint(x: 1, y: 0.5)
        for part in [bar, overflow] {
            part.delegate = LoomActionlessDelegate.shared
            layer.addSublayer(part)
        }
    }

    func layout(_ size: CGSize, spec: LoomGlassWaveSpec) {
        let mask = LoomGlassWaveMaskLayout(size: size, spec: spec)
        layer.frame = CGRect(origin: .zero, size: size)
        bar.frame = layer.frame
        bar.path = CGPath(roundedRect: mask.bar, cornerWidth: mask.cornerRadius, cornerHeight: mask.cornerRadius, transform: nil)
        overflow.frame = mask.overflow
        overflow.locations = mask.stops.map { NSNumber(value: $0) }
    }
}

final class GlassWaveLayer: LoomLayer {
    static let colorDuration = LoomGlassWaveRuntimePlan.colorDuration
    static var isActive: () -> Bool = { LoomApplicationFocus.isActive }
    static var reducesMotion: () -> Bool = { LoomMotionPreferences.reduceMotion }

    weak var frameDriver: LoomFrameDriver?
    private(set) var spec = LoomGlassWaveSpec()
    private var shapes = LoomGlassWaveShapes()
    var model: LoomGlassWaveModel? { shapes.model }
    var disc: LoomGlassDiscModel? { shapes.disc }
    private(set) var backdrop: LoomGlassWaveBackdrop?
    private(set) var multiply: LoomShaderSource?
    let content = LoomShaderSource()
    let stack = LoomShaderSource()
    private(set) var shape: LoomGlassWaveMask?
    private(set) var draws = 0
    private var dark = false
    private var palette: [CGColor] = []
    private var shown: [Float] = []
    private var fade: (from: [Float], elapsed: Double)?
    private var stopFrames: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var motionObserver: LoomEventMonitor?
    private var heights: MTLBuffer?
    private(set) var atlas: LoomGlassWaveAtlas?
    private var converted: (palette: [CGColor], space: CGColorSpace, values: [Float])?

    var framesRunning: Bool { stopFrames != nil }

    override var rasterSpace: CGColorSpace {
        didSet { if rasterSpace !== oldValue { redraw() } }
    }

    var visible = false {
        didSet {
            guard visible != oldValue else { return }
            observe(visible)
            refreshFrames()
            if visible { redraw() } else { releaseSurfaces() }
        }
    }

    deinit {
        stopFrames?()
        observers.forEach(NotificationCenter.default.removeObserver)
        motionObserver?.cancel()
    }

    func reset() {
        visible = false
        releaseSurfaces()
        shapes = LoomGlassWaveShapes()
        spec = LoomGlassWaveSpec()
        palette = []
        shown = []
        fade = nil
        frameDriver = nil
        installGlass(false)
        stack.removeFromSuperlayer()
        shape = nil
    }

    private var mode: LoomGlassWaveMode { GlassWaveStatePolicy.mode(flat: spec.flat, hasBackdrop: backdrop != nil) }
    private var animates: Bool {
        LoomGlassWaveRuntimePlan.shouldAnimateWave(
            isFlat: spec.flat,
            reducesMotion: Self.reducesMotion(),
            discSettled: disc?.settled,
            specAnimated: spec.animated,
            appActive: Self.isActive()
        )
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let next = LoomGlassWaveSpec(e.style.glassWave)
        let fresh = shapes.configure(next, after: spec)
        let changed = fresh || next != spec || theme.isDark != dark
        if stack.superlayer == nil {
            let mask = LoomGlassWaveMask()
            shape = mask
            stack.addSublayer(content)
            addSublayer(stack)
        }
        let resized = next.rest != spec.rest || next.disc != spec.disc
        stack.mask = GlassWaveStatePolicy.usesMask(hasDisc: next.disc != nil) ? shape?.layer : nil
        spec = next
        dark = theme.isDark
        if shapes.hears(e.style.value) {
            shapes.setLevel(e.style.value, of: next)
        }
        installGlass(GlassWaveStatePolicy.wantsGlass(available: LoomGlassWaveBackdrop.available, enabled: LoomGlassWaves.enabled(), flat: next.flat))
        if GlassWaveStatePolicy.shouldPlace(resized: resized, changed: changed) { place() }
        let colors = (0 ..< 2).map { i -> CGColor in
            let value = next.color(at: i)
            return value == .null ? theme.color(e.effectiveForeground, default: "accent") : theme.color(ColorRef(value), default: "accent")
        }
        let recolored = colors != palette
        if recolored {
            let animated = LoomGlassWaveRuntimePlan.shouldFadePalette(
                hadPalette: !palette.isEmpty,
                visible: visible,
                reducesMotion: Self.reducesMotion(),
                hasDriver: frameDriver != nil,
                hadShown: !shown.isEmpty
            )
            palette = colors
            fade = animated ? (shown, 0) : nil
        }
        refreshFrames()
        if GlassWaveStatePolicy.shouldRedraw(changed: changed, recolored: recolored) { redraw() }
    }

    override func layoutContent() {
        place()
        redraw()
    }

    private func place() {
        guard stack.superlayer != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let box = CGRect(origin: .zero, size: bounds.size)
        for layer in [stack, content] + [multiply].compactMap({ $0 }) { layer.frame = box }
        backdrop?.layout(box, scale: contentsScale)
        if box.width > 0 { shape?.layout(box.size, spec: spec) }
        CATransaction.commit()
    }

    private func installGlass(_ on: Bool) {
        guard on != (backdrop != nil) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard on, let glass = LoomGlassWaveBackdrop() else {
            backdrop?.container.removeFromSuperlayer()
            backdrop = nil
            multiply?.removeFromSuperlayer()
            multiply = nil
            content.compositingFilter = nil
            return
        }
        let darkening = LoomShaderSource()
        darkening.compositingFilter = "multiplyBlendMode"
        stack.insertSublayer(glass.container, at: 0)
        stack.insertSublayer(darkening, below: content)
        content.compositingFilter = "plusL"
        backdrop = glass
        multiply = darkening
        place()
    }

    private func releaseSurfaces() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        atlas = nil
        for layer in [content, multiply, backdrop?.mask, backdrop?.displacement] { layer?.contents = nil }
        CATransaction.commit()
    }

    private func observe(_ on: Bool) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        motionObserver?.cancel()
        motionObserver = nil
        guard on else { return }
        observers = LoomApplicationFocus.activityChanges.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refreshFrames() }
        }
        motionObserver = LoomView.input.onAccessibilityChange { [weak self] in self?.refreshFrames() }
    }

    func refreshFrames() {
        let wanted = visible && model != nil && (animates || fade != nil)
        guard wanted != (stopFrames != nil) else { return }
        guard wanted, let frameDriver else {
            stopFrames?()
            stopFrames = nil
            return
        }
        stopFrames = frameDriver.loomFrames(maxFps: 0) { [weak self] seconds in self?.step(seconds) }
    }

    func step(_ seconds: Double) {
        let seconds = seconds > 0 ? min(0.05, seconds) : 1 / 60
        if animates {
            shapes.advance(by: seconds)
            if disc?.settled == true { refreshFrames() }
        }
        if let current = fade {
            let elapsed = current.elapsed + seconds
            fade = elapsed >= Self.colorDuration ? nil : (current.from, elapsed)
            if fade == nil { refreshFrames() }
        }
        redraw()
    }

    private func colors(in space: CGColorSpace) -> [Float] {
        let target: [Float]
        if let converted, converted.space === space, converted.palette == palette {
            target = converted.values
        } else {
            target = palette.flatMap { GlassWaveStatePolicy.components(((($0.converted(to: space, intent: .defaultIntent, options: nil) ?? $0).components ?? []).map { Float($0) })) }
            converted = (palette, space, target)
        }
        guard let fade, fade.from.count == target.count else { return target }
        return GlassWaveStatePolicy.mix(fade.from, target, progress: fade.elapsed / Self.colorDuration)
    }

    private func redraw() {
        guard visible, model != nil, palette.count == 2, let raster = LoomGlassWaveRaster(size: bounds.size, scale: contentsScale, disc: spec.disc != nil),
              let pipelines = LoomShaders.shared.glassWave, let device = LoomShaders.shared.device, let queue = LoomShaders.shared.queue else { return }
        if heights == nil { heights = device.makeBuffer(length: 3 * LoomGlassDiscModel.sampleCount * MemoryLayout<Float>.size, options: .storageModePrivate) }
        guard let heights, let buffer = queue.makeCommandBuffer() else { return }
        let space = rasterSpace
        var passes: [(layer: CALayer, pipeline: MTLRenderPipelineState, width: Int)] = [(content, pipelines.content, raster.width)]
        if let backdrop, let multiply {
            passes += [(multiply, pipelines.multiply, raster.width), (backdrop.mask, pipelines.mask, raster.maskWidth), (backdrop.displacement, pipelines.displacement, raster.maskWidth)]
        }
        let sizes = passes.map { (width: $0.width, height: raster.height) }
        if atlas?.fits(sizes, space: space) != true { atlas = LoomGlassWaveAtlas(sizes, space: space) }
        guard let atlas else { return }
        let slots = atlas.next()
        shown = colors(in: space)
        guard encode(buffer, pipelines: pipelines, heights: heights, atlas: atlas, mode: mode, draws: zip(passes, slots).map { ($0.pipeline, $1) }) else { return }
        buffer.commit()
        buffer.waitUntilScheduled()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (pass, slot) in zip(passes, slots) { atlas.show(slot, in: pass.layer) }
        CATransaction.commit()
        atlas.advance()
        draws += 1
    }

    private func encode(_ buffer: MTLCommandBuffer, pipelines: LoomGlassWavePipelines, heights: MTLBuffer, atlas: LoomGlassWaveAtlas, mode: LoomGlassWaveMode,
                        draws: [(MTLRenderPipelineState, LoomGlassWaveDrawing.Slot)]) -> Bool {
        let size = bounds.size, colors = shown, dark = dark, crests = spec.crests, round = spec.disc != nil
        guard let parameters = shapes.parameters(width: size.width, spec: spec) else { return false }
        return LoomGlassWaveDrawing.encode(buffer, pipelines: pipelines, heights: heights, parameters: parameters, disc: round, texture: atlas.texture, fresh: atlas.fresh, draws: draws, uniforms: {
            LoomGlassWaveDrawing.uniforms(colors: colors, size: size, slot: $0, mode: mode, dark: dark, crests: crests, disc: round)
        })
    }

    override func render(in context: CGContext) {
        guard let backdrop, let multiply, let plain = plainPicture() else { return super.render(in: context) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shown = (contents: content.contents, rect: content.contentsRect, filter: content.compositingFilter)
        for layer in [backdrop.container, multiply] { layer.isHidden = true }
        content.compositingFilter = nil
        content.contents = plain.image
        content.contentsRect = plain.rect
        super.render(in: context)
        for layer in [backdrop.container, multiply] { layer.isHidden = false }
        (content.contents, content.contentsRect, content.compositingFilter) = shown
        CATransaction.commit()
    }

    private func plainPicture() -> (image: CGImage, rect: CGRect)? {
        let size = [(width: Int(ceil(bounds.width * contentsScale)), height: Int(ceil(bounds.height * contentsScale)))]
        guard !shown.isEmpty, let heights, let pipelines = LoomShaders.shared.glassWave, let buffer = LoomShaders.shared.queue?.makeCommandBuffer(),
              let picture = LoomGlassWaveAtlas(size, space: rasterSpace) else { return nil }
        let slot = picture.next()[0]
        guard encode(buffer, pipelines: pipelines, heights: heights, atlas: picture, mode: .plain, draws: [(pipelines.content, slot)]) else { return nil }
        buffer.commit()
        return LoomShaders.readBack(picture.texture)?.copy(colorSpace: rasterSpace).map { ($0, picture.rect(slot)) }
    }
}
