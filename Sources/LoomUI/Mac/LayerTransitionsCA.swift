import Foundation
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

final class LoomCardFlip {
    static let duration: Double = LoomCardFlipCurve.duration
    static let minimumScale: CGFloat = CGFloat(LoomCardFlipCurve.minimumScale)
    static let maximumShade: CGFloat = CGFloat(LoomCardFlipCurve.maximumShade)
    private static var key = 0

    static func continuousCorners(_ layer: CALayer) -> Bool {
        if #available(macOS 10.15, *) { return layer.cornerCurve == .continuous }
        return false
    }

    private final class Face: CALayer {
        override init() {
            super.init()
            edgeAntialiasingMask = []
        }
        override init(layer: Any) { super.init(layer: layer) }
        required init?(coder: NSCoder) { fatalError() }
        override func action(forKey event: String) -> CAAction? { NSNull() }
    }

    private weak var host: CALayer?
    private let container = Face()
    private let incoming = Face()
    private var savedFrame: CGRect = .zero
    private var savedIndex: UInt32 = 0
    private weak var savedSuperlayer: CALayer?

    static func snapshot(_ layer: CALayer) -> CGImage? {
        let bounds = layer.bounds
        let scale = max(1, layer.contentsScale)
        let width = Int((bounds.width * scale).rounded(.up)), height = Int((bounds.height * scale).rounded(.up))
        guard width > 0, height > 0,
              let ctx = LoomRasterSpace.context(width: width, height: height) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        if layer.contentsAreFlipped() || layer.isGeometryFlipped || layer.superlayer?.contentsAreFlipped() == true {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    static func running(on layer: CALayer) -> LoomCardFlip? {
        objc_getAssociatedObject(layer, &key) as? LoomCardFlip
    }

    static func finish(on layer: CALayer) {
        running(on: layer)?.finish()
    }

    func containsHost(in parent: CALayer, frame: CGRect) -> Bool {
        container.superlayer === parent && savedFrame == frame
    }

    @discardableResult
    static func start(host: CALayer, from snapshot: CGImage, cornerRadius: CGFloat, continuousCorners: Bool) -> LoomCardFlip? {
        finish(on: host)
        guard let superlayer = host.superlayer, let index = superlayer.sublayers?.firstIndex(where: { $0 === host }) else { return nil }
        let flip = LoomCardFlip()
        flip.begin(host: host, superlayer: superlayer, index: UInt32(index), snapshot: snapshot, cornerRadius: cornerRadius, continuousCorners: continuousCorners)
        objc_setAssociatedObject(host, &key, flip, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return flip
    }

    private func face(_ bounds: CGRect, radius: CGFloat, continuous: Bool) -> (Face, Face) {
        let face = Face()
        face.frame = bounds
        face.isDoubleSided = false
        face.masksToBounds = true
        face.cornerRadius = radius
        if #available(macOS 10.15, *) { face.cornerCurve = .circular }
        let shade = Face()
        shade.frame = bounds
        shade.backgroundColor = LoomColorPickerPalette.cardShade
        shade.cornerRadius = radius
        if #available(macOS 10.15, *) { shade.cornerCurve = .continuous }
        shade.opacity = 0
        return (face, shade)
    }

    private func begin(host: CALayer, superlayer: CALayer, index: UInt32, snapshot: CGImage, cornerRadius: CGFloat, continuousCorners: Bool) {
        self.host = host
        savedSuperlayer = superlayer
        savedIndex = index
        savedFrame = host.frame
        let bounds = CGRect(origin: .zero, size: savedFrame.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = savedFrame
        container.masksToBounds = false
        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / 650.0
        container.sublayerTransform = perspective
        let (outgoing, outgoingShade) = face(bounds, radius: cornerRadius, continuous: continuousCorners)
        let image = Face()
        image.frame = bounds
        image.contents = snapshot
        image.contentsScale = host.contentsScale
        image.contentsGravity = .resize
        outgoing.addSublayer(image)
        outgoing.addSublayer(outgoingShade)
        let (_, incomingShade) = face(bounds, radius: cornerRadius, continuous: continuousCorners)
        incoming.frame = bounds
        incoming.isDoubleSided = false
        incoming.masksToBounds = true
        incoming.cornerRadius = cornerRadius
        if #available(macOS 10.15, *) { incoming.cornerCurve = .circular }
        superlayer.insertSublayer(container, at: index + 1)
        host.removeFromSuperlayer()
        host.frame = bounds
        incoming.addSublayer(host)
        incoming.addSublayer(incomingShade)
        container.addSublayer(outgoing)
        container.addSublayer(incoming)
        CATransaction.commit()

        let shades = LoomCardFlipCurve.shadeValues().map { NSNumber(value: $0) }
        let scales = LoomCardFlipCurve.scaleValues().map { NSNumber(value: $0) }
        let timing = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.finish() }
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = scales
        scale.duration = LoomCardFlip.duration
        scale.timingFunction = timing
        container.add(scale, forKey: "flipScale")
        for (index, entry) in [(outgoing, outgoingShade), (incoming, incomingShade)].enumerated() {
            let shade = CAKeyframeAnimation(keyPath: "opacity")
            shade.values = shades
            shade.duration = LoomCardFlip.duration
            shade.timingFunction = timing
            entry.1.add(shade, forKey: "flipShade")
            let angles = LoomCardFlipCurve.faceRotationAngles(isOutgoing: index == 0)
            entry.0.transform = CATransform3DMakeRotation(CGFloat(angles.to), 0, 1, 0)
            let rotation = CABasicAnimation(keyPath: "transform.rotation.y")
            rotation.fromValue = NSNumber(value: angles.from)
            rotation.toValue = NSNumber(value: angles.to)
            rotation.duration = LoomCardFlip.duration
            rotation.timingFunction = timing
            entry.0.add(rotation, forKey: "flipRotation")
        }
        CATransaction.commit()
    }

    func finish() {
        guard let host = host else { container.removeFromSuperlayer(); return }
        self.host = nil
        objc_setAssociatedObject(host, &LoomCardFlip.key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let current = LoomRect(x: host.frame.origin.x, y: host.frame.origin.y, width: host.frame.size.width, height: host.frame.size.height)
        let saved = LoomRect(x: savedFrame.origin.x, y: savedFrame.origin.y, width: savedFrame.size.width, height: savedFrame.size.height)
        let restored = LoomCardFlipCurve.restoredFrame(current: current, saved: saved)
        let target = CGRect(x: restored.origin.x, y: restored.origin.y, width: restored.size.width, height: restored.size.height)
        host.removeFromSuperlayer()
        if let superlayer = savedSuperlayer, container.superlayer === superlayer, let index = superlayer.sublayers?.firstIndex(where: { $0 === container }) {
            superlayer.insertSublayer(host, at: UInt32(index))
        } else {
            savedSuperlayer?.insertSublayer(host, at: min(savedIndex, UInt32(savedSuperlayer?.sublayers?.count ?? 0)))
        }
        host.frame = target
        container.removeFromSuperlayer()
        CATransaction.commit()
    }
}

extension TextRollSpec {
    var timing: CAMediaTimingFunction { LoomCurve.timingFunction(curve) }
}

final class TextRoll {
    private struct Column {
        let cells: [CALayer]
        let steps: Int
        let height: CGFloat
    }

    static let offsetFactor: CGFloat = CGFloat(TextRollModel.offsetFactor)
    static let minScale: CGFloat = CGFloat(TextRollModel.minScale)
    static let maxDigits = TextRollModel.maxDigits

    let container: CALayer = {
        let l = CALayer()
        l.anchorPoint = .zero
        l.actions = ["position": NSNull(), "bounds": NSNull(), "sublayers": NSNull()]
        return l
    }()
    let string: NSString
    let size: CGSize
    private let color: CGColor
    private let scale: CGFloat
    private var columns: [Column] = []

    init?(box: TextBox, color: CGColor, turns: Int, scale: CGFloat, space: CGColorSpace) {
        guard box.lines.count == 1, let line = box.lines.first, let origin = box.origins.first, !box.truncated else { return nil }
        let string = box.string
        var digits: [(index: Int, value: Int)] = []
        for i in 0..<string.length {
            let c = Int(string.character(at: i))
            if c >= 48, c <= 57 { digits.append((i, c - 48)) }
        }
        guard !digits.isEmpty, digits.count <= TextRoll.maxDigits else { return nil }
        self.string = string
        self.size = box.size
        self.color = color
        self.scale = scale

        let source = LoomCoreTextBackend.DigitSource(box: box, line: line, color: color)
        let window = CGRect(x: 0, y: -3, width: box.size.width, height: box.size.height + 6)
        let baseline = origin.y - window.minY
        let pen = origin.x
        let smooth = box.key.smooth
        let stepCounts = TextRollModel.digitSteps(digits: digits.map(\.value), turns: turns)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = CGRect(origin: .zero, size: box.size)
        if digits.count < string.length {
            let layer = CALayer()
            layer.frame = window
            layer.contentsScale = scale
            layer.contents = TextRoll.render(LoomDrawnLine(source.excluding(digits.map(\.index))), at: CGPoint(x: pen, y: baseline), size: window.size, scale: scale, space: space, smooth: smooth)
            container.addSublayer(layer)
        }
        var images: [String: CGImage] = [:]
        for (d, steps) in zip(digits, stepCounts) {
            let span = line.visualSpans(NSRange(location: d.index, length: 1))[0]
            let finalAdvance = span.upperBound - span.lowerBound
            let (font, cacheIndex, variants) = source.variants(at: d.index, through: min(steps, 9))
            let advances = variants.map { LoomDrawnLine($0).width }
            let widest = max(finalAdvance, advances.max() ?? 0)
            let glyphMinX = pen + span.lowerBound
            let center = glyphMinX + finalAdvance / 2
            let minX = floor(center - widest / 2) - 2
            let maxX = ceil(center + widest / 2) + 2
            let frame = CGRect(x: minX, y: window.minY, width: maxX - minX, height: window.height)
            let mid = baseline - (font.map(LoomDrawnLine.capHeight(of:)) ?? LoomDrawnLine(line).ascent / 2) / 2
            let height = font.map(LoomDrawnLine.height(of:)) ?? window.height
            var cells: [CALayer] = []
            cells.reserveCapacity(steps + 1)
            for step in 0...steps {
                let value = step % 10
                let x = glyphMinX - minX + (finalAdvance - advances[value]) / 2
                let key = "\(value)|\(cacheIndex)|\(x)|\(frame.width)"
                let image: CGImage?
                if let cached = images[key] {
                    image = cached
                } else {
                    image = TextRoll.render(LoomDrawnLine(variants[value]), at: CGPoint(x: x, y: baseline), size: frame.size, scale: scale, space: space, smooth: smooth)
                    images[key] = image
                }
                let cell = CALayer()
                cell.contentsScale = scale
                cell.anchorPoint = CGPoint(x: (center - minX) / frame.width, y: mid / frame.height)
                cell.frame = frame
                cell.contents = image
                cell.opacity = step == 0 ? 1 : 0
                container.addSublayer(cell)
                cells.append(cell)
            }
            if steps > 0 { columns.append(Column(cells: cells, steps: steps, height: height)) }
        }
        CATransaction.commit()
    }

    func isDrawn(in color: CGColor, scale: CGFloat) -> Bool {
        CFEqual(self.color, color) && self.scale == scale
    }

    static func render(_ line: LoomDrawnLine, at position: CGPoint, size: CGSize, scale: CGFloat, space: CGColorSpace, smooth: Bool) -> CGImage? {
        let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
        guard pw > 0, ph > 0, pw <= LoomRuntimeLimits.bitmapSide, ph <= LoomRuntimeLimits.bitmapSide, let bitmap = LoomBitmap(width: pw, height: ph, space: space) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSmoothing(smooth)
        ctx.setShouldSmoothFonts(smooth)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: position.x, y: size.height - position.y)
        line.draw(in: ctx)
        return bitmap.makeImage()
    }

    @inline(__always)
    static func morph(_ distance: CGFloat, height: CGFloat) -> (CATransform3D, Float) {
        let sample = TextRollModel.morph(Double(distance), height: Double(height))
        let scale = CGFloat(sample.scale)
        return (CATransform3DScale(CATransform3DMakeTranslation(0, CGFloat(sample.offsetY), 0), scale, scale, 1), sample.opacity)
    }

    static func progress(_ x: Double, _ timing: CAMediaTimingFunction) -> Double {
        var p1: [Float] = [0, 0]
        var p2: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &p1)
        timing.getControlPoint(at: 2, values: &p2)
        return TextRollModel.cubicBezierProgress(x, x1: Double(p1[0]), y1: Double(p1[1]), x2: Double(p2[0]), y2: Double(p2[1]))
    }

    func play(at start: CFTimeInterval, duration: Double, timing: CAMediaTimingFunction, completion: @escaping () -> Void) {
        guard duration > 0 else {
            completion()
            return
        }
        let samples = TextRollModel.sampleCount(duration: duration)
        let progress = (0...samples).map { TextRoll.progress(Double($0) / Double(samples), timing) }
        let begin = container.convertTime(start, from: nil)
        var first = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for column in columns {
            for (step, cell) in column.cells.enumerated() {
                let morphs = progress.map { TextRoll.morph(CGFloat(step) - CGFloat($0) * CGFloat(column.steps), height: column.height) }
                guard morphs.contains(where: { $0.1 > 0 }) else { continue }
                let transform = CAKeyframeAnimation(keyPath: "transform")
                transform.values = morphs.map { NSValue(caTransform3D: $0.0) }
                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = morphs.map { NSNumber(value: $0.1) }
                for a in [transform, opacity] {
                    a.duration = duration
                    a.calculationMode = .linear
                    a.beginTime = begin
                    a.fillMode = .both
                    a.isRemovedOnCompletion = false
                }
                if first {
                    first = false
                    opacity.delegate = LoomAnimationCompletion { _ in completion() }
                }
                cell.add(transform, forKey: "rollTransform")
                cell.add(opacity, forKey: "rollOpacity")
            }
        }
        CATransaction.commit()
        if first { completion() }
    }

    func remove() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.removeFromSuperlayer()
        CATransaction.commit()
    }
}

final class LoomRippleLayer: CALayer {
    static let growDuration: CFTimeInterval = LoomRippleGeometry.growDuration
    static let fadeDuration: CFTimeInterval = LoomRippleGeometry.fadeDuration
    static let growCurve = CAMediaTimingFunction(
        controlPoints: Float(LoomRippleGeometry.growControlPoints.0),
        Float(LoomRippleGeometry.growControlPoints.1),
        Float(LoomRippleGeometry.growControlPoints.2),
        Float(LoomRippleGeometry.growControlPoints.3)
    )

    let wave = CAShapeLayer()

    override func action(forKey event: String) -> CAAction? { nil }

    static func radius(from point: CGPoint, in bounds: CGRect) -> CGFloat {
        LoomRippleGeometry.radius(
            from: LoomPoint(x: point.x, y: point.y),
            in: LoomRect(x: bounds.origin.x, y: bounds.origin.y, width: bounds.size.width, height: bounds.size.height)
        )
    }

    static func grow(in host: CALayer, at point: CGPoint, color: CGColor) -> LoomRippleLayer? {
        let bounds = host.bounds
        let portableBounds = LoomRect(x: bounds.origin.x, y: bounds.origin.y, width: bounds.size.width, height: bounds.size.height)
        guard let waveRect = LoomRippleGeometry.waveFrame(from: LoomPoint(x: point.x, y: point.y), in: portableBounds) else { return nil }
        let ripple = LoomRippleLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ripple.frame = bounds
        ripple.cornerRadius = host.cornerRadius
        ripple.maskedCorners = host.maskedCorners
        ripple.masksToBounds = true
        ripple.wave.frame = CGRect(x: waveRect.origin.x, y: waveRect.origin.y, width: waveRect.size.width, height: waveRect.size.height)
        ripple.wave.path = CGPath(ellipseIn: ripple.wave.bounds, transform: nil)
        ripple.wave.fillColor = color
        ripple.addSublayer(ripple.wave)
        let layers = host.sublayers ?? []
        let index = layers.firstIndex { !Renderer.isUnderlay($0) } ?? layers.count
        host.insertSublayer(ripple, at: UInt32(index))
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.0
        grow.toValue = 1.0
        grow.duration = growDuration
        grow.timingFunction = growCurve
        ripple.wave.add(grow, forKey: "grow")
        CATransaction.commit()
        return ripple
    }

    func fade() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in self?.removeFromSuperlayer() }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = presentation()?.opacity ?? opacity
        fade.toValue = 0.0
        fade.duration = LoomRippleLayer.fadeDuration
        opacity = 0
        add(fade, forKey: "fade")
        CATransaction.commit()
    }
}

extension LoomView {
    func beginRipple(_ e: Element, at p: CGPoint) {
        endRipple()
        guard let ref = e.style.ripple ?? (e.defaultFeedback ? .token("track") : nil), !e.style.disabled, let host = e.renderObject as? CALayer,
              let color = renderer.theme.colorOrNil(ref) else { return }
        activeRipple = LoomRippleLayer.grow(in: host, at: host.convert(p, from: content), color: color)
        if let ripple = activeRipple, ripple.cornerRadius == 0, e.style.pathData.isEmpty, let radii = LoomCornerRadii(e.style.corners, fallback: e.style.cornerRadius) {
            let mask = CAShapeLayer()
            mask.path = radii.path(ripple.bounds)
            ripple.mask = mask
        }
    }

    func endRipple() {
        guard let ripple = activeRipple else { return }
        activeRipple = nil
        ripple.fade()
    }
}

public enum LoomLayerConceal {
    public static func hide(_ layers: [CALayer], key: String, safety: CFTimeInterval? = nil) {
        guard !layers.isEmpty else { return }
        let hide = CABasicAnimation(keyPath: "opacity")
        hide.fromValue = 0
        hide.toValue = 0
        if let safety {
            hide.duration = safety
            hide.timingFunction = CAMediaTimingFunction(name: .linear)
            hide.fillMode = .removed
        } else {
            hide.duration = 1
            hide.isRemovedOnCompletion = false
            hide.fillMode = .both
        }
        for layer in layers {
            layer.add(hide, forKey: key)
        }
    }

    public static func show(_ layers: [CALayer], key: String) {
        for layer in layers {
            layer.removeAnimation(forKey: key)
        }
    }
}

extension LoomView {
    public static let viewportSlidePrefix = "loom.viewportSlide."

    public func slideViewport(by offset: CGFloat, duration: Double, timing: CAMediaTimingFunction) {
        guard offset != 0, let layer else { return }
        let start = CACurrentMediaTime()
        let animation = LoomRowMotion.slide(from: CGPoint(x: 0, y: offset), duration: duration, timing: timing)
        animation.beginTime = layer.convertTime(start, from: nil)
        layer.add(animation, forKey: Self.viewportSlidePrefix + String(start))
        for case let follower as LoomHost in viewportFollowers.allObjects {
            copyViewportSlides(to: follower)
        }
    }

    public func followViewportSlides(_ follower: LoomHost) {
        viewportFollowers.add(follower)
        copyViewportSlides(to: follower)
    }

    public func stopFollowingViewportSlides(_ follower: LoomHost) {
        viewportFollowers.remove(follower)
    }

    private func copyViewportSlides(to follower: LoomHost) {
        guard let source = layer, let destination = follower.hostLayer else { return }
        for key in source.animationKeys() ?? [] where key.hasPrefix(Self.viewportSlidePrefix) {
            guard destination.animation(forKey: key) == nil, let animation = source.animation(forKey: key)?.copy() as? CAAnimation else { continue }
            animation.beginTime = destination.convertTime(animation.beginTime, from: source)
            destination.add(animation, forKey: key)
        }
    }
}

extension LoomBlur {
    static func animate(_ l: LoomLayer, _ a: CAAnimation, key: String) {
        a.delegate = LoomAnimationCompletion { [weak l] finished in
            guard finished, let l, l.superlayer != nil, l.hasFilters,
                  l.animation(forKey: animationKey) == nil, l.animation(forKey: keyframeKey) == nil else { return }
            if radius(l) == 0 { remove(l) }
        }
        l.add(a, forKey: key)
    }
}

extension Renderer {
    func appearOffset(_ e: Element, _ l: LoomLayer, side: LoomTransition.Side, duration: Double, timing: CAMediaTimingFunction) {
        guard let offset = side.offset, offset != .zero else { return }
        let spring = side.curve == .spring
        let move: CAAnimation
        if !spring, side.duration == nil, let curve = e.style.animationCurve {
            move = curve.animation(keyPath: "position", from: NSValue(point: offset), to: NSValue(point: .zero), additive: true)
        } else {
            move = LoomSlide.position(from: offset, to: .zero, spring: spring, duration: duration, timing: timing)
        }
        l.add(move, forKey: "appearOffset")
    }

    func appearBlur(_ l: LoomLayer, side: LoomTransition.Side, duration: Double, timing: CAMediaTimingFunction) {
        guard let radius = side.blurRadius, radius > 0 else { return }
        let model = l.hasFilters ? LoomBlur.radius(l) : 0
        if !l.hasFilters { LoomBlur.install(l, radius: 0) }
        let a = side.blurDuration != nil ? LoomBlur.basic(from: min(limits.blur, radius), to: model, duration: side.blurDuration!, timing: CAMediaTimingFunction(name: .easeOut)) : LoomBlur.basic(from: min(limits.blur, radius), to: model, duration: duration, timing: timing)
        LoomBlur.animate(l, a, key: LoomBlur.animationKey)
    }

    func exitBlur(_ l: LoomLayer, side: LoomTransition.Side, duration: Double, timing: CAMediaTimingFunction) {
        guard let radius = side.blurRadius, radius > 0 else { return }
        let from = l.hasFilters ? LoomBlur.shownRadius(l) : 0
        if !l.hasFilters { LoomBlur.install(l, radius: 0) }
        let a = side.blurDuration != nil ? LoomBlur.basic(from: from, to: min(limits.blur, radius), duration: side.blurDuration!, timing: CAMediaTimingFunction(name: .easeOut)) : LoomBlur.basic(from: from, to: min(limits.blur, radius), duration: duration, timing: timing)
        a.fillMode = .forwards
        a.isRemovedOnCompletion = false
        l.add(a, forKey: LoomBlur.animationKey)
    }
}

public protocol LoomHostedLayer: LoomHostedContent {
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme)
    var playsMedia: Bool { get }
    var playbackVisibleAncestorID: String? { get }
    var playsInBackgroundWindow: Bool { get }
    func setPlayable(_ playable: Bool)
}

public extension LoomHostedLayer {
    var playsMedia: Bool { false }
    var playbackVisibleAncestorID: String? { nil }
    var playsInBackgroundWindow: Bool { false }
    func setPlayable(_ playable: Bool) {}
}

public enum LoomLayerProperty: String {
    case position, bounds, transform, sublayerTransform, opacity, contents, backgroundColor
    case cornerRadius, borderWidth, borderColor, shadowOpacity, shadowRadius, shadowOffset, shadowColor, shadowPath
}

public extension LoomCurve {
    static func update(_ layer: CALayer, properties: [LoomLayerProperty], curve: LoomCurve?, changes: () -> Void) {
        update([(layer, properties)], curve: curve, changes: changes)
    }

    internal static func update(_ layers: [(CALayer, [LoomLayerProperty])], curve: LoomCurve?, changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let curve, curve.duration > 0, curve.duration.isFinite else {
            changes()
            for (layer, properties) in layers {
                for property in properties { layer.removeAnimation(forKey: property.rawValue) }
            }
            return
        }
        var values: [(CALayer, String, NSObject?, NSObject?)] = []
        for (layer, properties) in layers {
            let shown = layer.presentation() ?? layer
            for property in properties {
                let key = property.rawValue
                let model = layer.value(forKey: key) as? NSObject
                values.append((layer, key, model, shown === layer ? model : shown.value(forKey: key) as? NSObject))
            }
        }
        changes()
        for (layer, key, model, from) in values {
            let to = layer.value(forKey: key) as? NSObject
            guard model != to else { continue }
            guard from != to else {
                layer.removeAnimation(forKey: key)
                continue
            }
            layer.add(curve.animation(keyPath: key, from: from, to: to), forKey: key)
        }
    }

    static func place(_ layer: CALayer, in frame: CGRect, curve: LoomCurve?) {
        update(layer, properties: [.position, .bounds], curve: curve) { layer.frame = frame }
    }
}

extension Renderer {
    func rehostMedia(under root: CALayer) {
        let view = mediaOwnerView?.appKitView
        var stack: [CALayer] = [root]
        while let layer = stack.popLast() {
            if let l = layer as? LoomLayer, let h = l.hosted, h.layer.superlayer === l { h.hosted(in: view) }
            if let text = layer as? TextLayer { text.rehostEmoji(in: view) }
            if let sublayers = layer.sublayers { stack.append(contentsOf: sublayers) }
        }
    }

    func playbackPresentation(for layer: LoomLayer) -> CALayer? {
        guard !presentations.isEmpty, let element = layer.owner, let host = presentationHost(for: element),
              let window = hostView?.owningWindow, host.window === window else { return nil }
        return host.layer
    }

    static func attachedScrollContent(_ l: CALayer, to root: CALayer) -> CALayer? {
        LoomHostedPlayback.attachedContent(of: l, to: root, parent: { $0.superlayer }, isHidden: { $0.isHidden }, isContent: { ScrollLayer.holding($0) != nil })
    }
}
