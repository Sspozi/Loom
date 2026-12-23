import Foundation
import LoomCore
import LoomGeometry
import LoomCoreAnimation
import QuartzCore

public enum LoomPlainLayer {
    public static func make() -> CALayer { CALayer() }
}

public final class LoomLinearLayer: CALayer {
    private var layoutState = LoomLinearLayerState()
    public var appliedFrame: CGRect { layoutState.frame }
    public var appliedRadius: CGFloat { layoutState.radius }

    public static func plain(delegate: CALayerDelegate) -> LoomLinearLayer {
        let layer = LoomLinearLayer()
        layer.anchorPoint = .zero
        layer.delegate = delegate
        return layer
    }

    public static func track(delegate: CALayerDelegate) -> LoomLinearLayer {
        let layer = plain(delegate: delegate)
        layer.edgeAntialiasingMask = []
        layer.masksToBounds = true
        layer.isOpaque = true
        layer.loomContinuousCorners = true
        return layer
    }

    public static func time() -> Double { CACurrentMediaTime() }

    public override func setNeedsLayout() {}

    public func place(_ frame: CGRect) {
        let changes = layoutState.place(frame)
        if changes.position { position = frame.origin }
        if changes.bounds { bounds = CGRect(origin: .zero, size: frame.size) }
    }

    public func round(_ radius: CGFloat) {
        if layoutState.round(radius) { cornerRadius = radius }
    }

    public func show(_ image: CGImage, scale: CGFloat) {
        contents = image
        contentsScale = scale
        bounds = LoomLinearLayerState.imageBounds(width: image.width, height: image.height, scale: scale)
        layoutState.didShowImage(size: bounds.size)
    }

    public func slide(from origin: CGPoint, curve: LoomCurve, key: String) {
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: origin)
        animation.toValue = NSValue(point: position)
        animation.duration = LoomLinearLayerState.slideDuration
        animation.timingFunction = LoomLinearLayerState.slideTiming(curve).function
        add(animation, forKey: key)
    }

    public func play(_ keyPath: String, from: Any, to: Any, duration: Double, begin: Double?, offset: Double, speed: Float, key: String) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.fillMode = .both
        animation.speed = speed
        animation.timeOffset = offset
        animation.isAdditive = false
        if let begin { animation.beginTime = begin }
        add(animation, forKey: key)
    }
}

public enum LoomColorPickerPart {
    private static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(), "contentsScale": NSNull(), "opacity": NSNull(), "backgroundColor": NSNull(), "sublayers": NSNull(), "hidden": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]

    public static func make() -> CALayer {
        let layer = CALayer()
        layer.actions = noActions
        layer.anchorPoint = .zero
        return layer
    }
}

open class LoomActionlessLayer: CALayer {
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

open class LoomActionlessCALayer: CALayer {
    public override init() { super.init() }
    public override init(layer: Any) { super.init(layer: layer) }
    public required init?(coder: NSCoder) { fatalError() }
    open override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class LoomScrollBend {
    struct Portal: LoomScrollBendPortal {
        private let strip = CALayer()
        private let layer: CALayer

        init(_ type: CALayer.Type, source: CALayer, edge: CALayer) {
            strip.anchorPoint = CGPoint(x: 0.5, y: 0)
            strip.masksToBounds = true
            strip.edgeAntialiasingMask = []
            layer = type.init()
            layer.setValue(source, forKey: "sourceLayer")
            layer.setValue(false, forKey: "hidesSourceLayer")
            layer.setValue(false, forKey: "matchesPosition")
            layer.setValue(false, forKey: "matchesTransform")
            strip.addSublayer(layer)
            edge.addSublayer(strip)
        }

        func place(_ layout: LoomScrollBendStrip) {
            strip.bounds = layout.bounds
            strip.position = layout.position
            strip.transform = CATransform3D(layout.transform)
            layer.frame = layout.portalFrame
        }

        func disconnect() { layer.setValue(nil, forKey: "sourceLayer") }
    }

    public let clip = CALayer()
    public let viewport = CALayer()
    public let edge = CALayer()
    private let edgeMask = CAGradientLayer()
    let strips: LoomScrollBendStrips<Portal>

    public init?(portal type: CALayer.Type?) {
        guard let type else { return nil }
        clip.masksToBounds = true
        clip.addSublayer(viewport)
        strips = LoomScrollBendStrips { [viewport, edge] in Portal(type, source: viewport, edge: edge) }
        edgeMask.locations = LoomScrollBendLayout.maskLocations.map { NSNumber(value: $0) }
        edgeMask.colors = LoomScrollBendLayout.maskAlphas.map { CGColor(gray: 0, alpha: $0) }
        edgeMask.startPoint = LoomScrollBendLayout.maskStartPoint
        edgeMask.endPoint = LoomScrollBendLayout.maskEndPoint
        edge.mask = edgeMask
    }

    func place(_ layout: LoomScrollBendLayout) {
        viewport.frame = layout.viewportFrame
        clip.frame = layout.clipFrame
        edge.frame = layout.edgeFrame
        edgeMask.frame = layout.edgeMaskFrame
    }

    func detach() {
        clip.removeFromSuperlayer()
        edge.removeFromSuperlayer()
    }
}

private final class StoryRingImageLayer: LoomActionlessLayer {
    override init() {
        super.init()
        anchorPoint = .zero
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }
}

public final class LoomStoryRingLayers {
    public let ring: CALayer = StoryRingImageLayer()
    public var progress: CALayer?

    public init() {}

    public func reset() {
        ring.contents = nil
        ring.opacity = 1
        ring.removeAllAnimations()
        progress?.removeFromSuperlayer()
        progress = nil
    }
}

public final class LoomWallpaperPart: CALayer {
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class LoomWallpaperLinear: CAGradientLayer {
    public var key: [CGFloat] = []

    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class LoomWallpaperLayer: CALayer {
    public var colors: [[Float]] = []
    public var phase: Int?
    public var pixelSize: CGSize = .zero
    public let pattern = LoomWallpaperPattern()

    public override init() {
        super.init()
        contentsGravity = .resize
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { fatalError() }

    public override func action(forKey event: String) -> CAAction? { NSNull() }

    public var linear: LoomWallpaperLinear? {
        sublayers?.first(where: { $0 is LoomWallpaperLinear }) as? LoomWallpaperLinear
    }

    public var tiles: [LoomWallpaperPart] {
        (sublayers ?? []).compactMap { $0 as? LoomWallpaperPart }
    }

    public func animateContents(_ images: [CGImage], duration: Double) {
        guard let last = images.last else { return }
        contents = last
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = images
        a.duration = duration
        a.calculationMode = .linear
        a.isRemovedOnCompletion = true
        removeAnimation(forKey: "contents")
        add(a, forKey: "contents")
    }
}

public enum LoomPlaneLayer {
    public static func make() -> CALayer {
        let layer = CALayer()
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        return layer
    }
}

public enum LoomBlur {
    public static let keyPath = LoomBlurFilter.keyPath
    public static let animationKey = "loom.blur"
    public static let keyframeKey = "loom.kf.blur"

    public static func filter(_ radius: CGFloat) -> NSObject { LoomBlurFilter.make(radius) }

    public static func radius(_ layer: CALayer) -> CGFloat {
        guard layer.filters?.isEmpty == false, let n = layer.value(forKeyPath: keyPath) as? NSNumber else { return 0 }
        return CGFloat(n.doubleValue)
    }

    public static func shownRadius(_ layer: CALayer) -> CGFloat {
        guard layer.animation(forKey: animationKey) != nil || layer.animation(forKey: keyframeKey) != nil, let p = layer.presentation() else { return radius(layer) }
        return radius(p)
    }

    public static func basic(from: CGFloat, to: CGFloat, duration: Double, timing: CAMediaTimingFunction) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = NSNumber(value: Double(from))
        a.toValue = NSNumber(value: Double(to))
        a.duration = duration
        a.timingFunction = timing
        return a
    }
}

public final class LoomVariableBlur {
    public static let layerName = "loom.variableBlur"
    public static let maskSourceName = "mask_source"
    public static let backdropClass: CALayer.Type? = NSClassFromString("CABackdropLayer") as? CALayer.Type

    public static func filter(_ name: String) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter"), let object = cls as AnyObject as? NSObjectProtocol else { return nil }
        for selector in [Selector(("filterWithType:")), NSSelectorFromString("filterWithName:")] where object.responds(to: selector) {
            if let result = object.perform(selector, with: name)?.takeUnretainedValue() as? NSObject {
                return result
            }
        }
        return nil
    }

    public let layer: CALayer
    public let radius: CGFloat
    public let maskSource: CALayer?
    private var maskKey: (any Equatable)?
    private var mask: CGImage?

    public init?(radius: CGFloat, delegate: CALayerDelegate) {
        guard let cls = LoomVariableBlur.backdropClass else { return nil }
        layer = cls.init()
        layer.name = LoomVariableBlur.layerName
        layer.anchorPoint = .zero
        layer.delegate = delegate
        self.radius = radius
        if #available(macOS 26.0, *) {
            let source = CALayer()
            source.name = LoomVariableBlur.maskSourceName
            source.anchorPoint = .zero
            source.delegate = delegate
            layer.addSublayer(source)
            maskSource = source
        } else {
            maskSource = nil
        }
        applyFilter()
    }

    private func applyFilter() {
        guard let blur = LoomVariableBlur.filter("variableBlur") else { return }
        blur.setValue(radius, forKey: "inputRadius")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        if maskSource != nil {
            blur.setValue(LoomVariableBlur.maskSourceName, forKey: "inputSourceSublayerName")
        } else {
            guard let mask else { return }
            blur.setValue(mask, forKey: "inputMaskImage")
        }
        LoomLayerTransaction.still {
            layer.filters = [blur]
        }
    }

    public func updateMask<Key: Equatable>(_ key: Key, makeImage: () -> CGImage?) {
        guard key != (maskKey as? Key) else { return }
        maskKey = key
        mask = makeImage()
        if let maskSource {
            maskSource.contents = mask
        } else {
            applyFilter()
        }
    }
}

private final class Stroke: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

private final class Replicas: CAReplicatorLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class LoomCAGradient: CAGradientLayer {
    private var model: LoomStrokeLayer?
    private lazy var stroke = Stroke()

    public override func action(forKey event: String) -> CAAction? { NSNull() }

    public func apply(_ paint: LoomLinearGradient<[CGColor]>) {
        startPoint = paint.start.cgPoint
        endPoint = paint.end.cgPoint
        colors = paint.colors
    }

    public func apply(_ next: LoomStrokeLayer, in transaction: LoomAnimationTransaction, transition: Double? = nil) {
        let previous = model
        guard previous != next else { return }
        model = next
        if previous == nil {
            stroke.fillColor = nil
            stroke.strokeColor = CGColor(gray: 1, alpha: 1)
            stroke.lineCap = .round
            stroke.lineJoin = .round
        }
        if previous == nil || previous?.replicas != next.replicas {
            if previous != nil {
                stroke.removeAllAnimations()
                stroke.removeFromSuperlayer()
                mask = nil
            }
            if let copies = next.replicas {
                let group = Replicas()
                group.instanceCount = copies.count
                group.instanceDelay = copies.delay
                group.instanceTransform = CATransform3DMakeRotation(copies.step, 0, 0, 1)
                group.transform = CATransform3DMakeRotation(copies.rotation, 0, 0, 1)
                group.addSublayer(stroke)
                mask = group
            } else {
                mask = stroke
            }
        }
        if previous?.bounds != next.bounds { frame = next.bounds.cgRect }
        if previous?.bounds != next.bounds || previous?.replicas != next.replicas {
            stroke.frame = next.bounds.cgRect
            if let group = mask as? Replicas {
                group.bounds = next.bounds.cgRect
                group.position = CGPoint(x: next.bounds.midX, y: next.bounds.midY)
            }
        }
        if previous?.stroke.rect != next.stroke.rect {
            stroke.path = CGPath(ellipseIn: next.stroke.rect.cgRect, transform: nil)
        }
        if previous?.stroke.width != next.stroke.width { stroke.lineWidth = next.stroke.width }
        if previous?.end != next.end {
            if let previous, previous.replicas == next.replicas {
                if let transition, transition > 0 {
                    let from = Double(stroke.presentation()?.strokeEnd ?? CGFloat(previous.end))
                    let track = LoomScalarTrack(.strokeEnd, .tween(from, next.end), duration: transition, curve: .easeInOut)
                    transaction.animate(track, on: stroke, key: "strokeEnd")
                } else {
                    stroke.removeAnimation(forKey: "strokeEnd")
                }
            }
            stroke.strokeEnd = next.end
        }
    }

    public func animateMask(_ rotation: LoomScalarTrack, trim: LoomScalarTrack?, in transaction: LoomAnimationTransaction) {
        guard let mask else { return }
        if mask.animation(forKey: "rotation") == nil {
            transaction.animate(rotation, on: mask, key: "rotation")
        }
        if let trim, stroke.animation(forKey: "dash") == nil {
            transaction.animate(trim, on: stroke, key: "dash")
        }
    }
}

extension LoomAnimationTransaction {
    public func commit(_ changes: () -> Void) {
        CATransaction.begin()
        changes()
        CATransaction.commit()
    }

    public func animate(_ track: LoomScalarTrack, on layer: CALayer, key: String, completion: (() -> Void)? = nil) {
        guard track.isValid else {
            completion?()
            return
        }
        let path: String
        switch track.property {
        case .rotation: path = "transform.rotation.z"
        case .opacity: path = "opacity"
        case .strokeStart: path = "strokeStart"
        case .strokeEnd: path = "strokeEnd"
        }
        let animation: CAPropertyAnimation
        switch track.values {
        case let .tween(from, to):
            let basic = CABasicAnimation(keyPath: path)
            basic.fromValue = from
            basic.toValue = to
            animation = basic
        case let .keyframes(keys):
            let frames = CAKeyframeAnimation(keyPath: path)
            frames.keyTimes = keys.map { NSNumber(value: $0.at) }
            frames.values = keys.map { $0.value }
            animation = frames
        }
        let timing: CAMediaTimingFunctionName
        switch track.curve {
        case .linear: timing = .linear
        case .easeOut: timing = .easeOut
        case .easeInOut: timing = .easeInEaseOut
        }
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        animation.duration = track.duration
        if track.repeats { animation.repeatCount = .infinity }
        if let targetTime {
            animation.beginTime = layer.convertTime(targetTime, from: nil)
            animation.fillMode = .backwards
        }
        if let completion {
            commit {
                CATransaction.setCompletionBlock(completion)
                layer.add(animation, forKey: key)
            }
        } else {
            layer.add(animation, forKey: key)
        }
    }
}

public extension LoomStrokeCap {
    var layerCap: CAShapeLayerLineCap {
        switch self {
        case .butt: return .butt
        case .round: return .round
        case .square: return .square
        }
    }
}

public extension LoomStrokeJoin {
    var layerJoin: CAShapeLayerLineJoin {
        switch self {
        case .miter: return .miter
        case .round: return .round
        case .bevel: return .bevel
        }
    }
}

public final class LoomVectorLayer: CALayer {
    public var drawnKey: LoomVectorLayerKey?
    public var drawnStrokeStyle = ""
    public var builtLayers = false
    public var strokeLayers: [CAShapeLayer] = []
    public var layerCount = 0

    public override func action(forKey event: String) -> CAAction? { NSNull() }

    public func clear() {
        sublayers?.forEach { $0.removeFromSuperlayer() }
        strokeLayers = []
        layerCount = 0
        builtLayers = false
    }
}

public final class VectorShapeLayer: CAShapeLayer {
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class VectorPlainLayer: CALayer {
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class VectorGradientLayer: CAGradientLayer {
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

public enum LoomVectorLayerTools {
    public static func setEdges(_ layer: CALayer, hard: Bool) {
        let edges: CAEdgeAntialiasingMask = hard ? [] : [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge]
        if layer.edgeAntialiasingMask != edges { layer.edgeAntialiasingMask = edges }
    }

    public static func makePlain(bounds: CGRect) -> VectorPlainLayer {
        let layer = VectorPlainLayer()
        layer.frame = bounds
        layer.allowsGroupOpacity = true
        return layer
    }

    public static func makeShape(bounds: CGRect, path: CGPath?, fillColor: CGColor?, evenOdd: Bool) -> VectorShapeLayer {
        let layer = VectorShapeLayer()
        layer.frame = bounds
        layer.path = path
        layer.fillRule = evenOdd ? .evenOdd : .nonZero
        layer.fillColor = fillColor
        return layer
    }

    public static func makeStroke(
        bounds: CGRect,
        path: CGPath,
        width: CGFloat,
        cap: Int,
        join: Int,
        overrideCap: String,
        overrideJoin: String,
        miterLimit: CGFloat,
        dash: [NSNumber]?,
        dashPhase: CGFloat
    ) -> (layer: VectorShapeLayer, isMiterJoin: Bool) {
        let layer = VectorShapeLayer()
        layer.frame = bounds
        layer.path = path
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = LoomStrokeCap(stored: cap, override: overrideCap).layerCap
        layer.lineJoin = LoomStrokeJoin(stored: join, override: overrideJoin).layerJoin
        layer.miterLimit = miterLimit
        if let dash {
            layer.lineDashPattern = dash
            layer.lineDashPhase = dashPhase
        }
        return (layer, layer.lineJoin == .miter)
    }

    public static func strokeExtent(path: CGPath, layer: VectorShapeLayer) -> CGRect {
        let cap: CGLineCap = layer.lineCap == .round ? .round : layer.lineCap == .square ? .square : .butt
        let join: CGLineJoin = layer.lineJoin == .round ? .round : layer.lineJoin == .bevel ? .bevel : .miter
        return path.copy(strokingWithWidth: layer.lineWidth, lineCap: cap, lineJoin: join, miterLimit: layer.miterLimit).boundingBoxOfPath
    }

    public static func makeGradient(
        bounds: CGRect,
        transform: CGAffineTransform,
        colors: [CGColor],
        offsets: [Float],
        radial: Bool,
        start: CGPoint,
        end: CGPoint
    ) -> VectorGradientLayer {
        let layer = VectorGradientLayer()
        layer.anchorPoint = .zero
        layer.bounds = bounds
        layer.position = .zero
        layer.setAffineTransform(transform)
        layer.colors = colors
        layer.locations = offsets.map { NSNumber(value: $0) }
        layer.type = radial ? .radial : .axial
        layer.startPoint = start
        layer.endPoint = end
        return layer
    }

    public static func addSublayer(_ child: LoomHostLayer, to parent: LoomHostLayer) {
        guard let c = child.appKitLayer, let p = parent.appKitLayer else { return }
        p.addSublayer(c)
    }

    public static func setMask(_ mask: LoomHostLayer?, on layer: LoomHostLayer) {
        layer.appKitLayer?.mask = mask?.appKitLayer
    }

    public static func setBitmap(_ host: LoomVectorLayer, image: CGImage?, scale: CGFloat) {
        host.contentsScale = scale
        host.contentsGravity = .resize
        host.contents = image
    }

    public static func hasTrimmedStroke(_ host: LoomVectorLayer) -> Bool {
        guard let first = host.strokeLayers.first else { return false }
        return first.strokeStart != 0 || first.strokeEnd != 1
    }

    public static func applyStrokeTrim(on layers: [CAShapeLayer], start: CGFloat, end: CGFloat, curve: LoomCurve?) {
        for layer in layers {
            if let curve {
                let p = layer.presentation() ?? layer
                if p.strokeStart != start { layer.add(curve.animation(keyPath: "strokeStart", from: p.strokeStart), forKey: "strokeStart") }
                if p.strokeEnd != end { layer.add(curve.animation(keyPath: "strokeEnd", from: p.strokeEnd), forKey: "strokeEnd") }
            }
            layer.strokeStart = start
            layer.strokeEnd = end
        }
    }
}

public struct LoomSnapshotLayer {
    public let frame: CGRect
    private let layer: CALayer

    public init(_ layer: CALayer, frame: CGRect, presented: Bool = false) {
        self.frame = frame
        self.layer = presented ? layer.presentation() ?? layer : layer
    }

    public func draw(in ctx: CGContext, height: Int, union: CGRect, scale: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: frame.minX - union.minX, y: frame.minY - union.minY)
        ctx.scaleBy(x: frame.width / max(1, layer.bounds.width), y: frame.height / max(1, layer.bounds.height))
        ctx.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
        layer.render(in: ctx)
        ctx.restoreGState()
    }
}

public final class LoomCaptureHintPill {
    public static var visibleDuration: TimeInterval = 2.5
    public let layer = CALayer()
    private let label = CALayer()
    private var hideWork: DispatchWorkItem?
    private var rendered: (text: String, scale: CGFloat, color: CGColor)?

    public init() {
        layer.zPosition = 10_000
        layer.masksToBounds = true
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        label.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        layer.addSublayer(label)
    }

    public var isShown: Bool { layer.superlayer != nil }

    public func show(_ text: String, ink: CGColor, frame: CGRect, label place: CGRect, in host: CALayer, placedIn reference: CALayer, scale: CGFloat, fill: CGColor, draw: (CGContext) -> Void) {
        render(text, size: place.size, scale: scale, ink: ink, draw: draw)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = fill
        layer.cornerRadius = frame.height / 2
        layer.frame = host.convert(frame, from: reference)
        label.frame = place
        if layer.superlayer !== host { host.addSublayer(layer) }
        CATransaction.commit()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? 0
        fade.toValue = 1
        fade.duration = 0.15
        layer.opacity = 1
        layer.add(fade, forKey: "fade")
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fadeOut() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomCaptureHintPill.visibleDuration, execute: work)
    }

    public func hide() {
        hideWork?.cancel()
        hideWork = nil
        layer.removeAnimation(forKey: "fade")
        layer.removeFromSuperlayer()
    }

    private func fadeOut() {
        hideWork = nil
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.hideWork == nil, self.layer.opacity == 0 else { return }
            self.layer.removeFromSuperlayer()
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.3
        layer.opacity = 0
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    private func render(_ text: String, size: CGSize, scale: CGFloat, ink: CGColor, draw: (CGContext) -> Void) {
        if let rendered, rendered.text == text, rendered.scale == scale, rendered.color == ink { return }
        let pixelWidth = max(1, Int(size.width * scale))
        let pixelHeight = max(1, Int(size.height * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.scaleBy(x: scale, y: scale)
        draw(context)
        label.contents = context.makeImage()
        label.contentsScale = scale
        rendered = (text, scale, ink)
    }
}

public struct LoomCounterPose {
    public static let rest = LoomCounterPose(CATransform3DIdentity, 1)

    public var transform: CATransform3D
    public var opacity: Float

    public init(_ transform: CATransform3D, _ opacity: Float) {
        self.transform = transform
        self.opacity = opacity
    }

    func mixed(_ to: LoomCounterPose, _ progress: CGFloat) -> LoomCounterPose {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        var m = transform
        m.m11 = mix(m.m11, to.transform.m11)
        m.m22 = mix(m.m22, to.transform.m22)
        m.m41 = mix(m.m41, to.transform.m41)
        m.m42 = mix(m.m42, to.transform.m42)
        return LoomCounterPose(m, opacity + (to.opacity - opacity) * Float(progress))
    }
}

public final class LoomCounterGlyph: CALayer {
    public static let duration = LoomCounterRoll.timing.duration
    private static let curve = CAMediaTimingFunction(controlPoints: 0.3, 0.0, 0.2, 1.0)
    private static let transformTemplate = basic("transform")
    private static let opacityTemplate = basic("opacity")

    public var segment: LoomCounterText.Segment
    public var rendered: (UInt64, CGColor, CGFloat)?
    public var rollEnd: CFTimeInterval = 0
    public var leaveEnd: CFTimeInterval = 0
    private var from: LoomCounterPose?
    private var to = LoomCounterPose.rest

    public init(segment: LoomCounterText.Segment) {
        self.segment = segment
        super.init()
        contentsGravity = .center
    }

    public override init(layer: Any) {
        segment = (layer as? LoomCounterGlyph)?.segment ?? LoomCounterText.Segment(text: "", numeric: false)
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { fatalError() }

    public override func action(forKey event: String) -> CAAction? { NSNull() }

    public static func now() -> CFTimeInterval { CACurrentMediaTime() }

    public static func clip() -> CALayer {
        let layer = CALayer()
        layer.anchorPoint = .zero
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "sublayers": NSNull(), "contents": NSNull()]
        return layer
    }

    public static func slide(_ layer: CALayer, by offset: CGPoint, key: String) {
        let a = basic("position")
        a.fromValue = NSValue(point: offset)
        a.toValue = NSValue(point: .zero)
        a.isAdditive = true
        layer.add(a, forKey: key)
    }

    public var isFading: Bool { animation(forKey: "opacity") != nil }
    public var fadeBegin: CFTimeInterval? { animation(forKey: "opacity")?.beginTime }

    public func place(_ pose: LoomCounterPose) {
        transform = pose.transform
        opacity = pose.opacity
    }

    public func settle() {
        guard !(animationKeys() ?? []).isEmpty else { return }
        rollEnd = 0
        removeAllAnimations()
        place(.rest)
    }

    public func roll(to pose: LoomCounterPose, at now: CFTimeInterval) {
        let start = self.pose(at: now)
        place(pose)
        (from, to) = (start, pose)
        animate(Self.transformTemplate, from: NSValue(caTransform3D: start.transform), to: NSValue(caTransform3D: pose.transform), key: "transform")
        animate(Self.opacityTemplate, from: start.opacity, to: pose.opacity, key: "opacity")
    }

    public func pose(at now: CFTimeInterval) -> LoomCounterPose {
        guard let from else { return LoomCounterPose(transform, opacity) }
        guard let begin = fadeBegin else {
            self.from = nil
            return LoomCounterPose(transform, opacity)
        }
        guard begin > 0 else { return from }
        let elapsed = convertTime(now, from: nil) - begin
        guard elapsed < Self.duration else { return to }
        return from.mixed(to, CGFloat(LoomCounterRoll.timing.progress(at: elapsed)))
    }

    private func animate(_ template: CABasicAnimation, from: Any, to: Any, key: String) {
        template.fromValue = from
        template.toValue = to
        add(template, forKey: key)
    }

    private static func basic(_ keyPath: String) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.duration = duration
        a.timingFunction = curve
        return a
    }
}

public class LoomEmitterLayer: CAEmitterLayer {
    package var signature: Value = .null
    package var playing = true
    package var burstSeconds: Double?
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}
