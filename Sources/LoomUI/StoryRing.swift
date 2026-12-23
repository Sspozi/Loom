import LoomCore
import LoomCoreAnimation
import LoomCoreAnimationCA

typealias LoomStoryRingModel = LoomStoryRing<CGColor>

private let ringColors = LoomStoryRingColors<CGColor> { LoomTheme.rgb($0) }

extension LoomStoryRing where Color == CGColor {
    static var basicColors: [CGColor] { ringColors.basic }
    static var closeColors: [CGColor] { ringColors.close }
    static var liveColors: [CGColor] { ringColors.live }
    static var seenLight: [CGColor] { ringColors.seenLight }

    init() {
        self.init(.null, defaults: ringColors, seen: nil) { _ in nil }
    }

    init(_ value: Value, theme: LoomTheme) {
        self.init(value, defaults: ringColors, seen: Self.defaultSeen(theme)) { theme.colorOrNil($0) }
    }

    var progressColors: [CGColor] { progressColors(ringColors) }

    static func defaultSeen(_ theme: LoomTheme) -> [CGColor] {
        guard theme.isDark else { return seenLight }
        let gray = theme.color(.token("secondary"), default: "secondary")
        let c = gray.copy(alpha: 0.5) ?? gray
        return [c, c]
    }

    static func gradient(_ colors: [CGColor]) -> CGGradient? {
        guard !colors.isEmpty else { return nil }
        let space = CGColorSpaceCreateDeviceRGB()
        if colors.count == 2 {
            var locations: [CGFloat] = [0, 1]
            return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: &locations)
        }
        return CGGradient(colorsSpace: space, colors: (colors.count == 1 ? [colors[0], colors[0]] : colors) as CFArray, locations: nil)
    }

    func segments(size: CGSize) -> (seen: CGPath, unseen: CGPath)? {
        guard let layout = self.arcs(diameter: size.width) else { return nil }
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let radius = layout.radius
        func arcs(_ range: Range<Int>) -> CGPath {
            let path = CGMutablePath()
            for i in range {
                let start = layout.start(i)
                path.move(to: CGPoint(x: center.x + cos(start) * radius, y: center.y + sin(start) * radius))
                path.addArc(center: center, radius: radius, startAngle: start, endAngle: start + layout.angle, clockwise: false)
            }
            return path
        }
        return (arcs(layout.seen), arcs(layout.unseen))
    }

    func outline(size: CGSize) -> CGPath {
        let lineWidth = ringWidth
        let diameter = size.width
        let rect = CGRect(origin: CGPoint(x: size.width * 0.5 - diameter * 0.5, y: size.height * 0.5 - diameter * 0.5), size: size).insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5)
        if rounded {
            let corner = self.corner(width: size.width, height: size.height)
            return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        }
        return CGPath(ellipseIn: rect, transform: nil)
    }

    func draw(in ctx: CGContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let lineWidth = ringWidth
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        let start = CGPoint(x: 0, y: 0), end = CGPoint(x: 0, y: size.height)
        if let parts = segments(size: size) {
            let passes: [(CGPath, [CGColor])] = [
                (parts.seen, seen),
                (parts.unseen, activeColors),
            ] + (unseen > 0 ? [(parts.seen, activeColors.map { $0.copy(alpha: 1 - spacing) ?? $0 })] : [])
            for (path, colors) in passes where !path.isEmpty {
                ctx.saveGState()
                ctx.addPath(path)
                ctx.replacePathWithStrokedPath()
                ctx.clip()
                if let g = LoomStoryRingModel.gradient(colors) {
                    ctx.drawLinearGradient(g, start: start, end: end, options: [])
                }
                ctx.restoreGState()
            }
            return
        }
        ctx.saveGState()
        ctx.addPath(outline(size: size))
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        if let g = LoomStoryRingModel.gradient(live || active ? activeColors : seen) {
            ctx.drawLinearGradient(g, start: start, end: end, options: [])
        }
        ctx.restoreGState()
    }
}

struct LoomStoryRingImage: Hashable {
    static let cache = LoomImageCache<LoomStoryRingImage>(byteLimit: 2 << 20, countLimit: 128)

    let model: LoomStoryRingModel
    let size: CGSize
    let scale: CGFloat
    let space: CGColorSpace

    func image() -> CGImage? {
        if let hit = Self.cache.get(self) { return hit }
        let drawn = draw()
        Self.cache.set(self, drawn)
        return drawn
    }

    private func draw() -> CGImage? {
        guard let (width, height) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale, rounding: .toNearestOrAwayFromZero),
              let context = LoomRasterSpace.context(width: width, height: height, space: space) else { return nil }
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        model.draw(in: context, size: size)
        return context.makeImage()
    }
}

final class StoryRingLayer: LoomLayer {
    static let fadeKey = "storyRingOpacity"
    let layers = LoomStoryRingLayers()
    #if (DEBUG || LOOM_BENCH) && os(macOS)
    weak var gpuiView: LoomView?
    #endif

    override var rasterSpace: CGColorSpace {
        didSet {
            if rasterSpace !== oldValue, let model { showRing(model.drawing) }
        }
    }

    private(set) var model: LoomStoryRingModel?
    private var shown: LoomStoryRingImage?
    private(set) var draws = 0

    override func commonInit() {
        super.commonInit()
        masksToBounds = false
        addSublayer(layers.ring)
    }

    var showsProgress: Bool { layers.progress != nil }

    func reset() {
        model = nil
        shown = nil
        layers.reset()
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        apply(LoomStoryRingModel(e.style.storyRing, theme: theme))
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if let model, layers.ring.frame.size != bounds.size {
            layoutRing(model, previous: model, animated: false)
        }
    }

    func apply(_ next: LoomStoryRingModel) {
        let animated = model != nil
        let previous = model
        model = next
        layoutRing(next, previous: previous, animated: next.animatesUpload(from: previous, animated: animated, reduceMotion: LoomMotionPreferences.reduceMotion))
        if previous?.showsProgress != next.showsProgress {
            fade(next.showsProgress, animated: animated)
        }
    }

    private func layoutRing(_ m: LoomStoryRingModel, previous: LoomStoryRingModel?, animated: Bool) {
        showRing(m.drawing)
        guard m.showsProgress else { return }
        let (mask, rotation, trim) = m.progressMask(diameter: bounds.width)
        #if (DEBUG || LOOM_BENCH) && os(macOS)
        if LoomGPUIOverlay.enabled {
            let overlay = layers.progress as? LoomGPUIOverlay ?? LoomGPUIOverlay()
            if layers.progress == nil {
                overlay.opacity = 0
                layers.progress = overlay
                addSublayer(overlay)
            }
            overlay.apply(mask, paint: .init(start: .zero, end: .init(x: 0, y: 1), colors: m.progressColors),
                          scale: contentsScale, rotation: rotation, trim: trim, animated: animated, view: gpuiView)
            return
        }
        #endif
        let current = layers.progress as? LoomCAGradient
        let replaced = current == nil ? layers.progress : nil
        defer { replaced?.removeFromSuperlayer() }
        let opacity = replaced?.opacity ?? 0
        let colorLayer: LoomCAGradient
        if let current {
            colorLayer = current
            if previous?.progressColors != m.progressColors {
                colorLayer.colors = m.progressColors
            }
        } else {
            colorLayer = LoomCAGradient()
            colorLayer.anchorPoint = .zero
            colorLayer.opacity = opacity
            colorLayer.apply(.init(start: .zero, end: .init(x: 0, y: 1), colors: m.progressColors))
            layers.progress = colorLayer
            addSublayer(colorLayer)
        }
        let transaction = LoomFrameCommit.transaction
        colorLayer.apply(mask, in: transaction, transition: animated ? StoryRingOverlay.transition : nil)
        colorLayer.animateMask(rotation, trim: trim, in: transaction)
    }

    private func showRing(_ drawing: LoomStoryRingModel) {
        let ring = layers.ring
        if ring.frame != bounds { ring.frame = bounds }
        let next = LoomStoryRingImage(model: drawing, size: bounds.size, scale: contentsScale, space: rasterSpace)
        guard shown != next else { return }
        shown = next
        ring.contentsScale = contentsScale
        ring.contents = next.image()
        draws += 1
    }

    private func fade(_ shows: Bool, animated: Bool) {
        let fade = StoryRingFade(shows: shows, animated: animated)
        animateOpacity(layers.ring, to: fade.ringTarget, fade: fade)
        guard let colorLayer = layers.progress else { return }
        switch fade.progress {
        case .show:
            animateOpacity(colorLayer, to: 1, fade: fade)
        case .fadeOut:
            layers.progress = nil
            animateOpacity(colorLayer, to: 0, fade: fade, removing: true)
        case .remove:
            layers.progress = nil
            colorLayer.removeFromSuperlayer()
        }
    }

    private func animateOpacity(_ target: any LoomHostLayer, to value: Float, fade: StoryRingFade, removing: Bool = false) {
        guard let layer = target.appKitLayer else { return }
        let from = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = value
        guard let track = fade.track(from: from, to: value) else {
            if removing { layer.removeFromSuperlayer() }
            return
        }
        let transaction = LoomFrameCommit.transaction
        let remove: () -> Void = { [weak layer] in layer?.removeFromSuperlayer() }
        guard removing, LoomFrameCommit.defers else {
            return transaction.animate(track, on: layer, key: Self.fadeKey, completion: removing ? remove : nil)
        }
        transaction.animate(track, on: layer, key: Self.fadeKey)
        if !LoomFrameCommit.afterAnimations(on: layer, keys: [Self.fadeKey], remove) { remove() }
    }
}

#if (DEBUG || LOOM_BENCH) && os(macOS)
final class GPUIRingDrawing: GPUIDrawing {
    let side: CGFloat
    let ring: GPUIRing
    private let scale: CGFloat
    private(set) lazy var picture: CGImage? = draw()

    init(_ ring: GPUIRing, side: CGFloat, scale: CGFloat) {
        self.ring = ring
        self.side = side
        self.scale = scale
    }

    func natural(contentsScale: CGFloat) -> CGSize { CGSize(width: side, height: side) }

    private func draw() -> CGImage? {
        let colors = [ring.top, ring.bottom].map(GPUIColor.unpacked) as CFArray
        guard let gradient = CGGradient(colorsSpace: LoomRasterSpace.sRGB, colors: colors, locations: nil) else { return nil }
        return LoomRaster.image(in: ring.rect, scale: scale, space: LoomRasterSpace.sRGB) { context in
            let center = CGPoint(x: ring.rect.midX, y: ring.rect.midY), radius = CGFloat(ring.radius)
            for arc in ring.arcs where arc.length > 0 {
                let start = CGFloat(arc.start)
                context.move(to: CGPoint(x: center.x + radius * cos(start), y: center.y + radius * sin(start)))
                context.addArc(center: center, radius: radius, startAngle: start, endAngle: start + CGFloat(arc.length), clockwise: false)
            }
            guard !context.isPathEmpty else { return }
            context.setLineWidth(CGFloat(ring.width))
            context.setLineCap(.round)
            context.replacePathWithStrokedPath()
            context.clip()
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: side), options: [])
        }
    }
}

final class LoomGPUIOverlay: LoomActionlessLayer {
    static var enabled = ProcessInfo.processInfo.environment["LOOM_BACKEND"] == "gpui"
    private(set) var drawing: GPUIRingDrawing? { didSet { GPUIMirrorChanges.shared.touch(self, .contents) } }
    private var cancel: (() -> Void)?
    private var overlay = StoryRingOverlay()
    private var palette: (top: UInt32, bottom: UInt32) = (0, 0)
    private var rotation: LoomScalarTrack?
    private var trim: LoomScalarTrack?
    private var failure: String?

    deinit { cancel?() }

    private func unsupported(_ reason: String) {
        if failure != reason { NSLog("Loom GPUI unsupported: %@", reason) }
        failure = reason
        drawing = nil
        showUnsupportedBorder()
        cancel?()
        cancel = nil
    }

    func apply(_ next: LoomStrokeLayer, paint: LoomLinearGradient<[CGColor]>, scale: CGFloat,
               rotation: LoomScalarTrack, trim: LoomScalarTrack?, animated: Bool, view: LoomView?) {
        frame = next.bounds.cgRect
        contentsScale = scale
        if let reason = StoryRingOverlay.unsupported(next, bounds: LoomRect(bounds), scale: scale, paint: paint) {
            unsupported(reason)
            return
        }
        let now = LoomFrameCommit.transaction.targetTime ?? (view?.frameClock?.manual == true ? view?.frameClock?.frameTarget : nil) ?? LoomHostClock.now
        overlay.apply(next, at: now, animated: animated, failed: failure != nil)
        failure = nil
        borderWidth = 0
        palette = (GPUIColor.packed(paint.colors[0]), GPUIColor.packed(paint.colors[1]))
        self.rotation = rotation
        self.trim = trim
        if cancel == nil {
            cancel = view?.loomFrames(maxFps: 0) { [weak self] _ in
                self?.draw(at: LoomFrameCommit.transaction.targetTime ?? LoomHostClock.now)
            }
        }
        draw(at: now)
    }

    private func draw(at time: Double) {
        let elapsed = overlay.elapsed(at: time)
        guard failure == nil, let model = overlay.model, let angle = rotation?.sample(elapsed: elapsed) else { return }
        var arcs = [GPUIRing.Arc]()
        arcs.reserveCapacity(model.replicas?.count ?? 1)
        LoomStoryRingMotion.arcs(angle: angle, end: overlay.end(at: time, default: model.end), copies: model.replicas,
                                 trim: trim, elapsed: elapsed) { from, sweep in
            arcs.append(.init(start: Float(from), length: Float(sweep)))
        }
        let ring = GPUIRing(rect: bounds, radius: Float(model.stroke.rect.width / 2), width: Float(model.stroke.width),
                            top: palette.top, bottom: palette.bottom, arcs: arcs)
        drawing = GPUIRingDrawing(ring, side: bounds.width, scale: contentsScale)
    }

    override func render(in context: CGContext) {
        guard let picture = drawing?.picture else { return super.render(in: context) }
        LoomLayerTransaction.still {
            self.contents = picture
            super.render(in: context)
            self.contents = nil
        }
    }
}
#endif
