import Foundation
import LoomCore

final class LoomGradientLayer: CAGradientLayer {
    var applied: Value = .null
    var appliedTheme = -1
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

class LoomShapeLayer: CAShapeLayer {
    final var animatesPath = false
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomPathLayer: LoomShapeLayer {}

final class LoomSlicedImageMask: CALayer {
    private(set) var previousOwnerFlip: Bool?

    override func action(forKey event: String) -> CAAction? { NSNull() }

    func setOwnerFlip(_ enabled: Bool, on owner: LoomLayer) {
        if enabled {
            guard previousOwnerFlip == nil else { return }
            previousOwnerFlip = owner.isGeometryFlipped
            if !owner.isGeometryFlipped { owner.isGeometryFlipped = true }
            for key in owner.animationKeys() ?? [] {
                if let animation = owner.animation(forKey: key) { follow(animation, forKey: key) }
            }
        } else if let previousOwnerFlip {
            self.previousOwnerFlip = nil
            if owner.isGeometryFlipped != previousOwnerFlip { owner.isGeometryFlipped = previousOwnerFlip }
            removeAllAnimations()
        }
    }

    func follow(_ animation: CAAnimation, forKey key: String) {
        if let bounds = Self.boundsAnimation(animation) {
            add(bounds, forKey: key)
        } else if self.animation(forKey: key) != nil {
            removeAnimation(forKey: key)
        }
    }

    private static func boundsAnimation(_ animation: CAAnimation) -> CAAnimation? {
        if let group = animation as? CAAnimationGroup {
            let bounds = group.animations?.compactMap(boundsAnimation) ?? []
            guard !bounds.isEmpty else { return nil }
            let copy = group.copy() as! CAAnimationGroup
            copy.animations = bounds
            copy.delegate = nil
            return copy
        }
        guard LoomEffectGeometry.isBoundsKeyPath((animation as? CAPropertyAnimation)?.keyPath) else { return nil }
        let copy = animation.copy() as! CAAnimation
        copy.delegate = nil
        return copy
    }
}

final class LoomBoxFillLayer: LoomShapeLayer {}

final class LoomBorderLayer: LoomShapeLayer {}

struct LoomDrawnBox: Hashable {
    static let cache = LoomImageCache<LoomDrawnBox>(byteLimit: 2 << 20, countLimit: 256)

    var color: CGColor
    var radii: LoomCornerRadii
    var size: CGSize
    var scale: CGFloat
    var space: CGColorSpace

    var contentsRect: CGRect {
        LoomEffectGeometry.drawnBoxContentsRect(size: size, scale: scale)
    }

    func image() -> CGImage? {
        if let hit = LoomDrawnBox.cache.get(self) { return hit }
        let drawn = draw()
        LoomDrawnBox.cache.set(self, drawn)
        return drawn
    }

    func draw() -> CGImage? {
        guard size.width > 0, size.height > 0, let (pw, ph) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale), let ctx = LoomRasterSpace.context(width: pw + 2, height: ph + 2, space: space) else { return nil }
        ctx.translateBy(x: 1, y: 1)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.addPath(radii.path(CGRect(origin: .zero, size: size)))
        ctx.clip()
        ctx.setFillColor(color)
        ctx.fill(CGRect(origin: .zero, size: size))
        return ctx.makeImage()
    }
}

public enum LoomEffects {
    public static func shapeLayer(scale: CGFloat) -> CAShapeLayer {
        let layer = LoomPathLayer()
        layer.contentsScale = scale
        return layer
    }

    public static func gradientLayer(scale: CGFloat) -> CAGradientLayer {
        let layer = LoomGradientLayer()
        layer.contentsScale = scale
        return layer
    }

    public static func videoLayer() -> LoomVideoLayer {
        let layer = LoomVideoLayer()
        layer.delegate = LoomActionlessDelegate.shared
        return layer
    }

    public static func vectorPath(_ data: StaticString) -> CGPath? { LoomPathData.path(data.description) }

    static func number(_ v: Value?) -> CGFloat? { LoomGradientPlan.number(v) }

    static func field(_ v: Value, _ name: String) -> Value? { LoomSurfaceValues.field(v, name) }

    static func rotation3D(_ v: Value) -> CATransform3D? {
        LoomRotation3D(v).map { CATransform3D($0.transform) }
    }

    static func unitPoint(_ v: Value?) -> CGPoint? { LoomGradientPlan.unitPoint(v) }

    static func radialPoints(_ g: LoomRecord) -> (CGPoint, CGPoint) { LoomGradientPlan.radialPoints(g) }

    static func conicEnd(_ center: CGPoint, angle: CGFloat) -> CGPoint { LoomGradientPlan.conicEnd(center, angle: angle) }

    static func pathTransform(_ path: CGPath, in bounds: CGRect, style: ElementStyle) -> CGAffineTransform {
        LoomEffectGeometry.pathTransform(boundingBox: path.boundingBoxOfPath, in: bounds, contentMode: style.contentMode)
    }

    static func fit(_ box: CGRect, in bounds: CGRect) -> CGAffineTransform {
        LoomEffectGeometry.fit(box, in: bounds)
    }

    static func gradientPoints(angle: CGFloat) -> (CGPoint, CGPoint) {
        LoomGradientPlan.gradientPoints(angle: angle)
    }

    static func outline(_ spec: LoomPathOutlineSpec) -> LoomPathOutline {
        LoomPathOutline(
            widths: spec.widths,
            cap: spec.cap == .round ? .round : spec.cap == .square ? .square : .butt,
            join: spec.join == .round ? .round : spec.join == .bevel ? .bevel : .miter
        )
    }

    static func outline(_ r: LoomRecord) -> LoomPathOutline? {
        LoomPathOutlineSpec(r).map { outline($0) }
    }
}

struct LoomEffectSublayers {
    var gradient: LoomGradientLayer?
    var wallpaper: LoomWallpaperLayer?
    var shimmer: LoomShimmerLayer?
    var band: LoomShimmerBandLayer?
    var path: LoomPathLayer?
    var boxGradient: CALayer?
    var fill: LoomBoxFillLayer?
    var border: LoomBorderLayer?

    init(_ l: LoomLayer) {
        guard l.hasEffectSublayers else { return }
        let host = l.paintHost
        if let subs = host.sublayers {
            for x in subs {
                if let g = x as? LoomGradientLayer {
                    if gradient == nil { gradient = g }
                } else if let w = x as? LoomWallpaperLayer {
                    if wallpaper == nil { wallpaper = w }
                } else if let m = x as? LoomShimmerLayer {
                    if shimmer == nil { shimmer = m }
                } else if let b = x as? LoomShimmerBandLayer {
                    if band == nil { band = b }
                } else if let p = x as? LoomPathLayer {
                    if path == nil { path = p }
                } else if host === l, let f = x as? LoomBoxFillLayer {
                    if fill == nil { fill = f }
                } else if host === l, let b = x as? LoomBorderLayer {
                    if border == nil { border = b }
                }
            }
        }
        if host === l {
            boxGradient = gradient
        } else if let subs = l.sublayers {
            for x in subs {
                if boxGradient == nil, x is LoomGradientLayer { boxGradient = x }
                if fill == nil, let f = x as? LoomBoxFillLayer { fill = f }
                if border == nil, let b = x as? LoomBorderLayer { border = b }
            }
        }
    }
}

extension Renderer {
    func applyEffects(_ l: LoomLayer, _ e: Element, _ s: ElementStyle) {
        var fx = LoomEffectSublayers(l)
        applyGradient(l, e, s, &fx)
        applyPath(l, s, fx.path, animated: l.animating && l.curve != nil && !l.geometryOnly ? l.curve : nil)
        if let shadow = LoomShadowPlan(s.shadowStyle, pathDataEmpty: s.pathData.isEmpty) {
            l.shadowColor = theme.color(shadow.color, default: "black")
            l.shadowOpacity = shadow.opacity
            l.shadowRadius = shadow.radius
            l.shadowOffset = shadow.offset
            setShadowPath(l, shadow.usesPath ? shadowPath(l, e, s) : nil)
            l.masksToBounds = false
        }
        applyBlur(l, s)
        if s.hardEdges && l.edgeAntialiasingMask != [] { l.edgeAntialiasingMask = [] }
        if l.isDoubleSided == s.hidesBackface { l.isDoubleSided = !s.hidesBackface }
        applyMask(l, s)
        applyBox(l, e, fx, s)
        if let band = fx.band { finishShimmer(l, s, band) }
    }

    func setShadowPath(_ l: LoomLayer, _ path: CGPath?, from given: CGPath? = nil) {
        let hadShadow = l.castsShadow, animates = l.animatesShadowPath
        l.castsShadow = true
        guard shapeCurve != nil || animates else {
            l.shadowPath = path
            return
        }
        let old = l.shadowPath
        guard given != nil || !hadShadow || old != path else { return }
        let start = given ?? (hadShadow ? (animates ? l.displayed.shadowPath : old) : Renderer.outline(of: l.displayed))
        l.animatesShadowPath = false
        if let shapeCurve, let start = start.map(Renderer.roundable), let end = path.map(Renderer.roundable), start != end, LoomSurfaceValues.elementCount(start) == LoomSurfaceValues.elementCount(end) {
            l.add(shapeCurve.animation(keyPath: "shadowPath", from: start, to: end), forKey: "shadowPath")
            l.animatesShadowPath = true
        } else {
            l.removeAnimation(forKey: "shadowPath")
        }
        l.shadowPath = path
    }

    static func outline(of l: CALayer) -> CGPath {
        CGPath(roundedRect: l.bounds, cornerWidth: min(l.cornerRadius, l.bounds.width / 2), cornerHeight: min(l.cornerRadius, l.bounds.height / 2), transform: nil)
    }

    static func roundable(_ path: CGPath) -> CGPath {
        guard LoomSurfaceValues.elementCount(path) == 5 else { return path }
        let box = path.boundingBoxOfPath, corner = min(0.01, box.width / 2, box.height / 2)
        return CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    func shadowPath(_ l: LoomLayer, _ e: Element, _ s: ElementStyle) -> CGPath {
        if e.kind != .circle, s.pathData.isEmpty, let radii = LoomCornerRadii(s.corners, fallback: s.cornerRadius) { return radii.path(l.bounds) }
        return Renderer.outline(of: l)
    }

    func repaintDrawnBox(_ l: LoomLayer, _ s: ElementStyle) {
        guard case .record = s.corners, s.hasBoxShape, s.pathData.isEmpty, !(l is FlatLayer), l.drawnBox != nil || l.contents == nil,
              let r = LoomCornerRadii(s.corners, fallback: s.cornerRadius), r.drawn else { return }
        if l.cornerRadius != 0 { l.cornerRadius = 0 }
        guard let bg = l.backgroundColor else {
            if l.drawnBox != nil {
                l.drawnBox = nil
                l.contents = nil
            }
            return
        }
        l.backgroundColor = nil
        let key = LoomDrawnBox(color: bg, radii: r, size: l.bounds.size, scale: l.contentsScale, space: l.rasterSpace)
        if l.drawnBox != key {
            l.drawnBox = key
            l.contents = key.image()
            l.contentsRect = key.contentsRect
            if l.contentsGravity != .left { l.contentsGravity = .left }
            if !l.masksToBounds { l.masksToBounds = true }
        }
    }

    func applyBox(_ l: LoomLayer, _ e: Element, _ fx: LoomEffectSublayers, _ s: ElementStyle) {
        let fill = fx.fill
        let border = fx.border
        guard s.hasBoxShape, e.kind != .circle, s.pathData.isEmpty else {
            endShape(l, fill)
            l.setMaskedCorners(LoomCornerRadii.all)
            l.setCornerCurve(continuous: false)
            if e.kind == .circle, s.hasBoxShape, s.borderSides == .null {
                applyBoxBorder(l, s, border, width: s.borderWidth, radii: nil, needsPath: false)
            } else if let border {
                l.removeAnimation(forKey: "borderWidth")
                border.removeFromSuperlayer()
            }
            return
        }
        let radii = LoomCornerRadii(s.corners, fallback: s.cornerRadius)
        if let r = radii, r.drawn {
            fill?.removeFromSuperlayer()
            if l.cornerRadius != 0 { l.cornerRadius = 0 }
            l.setCornerCurve(continuous: false)
            l.setMaskedCorners(LoomCornerRadii.all)
            let bg = l.backgroundColor ?? l.drawnBox?.color ?? theme.colorOrNil(s.background)
            l.backgroundColor = nil
            if let bg {
                let key = LoomDrawnBox(color: bg, radii: r, size: l.bounds.size, scale: l.contentsScale, space: l.rasterSpace)
                if l.drawnBox != key {
                    l.drawnBox = key
                    l.contents = key.image()
                    l.contentsRect = key.contentsRect
                    if l.contentsGravity != .left { l.contentsGravity = .left }
                    if !l.masksToBounds { l.masksToBounds = true }
                }
            }
            applyBoxBorder(l, s, border, width: grid.stroke(s.borderWidth), radii: r, needsPath: true)
            return
        } else if l.drawnBox != nil {
            l.drawnBox = nil
            l.contents = nil
            l.contentsGravity = .resize
            l.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            if l.masksToBounds && !s.clip { l.masksToBounds = false }
        }
        let uniform = radii?.uniform
        var shape: LoomCornerRadii? = nil
        if let r = radii {
            let radius = uniform.map { r.clampsToBounds || trust != .app ? min($0, min(l.bounds.width, l.bounds.height) / 2) : $0 }
            if let u = radius, !(r.masked && u > 0) {
                if l.cornerRadius != u { l.cornerRadius = u }
                l.setCornerCurve(continuous: r.continuous)
                l.setMaskedCorners(u > 0 ? r.maskedCorners : LoomCornerRadii.all)
            } else {
                shape = r
                if l.cornerRadius != 0 { l.cornerRadius = 0 }
                l.setCornerCurve(continuous: false)
            }
        } else {
            l.setMaskedCorners(LoomCornerRadii.all)
            l.setCornerCurve(continuous: false)
        }
        if let r = shape {
            let bg = l.backgroundColor ?? (s.gradient == .null ? theme.colorOrNil(s.background) : nil)
            if fill != nil || bg != nil {
                let f = fill ?? LoomBoxFillLayer()
                if fill == nil {
                    l.insertSublayer(f, at: 0)
                    l.hasEffectSublayers = true
                    if shapeCurve != nil { f.path = outline(r, shownBy: l) }
                    if l.tintCurve != nil { f.fillColor = l.displayed.backgroundColor }
                }
                f.frame = l.bounds
                setPath(f, r.path(l.bounds))
                animateTint(f, "fillColor", from: \.fillColor, to: bg, of: l)
                f.fillColor = bg
                l.backgroundColor = nil
                if fill == nil { l.removeAnimation(forKey: "backgroundColor") }
            }
        } else {
            endShape(l, fill)
        }
        if let g = fx.boxGradient {
            if let r = shape {
                let m = (g.mask as? LoomPathLayer) ?? LoomPathLayer()
                if m.path == nil, shapeCurve != nil { m.path = outline(r, shownBy: l) }
                m.frame = g.bounds
                setPath(m, r.path(g.bounds))
                m.fillColor = LoomTheme.rgb(0)
                g.mask = m
                g.cornerRadius = 0
            } else {
                g.mask = nil
                g.maskedCorners = l.modelMaskedCorners
                g.loomContinuousCorners = l.modelCornerContinuous
                if g.cornerRadius != l.cornerRadius { g.cornerRadius = l.cornerRadius }
                if g.masksToBounds != (l.cornerRadius > 0) { g.masksToBounds = l.cornerRadius > 0 }
            }
        }
        if s.clip, let r = shape {
            let m = (LoomCaptureMask.host(of: l).mask as? LoomPathLayer) ?? LoomPathLayer()
            if m.path == nil, shapeCurve != nil { m.path = outline(r, shownBy: l) }
            setPath(m, r.path(l.bounds))
            m.fillColor = LoomTheme.rgb(0)
            LoomCaptureMask.install(m, on: l)
            l.masksToBounds = false
        }
        applyBoxBorder(l, s, border, width: s.borderWidth, radii: radii, needsPath: shape != nil)
        l.shapedCorners = shape != nil
    }

    private func endShape(_ l: LoomLayer, _ fill: LoomBoxFillLayer?) {
        if l.shapedCorners { l.removeAnimation(forKey: "cornerRadius") }
        l.shapedCorners = false
        guard let fill else { return }
        if let curve = l.tintCurve {
            l.add(curve.animation(keyPath: "backgroundColor", from: (fill.presentation() ?? fill).fillColor), forKey: "backgroundColor")
        }
        fill.removeFromSuperlayer()
    }

    func fillBox(_ l: LoomLayer, _ e: Element, with color: CGColor?, curve: LoomCurve?) {
        (l.curve, l.animating) = (curve, curve != nil)
        l.backgroundColor = color
        repaintDrawnBox(l, e.style)
        applyBox(l, e, LoomEffectSublayers(l), e.style)
        (l.curve, l.animating) = (nil, false)
    }

    private func clipsCorners(_ s: ElementStyle) -> Bool {
        guard s.clip, s.hasBoxShape, s.element.kind != .circle, s.pathData.isEmpty, let radii = LoomCornerRadii(s.corners, fallback: s.cornerRadius), !radii.drawn else { return false }
        return radii.uniform.map { radii.masked && $0 > 0 } ?? true
    }

    private func outline(_ radii: LoomCornerRadii, shownBy l: LoomLayer, inset: CGFloat = 0) -> CGPath {
        let shown = l.displayed
        func corner(_ radius: CGFloat) -> CGFloat { l.shapedCorners || radius == 0 ? radius : max(shown.cornerRadius, 0.01) }
        var start = radii
        start.topLeading = corner(radii.topLeading)
        start.topTrailing = corner(radii.topTrailing)
        start.bottomLeading = corner(radii.bottomLeading)
        start.bottomTrailing = corner(radii.bottomTrailing)
        return start.path(shown.bounds, inset: inset)
    }

    private func setPath(_ shape: LoomShapeLayer, _ path: CGPath) {
        guard shapeCurve != nil || shape.animatesPath else {
            shape.path = path
            return
        }
        guard shape.path != path else { return }
        if LoomSurfaceValues.elementCount(shape.path) != LoomSurfaceValues.elementCount(path) {
            shape.removeAnimation(forKey: "path")
            shape.animatesPath = false
        } else if let shapeCurve {
            let shown = shape.animatesPath ? shape.presentation() ?? shape : shape
            shape.add(shapeCurve.animation(keyPath: "path", from: shown.path), forKey: "path")
            shape.animatesPath = true
        }
        shape.path = path
    }

    private func animateTint(_ shape: CAShapeLayer, _ key: String, from shown: KeyPath<CAShapeLayer, CGColor?>, to color: CGColor?, of l: LoomLayer) {
        guard let curve = l.tintCurve, shape[keyPath: shown] != color else { return }
        let old = (shape.presentation() ?? shape)[keyPath: shown]
        shape.add(curve.animation(keyPath: key, from: old ?? color?.copy(alpha: 0), to: color == nil ? old?.copy(alpha: 0) : nil), forKey: key)
    }

    private func applyBoxBorder(_ l: LoomLayer, _ s: ElementStyle, _ border: LoomBorderLayer?, width: CGFloat, radii: LoomCornerRadii?, needsPath: Bool) {
        let sides = s.borderSides
        let dashed = LoomSurfaceValues.dashPattern(s.dash)
        let strokeBorder = sides == .null && width > 0 && (dashed != nil || needsPath)
        guard sides != .null || strokeBorder else {
            if border != nil { l.removeAnimation(forKey: "borderWidth") }
            border?.removeFromSuperlayer()
            return
        }
        let b = border ?? LoomBorderLayer()
        if border == nil {
            let below = l.sublayers?.prefix(while: { $0 is LoomGradientLayer || $0 is LoomWallpaperLayer || $0 is LoomShimmerLayer || $0 is LoomShimmerBandLayer || $0 is LoomShimmerOutsideLayer || $0 is LoomBoxFillLayer || $0 is LoomPathLayer }).count ?? 0
            l.insertSublayer(b, at: UInt32(below))
            l.hasEffectSublayers = true
        }
        b.frame = l.bounds
        let color = theme.color(s.borderColor, default: "separator")
        if l.borderWidth != 0 { l.borderWidth = 0 }
        if border == nil { l.removeAnimation(forKey: "borderWidth") }
        if strokeBorder {
            let r = radii ?? LoomCornerRadii(.record(["all": .double(Double(min(l.cornerRadius, min(l.bounds.width, l.bounds.height) / 2)))]), fallback: 0)!
            if border == nil, shapeCurve != nil || l.tintCurve != nil {
                let shown = l.displayed
                b.path = outline(r, shownBy: l, inset: shown.borderWidth / 2)
                b.strokeColor = shown.borderWidth > 0 ? shown.borderColor : nil
                b.lineWidth = shown.borderWidth
            }
            let line = r.path(l.bounds, inset: width / 2)
            if r.drawn { b.path = line } else { setPath(b, line) }
            b.fillColor = nil
            animateTint(b, "strokeColor", from: \.strokeColor, to: color, of: l)
            b.strokeColor = color
            if b.lineWidth != width, !l.geometryOnly, let shapeCurve { b.add(shapeCurve.animation(keyPath: "lineWidth", from: (b.presentation() ?? b).lineWidth), forKey: "lineWidth") }
            b.lineWidth = width
            b.lineDashPattern = dashed
            b.lineDashPhase = LoomSurfaceValues.number(s.dash, "phase", default: 0)
        } else {
            let p = CGMutablePath()
            for rect in LoomEffectGeometry.borderSideRects(sides, in: l.bounds.size) {
                p.addRect(rect)
            }
            setPath(b, p)
            b.strokeColor = nil
            b.lineDashPattern = nil
            if border != nil { animateTint(b, "fillColor", from: \.fillColor, to: color, of: l) }
            b.fillColor = color
        }
    }

    private func applyWallpaper(_ l: LoomLayer, _ e: Element, _ s: ElementStyle, _ fx: inout LoomEffectSublayers) -> Bool {
        let existing = fx.wallpaper
        guard case let .record(g) = s.gradient, g["type"]?.text == "wallpaper" else {
            existing?.pattern.drop()
            existing?.removeFromSuperlayer()
            fx.wallpaper = nil
            return false
        }
        var items: [Value] = []
        var mode: LoomWallpaperMode?
        var themePhase = 0
        switch g["colors"] {
        case let .list(list)?:
            items = list
        case nil, .null?:
            let current = themeWallpaper()
            mode = current.mode ?? .color(theme.colors["card"] ?? theme.color(nil, default: "background"))
            themePhase = current.phase
        default:
            break
        }
        guard mode != nil || items.count >= 1 || !(g["pattern"]?.text ?? "").isEmpty else {
            existing?.pattern.drop()
            existing?.removeFromSuperlayer()
            fx.wallpaper = nil
            return false
        }
        if let old = fx.gradient {
            old.removeFromSuperlayer()
            if fx.boxGradient === old { fx.boxGradient = nil }
            fx.gradient = nil
        }
        let layer = existing ?? LoomWallpaperLayer()
        fx.wallpaper = layer
        if existing == nil {
            l.paintHost.insertSublayer(layer, at: 0)
            l.hasEffectSublayers = true
        }
        var themeColors: [CGColor] = []
        var image: CGImage?
        var patternSize = CGSize.zero
        var rotation = LoomEffects.number(g["rotation"]) ?? 0
        var intensityValue = LoomEffects.number(g["intensity"]) ?? 50
        if let mode {
            switch mode {
            case let .color(c):
                themeColors = [c]
            case let .gradient(c, r):
                themeColors = c
                rotation = r
            case let .pattern(i, size, c, n, r):
                themeColors = c
                image = i
                patternSize = size
                intensityValue = n
                rotation = r
            }
        }
        let count = mode != nil ? themeColors.count : items.count
        let canvas = LoomWallpaperLayout.canvas(g["canvas"], screen: Renderer.screenCanvas)
        if canvas == Renderer.screenCanvas { screenWallpapers.add(e) }
        let frame = canvas.map { CGRect(origin: .zero, size: $0 == Renderer.screenCanvas ? (hostView?.bounds.size ?? root.bounds.size) : $0) } ?? l.bounds
        let curve = l.animating ? l.curve : nil
        LoomWallpaperFrame.set(layer, frame, curve: curve)
        layer.contentsScale = l.contentsScale
        if canvas != nil {
            if layer.cornerRadius != 0 { layer.cornerRadius = 0 }
            if layer.masksToBounds { layer.masksToBounds = false }
            if !l.masksToBounds { l.masksToBounds = true }
        } else {
            layer.cornerRadius = l.cornerRadius
            if !layer.masksToBounds { layer.masksToBounds = true }
        }
        if count >= 3 {
            layer.linear?.removeFromSuperlayer()
            if layer.backgroundColor != nil { layer.backgroundColor = nil }
            let rgb: [[Float]]
            if mode != nil {
                if let cached = themeWallpaperColors, cached.colors == themeColors {
                    rgb = cached.rgb
                } else {
                    rgb = themeColors.map(LoomWallpaperGradient.rgb)
                    themeWallpaperColors = (themeColors, rgb)
                }
            } else if let cached = wallpaperColors, cached.items == items {
                rgb = cached.rgb
            } else {
                rgb = items.map { LoomWallpaperGradient.rgb(theme.color(ColorRef($0), default: "clear")) }
                wallpaperColors = (items, rgb)
            }
            LoomWallpaperGradient.apply(layer, rgb: rgb, phase: g["phase"]?.asInt ?? themePhase, duration: min(Double(LoomEffects.number(g["duration"]) ?? 0.5), limits.duration))
        } else {
            if layer.contents != nil {
                layer.contents = nil
                layer.colors = []
                layer.phase = nil
                layer.pixelSize = .zero
            }
            let resolved = mode != nil ? themeColors : items.map { theme.color(ColorRef($0), default: "clear") }
            let opaque = resolved.map { $0.copy(alpha: 1) ?? $0 }
            if opaque.count == 2 {
                if layer.backgroundColor != nil { layer.backgroundColor = nil }
                LoomWallpaperBackground.applyLinear(layer, top: opaque[0], bottom: opaque[1], rotation: rotation, curve: curve)
            } else {
                layer.linear?.removeFromSuperlayer()
                if layer.backgroundColor != opaque.first { layer.backgroundColor = opaque.first }
            }
        }
        if mode == nil {
            let patternName = g["pattern"]?.text ?? ""
            image = patternName.isEmpty ? nil : theme.images?(patternName)
            if image == nil, !patternName.isEmpty, let source = images, source.handles(patternName) {
                image = layer.sourcePattern(patternName, source: source, size: frame.size, scale: max(1, l.contentsScale))
            } else {
                layer.pattern.drop()
            }
            if let image = image {
                patternSize = LoomWallpaperBackground.pointSize(image, scale: l.contentsScale)
            }
        } else {
            layer.pattern.drop()
        }
        let patternStyle = LoomWallpaperPatternStyle(g, colorCount: count, intensityValue: intensityValue, isDark: theme.isDark)
        if let explicitSize = patternStyle.explicitSize {
            patternSize = explicitSize
        }
        if !layer.pattern.name.isEmpty {
            layer.pattern.args = LoomWallpaperPatternArgs(size: patternStyle.explicitSize, tiled: patternStyle.tiled, blend: patternStyle.blend, opacity: patternStyle.opacity, fromBottom: patternStyle.fromBottom)
        }
        LoomWallpaperBackground.applyPattern(layer, image: image, size: patternSize, tiled: patternStyle.tiled, blend: patternStyle.blend, opacity: patternStyle.opacity, fromBottom: patternStyle.fromBottom, curve: curve)
        l.backgroundColor = nil
        return true
    }

    static let screenCanvas = CGSize(width: -1, height: -1)

    private func applyShimmer(_ l: LoomLayer, _ e: Element, _ s: ElementStyle, _ fx: inout LoomEffectSublayers) -> Bool {
        guard case let .record(g) = s.gradient, g["type"]?.text == "shimmer", case let .list(items)? = g["colors"], items.count >= 2 else {
            fx.shimmer?.removeFromSuperlayer()
            fx.shimmer = nil
            if let band = fx.band {
                LoomShimmer.remove(band, from: l)
                fx.band = nil
            }
            return false
        }
        if let old = fx.gradient {
            old.removeFromSuperlayer()
            if fx.boxGradient === old { fx.boxGradient = nil }
            fx.gradient = nil
        }
        let leaf = e.kind == .rect && e.children.isEmpty && l.paintHost === l
        let host: CALayer
        let band: LoomShimmerBandLayer
        if leaf {
            fx.shimmer?.removeFromSuperlayer()
            fx.shimmer = nil
            if let current = fx.band {
                band = current
            } else {
                band = LoomShimmerBandLayer()
                l.insertSublayer(band, at: 0)
                l.hasEffectSublayers = true
                fx.band = band
            }
            host = l
        } else {
            if let direct = fx.band {
                LoomShimmer.remove(direct, from: l)
                fx.band = nil
            }
            let container: LoomShimmerLayer
            if let current = fx.shimmer {
                container = current
            } else {
                container = LoomShimmerLayer()
                l.paintHost.insertSublayer(container, at: 0)
                l.hasEffectSublayers = true
                fx.shimmer = container
            }
            if container.frame != l.bounds { container.frame = l.bounds }
            l.backgroundColor = nil
            host = container
            band = container.band
        }
        let bounds = l.bounds
        let colors: [CGColor]
        if let cached = gradientColors, cached.items == items {
            colors = cached.colors
        } else {
            colors = items.map { theme.color(ColorRef($0), default: "clear") }
            gradientColors = (items, colors)
        }
        let base = colors[0], shine = colors[1]
        let fill = colors.count > 2 ? colors[2] : base
        if host.backgroundColor != base { host.backgroundColor = base }
        let cutout = g["outside"].map { $0 != .null } ?? false
        let outside = cutout ? theme.colorOrNil(ColorRef(g["outside"] ?? .null)).flatMap { $0.alpha > 0 ? $0 : nil } : nil
        let radii = LoomCornerRadii(s.corners, fallback: s.cornerRadius)
        let continuous = radii?.continuous == true
        let masked = radii.map { $0.uniform != nil ? $0.maskedCorners : LoomCornerRadii.all } ?? LoomCornerRadii.all
        let cornerPlan = LoomShimmerCornerPlan(
            uniformRadius: radii?.uniform ?? s.cornerRadius,
            size: bounds.size,
            cutout: cutout,
            continuous: continuous,
            allCornersMasked: masked == LoomCornerRadii.all,
            leaf: leaf
        )
        band.drawnRadius = cornerPlan.drawnRadius
        if !leaf {
            if host.cornerRadius != cornerPlan.layerRadius { host.cornerRadius = cornerPlan.layerRadius }
            if host.loomContinuousCorners != continuous { host.loomContinuousCorners = continuous }
            if host.maskedCorners != masked { host.maskedCorners = masked }
            LoomShimmer.applyCorner(host, band, radius: band.drawnRadius, scale: l.contentsScale)
        }
        let sweep = LoomShimmerSweep(g, size: bounds.size)
        let key = LoomShimmerImageKey(fill: fill, shine: shine, band: sweep.band, vertical: sweep.vertical, space: space)
        if band.contentsScale != l.contentsScale { band.contentsScale = l.contentsScale }
        if band.image != key {
            band.image = key
            band.contents = LoomShimmer.image(key)
        }
        LoomShimmer.layout(band, sweep)
        LoomShimmer.applyOutside(host, band, color: outside, radius: cornerPlan.corner, scale: l.contentsScale, space: space)
        return true
    }

    private func finishShimmer(_ l: LoomLayer, _ s: ElementStyle, _ band: LoomShimmerBandLayer) {
        let square = band.drawnRadius != 0
        if square, l.cornerRadius != 0 { l.cornerRadius = 0 }
        if s.mask == .null {
            LoomShimmer.applyCorner(l, band, radius: max(0, band.drawnRadius), scale: l.contentsScale)
        }
        let clip = !(l.mask is LoomShimmerCornerMask)
        if l.masksToBounds != clip { l.masksToBounds = clip }
    }

    private func themeWallpaper() -> (mode: LoomWallpaperMode?, phase: Int) {
        if let resolved = resolvedWallpaper { return resolved }
        readsThemeWallpaper = true
        let resolved = theme.wallpaperProvider?() ?? (theme.wallpaper, theme.wallpaperPhase)
        resolvedWallpaper = resolved
        return resolved
    }

    private func applyGradient(_ l: LoomLayer, _ e: Element, _ s: ElementStyle, _ fx: inout LoomEffectSublayers) {
        let gradient = s.gradient
        if gradient.isNull, !l.hasEffectSublayers { return }
        if applyWallpaper(l, e, s, &fx) { return }
        if applyShimmer(l, e, s, &fx) { return }
        if case let .record(g) = gradient, let name = g["space"]?.asString, !name.isEmpty {
            applySpaceGradient(l, gradient, &fx, name: name, samples: LoomGradientSampling.samples(g), sampleAt: LoomGradientSampling.sampleAt(g))
            return
        }
        let existing = fx.gradient
        if let old = existing, gradientSpaces.unbind(old) {
            old.applied = .null
            old.colors = nil
        }
        guard case let .record(g) = gradient, case let .list(items)? = g["colors"], items.count >= 1 else {
            if let old = existing {
                old.removeFromSuperlayer()
                if fx.boxGradient === old { fx.boxGradient = nil }
                fx.gradient = nil
            }
            return
        }
        let layer = existing ?? LoomGradientLayer()
        if existing == nil {
            l.paintHost.insertSublayer(layer, at: 0)
            l.hasEffectSublayers = true
            fx.gradient = layer
            if l.paintHost === l { fx.boxGradient = layer }
            if shapeCurve != nil { (layer.frame, layer.cornerRadius) = (l.displayed.bounds, l.displayed.cornerRadius) }
            if let k = l.keyframes, k.lists["gradientColors"] != nil || k.lists["gradientStops"] != nil || k.values["startAngle"] != nil { l.keyframes = nil }
        }
        LoomWallpaperFrame.set(layer, l.bounds, curve: shapeCurve)
        if layer.cornerRadius != l.cornerRadius {
            if layer.mask == nil, !l.geometryOnly, let shapeCurve { layer.add(shapeCurve.animation(keyPath: "cornerRadius", from: (layer.presentation() ?? layer).cornerRadius), forKey: "cornerRadius") }
            layer.cornerRadius = l.cornerRadius
        }
        if layer.masksToBounds != (l.cornerRadius > 0) { layer.masksToBounds = l.cornerRadius > 0 }
        l.backgroundColor = nil
        guard layer.applied != gradient || layer.appliedTheme != themeGeneration else { return }
        layer.applied = gradient
        layer.appliedTheme = themeGeneration
        let colors: [CGColor]
        if let cached = gradientColors, cached.items == items {
            colors = cached.colors
        } else {
            colors = items.map { theme.color(ColorRef($0), default: "clear") }
            gradientColors = (items, colors)
        }
        layer.colors = colors.count == 1 ? [colors[0], colors[0]] : colors
        let plan = LoomGradientPlan(g, colorCount: items.count)
        layer.locations = plan.locations?.map { NSNumber(value: $0) }
        switch plan.kind {
        case .radial:
            layer.type = .radial
        case .conic:
            if #available(macOS 10.14, *) { layer.type = .conic }
        case .axial:
            layer.type = .axial
        }
        layer.startPoint = plan.startPoint
        layer.endPoint = plan.endPoint
    }

    private func applyPath(_ l: LoomLayer, _ s: ElementStyle, _ existing: LoomPathLayer?, animated curve: LoomCurve?) {
        guard !s.pathData.isEmpty, let path = LoomPathData.path(s.pathData) else {
            existing?.removeFromSuperlayer()
            return
        }
        let layer = existing ?? LoomPathLayer()
        if existing == nil {
            l.paintHost.insertSublayer(layer, at: 0)
            l.hasEffectSublayers = true
        }
        var t = LoomEffects.pathTransform(path, in: l.bounds, style: s)
        layer.frame = l.bounds
        let newPath = path.copy(using: &t)
        let strokeStart = LoomSurfaceValues.number(s.stroke, "start", default: 0)
        let strokeEnd = LoomSurfaceValues.number(s.stroke, "end", "value", default: s.stroke.asDouble.map { CGFloat($0) } ?? 1)
        if let curve = curve, existing != nil {
            let p = layer.presentation() ?? layer
            if let old = p.path, let new = newPath, old != new, LoomSurfaceValues.elementCount(old) == LoomSurfaceValues.elementCount(new) {
                layer.add(curve.animation(keyPath: "path", from: old), forKey: "path")
            }
            if p.strokeStart != strokeStart { layer.add(curve.animation(keyPath: "strokeStart", from: p.strokeStart), forKey: "strokeStart") }
            if p.strokeEnd != strokeEnd { layer.add(curve.animation(keyPath: "strokeEnd", from: p.strokeEnd), forKey: "strokeEnd") }
            if layer.lineWidth != s.borderWidth, l.shader == nil { layer.add(curve.animation(keyPath: "lineWidth", from: p.lineWidth), forKey: "lineWidth") }
        }
        layer.path = newPath
        let clampedStroke = LoomEffectGeometry.clampedStrokeRange(start: strokeStart, end: strokeEnd)
        layer.strokeStart = clampedStroke.start
        layer.strokeEnd = clampedStroke.end
        let fill = theme.colorOrNil(s.background ?? s.foreground), stroke = s.borderWidth > 0 ? theme.color(s.borderColor, default: "separator") : nil
        if existing != nil {
            animateTint(layer, "fillColor", from: \.fillColor, to: fill, of: l)
            animateTint(layer, "strokeColor", from: \.strokeColor, to: stroke, of: l)
        }
        layer.fillColor = fill
        layer.strokeColor = stroke
        layer.lineWidth = s.borderWidth
        if let d = LoomSurfaceValues.dashPattern(s.dash) {
            layer.lineDashPattern = d
            layer.lineDashPhase = LoomSurfaceValues.number(s.dash, "phase", default: 0)
        } else {
            layer.lineDashPattern = nil
        }
        layer.lineCap = LoomSurfaceValues.lineCap(s.lineCap)
        layer.lineJoin = LoomSurfaceValues.lineJoin(s.lineJoin)
        layer.fillRule = s.fillRule == "evenOdd" ? .evenOdd : .nonZero
        l.backgroundColor = nil
        l.borderWidth = 0
        l.cornerRadius = 0
    }

    static func maskImage(_ mask: Value, _ theme: LoomTheme) -> CGImage? {
        guard case let .record(r) = mask, let name = r["image"]?.text else { return nil }
        return theme.images?(name)
    }

    private func applyMask(_ l: LoomLayer, _ s: ElementStyle) {
        let bounds = l is TextLayer ? l.bounds.insetBy(dx: -TextLayer.outset.width, dy: -TextLayer.outset.height) : l.bounds
        if s.preventsCapture {
            if let capture = l.mask as? LoomCaptureMask {
                let placed = LoomEffectGeometry.captureMaskBounds(bounds: bounds, presentedBounds: l.animating ? l.presentation()?.bounds : nil, animating: l.animating)
                if capture.frame != placed.frame { capture.frame = placed.frame }
                applyMask(capture, bounds: placed.local, shimmerBounds: placed.local, s)
                return
            }
            let direct = l.slicedImageMask
            if let direct, direct.frame != l.bounds { direct.frame = l.bounds }
            if let pending = LoomCaptureMask.request(on: l) {
                pending.element = s.element
                return
            }
            if let mask = captureMasks.popLast() {
                l.mask = mask
                applyMask(l, s)
                return
            }
            if LoomCaptureMask.isAvailable {
                let request = LoomCaptureMask.Request(element: s.element)
                LoomCaptureMask.setRequest(request, on: l)
                if l.presentation() == nil {
                    let placeholder = LoomCaptureMask.Placeholder()
                    placeholder.frame = bounds
                    l.mask = placeholder
                }
                LoomCaptureMask.make { [weak self, weak l, weak request] mask in
                    guard let self, let l, let request, LoomCaptureMask.request(on: l) === request, let e = request.element else { return }
                    LoomCaptureMask.setRequest(nil, on: l)
                    l.mask = mask
                    self.applyMask(l, e.style)
                    self.applyBox(l, e, LoomEffectSublayers(l), e.style)
                    if let host = l.surface?.maskHost { LoomCaptureMask.install(host, on: l) }
                }
                return
            }
        }
        LoomCaptureMask.setRequest(nil, on: l)
        if l.mask is LoomCaptureMask || l.mask is LoomCaptureMask.Placeholder { recycleCaptureMask(l) }
        if s.mask == .null {
            if l.modelHasMask, !(l.mask is LoomRevealMask), !(l.mask is LoomPathLayer && clipsCorners(s)) { l.mask = nil }
            return
        }
        applyMask(l, bounds: l.bounds, shimmerBounds: bounds, s)
    }

    private func applyMask(_ l: CALayer, bounds: CGRect, shimmerBounds: CGRect, _ s: ElementStyle) {
        let mask = s.mask
        var resolvedImage: CGImage?
        let style = LoomMaskStyle.resolve(mask, width: bounds.width) { name in
            resolvedImage = theme.images?(name)
            return resolvedImage != nil
        }
        switch style {
        case .none:
            if l.mask != nil { l.mask = nil }
            return
        case .passthrough:
            if l.mask is LoomSlicedImageMask { l.mask = nil }
            return
        case let .pending(sweep):
            let m = (l.mask as? LoomPendingMask) ?? LoomPendingMask()
            if l.mask !== m { l.mask = m }
            m.update(bounds, sweep: sweep)
            return
        case .shimmer:
            let m = (l.mask as? LoomShimmerMask) ?? LoomShimmerMask()
            if m.frame != shimmerBounds { m.frame = shimmerBounds }
            if l.mask !== m { l.mask = m }
            m.startIfNeeded()
            return
        case let .path(data, outlineSpec, width, cap, join, evenOdd):
            let m = (l.mask as? LoomPathMask) ?? LoomPathMask()
            if l.mask !== m, let owner = l as? LoomLayer, let k = owner.keyframes, k.lists["path"] != nil || k.values.keys.contains(where: LoomKeyframes.shapeTracks.contains) { owner.keyframes = nil }
            if m.frame != bounds { m.frame = bounds }
            if m.contentsScale != l.contentsScale { m.contentsScale = l.contentsScale }
            let outline = outlineSpec.map { LoomEffects.outline($0) }
            if m.data != data || m.outline != outline {
                m.data = data
                m.outline = outline
                m.path = LoomPathData.path(data).map { outline?.path(around: $0) ?? $0 }
            }
            m.fillColor = width > 0 ? nil : LoomTheme.rgb(0)
            m.strokeColor = width > 0 ? LoomTheme.rgb(0) : nil
            m.lineWidth = width
            m.lineCap = cap.layerCap
            m.lineJoin = join.layerJoin
            m.fillRule = evenOdd ? .evenOdd : .nonZero
            if l.mask !== m { l.mask = m }
            return
        case .image:
            guard let image = resolvedImage else {
                if l.mask != nil { l.mask = nil }
                return
            }
            if LoomSurfaceValues.field(s.backdrop, "material") != nil, !LoomMaterialEdge.masksLayer(s.backdrop) {
                if l.mask != nil { l.mask = nil }
                return
            }
            if case let .record(record) = mask, let sliced = LoomSlicedMaskGeometry(record, width: image.width, height: image.height) {
                let m = (l.mask as? LoomSlicedImageMask) ?? slicedMasks.popLast() ?? LoomSlicedImageMask()
                if m.anchorPoint != .zero { m.anchorPoint = .zero }
                if m.frame != bounds { m.frame = bounds }
                if m.contentsScale != sliced.scale { m.contentsScale = sliced.scale }
                if m.contentsGravity != .resize { m.contentsGravity = .resize }
                if m.contentsCenter != sliced.center { m.contentsCenter = sliced.center }
                if (m.contents as AnyObject?) !== image { m.contents = image }
                if l.mask !== m { l.mask = m }
                if let owner = l as? LoomLayer {
                    m.setOwnerFlip(record["flipOwner"] == .bool(true), on: owner)
                }
                return
            }
            let m = (l.mask as? LoomLayer) ?? LoomLayer()
            m.frame = bounds
            m.contents = image
            m.contentsGravity = .resizeAspect
            l.mask = m
            return
        case .circle, .capsule:
            let m = (l.mask as? LoomPathLayer) ?? LoomPathLayer()
            m.frame = bounds
            let outline = LoomShapeMaskGeometry(circle: style == .circle, in: bounds.size)
            let path = CGPath(roundedRect: outline.frame, cornerWidth: outline.radius, cornerHeight: outline.radius, transform: nil)
            if l is LoomCaptureMask { m.path = path } else { setPath(m, path) }
            m.fillColor = LoomTheme.rgb(0)
            l.mask = m
        }
    }

    func recycleCaptureMask(_ l: CALayer) {
        if let mask = l.mask as? LoomCaptureMask, captureMasks.count < 32 {
            let nested = mask.mask as? LoomSlicedImageMask
            mask.mask = nil
            if let nested { spareSlicedMask(nested) }
            captureMasks.append(mask)
        }
        l.mask = nil
    }

    func spareSlicedMask(_ mask: LoomSlicedImageMask) {
        guard mask.superlayer == nil, slicedMasks.count < 64, !slicedMasks.contains(where: { $0 === mask }) else { return }
        slicedMasks.append(mask)
    }

    func resetEffects(_ l: LoomLayer) {
        LoomCaptureMask.setRequest(nil, on: l)
        LoomCardFlip.finish(on: l)
        if !cubes.isEmpty, cubes[ObjectIdentifier(l)] != nil { endCube(l) }
        if !l.isDoubleSided { l.isDoubleSided = true }
        if l.modelHasMask { recycleCaptureMask(l) }
        l.endShading()
        if l.hasEffectSublayers || !(l is TextLayer || l is FlatLayer || l is ImageLayer) {
            for layer in l.sublayers ?? [] where layer is LoomGradientLayer || layer is LoomWallpaperLayer || layer is LoomShimmerLayer || layer is LoomShimmerBandLayer || layer is LoomShimmerOutsideLayer || layer is LoomPathLayer || layer is LoomBoxFillLayer || layer is LoomBorderLayer || layer is LoomVectorLayer {
                layer.removeFromSuperlayer()
            }
        }
        l.shapedCorners = false
        l.setMaskedCorners(LoomCornerRadii.all)
        l.setCornerCurve(continuous: false)
        if l.filters != nil { l.filters = nil }
        l.hasFilters = false
        resetSurface(l)
    }
}

extension LoomGradientLayer: LoomGradientSpaceLayer {
    func gradientExtent(in root: CALayer) -> (top: CGFloat, height: CGFloat)? {
        guard superlayer != nil else { return nil }
        return (convert(bounds, to: root).minY, bounds.height)
    }

    func showGradientColors(_ colors: [CGColor]?) {
        if colors != nil || self.colors != nil { self.colors = colors }
    }
}

extension Renderer {
    func applySpaceGradient(_ l: LoomLayer, _ gradient: Value, _ fx: inout LoomEffectSublayers, name: String, samples: Int, sampleAt: CGFloat?) {
        let layer = fx.gradient ?? LoomGradientLayer()
        if fx.gradient == nil {
            l.paintHost.insertSublayer(layer, at: 0)
            l.hasEffectSublayers = true
            fx.gradient = layer
            if l.paintHost === l { fx.boxGradient = layer }
        }
        if layer.frame != l.bounds { layer.frame = l.bounds }
        if layer.cornerRadius != l.cornerRadius { layer.cornerRadius = l.cornerRadius }
        if layer.masksToBounds != (l.cornerRadius > 0) { layer.masksToBounds = l.cornerRadius > 0 }
        l.backgroundColor = nil
        if layer.applied != gradient {
            layer.applied = gradient
            layer.appliedTheme = -1
            layer.type = .axial
            layer.locations = nil
            layer.startPoint = CGPoint(x: 0.5, y: 0)
            layer.endPoint = CGPoint(x: 0.5, y: 1)
        }
        gradientSpaces.bind(layer, space: name, samples: samples, sampleAt: sampleAt)
        gradientSpaces.resample(layer, in: root)
    }
}

extension LoomView {
    public func setGradientSpace(_ name: String, offset: CGFloat, color: @escaping (CGFloat) -> CGColor) {
        renderer.gradientSpaces.set(name, offset: offset, color: color)
        resampleGradientSpace(name)
    }

    public func setGradientSpaceOffset(_ name: String, _ offset: CGFloat) {
        guard renderer.gradientSpaces.move(name, offset: offset) else { return }
        resampleGradientSpace(name)
    }

    public func removeGradientSpace(_ name: String) {
        guard renderer.gradientSpaces.remove(name) else { return }
        resampleGradientSpace(name)
    }

    private func resampleGradientSpace(_ name: String) {
        guard renderer.gradientSpaces.hasBindings else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.gradientSpaces.resample(in: renderer.root, only: name)
        CATransaction.commit()
    }
}
