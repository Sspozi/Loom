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

extension LoomGlassWavePipelines {
    subscript(pass: GlassWavePass) -> MTLRenderPipelineState {
        switch pass {
        case .content: return content
        case .multiply: return multiply
        case .mask: return mask
        case .displacement: return displacement
        }
    }

    func encode(_ drawing: GlassWaveDrawing, on buffer: MTLCommandBuffer, heights: MTLBuffer, into texture: MTLTexture) -> Bool {
        guard let kernel = buffer.makeComputeCommandEncoder() else { return false }
        let shape = drawing.disc ? radii : crests
        kernel.setComputePipelineState(shape)
        kernel.setBytes(drawing.parameters, length: drawing.parameters.count * MemoryLayout<Float>.size, index: 0)
        kernel.setBuffer(heights, offset: 0, index: 1)
        let threads = min(drawing.samples, shape.maxTotalThreadsPerThreadgroup)
        kernel.dispatchThreadgroups(MTLSize(width: GlassWaveDrawing.shapes, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
        kernel.endEncoding()
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = drawing.clears ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setFragmentBuffer(heights, offset: 0, index: 1)
        for draw in drawing.draws {
            let box = draw.viewport
            encoder.setViewport(MTLViewport(originX: box.minX, originY: box.minY, width: box.width, height: box.height, znear: 0, zfar: 1))
            encoder.setRenderPipelineState(self[draw.pass])
            encoder.setFragmentBytes(draw.uniforms, length: draw.uniforms.count * MemoryLayout<Float>.size, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        return true
    }
}

final class LoomGlassWaveBackdrop {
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
        displacement.name = LoomGlassWaveRuntimePlan.sourceName
        displacement.zPosition = -1
        displacement.magnificationFilter = .linear
        container.addSublayer(displacement)
        filter.setValue(LoomGlassWaveRuntimePlan.sourceName, forKey: "inputSourceSublayerName")
        filter.setValue(-LoomGlassWaveLayout.displacementAmount, forKey: "inputAmount")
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
        bar.fillColor = CGColor(gray: 1, alpha: 1)
        overflow.colors = LoomGlassWaveMaskLayout.coverage.map { CGColor(gray: $0, alpha: $0) }
        overflow.startPoint = CGPoint(x: 0, y: 0.5)
        overflow.endPoint = CGPoint(x: 1, y: 0.5)
        for part in [bar, overflow] {
            part.delegate = LoomActionlessDelegate.shared
            layer.addSublayer(part)
        }
    }

    func layout(_ box: CGRect, _ mask: LoomGlassWaveMaskLayout) {
        layer.frame = box
        bar.frame = box
        bar.path = CGPath(roundedRect: mask.bar, cornerWidth: mask.cornerRadius, cornerHeight: mask.cornerRadius, transform: nil)
        overflow.frame = mask.overflow
        overflow.locations = mask.stops.map { NSNumber(value: $0) }
    }
}

final class GlassWaveLayer: LoomLayer, GlassWaveHost {
    static var isActive: () -> Bool = { LoomApplicationFocus.isActive }
    static var reducesMotion: () -> Bool = { LoomMotionPreferences.reduceMotion }
    static var hasGlassSupport: Bool { LoomGlassWaveBackdrop.available }
    static var allowsGlass: Bool { LoomGlassWaves.enabled() }

    struct Target {
        let surface: LoomGlassSurface
        let texture: MTLTexture
    }

    struct Canvas {
        let pipelines: LoomGlassWavePipelines
        let heights: MTLBuffer
        let buffer: MTLCommandBuffer
    }

    var state = GlassWaveState<CGColor, CGColorSpace, Target>()
    private(set) var backdrop: LoomGlassWaveBackdrop?
    private(set) var multiply: LoomShaderSource?
    let content = LoomShaderSource()
    let stack = LoomShaderSource()
    private var shape: LoomGlassWaveMask?
    private var heights: MTLBuffer?

    var size: CGSize { bounds.size }
    var scale: CGFloat { contentsScale }
    var hasStack: Bool { stack.superlayer != nil }
    var hasGlass: Bool { backdrop != nil }

    override var rasterSpace: CGColorSpace {
        didSet { if rasterSpace !== oldValue { redraw() } }
    }

    deinit { state.stop() }

    override func configure(_ e: Element, theme: LoomTheme) {
        configure(e, dark: theme.isDark) { theme.color($0, default: "accent") }
    }

    override func layoutContent() { resize() }

    override func render(in context: CGContext) {
        render { super.render(in: context) }
    }

    func insertStack() {
        shape = LoomGlassWaveMask()
        stack.addSublayer(content)
        addSublayer(stack)
    }

    func removeStack() {
        stack.removeFromSuperlayer()
        shape = nil
    }

    func clipToBar(_ clips: Bool) {
        stack.mask = clips ? shape?.layer : nil
    }

    func insertGlass() -> Bool {
        guard let glass = LoomGlassWaveBackdrop() else { return false }
        let darkening = LoomShaderSource()
        darkening.compositingFilter = "multiplyBlendMode"
        stack.insertSublayer(glass.container, at: 0)
        stack.insertSublayer(darkening, below: content)
        content.compositingFilter = "plusL"
        backdrop = glass
        multiply = darkening
        return true
    }

    func removeGlass() {
        backdrop?.container.removeFromSuperlayer()
        backdrop = nil
        multiply?.removeFromSuperlayer()
        multiply = nil
        content.compositingFilter = nil
    }

    func place(_ box: CGRect, bar: LoomGlassWaveMaskLayout?) {
        stack.frame = box
        content.frame = box
        multiply?.frame = box
        backdrop?.layout(box, scale: contentsScale)
        if let bar { shape?.layout(box, bar) }
    }

    func withoutActions(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    func observeActivity(_ changed: @escaping () -> Void) -> () -> Void {
        let observers = LoomApplicationFocus.activityChanges.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in changed() }
        }
        let motion = LoomView.input.onAccessibilityChange(changed)
        return {
            observers.forEach(NotificationCenter.default.removeObserver)
            motion.cancel()
        }
    }

    func components(of color: CGColor, in space: CGColorSpace) -> [Float] {
        ((color.converted(to: space, intent: .defaultIntent, options: nil) ?? color).components ?? []).map { Float($0) }
    }

    func makeTarget(width: Int, height: Int, space: CGColorSpace) -> Target? {
        LoomShaders.shared.makeStillTarget(width: width, height: height, space: space.copyPropertyList()).map(Target.init)
    }

    func makeCanvas() -> Canvas? {
        guard let pipelines = LoomShaders.shared.glassWave, let device = LoomShaders.shared.device, let queue = LoomShaders.shared.queue else { return nil }
        if heights == nil { heights = device.makeBuffer(length: GlassWaveDrawing.heights * MemoryLayout<Float>.size, options: .storageModePrivate) }
        guard let heights, let buffer = queue.makeCommandBuffer() else { return nil }
        return Canvas(pipelines: pipelines, heights: heights, buffer: buffer)
    }

    func encode(_ drawing: GlassWaveDrawing, into target: Target, on canvas: Canvas) -> Bool {
        canvas.pipelines.encode(drawing, on: canvas.buffer, heights: canvas.heights, into: target.texture)
    }

    func submit(_ canvas: Canvas, waitsForSchedule: Bool) {
        canvas.buffer.commit()
        if waitsForSchedule { canvas.buffer.waitUntilScheduled() }
    }

    func show(_ target: Target, rect: CGRect, in pass: GlassWavePass) {
        guard let layer = layer(of: pass) else { return }
        if layer.contents as AnyObject? !== target.surface { layer.contents = target.surface }
        layer.contentsRect = rect
    }

    private func layer(of pass: GlassWavePass) -> CALayer? {
        switch pass {
        case .content: return content
        case .multiply: return multiply
        case .mask: return backdrop?.mask
        case .displacement: return backdrop?.displacement
        }
    }

    func clearPictures() {
        for layer in [content, multiply, backdrop?.mask, backdrop?.displacement] { layer?.contents = nil }
    }

    func showPlain(_ target: Target, rect: CGRect) -> (() -> Void)? {
        guard let image = LoomShaders.readBack(target.texture)?.copy(colorSpace: rasterSpace) else { return nil }
        let content = content, glass = [backdrop?.container, multiply]
        let shown = (contents: content.contents, rect: content.contentsRect, filter: content.compositingFilter)
        for layer in glass { layer?.isHidden = true }
        content.compositingFilter = nil
        content.contents = image
        content.contentsRect = rect
        return {
            for layer in glass { layer?.isHidden = false }
            (content.contents, content.contentsRect, content.compositingFilter) = shown
        }
    }
}
