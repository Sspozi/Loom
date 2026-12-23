import AppKit
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

final class LoomReplicatorLayer: CAReplicatorLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomTransformLayer: CATransformLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

public class LoomEmitterLayer: CAEmitterLayer {
    var signature: Value = .null
    var playing = true
    var burstSeconds: Double?
    public override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomMaskHostLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomSurface {
    var replicator: LoomReplicatorLayer?
    var scene: LoomTransformLayer?
    var emitter: LoomEmitterLayer?
    var maskHost: LoomMaskHostLayer?
    var glass: LoomGlass?
    var hostedGlass: LoomHostedGlassSlot?
    var metalGlass: LoomMetalGlass?
    var metalGlassGroup: LoomMetalGlassGroup?
    var baked: CALayer?
    var glassGroup: LoomHostedGlassGroupSlot?
    var material: LoomMaterial?
    var variableBlur: LoomVariableBlur?
    var pointer: LoomPointerBinding?
    var morphology: LoomAlphaMorphology?
    var blend = ""
    var sampling = ""
    var beginTime: CGFloat = 0
    var hostChanged = false
    var childHost: CALayer? { replicator ?? scene }
    var isEmpty: Bool { replicator == nil && scene == nil && emitter == nil && maskHost == nil && glass == nil && hostedGlass == nil && metalGlass == nil && metalGlassGroup == nil && baked == nil && glassGroup == nil && material == nil && variableBlur == nil && beginTime == 0 && blend.isEmpty && sampling.isEmpty && morphology == nil && pointer == nil }
}

struct LoomLimits: Equatable {
    let particles: Float
    let replicas: Int
    let blur: CGFloat
    let duration: Double
    let repeats: Float

    static func of(_ trust: LoomTrust) -> LoomLimits {
        trust == .untrusted
            ? LoomLimits(particles: 300, replicas: 64, blur: 30, duration: 10, repeats: 100)
            : LoomLimits(particles: 5000, replicas: 1000, blur: 200, duration: 600, repeats: .infinity)
    }
}

extension LoomLayer {
    func surfaceIfNeeded() -> LoomSurface {
        if let s = surface { return s }
        let s = LoomSurface()
        surface = s
        return s
    }

    func consumeHostChange() -> Bool {
        guard let s = surface, s.hostChanged else { return false }
        s.hostChanged = false
        return true
    }
}

extension LoomSurfaceValues {
    static func dashPattern(_ v: Value) -> [NSNumber]? {
        LoomSurfaceStyle.dashPattern(v)?.map { NSNumber(value: $0) }
    }

    static func matrix(_ v: Value) -> CATransform3D? { CATransform3D(loom: v) }

    static func applySampling(_ name: String, to layer: CALayer) {
        let filters = LoomSurfaceStyle.samplingFilters(name)
        let minify = CALayerContentsFilter(rawValue: filters.minify.rawValue)
        let magnify = CALayerContentsFilter(rawValue: filters.magnify.rawValue)
        if layer.minificationFilter != minify { layer.minificationFilter = minify }
        if layer.magnificationFilter != magnify { layer.magnificationFilter = magnify }
    }

    private static let groupBlendingKey = "allowsGroupBlending"
    private static let hasGroupBlending = CALayer.instancesRespond(to: NSSelectorFromString("setAllowsGroupBlending:"))

    static func blendThrough(_ host: CALayer) {
        guard hasGroupBlending, (host.value(forKey: groupBlendingKey) as? Bool) != false else { return }
        host.setValue(false, forKey: groupBlendingKey)
    }

    static func letBlendReachBehind(_ l: LoomLayer) {
        guard let blend = l.surface?.blend, !blend.isEmpty, let host = l.superlayer else { return }
        blendThrough(host)
    }

    static func blendFilter(_ name: String) -> Any? {
        switch LoomSurfaceStyle.blendFilter(name) {
        case let .named(key): return key
        case let .filter(key): return CIFilter(name: key)
        case nil: return nil
        }
    }

    static func lineCap(_ s: String) -> CAShapeLayerLineCap {
        CAShapeLayerLineCap(rawValue: LoomSurfaceStyle.lineCap(s).rawValue)
    }

    static func lineJoin(_ s: String) -> CAShapeLayerLineJoin {
        CAShapeLayerLineJoin(rawValue: LoomSurfaceStyle.lineJoin(s).rawValue)
    }

    static func elementCount(_ path: CGPath?) -> Int {
        var n = 0
        path?.applyWithBlock { _ in n += 1 }
        return n
    }
}

extension Renderer {
    var limits: LoomLimits { LoomLimits.of(trust) }

    static func anchorPoint(_ e: Element) -> CGPoint {
        e.style.transformAnchor
    }

    func applySurface(_ l: LoomLayer, _ e: Element) {
        let s = e.style
        let anchor = Renderer.anchorPoint(e)
        if l.modelAnchorPoint != anchor { l.anchorPoint = anchor }
        if s.blend != (l.surface?.blend ?? "") {
            l.compositingFilter = LoomSurfaceValues.blendFilter(s.blend)
            let surface = l.surfaceIfNeeded()
            surface.blend = s.blend
            if surface.isEmpty { l.surface = nil }
            LoomSurfaceValues.letBlendReachBehind(l)
        }
        if s.sampling != (l.surface?.sampling ?? "") {
            LoomSurfaceValues.applySampling(s.sampling, to: l)
            if let hosted = l.hosted?.layer { LoomSurfaceValues.applySampling(s.sampling, to: hosted) }
            let surface = l.surfaceIfNeeded()
            surface.sampling = s.sampling
            if surface.isEmpty { l.surface = nil }
        }
        if s.alphaMorphology != .null || l.surface?.morphology != nil { applyMorphology(l, s) }
        if s.pointerTransform != .null || l.surface?.pointer != nil { bindPointer(l, e) }
        applyBackdrop(l, s)
        applyGlass(l, e)
        applyMaterial(l, e)
        applyVariableBlur(l, e)
        applyTiming(l, s)
        applyReplicator(l, e)
        applyScene(l, e)
        applyEmitter(l, e)
    }

    private func applyBackdrop(_ l: LoomLayer, _ s: ElementStyle) {
        guard s.backdrop != .null, LoomSurfaceValues.field(s.backdrop, "material") == nil else {
            if l.modelHasBackgroundFilters { l.backgroundFilters = nil }
            return
        }
        var filters: [Any] = []
        let blur = min(limits.blur, LoomSurfaceValues.number(s.backdrop, "blur", "value", default: s.backdrop.asDouble.map { CGFloat($0) } ?? 20))
        if blur > 0, let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: blur]) { filters.append(f) }
        let saturation = LoomSurfaceValues.number(s.backdrop, "saturation", default: 1)
        let brightness = LoomSurfaceValues.number(s.backdrop, "brightness", default: 0)
        if saturation != 1 || brightness != 0, let f = CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: saturation, kCIInputBrightnessKey: brightness]) { filters.append(f) }
        l.backgroundFilters = filters
        l.masksToBounds = true
    }

    private func applyTiming(_ l: LoomLayer, _ s: ElementStyle) {
        if let scrub = s.scrub, let k = l.keyframes ?? s.keyframes {
            if l.speed != 0 { l.speed = 0 }
            let t = CFTimeInterval(max(0, min(1, scrub))) * k.duration
            if l.timeOffset != t { l.timeOffset = t }
        } else {
            let speed = Float(max(0, min(s.speed, 100)))
            if l.speed != speed { l.speed = speed }
            if l.timeOffset != CFTimeInterval(s.timeOffset) { l.timeOffset = CFTimeInterval(s.timeOffset) }
        }
        let begin = s.beginTime
        if begin != (l.surface?.beginTime ?? 0) {
            l.surfaceIfNeeded().beginTime = begin
            l.beginTime = begin > 0 ? CACurrentMediaTime() + CFTimeInterval(min(Double(begin), limits.duration)) : 0
        }
    }

    private func applyReplicator(_ l: LoomLayer, _ e: Element) {
        let v = e.style.replicate
        guard v != .null else {
            if let r = l.surface?.replicator {
                r.removeFromSuperlayer()
                l.surface?.replicator = nil
                l.surface?.hostChanged = true
            }
            return
        }
        let surface = l.surfaceIfNeeded()
        let r: LoomReplicatorLayer
        if let existing = surface.replicator {
            r = existing
        } else {
            r = LoomReplicatorLayer()
            r.contentsScale = scale
            l.addSublayer(r)
            surface.replicator = r
            surface.hostChanged = true
        }
        r.frame = l.bounds
        let count = LoomSurfaceValues.number(v, "count", "value", default: v.asDouble.map { CGFloat($0) } ?? 1)
        r.instanceCount = count.isNaN ? 1 : Int(max(1, min(count, CGFloat(limits.replicas))))
        var t = CATransform3DIdentity
        let x = LoomSurfaceValues.number(v, "x", default: 0), y = LoomSurfaceValues.number(v, "y", default: 0)
        if x != 0 || y != 0 { t = CATransform3DTranslate(t, x, y, 0) }
        let rotation = LoomSurfaceValues.number(v, "rotation", default: 0)
        if rotation != 0 { t = CATransform3DRotate(t, rotation * .pi / 180, 0, 0, 1) }
        let s = LoomSurfaceValues.number(v, "scale", default: 1)
        if s != 1 { t = CATransform3DScale(t, s, s, 1) }
        r.instanceTransform = t
        r.instanceDelay = CFTimeInterval(LoomSurfaceValues.number(v, "delay", default: 0))
        r.instanceAlphaOffset = Float(LoomSurfaceValues.number(v, "opacity", "alpha", default: 0))
    }

    private func applyScene(_ l: LoomLayer, _ e: Element) {
        guard e.kind == .scene3D, e.style.scene3d == .null else { return }
        let surface = l.surfaceIfNeeded()
        let scene: LoomTransformLayer
        if let existing = surface.scene {
            scene = existing
        } else {
            scene = LoomTransformLayer()
            l.addSublayer(scene)
            surface.scene = scene
            surface.hostChanged = true
        }
        scene.frame = l.bounds
        let perspective = LoomSurfaceValues.number(e.style.transform, "perspective", default: 800)
        var t = CATransform3DIdentity
        if perspective > 0 { t.m34 = -1 / perspective }
        l.sublayerTransform = t
    }

    private func applyEmitter(_ l: LoomLayer, _ e: Element) {
        let v = e.style.particles
        let spriteKit = effectBudget == nil && e.kind == .particles && (e.style.image.hasSuffix(".sks") || LoomSurfaceValues.field(v, "engine")?.text == "spritekit")
        guard (v != .null || e.kind == .particles) && !spriteKit else {
            if let em = l.surface?.emitter {
                em.removeFromSuperlayer()
                l.surface?.emitter = nil
            }
            return
        }
        let surface = l.surfaceIfNeeded()
        let dustMode: LoomMediaDustLayer.Mode? = LoomSurfaceValues.field(v, "style")?.text == "spoiler"
            ? (LoomSurfaceValues.field(v, "stationary")?.isTruthy == true ? .stationary : .moving)
            : nil
        if let old = surface.emitter, (old as? LoomMediaDustLayer)?.mode != dustMode {
            old.removeFromSuperlayer()
            surface.emitter = nil
        }
        if let dustMode {
            applyMediaDust(l, surface, mode: dustMode, revealed: LoomSurfaceValues.field(v, "revealed")?.isTruthy ?? false)
            return
        }
        let emitter: LoomEmitterLayer
        if let existing = surface.emitter {
            emitter = existing
        } else {
            emitter = LoomEmitterLayer()
            l.addSublayer(emitter)
            surface.emitter = emitter
            particleEmitters.add(emitter)
            if dustFrozen { SpoilerDust.freeze(emitter, true) }
        }
        emitter.frame = l.bounds
        let b = l.bounds
        emitter.emitterPosition = CGPoint(x: b.width * LoomSurfaceValues.number(v, "x", default: 0.5), y: b.height * LoomSurfaceValues.number(v, "y", default: 0.5))
        emitter.emitterSize = CGSize(width: b.width * LoomSurfaceValues.number(v, "width", default: 1), height: b.height * LoomSurfaceValues.number(v, "height", default: 1))
        emitter.emitterShape = CAEmitterLayerEmitterShape(rawValue: LoomSurfaceValues.field(v, "shape")?.text ?? "point")
        emitter.emitterMode = CAEmitterLayerEmitterMode(rawValue: LoomSurfaceValues.field(v, "mode")?.text ?? "volume")
        emitter.renderMode = CAEmitterLayerRenderMode(rawValue: LoomSurfaceValues.field(v, "renderMode")?.text ?? "unordered")
        let playing = LoomSurfaceValues.field(v, "playing")?.isTruthy ?? true
        var specs: [Value] = [v]
        if case let .list(list)? = LoomSurfaceValues.field(v, "cells"), !list.isEmpty { specs = list }
        let colors = specs.map { cellColor($0, defaults: v, e) }
        let keyframes = LoomParticleColors.keyframes(v, theme: theme)
        let resolved = String(describing: (colors.map { $0.components ?? [] }, keyframes))
        let signature: Value = .list([LoomSurfaceValues.unplaced(v), .string(e.style.image), .string(resolved)])
        guard emitter.signature != signature else {
            if emitter.playing != playing {
                emitter.playing = playing
                burst(emitter, seconds: emitter.burstSeconds)
            }
            return
        }
        emitter.signature = signature
        let cells = zip(specs, colors).map { cell($0, defaults: v, color: $1, e) }
        if let budget = effectBudget {
            let longest = Float(budget.emitterLifetime)
            for c in cells {
                c.lifetime = min(max(c.lifetime, 0), longest)
                c.lifetimeRange = min(max(c.lifetimeRange, 0), longest - c.lifetime)
            }
        }
        let asked = LoomSurfaceValues.field(v, "duration")?.asDouble.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let seconds = effectBudget.map { min(asked ?? $0.emitterSeconds, $0.emitterSeconds) } ?? asked.map { min($0, limits.duration) }
        let live = cells.reduce(Float(0)) { $0 + $1.birthRate * max(seconds.map { Float($0) } ?? $1.lifetime, 0.01) }
        let cap = effectBudget.map { min(limits.particles, $0.emitterParticles) } ?? limits.particles
        if live > cap {
            let k = cap / live
            for c in cells { c.birthRate *= k }
        }
        if LoomParticleColors.apply(keyframes, to: emitter) {
            LoomParticleColors.start(keyframes, on: cells)
        } else {
            LoomParticleColors.approximate(keyframes, on: cells)
        }
        emitter.emitterCells = cells
        emitter.beginTime = CACurrentMediaTime()
        emitter.playing = playing
        emitter.burstSeconds = seconds
        burst(emitter, seconds: seconds)
    }

    static let burstKey = "loom.burst"

    private func burst(_ emitter: LoomEmitterLayer, seconds: Double?) {
        emitter.removeAnimation(forKey: Renderer.burstKey)
        guard emitter.playing else {
            emitter.birthRate = 0
            return
        }
        guard let seconds else {
            emitter.birthRate = 1
            return
        }
        emitter.birthRate = 0
        if effectBudget != nil, !emitterGate.take((hostView as? LoomView)?.userActions ?? 0) { return }
        let a = CABasicAnimation(keyPath: "birthRate")
        a.fromValue = 1
        a.toValue = 1
        a.duration = max(0.02, seconds)
        a.isRemovedOnCompletion = true
        emitter.add(a, forKey: Renderer.burstKey)
    }

    private func applyMediaDust(_ l: LoomLayer, _ surface: LoomSurface, mode: LoomMediaDustLayer.Mode, revealed: Bool) {
        let dust: LoomMediaDustLayer
        let created: Bool
        if let existing = surface.emitter as? LoomMediaDustLayer {
            dust = existing
            created = false
        } else {
            dust = LoomMediaDustLayer(mode: mode)
            dust.windowFrozen = dustFrozen
            l.addSublayer(dust)
            surface.emitter = dust
            mediaDust.add(dust)
            created = true
        }
        dust.layout(in: l.bounds, particles: trust == .untrusted ? limits.particles : nil)
        dust.setRevealed(revealed, animated: !created)
        if created { cutMediaDust(dust) }
    }

    func cutMediaDust() {
        for d in mediaDust.allObjects { cutMediaDust(d) }
    }

    private func cutMediaDust(_ dust: LoomMediaDustLayer) {
        guard dust.mode == .moving, let host = dust.superlayer as? LoomLayer, let e = host.owner else { return }
        var rects: [(CGRect, CGFloat)] = []
        func collect(_ x: Element) {
            for c in x.children {
                if c.kind.isTransparent {
                    collect(c)
                } else if let cl = c.renderObject as? CALayer, cl.superlayer === host, !cl.isHidden {
                    rects.append((cl.frame, cl.cornerRadius))
                }
            }
        }
        collect(e)
        dust.cut(rects)
    }

    private func cellColor(_ v: Value, defaults: Value, _ e: Element) -> CGColor {
        let value = LoomSurfaceValues.field(v, "color") ?? LoomSurfaceValues.field(defaults, "color")
        return theme.color(value.flatMap { ColorRef($0) } ?? e.style.foreground, default: "white")
    }

    private func cell(_ v: Value, defaults: Value, color: CGColor, _ e: Element) -> CAEmitterCell {
        func n(_ name: String, _ d: CGFloat) -> CGFloat {
            LoomSurfaceValues.number(v, name, default: LoomSurfaceValues.number(defaults, name, default: d))
        }
        let c = CAEmitterCell()
        c.birthRate = Float(n("birthRate", 10))
        c.lifetime = Float(min(n("lifetime", 2), CGFloat(limits.duration)))
        c.lifetimeRange = Float(n("lifetimeRange", 0))
        c.velocity = n("velocity", 40)
        c.velocityRange = n("velocityRange", 0)
        c.emissionLongitude = n("direction", -90) * .pi / 180
        c.emissionRange = n("emissionRange", 0) * .pi / 180
        c.spin = n("spin", 0) * .pi / 180
        c.spinRange = n("spinRange", 0) * .pi / 180
        c.scale = n("scale", 1)
        c.scaleRange = n("scaleRange", 0)
        c.scaleSpeed = n("scaleSpeed", 0)
        c.alphaSpeed = Float(n("alphaSpeed", 0))
        c.alphaRange = Float(n("alphaRange", 0))
        c.xAcceleration = n("xAcceleration", 0)
        c.yAcceleration = n("yAcceleration", 0)
        c.color = color
        let range = Float(n("colorRange", 0))
        c.redRange = range
        c.greenRange = range
        c.blueRange = range
        let size = n("size", 8)
        let name = (LoomSurfaceValues.field(v, "image") ?? LoomSurfaceValues.field(defaults, "image"))?.text ?? (e.kind == .particles ? e.style.image : "")
        c.contents = name.isEmpty ? Renderer.dot(size: size, scale: scale) : (theme.images?(name) ?? ImageLayer.render(name, size: CGSize(width: size, height: size), color: LoomTheme.rgb(0xFFFFFF), scale: scale, weight: nil))
        c.contentsScale = scale
        return c
    }

    static func dot(size: CGFloat, scale: CGFloat) -> CGImage? {
        let px = max(1, Int(size * scale))
        guard let bitmap = LoomBitmap(width: px, height: px, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.setFillColor(LoomTheme.rgb(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: px, height: px))
        return bitmap.makeImage()
    }

    func maskHost(_ l: LoomLayer) -> CALayer {
        let surface = l.surfaceIfNeeded()
        let host = surface.maskHost ?? LoomMaskHostLayer()
        surface.maskHost = host
        LoomCaptureMask.install(host, on: l)
        return host
    }

    func resetSurface(_ l: LoomLayer) {
        if let s = l.surface {
            if s.pointer != nil { unbindPointer(l) }
            if !s.sampling.isEmpty {
                LoomSurfaceValues.applySampling("", to: l)
                if let hosted = l.hosted?.layer { LoomSurfaceValues.applySampling("", to: hosted) }
            }
            s.replicator?.removeFromSuperlayer()
            s.scene?.removeFromSuperlayer()
            s.emitter?.removeFromSuperlayer()
            if let g = s.glass { recycleGlass(g) }
            if let h = s.hostedGlass { recycleHostedGlass(h) }
            if let m = s.metalGlass { recycleMetalGlass(m, from: l) }
            if let m = s.metalGlassGroup { recycleMetalGlassGroup(m, from: l) }
            s.baked?.removeFromSuperlayer()
            if let g = s.glassGroup { recycleGlassGroup(g) }
            if let m = s.material { recycleMaterial(m) }
            if s.morphology != nil { l.shouldRasterize = false }
            s.variableBlur?.layer.removeFromSuperlayer()
            l.surface = nil
        }
        let center = CGPoint(x: 0.5, y: 0.5)
        if l.modelAnchorPoint != center { l.anchorPoint = center }
        if l.modelHasCompositingFilter { l.compositingFilter = nil }
        if l.modelHasBackgroundFilters { l.backgroundFilters = nil }
        if l.speed != 1 { l.speed = 1 }
        if l.timeOffset != 0 { l.timeOffset = 0 }
        if l.beginTime != 0 { l.beginTime = 0 }
        if l.modelHasSublayerTransform { l.sublayerTransform = CATransform3DIdentity }
    }
}

struct LoomParticleColorKeyframe: Equatable {
    var time: CGFloat
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat
}

enum LoomParticleColors {
    static let behaviorsKey = "emitterBehaviors"
    static let channels: [(keyPath: String, value: (LoomParticleColorKeyframe) -> CGFloat)] = [
        ("color.red", { $0.red }), ("color.green", { $0.green }), ("color.blue", { $0.blue }), ("color.alpha", { $0.alpha })
    ]

    static func keyframes(_ v: Value, theme: LoomTheme) -> [LoomParticleColorKeyframe] {
        guard case let .list(items)? = LoomSurfaceValues.field(v, "colors"), !items.isEmpty, items.count <= 64 else { return [] }
        var times: [CGFloat] = []
        if case let .list(given)? = LoomSurfaceValues.field(v, "times"), given.count == items.count {
            times = given.map { CGFloat(min(max($0.asDouble ?? 0, 0), 1)) }
            for i in times.indices.dropFirst() where times[i] < times[i - 1] { times[i] = times[i - 1] }
        } else {
            times = items.indices.map { items.count == 1 ? 0 : CGFloat($0) / CGFloat(items.count - 1) }
        }
        var frames: [LoomParticleColorKeyframe] = zip(items, times).map { item, time in
            let color = theme.color(ColorRef(item), default: "white")
            let rgb = color.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components ?? [1, 1, 1, color.alpha]
            let c = rgb.count >= 4 ? rgb : [1, 1, 1, color.alpha]
            return LoomParticleColorKeyframe(time: time, red: c[0], green: c[1], blue: c[2], alpha: c[3])
        }
        for i in frames.indices where frames[i].alpha == 0 {
            let neighbours = frames.indices.filter { frames[$0].alpha > 0 }.sorted { abs($0 - i) < abs($1 - i) }
            guard let near = neighbours.first else { continue }
            frames[i].red = frames[near].red
            frames[i].green = frames[near].green
            frames[i].blue = frames[near].blue
        }
        return frames
    }

    static func behavior() -> NSObject? { SpoilerDust.behavior("valueOverLife") }

    static func apply(_ frames: [LoomParticleColorKeyframe], to emitter: CAEmitterLayer) -> Bool {
        guard !frames.isEmpty else {
            if emitter.value(forKey: behaviorsKey) != nil { emitter.setValue(nil, forKey: behaviorsKey) }
            return true
        }
        let locations = frames.map { Double($0.time) }
        var behaviors: [NSObject] = []
        for channel in channels {
            guard let b = behavior() else {
                emitter.setValue(nil, forKey: behaviorsKey)
                return false
            }
            b.setValue(channel.keyPath, forKey: "keyPath")
            b.setValue(frames.map { Double(channel.value($0)) }, forKey: "values")
            b.setValue(locations, forKey: "locations")
            behaviors.append(b)
        }
        emitter.setValue(behaviors, forKey: behaviorsKey)
        return true
    }

    static func start(_ frames: [LoomParticleColorKeyframe], on cells: [CAEmitterCell]) {
        guard let first = frames.first else { return }
        for c in cells { reset(c, to: first) }
    }

    private static func reset(_ c: CAEmitterCell, to frame: LoomParticleColorKeyframe) {
        c.color = CGColor(colorSpace: LoomRasterSpace.sRGB, components: [frame.red, frame.green, frame.blue, frame.alpha])
        c.redRange = 0
        c.greenRange = 0
        c.blueRange = 0
        c.alphaRange = 0
        c.redSpeed = 0
        c.greenSpeed = 0
        c.blueSpeed = 0
        c.alphaSpeed = 0
    }

    static func approximate(_ frames: [LoomParticleColorKeyframe], on cells: [CAEmitterCell]) {
        guard let last = frames.last, let peak = frames.indices.max(by: { frames[$0].alpha < frames[$1].alpha }) else { return }
        let first = peak < frames.count - 1 ? frames[peak] : frames[0]
        for c in cells {
            reset(c, to: first)
            let span = Float(max(last.time - first.time, 0)) * max(c.lifetime, 0.01)
            guard span > 0 else { continue }
            c.redSpeed = Float(last.red - first.red) / span
            c.greenSpeed = Float(last.green - first.green) / span
            c.blueSpeed = Float(last.blue - first.blue) / span
            c.alphaSpeed = Float(last.alpha - first.alpha) / span
        }
    }
}

extension LoomCubeState {
    func transform(face index: Int, at progress: CGFloat, in box: CGRect) -> CATransform3D {
        CATransform3D(LoomCubeGeometry.transform(state: self, face: index, at: progress, in: box))
    }
}

extension Renderer {
    static let cubeSettleCurve = CAMediaTimingFunction(name: .easeInEaseOut)
    static let cubeFadeCurve = CAMediaTimingFunction(name: .easeOut)
    static let cubePerspective = CATransform3D(LoomCubeGeometry.perspective)

    static func cubeContainer(of e: Element) -> Element? {
        LoomCubeGeometry.container(of: e)
    }

    static func cubeFaces(of container: Element) -> [Element] {
        LoomCubeGeometry.faces(of: container)
    }

    static func cubeFace(of e: Element) -> (container: Element, index: Int)? {
        LoomCubeGeometry.face(of: e)
    }

    static func cubeFaceTransform(index: Int, width: CGFloat, direction: CGFloat) -> CATransform3D {
        CATransform3D(LoomCubeGeometry.faceTransform(index: index, width: width, direction: direction))
    }

    static func cubeSublayerTransform(progress: CGFloat, direction: CGFloat, half: CGFloat) -> CATransform3D {
        CATransform3D(LoomCubeGeometry.sublayerTransform(progress: progress, direction: direction, half: half))
    }

    static func cubePivoted(_ t: CATransform3D, dx: CGFloat, dy: CGFloat) -> CATransform3D {
        CATransform3D(LoomCubeGeometry.pivoted(LoomTransform3D(t), dx: dx, dy: dy))
    }

    private static func cubeBoxOffset(_ state: LoomCubeState, center: CGPoint) -> CGVector {
        let offset = LoomCubeGeometry.boxOffset(state, center: center)
        return CGVector(dx: offset.dx, dy: offset.dy)
    }

    func applyCube(_ e: Element, _ l: LoomLayer) {
        let id = ObjectIdentifier(l)
        let previous = cubes[id]
        guard let state = LoomCubeState(e.style.cube) else {
            if previous != nil {
                endCube(l)
                for element in Renderer.cubeFaces(of: e) {
                    guard let face = element.renderObject as? LoomLayer else { continue }
                    face.transform = CATransform3DIdentity
                    face.opacity = Float(element.style.opacity)
                    face.isDoubleSided = !element.style.hidesBackface
                }
            }
            return
        }
        let half = (state.box?.width ?? l.bounds.width) / 2
        let offset = Renderer.cubeBoxOffset(state, center: CGPoint(x: l.bounds.midX, y: l.bounds.midY))
        let settling = state.shouldSettle(from: previous)
        let sublayer = Renderer.cubePivoted(Renderer.cubeSublayerTransform(progress: state.progress, direction: state.direction, half: half), dx: offset.dx, dy: offset.dy)
        if !CATransform3DEqualToTransform(l.sublayerTransform, sublayer) { l.sublayerTransform = sublayer }
        if settling {
            let from = previous ?? 0
            cubeSettles[id] = from
            let start = Renderer.cubePivoted(Renderer.cubeSublayerTransform(progress: from, direction: state.direction, half: half), dx: offset.dx, dy: offset.dy)
            let settle = CABasicAnimation(keyPath: "sublayerTransform")
            settle.fromValue = NSValue(caTransform3D: start)
            settle.toValue = NSValue(caTransform3D: sublayer)
            settle.duration = 0.25
            settle.timingFunction = Renderer.cubeSettleCurve
            l.add(settle, forKey: "cube")
        } else if !state.settle {
            l.removeAnimation(forKey: "cube")
        }
        cubes[id] = state.progress
        for (i, c) in Renderer.cubeFaces(of: e).enumerated() {
            if let face = c.renderObject as? LoomLayer { applyCubeFace(index: i, face, state, animated: settling, from: previous) }
        }
    }

    func endCube(_ l: LoomLayer) {
        cubes[ObjectIdentifier(l)] = nil
        l.removeAnimation(forKey: "cube")
        l.sublayerTransform = CATransform3DIdentity
    }

    func applyCubeFace(_ e: Element, _ l: LoomLayer) {
        guard let (p, i) = Renderer.cubeFace(of: e), let state = LoomCubeState(p.style.cube) else { return }
        applyCubeFace(index: i, l, state, animated: false, from: nil)
    }

    private func applyCubeFace(index: Int, _ l: LoomLayer, _ state: LoomCubeState, animated: Bool, from previous: CGFloat?) {
        if l.isDoubleSided { l.isDoubleSided = false }
        let offset = Renderer.cubeBoxOffset(state, center: l.position)
        let t = Renderer.cubePivoted(Renderer.cubeFaceTransform(index: index, width: state.box?.width ?? l.bounds.width, direction: state.direction), dx: offset.dx, dy: offset.dy)
        let opacity = state.faceOpacity(index, at: state.progress)
        if !CATransform3DEqualToTransform(l.transform, t) { l.transform = t }
        let from = previous.map { state.faceOpacity(index, at: $0) } ?? opacity
        if l.modelOpacity != opacity { l.opacity = opacity }
        if animated, from != opacity {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = opacity
            fade.duration = 0.25
            fade.timingFunction = Renderer.cubeFadeCurve
            l.add(fade, forKey: "cubeFade")
        }
    }
}

public enum LoomLayerSnapshot {
    public static func image(of layer: CALayer, native: (scale: CGFloat, space: CGColorSpace)? = nil) -> CGImage? {
        let size = layer.bounds.size
        let scale = native?.scale ?? max(1, layer.contentsScale)
        guard let context = bitmap(size, scale: scale, nativeSpace: native?.space) else { return nil }
        if native != nil {
            layer.render(in: context)
            return context.makeImage()
        }
        if layer.isGeometryFlipped || layer.contentsAreFlipped() {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        draw(layer, in: context, scale: scale)
        CATransaction.commit()
        return context.makeImage()
    }

    public static func frame(of layer: CALayer, relativeTo root: CALayer) -> CGRect {
        if let displayed = layer.presentation(), let displayedRoot = root.presentation() {
            return displayed.convert(displayed.bounds, to: displayedRoot)
        }
        return layer.convert(layer.bounds, to: root)
    }

    public static func opacity(of layer: CALayer, relativeTo root: CALayer) -> CGFloat {
        var result: CGFloat = 1
        var ancestor: CALayer? = layer
        while let current = ancestor, current !== root {
            if current.isHidden { return 0 }
            result *= CGFloat(current.presentation()?.opacity ?? current.opacity)
            ancestor = current.superlayer
        }
        return result
    }

    public static func image(of layers: [CALayer], in rect: CGRect, relativeTo root: CALayer, scale: CGFloat) -> CGImage? {
        guard let context = bitmap(rect.size, scale: scale) else { return nil }
        var hasContent = false
        for layer in orderedSiblingLayers(layers) {
            let frame = frame(of: layer, relativeTo: root)
            let opacity = opacity(of: layer, relativeTo: root)
            guard opacity > 0, frame.intersects(rect), let image = image(of: layer) else { continue }
            let drawRect = LoomLayerSnapshotPlan.drawRect(frame: frame, in: rect)
            context.setAlpha(opacity)
            context.draw(image, in: drawRect)
            hasContent = true
        }
        return hasContent ? context.makeImage() : nil
    }

    public static func containsMask(_ layer: CALayer) -> Bool {
        if layer.mask != nil { return true }
        return layer.sublayers?.contains(where: containsMask) ?? false
    }

    private static func bitmap(_ size: CGSize, scale: CGFloat, nativeSpace: CGColorSpace? = nil) -> CGContext? {
        guard let metrics = LoomLayerSnapshotPlan.pixelMetrics(size: size, scale: scale, usesNativeSpace: nativeSpace != nil) else { return nil }
        let bgra = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context = CGContext(data: nil, width: metrics.width, height: metrics.height, bitsPerComponent: 8, bytesPerRow: metrics.bytesPerRow,
                                space: nativeSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: nativeSpace == nil ? CGImageAlphaInfo.premultipliedLast.rawValue : bgra)
        context?.scaleBy(x: scale, y: scale)
        return context
    }

    private static func draw(_ layer: CALayer, in context: CGContext, scale: CGFloat, documentOrigin: CGPoint? = nil) {
        let document = documentOrigin != nil
        guard document || containsMask(layer) else {
            renderAlone(layer, in: context)
            return
        }
        if let text = layer as? TextLayer, text.showingOneImage({ draw(text, in: context, scale: scale, documentOrigin: documentOrigin) }) { return }
        context.saveGState()
        if layer.masksToBounds {
            if layer.cornerRadius > 0 {
                context.addPath(CGPath(roundedRect: layer.bounds, cornerWidth: layer.cornerRadius, cornerHeight: layer.cornerRadius, transform: nil))
                context.clip()
            } else {
                context.clip(to: layer.bounds)
            }
        }
        if let mask = layer.mask, let image = maskImage(mask, owner: layer, scale: scale) {
            context.clip(to: layer.bounds, mask: image)
        }
        if let documentOrigin, let text = layer as? TextLayer, let box = text.box, let layout = text.snapshotParagraph {
            let origin = TextLayer.origin(box, bounds: text.bounds, inset: text.inset, align: text.align)
            context.translateBy(x: -documentOrigin.x, y: -documentOrigin.y)
            layout.draw(in: context, at: CGPoint(x: origin.x + documentOrigin.x, y: origin.y + documentOrigin.y))
            context.restoreGState()
            return
        }
        let shown = (layer.sublayers ?? []).filter { !$0.isHidden }
        shown.forEach { $0.isHidden = true }
        context.saveGState()
        if document && layer.contents != nil && !layer.contentsAreFlipped() {
            context.translateBy(x: 0, y: 2 * layer.bounds.midY)
            context.scaleBy(x: 1, y: -1)
        }
        renderAlone(layer, in: context)
        context.restoreGState()
        shown.forEach { $0.isHidden = false }
        flipSublayers(of: layer, in: context)
        for sublayer in ordered(shown) {
            place(sublayer, in: context, scale: scale, documentOrigin: documentOrigin)
        }
        context.restoreGState()
    }

    private static func renderAlone(_ layer: CALayer, in context: CGContext) {
        let opacity = layer.opacity
        if opacity != 1 { layer.opacity = 1 }
        LoomView.renderLayerWithoutMask(layer, in: context)
        if opacity != 1 { layer.opacity = opacity }
    }

    private static func flipSublayers(of layer: CALayer, in context: CGContext) {
        guard layer.isGeometryFlipped else { return }
        context.translateBy(x: 0, y: layer.bounds.minY + layer.bounds.maxY)
        context.scaleBy(x: 1, y: -1)
    }

    private static func orderedSiblingLayers(_ layers: [CALayer]) -> [CALayer] {
        let included = Set(layers.map { ObjectIdentifier($0) })
        var visited = Set<ObjectIdentifier>()
        var result: [CALayer] = []
        for layer in layers {
            guard let parent = layer.superlayer, visited.insert(ObjectIdentifier(parent)).inserted else { continue }
            let siblings = (parent.sublayers ?? []).filter { included.contains(ObjectIdentifier($0)) }
            result.append(contentsOf: ordered(siblings))
        }
        return result
    }

    private static func ordered(_ layers: [CALayer]) -> [CALayer] {
        let indices = LoomLayerSnapshotPlan.orderedIndices(zPositions: layers.map { Double($0.zPosition) })
        return indices.map { layers[$0] }
    }

    private static func place(_ layer: CALayer, in context: CGContext, scale: CGFloat, documentOrigin: CGPoint? = nil) {
        let document = documentOrigin != nil
        guard !layer.isHidden, layer.opacity > 0 else { return }
        context.saveGState()
        context.translateBy(x: layer.position.x, y: layer.position.y)
        if CATransform3DIsAffine(layer.transform) {
            context.concatenate(CATransform3DGetAffineTransform(layer.transform))
        }
        context.translateBy(x: -layer.bounds.width * layer.anchorPoint.x - layer.bounds.minX, y: -layer.bounds.height * layer.anchorPoint.y - layer.bounds.minY)
        let cutout = document && (layer as? LoomLayer)?.surface?.blend == "sourceOut"
        if cutout {
            context.clip(to: layer.bounds)
            context.setBlendMode(.sourceOut)
        }
        let shadow = document && layer.shadowPath == nil && layer.shadowOpacity > 0
        if shadow, let color = layer.shadowColor {
            let offset = CGSize(width: layer.shadowOffset.width * scale, height: -layer.shadowOffset.height * scale)
            context.setShadow(offset: offset, blur: 2 * layer.shadowRadius * scale, color: color.copy(alpha: color.alpha * CGFloat(layer.shadowOpacity)))
        }
        let grouped = layer.opacity < 1 || cutout || (shadow && (layer as? TextLayer)?.snapshotParagraph == nil)
        if grouped {
            context.setAlpha(CGFloat(layer.opacity))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        draw(layer, in: context, scale: scale, documentOrigin: documentOrigin)
        if grouped {
            context.endTransparencyLayer()
        }
        context.restoreGState()
    }

    private static func maskImage(_ mask: CALayer, owner: CALayer, scale: CGFloat) -> CGImage? {
        let bounds = owner.bounds
        guard let context = bitmap(bounds.size, scale: scale) else { return nil }
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        flipSublayers(of: owner, in: context)
        place(mask, in: context, scale: scale)
        return alphaImage(context)
    }

    private static func alphaImage(_ context: CGContext) -> CGImage? {
        let width = context.width, height = context.height, stride = context.bytesPerRow
        guard height > 0, let data = context.makeImage()?.dataProvider?.data as Data?,
              let alpha = LoomLayerSnapshotPlan.extractAlphaChannel(from: [UInt8](data), width: width, height: height, bytesPerRow: stride),
              let provider = CGDataProvider(data: Data(alpha) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

public extension LoomLayerSnapshot {
    static func image(of host: LoomLayerHost, space: CGColorSpace = CGColorSpaceCreateDeviceRGB()) -> CGImage? {
        if host.hasPendingUpdate { host.updateNow() }
        let size = host.size
        let scale = host.scale
        guard size.width * scale <= 8192, size.height * scale <= 8192,
              let context = bitmap(size, scale: scale, nativeSpace: space) else { return nil }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        render(host, in: context)
        return context.makeImage()
    }

    static func render(_ host: LoomLayerHost, in context: CGContext, at origin: CGPoint = .zero) {
        if host.hasPendingUpdate { host.updateNow() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        draw(host.layer, in: context, scale: host.scale, documentOrigin: origin)
        context.restoreGState()
        CATransaction.commit()
    }
}

private extension TextLayer {
    var snapshotParagraph: LoomTextKitParagraph? {
        guard let box, let paragraph = box.nativeParagraph, box.hostContentFilter == nil, box.hostDecoration == nil,
              box.spoilers.isEmpty, box.emojis.isEmpty, selection == nil else { return nil }
        return paragraph
    }
}
