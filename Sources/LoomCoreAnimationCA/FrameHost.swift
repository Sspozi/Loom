import AppKit
import LoomCore
import LoomCoreAnimation

public extension LoomFrameRatePreference {
    @available(macOS 12.0, *)
    var range: CAFrameRateRange { CAFrameRateRange(minimum: minimum, maximum: maximum, preferred: preferred) }
}

@available(macOS 14.0, *)
private final class LoomCADisplayLink: NSObject, LoomDisplayLink {
    private let step: (LoomFrameTick) -> Void
    private var link: CADisplayLink?

    init(_ step: @escaping (LoomFrameTick) -> Void) {
        self.step = step
    }

    func start(_ make: (Any, Selector) -> CADisplayLink) -> LoomCADisplayLink {
        let link = make(self, #selector(fire(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        return self
    }

    func setRate(_ rate: LoomFrameRatePreference?) {
        let range = rate?.range ?? .default
        if let link, link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }
    }

    func invalidate() {
        link?.invalidate()
        link = nil
    }

    @objc private func fire(_ link: CADisplayLink) {
        step(LoomFrameTick(timestamp: link.timestamp, target: link.targetTimestamp, duration: link.duration))
    }
}

extension NSScreen: LoomFrameScreen {
    public var frameRate: Int {
        if #available(macOS 12.0, *) { return maximumFramesPerSecond }
        return 60
    }

    public func makeDisplayLink(_ step: @escaping (LoomFrameTick) -> Void) -> LoomDisplayLink? {
        guard #available(macOS 14.0, *) else { return nil }
        return LoomCADisplayLink(step).start { displayLink(target: $0, selector: $1) }
    }
}

extension NSView: LoomFrameHost {
    public var frameWindow: LoomHostWindow? { window }
    public var frameScreenRate: Int? { window?.screen?.frameRate }

    public func showsFrames(ignoringOcclusion: Bool) -> Bool {
        guard let window else { return false }
        return (ignoringOcclusion || window.occlusionState.contains(.visible)) && !window.isMiniaturized && !isHiddenOrHasHiddenAncestor && !bounds.isEmpty
    }

    public func makeDisplayLink(_ step: @escaping (LoomFrameTick) -> Void) -> LoomDisplayLink? {
        guard #available(macOS 14.0, *) else { return nil }
        return LoomCADisplayLink(step).start { displayLink(target: $0, selector: $1) }
    }

    public func observeFrameWindow(_ window: LoomHostWindow, _ changed: @escaping () -> Void) -> () -> Void {
        LoomPlatformScreens.observe([NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didChangeScreenNotification], on: window, changed)
    }
}

public enum LoomPlatformScreens {
    public static var current: LoomFrameScreen? {
        NSApp?.keyWindow?.screen ?? NSApp?.mainWindow?.screen ?? NSScreen.main
    }

    package static var main: LoomFrameScreen? { NSScreen.main }

    public static func observe(_ changed: @escaping () -> Void) -> () -> Void {
        observe([NSWindow.didBecomeKeyNotification, NSWindow.didChangeScreenNotification, NSApplication.didChangeScreenParametersNotification], on: nil, changed)
    }

    public static func observeVisibility(of window: LoomHostWindow, _ changed: @escaping () -> Void) -> () -> Void {
        observe([NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification], on: window, changed)
    }

    static func observe(_ names: [Notification.Name], on object: Any?, _ changed: @escaping () -> Void) -> () -> Void {
        let center = NotificationCenter.default
        let observers = names.map { center.addObserver(forName: $0, object: object, queue: .main) { _ in changed() } }
        return { observers.forEach(center.removeObserver) }
    }
}

extension CALayer: LoomAnimatedLayer {
    private static let pausedSpeedKey = "loomPausedSpeed"

    public func pauseAnimations() {
        let now = convertTime(CACurrentMediaTime(), from: nil)
        setValue(NSNumber(value: speed), forKey: Self.pausedSpeedKey)
        speed = 0
        timeOffset = now
    }

    public func resumeAnimations() {
        guard speed == 0 else { return }
        let paused = timeOffset
        let restored = takePausedSpeed()
        speed = 1
        timeOffset = 0
        beginTime = 0
        let now = convertTime(CACurrentMediaTime(), from: nil)
        speed = restored
        beginTime = LoomInactivePausePolicy.resumedBeginTime(now: now, pausedOffset: paused, speed: restored)
    }

    public func resetAnimations() {
        guard speed == 0 else { return }
        speed = takePausedSpeed()
        timeOffset = 0
        beginTime = 0
    }

    public func holdAnimations(at time: Double) {
        speed = 0
        timeOffset = time
    }

    public func timingTracks(for keys: [String]) -> [LoomAnimationTimingTrack] {
        keys.compactMap { animation(forKey: $0) }.map { animation in
            LoomAnimationTimingTrack(
                repeatCount: Double(animation.repeatCount),
                repeatDuration: animation.repeatDuration,
                autoreverses: animation.autoreverses,
                speed: Double(animation.speed),
                startTime: animation.beginTime == 0 ? nil : convertTime(animation.beginTime, to: nil),
                duration: animation.duration
            )
        }
    }

    private func takePausedSpeed() -> Float {
        let paused = (value(forKey: Self.pausedSpeedKey) as? NSNumber)?.floatValue
        setValue(nil, forKey: Self.pausedSpeedKey)
        return LoomInactivePausePolicy.restoredSpeed(paused)
    }
}

package enum LoomBackdropFilter {
    package static func blend(named name: String) -> NSObject? { CIFilter(name: name) }

    package static func colorControls(saturation: CGFloat, brightness: CGFloat) -> NSObject? {
        CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: saturation, kCIInputBrightnessKey: brightness])
    }

    static func name(of filter: Any) -> String? { (filter as? CIFilter)?.name }
    static func value(of filter: Any, _ key: String) -> Float? { ((filter as? CIFilter)?.value(forKey: key) as? NSNumber)?.floatValue }
}

public enum LoomAlphaFilter {
    public static func morphology(_ radius: CGFloat) -> NSObject? {
        CIFilter(name: radius < 0 ? "CIMorphologyMinimum" : "CIMorphologyMaximum", parameters: [kCIInputRadiusKey: abs(radius)])
    }

    static func gaussianBlur(_ radius: CGFloat, name: String? = nil) -> NSObject? {
        let filter = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
        if let name { filter?.name = name }
        return filter
    }

    public static func blur(_ radius: CGFloat) -> NSObject? { gaussianBlur(radius) }

    public static func matrix(gain: CGFloat, bias: CGFloat, red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0) -> NSObject? {
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        return CIFilter(name: "CIColorMatrix", parameters: [
            "inputRVector": zero, "inputGVector": zero, "inputBVector": zero,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: gain), "inputBiasVector": CIVector(x: red, y: green, z: blue, w: bias)
        ])
    }

    public static func clamp() -> NSObject? { CIFilter(name: "CIColorClamp") }
}

extension CALayer: LoomSampledLayer {
    public func setTranslation(_ value: Double, vertical: Bool) {
        setValue(value, forKeyPath: vertical ? "transform.translation.y" : "transform.translation.x")
    }
}

public typealias LoomLayerPlaybackTarget = LoomKeyframePlaybackTarget<CALayer>

public extension CALayer {
    var loomContinuousCorners: Bool {
        get {
            if #available(macOS 10.15, *) { return cornerCurve == .continuous }
            return false
        }
        set {
            if #available(macOS 10.15, *) { cornerCurve = newValue ? .continuous : .circular }
        }
    }

    package static let loomContinuousCornerExpansion: CGFloat = {
        if #available(macOS 10.15, *) { return CALayer.cornerCurveExpansionFactor(.continuous) }
        return 1
    }()

    func loomCopyCornerCurve(from other: CALayer) {
        if #available(macOS 10.15, *) { cornerCurve = other.cornerCurve }
    }
}

public extension CGColor {
    package static func loomRGB(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        loomSRGB(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    static var loomSecondaryLabel: CGColor { NSColor.secondaryLabelColor.cgColor }

    static func loomSRGB(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> CGColor {
        if #available(macOS 10.15, *) { return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
        if let space = CGColorSpace(name: CGColorSpace.sRGB), let color = CGColor(colorSpace: space, components: [red, green, blue, alpha]) {
            return color
        }
        return CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

public extension NSAppearance {
    static func loom(dark: Bool) -> NSAppearance? {
        if #available(macOS 10.14, *) { return NSAppearance(named: dark ? .darkAqua : .aqua) }
        return NSAppearance(named: dark ? .vibrantDark : .aqua)
    }

    var loomIsDark: Bool {
        if #available(macOS 10.14, *) { return bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
        return name == .vibrantDark
    }
}

public enum LoomSelectionColors {
    public static var inactive: CGColor { NSColor.lightGray.cgColor }
    public static var system: CGColor { NSColor.selectedTextBackgroundColor.cgColor }
}

extension CGColor {
    package var native: NSColor { NSColor(cgColor: self) ?? .clear }
}

public enum LoomKeyframeGeometry {
    public static let matrixKey = LoomKeyframeMaskPolicy.matrixKey
    public static let maskKey = LoomKeyframeMaskPolicy.maskKey
    public static let maskName = LoomKeyframeMaskPolicy.maskName
    public static let marker = LoomKeyframeMaskPolicy.marker
    public static let serialKey = LoomKeyframeMaskPolicy.serialKey
    public static let startKey = LoomKeyframeMaskPolicy.startKey
    public static let vertices = LoomKeyframeMaskPolicy.vertices
    public static var serial = 0

    public static func foldsOffset(_ k: LoomKeyframes, _ track: String) -> Bool {
        LoomKeyframeGeometryMath.foldsOffset(k, track)
    }

    public static func matrices(_ k: LoomKeyframes, model: CATransform3D) -> [CATransform3D]? {
        guard let frames = k.lists["matrix"], frames.count >= 2 else { return nil }
        let xs = foldsOffset(k, "x") ? k.values["x"] : nil
        let ys = foldsOffset(k, "y") ? k.values["y"] : nil
        return frames.enumerated().map { index, frame in
            var t = CATransform3DConcat(CATransform3D(loom: frame) ?? CATransform3DIdentity, model)
            if let offset = LoomKeyframeMaskPolicy.translationOffset(xs: xs, ys: ys, index: index) {
                t = CATransform3DConcat(t, CATransform3DMakeTranslation(offset.x, offset.y, 0))
            }
            return t
        }
    }

    public static func rects(_ k: LoomKeyframes) -> [CGRect]? {
        LoomKeyframeGeometryMath.maskRects(k)
    }

    public static func maskPaths(_ k: LoomKeyframes, layer l: CALayer) -> [CGPath]? {
        guard let rects = rects(k) else { return nil }
        let poses = matrices(k, model: l.transform).flatMap { LoomKeyframeMaskPolicy.usesPoseMatrices(poseCount: $0.count, rectCount: rects.count) ? $0 : nil }
        let bounds = l.bounds
        let anchor = LoomKeyframeMaskPolicy.anchorPoint(in: bounds, normalized: l.anchorPoint)
        return rects.enumerated().map { index, rect in
            path(polygon(rect, bounds: bounds, anchor: anchor, transform: poses?[index] ?? l.transform), origin: bounds.origin)
        }
    }

    public static func path(_ points: [CGPoint], origin: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: LoomKeyframeGeometryMath.paddedVertices(points, origin: origin, limit: LoomKeyframeMaskPolicy.vertices))
        path.closeSubpath()
        return path
    }

    public static func polygon(_ rect: CGRect, bounds: CGRect, anchor a: CGPoint, transform t: CATransform3D) -> [CGPoint] {
        let matrix = LoomPlanarMatrix(
            m11: Double(t.m11), m12: Double(t.m12), m14: Double(t.m14),
            m21: Double(t.m21), m22: Double(t.m22), m24: Double(t.m24),
            m41: Double(t.m41), m42: Double(t.m42), m44: Double(t.m44)
        )
        return LoomKeyframeGeometryMath.polygon(rect, bounds: bounds, anchor: a, matrix: matrix)
    }

    public static func clip(_ polygon: [CGPoint], to r: CGRect) -> [CGPoint] {
        LoomKeyframeGeometryMath.clip(polygon, to: r)
    }

    public static func mask(of layer: CALayer?) -> CAShapeLayer? {
        var link = layer?.mask
        while let current = link {
            if current.name == LoomKeyframeMaskPolicy.maskName { return current as? CAShapeLayer }
            link = current.mask
        }
        return nil
    }

    public static func attach(_ mask: CAShapeLayer, to layer: CALayer) {
        guard Self.mask(of: layer) !== mask else { return }
        var host = layer
        while let next = host.mask { host = next }
        host.mask = mask
    }

    @discardableResult
    public static func detachMask(from layer: CALayer?) -> CAShapeLayer? {
        var host = layer
        while let current = host, let next = current.mask {
            if next.name == LoomKeyframeMaskPolicy.maskName {
                current.mask = next.mask
                next.mask = nil
                return next as? CAShapeLayer
            }
            host = next
        }
        return nil
    }

    public static func install(_ paths: [CGPath], on l: CALayer, animation: CAAnimation) {
        let mask = mask(of: l) ?? CAShapeLayer()
        mask.name = LoomKeyframeMaskPolicy.maskName
        mask.fillColor = CGColor(gray: 0, alpha: 1)
        mask.frame = l.bounds
        mask.path = paths.last
        serial += 1
        mask.setValue(serial, forKey: LoomKeyframeMaskPolicy.serialKey)
        mask.setValue(CACurrentMediaTime(), forKey: LoomKeyframeMaskPolicy.startKey)
        attach(mask, to: l)
        mask.add(animation, forKey: LoomKeyframeMaskPolicy.maskKey)
    }

    public static func conjugated(_ m: CATransform3D, scale: CGSize, pivot: CGPoint) -> CATransform3D {
        let planar = LoomPlanarMatrix(
            m11: Double(m.m11), m12: Double(m.m12), m14: Double(m.m14),
            m21: Double(m.m21), m22: Double(m.m22), m24: Double(m.m24),
            m41: Double(m.m41), m42: Double(m.m42), m44: Double(m.m44)
        )
        let z = LoomKeyframeMaskPolicy.zRowConjugation(m31: m.m31, m32: m.m32, m34: m.m34, scale: scale, pivot: pivot)
        let r = LoomKeyframeGeometryMath.conjugated(planar, pivot: pivot, scaleX: scale.width, scaleY: scale.height)
        return CATransform3D(
            m11: CGFloat(r.m11), m12: CGFloat(r.m12), m13: 0, m14: CGFloat(r.m14),
            m21: CGFloat(r.m21), m22: CGFloat(r.m22), m23: 0, m24: CGFloat(r.m24),
            m31: z.m31, m32: z.m32, m33: 1, m34: m.m34,
            m41: CGFloat(r.m41), m42: CGFloat(r.m42), m43: 0, m44: CGFloat(r.m44)
        )
    }

    public static func mirror(_ keyframes: CAKeyframeAnimation, source: CALayer, scale: CGSize, pivot: CGPoint) -> [(String, CAAnimation)] {
        guard let raw = keyframes.values else { return [] }
        let values = raw.compactMap { ($0 as? NSValue)?.caTransform3DValue }
        guard values.count == raw.count, !values.isEmpty else { return [] }
        let inverse = CATransform3DInvert(source.transform)
        keyframes.values = values.map { NSValue(caTransform3D: conjugated(CATransform3DConcat(inverse, $0), scale: scale, pivot: pivot)) }
        keyframes.isAdditive = true
        return [("", keyframes)]
    }

    package static func syncMask(from element: Element, to view: NSView, rootFlipped: Bool, detached: CAShapeLayer?) {
        guard let mask = mask(of: element.appKitLayer), let layer = view.layer else { return }
        syncMask(from: mask, to: layer, flips: view.isFlipped != rootFlipped, detached: detached)
    }

    public static func syncMask(from sourceMask: CAShapeLayer, to layer: CALayer, flips: Bool, detached: CAShapeLayer?) {
        let serial = sourceMask.value(forKey: LoomKeyframeMaskPolicy.serialKey) as? Int
        if let detached, LoomKeyframeMaskPolicy.canReuseDetachedMask(sourceSerial: serial, detachedSerial: detached.value(forKey: LoomKeyframeMaskPolicy.serialKey) as? Int, detachedSize: detached.bounds.size, targetSize: layer.bounds.size) {
            attach(detached, to: layer)
            return
        }
        let mask = detached ?? CAShapeLayer()
        mask.removeAllAnimations()
        mask.name = LoomKeyframeMaskPolicy.maskName
        mask.fillColor = CGColor(gray: 0, alpha: 1)
        mask.frame = layer.bounds
        mask.setValue(serial, forKey: LoomKeyframeMaskPolicy.serialKey)
        let parameters = LoomKeyframeMaskPolicy.flipTransformParameters(flips: flips, height: layer.bounds.height)
        var flip = CGAffineTransform(a: parameters.a, b: parameters.b, c: parameters.c, d: parameters.d, tx: parameters.tx, ty: parameters.ty)
        func placed(_ path: CGPath?) -> CGPath? { path.flatMap { $0.copy(using: &flip) } }
        mask.path = placed(sourceMask.path)
        if let animation = sourceMask.animation(forKey: LoomKeyframeMaskPolicy.maskKey)?.copy() as? CAKeyframeAnimation {
            animation.values = animation.values?.compactMap { value in CFGetTypeID(value as CFTypeRef) == CGPath.typeID ? placed(value as! CGPath) : nil }
            animation.delegate = nil
            let plan = LoomKeyframeMaskPolicy.animationBeginTimePlan(beginTime: animation.beginTime, storedStart: sourceMask.value(forKey: LoomKeyframeMaskPolicy.startKey) as? CFTimeInterval)
            if let beginTime = plan.beginTime {
                animation.beginTime = animation.beginTime == 0 ? mask.convertTime(beginTime, from: nil) : mask.convertTime(sourceMask.convertTime(beginTime, to: nil), from: nil)
                if plan.fillModeBackwards { animation.fillMode = .backwards }
            }
            mask.add(animation, forKey: LoomKeyframeMaskPolicy.maskKey)
        }
        attach(mask, to: layer)
    }
}
