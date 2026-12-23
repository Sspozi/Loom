#if (DEBUG || LOOM_BENCH) && os(macOS)
import Foundation
import LoomCoreAnimation

struct GPUIMirrorNode {
    let state: GPUILayerState
    var space: GPUIMirrorSpace
    var layer: CALayer { state.layer }
    var shown: CALayer { state.shown }
    var kind: GPUIMirrorKind { state.kind }
    var bounds: CGRect { state.geometry.bounds }
    var rect: CGRect { space.rect(bounds) }
    var radii: GPUIRadii {
        if kind == .material, case let .glass(_, cornerRadius)? = LoomNativeMaterial(layer) {
            return space.radii(cornerRadius, corners: .init(rawValue: 15), size: bounds.size)
        }
        return space.radii(state.cornerRadius, corners: state.maskedCorners, size: bounds.size,
                           continuousExpansion: state.isContinuous ? CALayer.loomContinuousCornerExpansion : nil)
    }
}

extension GPUIMirrorSpace {
    func radii(_ radius: CGFloat, corners: CACornerMask, size: CGSize, continuousExpansion: CGFloat? = nil) -> GPUIRadii {
        GPUIRadii(radius: radius, size: size, scale: scale, flipped: flipped,
                  minY: (corners.contains(.layerMinXMinYCorner), corners.contains(.layerMaxXMinYCorner)),
                  maxY: (corners.contains(.layerMinXMaxYCorner), corners.contains(.layerMaxXMaxYCorner)),
                  continuousExpansion: continuousExpansion)
    }
}

func gpuiRoundedPath(_ path: CGPath) -> (CGRect, CGFloat)? {
    let rect = path.boundingBoxOfPath
    guard !rect.isEmpty else { return nil }
    if path == CGPath(rect: rect, transform: nil) { return (rect, 0) }
    let radius = GPUIRoundedOutline.radius(in: rect, end: path.currentPoint, corner: GPUIMirrorResources.commands(path).first { $0.verb == .cubic }?.third)
    guard let radius, path == CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil) else { return nil }
    return (rect, radius)
}

private func material(_ layer: CALayer) -> (base: CGColor, tint: CGColor?, flat: CGColor) {
    var node = layer.superlayer
    var backdrop = GPUIMaterialBackdrop<CGColor>()
    while let ancestor = node {
        let theme = ((ancestor.delegate as AnyObject?) as? LoomView)?.theme ?? (ancestor as? LoomLayerHostRootLayer)?.host?.renderer.theme
        if backdrop.isSettled(theme: theme?.colors["background"], opaque: ancestor.backgroundColor.flatMap { $0.alpha == 1 ? $0 : nil }) { break }
        node = ancestor.superlayer
    }
    let base = backdrop.color ?? LoomNativeMaterial(layer)?.windowBackground
    return tinted(layer, over: base ?? LoomNativeMaterial.windowBackground)
}

private func tinted(_ layer: CALayer, over base: CGColor) -> (base: CGColor, tint: CGColor?, flat: CGColor) {
    var tint = layer.backgroundColor
    let surface = (layer.superlayer as? LoomLayer)?.surface
    if let slot = surface?.hostedGlass, slot.layer === layer, let spec = slot.spec {
        tint = spec.customTint ? spec.tint?.copy(alpha: spec.tintAlpha) : spec.tint
    }
    if let glass = surface?.glass, glass.root === layer,
       let rgba = glass.key?.tint, rgba.count == 4 {
        tint = CGColor(colorSpace: LoomRasterSpace.sRGB, components: rgba)
    }
    guard let tint, tint.alpha > 0, let fg = tint.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components,
          let bg = base.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components,
          let mixed = GPUIMaterialBackdrop<CGColor>.mix(fg, over: bg) else {
        let flat = base.copy(alpha: 1) ?? base
        return (flat, nil, flat)
    }
    return (base, tint, CGColor(colorSpace: LoomRasterSpace.sRGB, components: mixed) ?? base)
}

private extension GPUIGlassLook {
    init(_ look: GPUIMaterialLook) {
        switch look {
        case .lightGlass: self = .lightGlass
        case .darkGlass: self = .darkGlass
        case .lightVisual: self = .lightVisual
        case .darkVisual: self = .darkVisual
        }
    }
}

private func look(_ layer: CALayer, base: CGColor) -> (GPUIGlassLook, isLinear: Bool)? {
    if let filters = LoomBackdropFilters(layer) {
        var look = GPUIGlassLook()
        look.blur = filters.blur ?? look.blur
        look.chroma = filters.chroma ?? look.chroma
        look.level = filters.level ?? look.level
        return (look, true)
    }
    if let material = LoomNativeMaterial(layer) {
        guard material.isWithinWindow else { return nil }
        return (GPUIGlassLook(GPUIMaterialLook(dark: material.isDark, blursOnly: !material.isGlass, hasSystemGlass: material.isGlass)), false)
    }
    var dark = Renderer.lightness(base) < 0.5, blursOnly = false, hasSystemGlass = false
    let surface = (layer.superlayer as? LoomLayer)?.surface
    if let glass = surface?.glass, glass.root === layer {
        dark = glass.key?.dark ?? dark
    } else if let slot = surface?.hostedGlass, slot.layer === layer, let spec = slot.spec {
        if let appearance = spec.appearance { dark = appearance == "dark" }
        blursOnly = spec.forceBlur
    }
    if #available(macOS 26.0, *) { hasSystemGlass = true }
    return (GPUIGlassLook(GPUIMaterialLook(dark: dark, blursOnly: blursOnly, hasSystemGlass: hasSystemGlass)), false)
}

private func eased(_ value: Double, by function: CAMediaTimingFunction?) -> Double {
    guard let function else { return value }
    var a: [Float] = [0, 0], b: [Float] = [0, 0]
    function.getControlPoint(at: 1, values: &a)
    function.getControlPoint(at: 2, values: &b)
    return GPUIReplicaTiming.eased(value, (a[0], a[1]), (b[0], b[1]))
}

private func replicaValue(_ animation: CAPropertyAnimation, at time: Double) -> Any? {
    let timing = GPUIReplicaTiming(begin: animation.beginTime, duration: animation.duration, speed: Double(animation.speed), offset: animation.timeOffset,
                                   autoreverses: animation.autoreverses, repeatDuration: animation.repeatDuration, repeatCount: Double(animation.repeatCount),
                                   fillsBackwards: animation.fillMode == .backwards || animation.fillMode == .both,
                                   fillsForwards: animation.fillMode == .forwards || animation.fillMode == .both)
    guard let t = timing.position(at: time) else { return nil }
    var fraction = eased(t / timing.duration, by: animation.timingFunction)
    let a: Any?, b: Any?
    if let basic = animation as? CABasicAnimation {
        a = basic.fromValue
        b = basic.toValue
        if let spring = basic as? CASpringAnimation { fraction = LoomResidualCurve.spring(spring, t) }
    } else if let frames = animation as? CAKeyframeAnimation, let values = frames.values, !values.isEmpty {
        let times = frames.keyTimes
        let frame = GPUIReplicaFrame(at: fraction, count: values.count, discrete: frames.calculationMode == .discrete) { index in
            times.flatMap { $0.indices.contains(index) ? $0[index].doubleValue : nil }
        }
        switch frame {
        case let .still(index): return values[index]
        case let .moving(index, share):
            a = values[index]
            b = values[index + 1]
            fraction = share
            if let curves = frames.timingFunctions, curves.indices.contains(index) { fraction = eased(share, by: curves[index]) }
        }
    } else { return nil }
    guard let start = a as? NSNumber, let end = b as? NSNumber else { return nil }
    return NSNumber(value: GPUIReplicaTiming.between(start.doubleValue, end.doubleValue, fraction))
}

private func replicaSample(_ layer: CALayer, time: Double, delay: Double) -> CALayer? {
    guard let keys = layer.animationKeys(), !keys.isEmpty else { return nil }
    if delay == 0, !keys.contains(where: { key in
        guard let animation = layer.animation(forKey: key) as? CAPropertyAnimation, animation.beginTime != 0 else { return false }
        return animation.keyPath.flatMap(GPUIReplicaProperty.init)?.redrawsShape == true
    }) { return nil }
    let base = layer.presentation() ?? layer
    let sample: CALayer
    if let shape = base as? CAShapeLayer {
        let copy = CAShapeLayer()
        copy.path = shape.path
        copy.fillColor = shape.fillColor
        copy.fillRule = shape.fillRule
        copy.strokeColor = shape.strokeColor
        copy.lineWidth = shape.lineWidth
        copy.lineCap = shape.lineCap
        copy.lineJoin = shape.lineJoin
        copy.miterLimit = shape.miterLimit
        copy.lineDashPattern = shape.lineDashPattern
        copy.lineDashPhase = shape.lineDashPhase
        copy.strokeStart = shape.strokeStart
        copy.strokeEnd = shape.strokeEnd
        sample = copy
    } else if let gradient = base as? CAGradientLayer {
        let copy = CAGradientLayer()
        copy.colors = gradient.colors
        copy.locations = gradient.locations
        copy.type = gradient.type
        copy.startPoint = gradient.startPoint
        copy.endPoint = gradient.endPoint
        sample = copy
    } else if base is CAReplicatorLayer { return nil }
    else { sample = CALayer() }
    sample.anchorPoint = base.anchorPoint
    sample.zPosition = base.zPosition
    sample.transform = base.transform
    sample.sublayerTransform = base.sublayerTransform
    sample.opacity = base.opacity
    sample.backgroundColor = base.backgroundColor
    sample.borderColor = base.borderColor
    sample.borderWidth = base.borderWidth
    sample.cornerRadius = base.cornerRadius
    sample.maskedCorners = base.maskedCorners
    sample.loomCopyCornerCurve(from: base)
    sample.masksToBounds = base.masksToBounds
    sample.shadowColor = base.shadowColor
    sample.shadowOpacity = base.shadowOpacity
    sample.shadowRadius = base.shadowRadius
    sample.shadowOffset = base.shadowOffset
    sample.shadowPath = base.shadowPath
    sample.isGeometryFlipped = base.isGeometryFlipped
    sample.contents = base.contents
    sample.contentsScale = base.contentsScale
    sample.contentsGravity = base.contentsGravity
    sample.contentsRect = base.contentsRect
    sample.contentsCenter = base.contentsCenter
    let geometry = LoomLayerPresentation.geometry(of: layer, at: time - delay)
    sample.position = geometry.position
    sample.bounds = geometry.bounds
    let local = layer.convertTime(time, from: nil) - delay * Double(layer.speed)
    for key in keys {
        guard let animation = layer.animation(forKey: key) as? CAPropertyAnimation, let path = animation.keyPath,
              let value = replicaValue(animation, at: local) else { continue }
        let property = GPUIReplicaProperty(rawValue: path)
        if property == .transform, let transform = value as? NSValue { sample.transform = transform.caTransform3DValue }
        guard let number = value as? NSNumber else { continue }
        switch property {
        case .opacity: sample.opacity = number.floatValue
        case .strokeStart: (sample as? CAShapeLayer)?.strokeStart = CGFloat(number.doubleValue)
        case .strokeEnd: (sample as? CAShapeLayer)?.strokeEnd = CGFloat(number.doubleValue)
        case .lineWidth: (sample as? CAShapeLayer)?.lineWidth = CGFloat(number.doubleValue)
        case .lineDashPhase: (sample as? CAShapeLayer)?.lineDashPhase = CGFloat(number.doubleValue)
        case .rotation, .rotationZ, .scale: sample.setValue(number, forKeyPath: path)
        case .transform, nil: break
        }
    }
    return sample
}

@objc(LoomGPUIMirrorShapes)
final class GPUIMirrorShapes: NSObject, GPUIMirrorHook {
    func shown(_ layer: CALayer, delay: Double, in mirror: GPUIMirror) -> CALayer? {
        guard delay != 0 || layer is CAShapeLayer else { return nil }
        return replicaSample(layer, time: mirror.time, delay: delay)
    }

    func clip(_ mask: GPUILayerState, of owner: GPUIMirrorNode, in mirror: GPUIMirror) -> (rect: CGRect, radii: GPUIRadii)? {
        guard mask.kind == .shape, mirror.isLeaf(mask), let shown = mask.shown as? CAShapeLayer, let path = shown.path,
              case let rule = GPUIShapeClip(hasContents: mask.contents != nil, opacity: mask.opacity, shadowOpacity: mask.shadowOpacity, borderWidth: mask.borderWidth,
                                            background: mask.background, lineWidth: shown.lineWidth, masksToBounds: mask.masksToBounds,
                                            cornerRadius: mask.cornerRadius, bounds: mask.geometry.bounds),
              rule.paintsOnlyFill(fill: mirror.color(shown.fillColor), stroke: mirror.color(shown.strokeColor)),
              let (rect, radius) = gpuiRoundedPath(path), rule.keepsWhole(rect) else { return nil }
        let space = owner.space.child(mask.geometry, of: owner.state.geometry).space
        guard GPUIMirrorSpace.isAligned(space.upright), GPUIShapeClip.keepsRound(horizontal: space.upright.a, vertical: space.upright.d) else { return nil }
        let r = Float(radius * space.scale)
        return (space.rect(rect), GPUIRadii(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r))
    }

    func paint(_ node: GPUIMirrorNode, in mirror: GPUIMirror) -> GPUIMirrorPainted {
        switch node.kind {
        case .shape:
            if let layer = node.shown as? CAShapeLayer { shape(layer, node: node, mirror: mirror) }
        case .gradient:
            if let layer = node.shown as? CAGradientLayer { gradient(layer, node: node, mirror: mirror) }
        case .replicator:
            guard let group = node.shown as? CAReplicatorLayer else { return .paint }
            var transform = CATransform3DIdentity
            let replicas = GPUIReplicas(count: group.instanceCount, color: group.instanceColor.map { mirror.color($0.copy(alpha: 1)) } ?? 0xFFFFFFFF,
                                        alpha: Float(group.instanceColor?.alpha ?? 1),
                                        colorOffsets: SIMD3(group.instanceRedOffset, group.instanceGreenOffset, group.instanceBlueOffset),
                                        alphaOffset: group.instanceAlphaOffset, delay: group.instanceDelay)
            for index in replicas.indices {
                let mark = mirror.items.count
                mirror.children(of: node, transform: transform, opacity: replicas.opacity(index), delay: replicas.delay(index))
                if let tint = replicas.tint(index) { mirror.recolor(from: mark) { GPUIReplicas.tinted($0, by: tint) } }
                transform = CATransform3DConcat(transform, group.instanceTransform)
            }
            return .subtree
        case .material:
            let slot = (node.layer.superlayer as? LoomLayer)?.surface?.hostedGlass
            let hosted = slot?.layer === node.layer
            let painted: GPUIMirrorPainted = hosted || node.layer is LoomGlassLayer ? .subtree : .paint
            guard node.rect.intersects(node.space.clip) else { return painted }
            let (base, tint, flat) = material(node.layer)
            var radii = node.radii
            if hosted, let radius = slot?.spec?.radius {
                radii = node.space.radii(radius, corners: node.state.maskedCorners, size: node.bounds.size)
            }
            if let (kept, isLinear) = look(node.layer, base: base) {
                var look = kept
                look.blur *= Float(node.space.scale)
                let shade = mirror.color(tint)
                look.lift(for: shade)
                mirror.emit(.backdrop(GPUIBackdrop(rect: node.rect, radii: radii, look: look, tint: shade, fallback: mirror.color(flat), isLinear: isLinear)))
            } else {
                mirror.emit(.quad(GPUIQuad(rect: node.rect, radii: radii, fill: mirror.color(flat))))
            }
            return painted
        case .emitter: return .subtree
        default: return .unsupported
        }
        return .paint
    }

    private func shape(_ layer: CAShapeLayer, node: GPUIMirrorNode, mirror: GPUIMirror) {
        guard let path = layer.path, !path.isEmpty else { return }
        let fill = mirror.color(layer.fillColor)
        let stroke = mirror.color(layer.strokeColor)
        let line = GPUIShapeStroke(color: stroke, width: layer.lineWidth, from: layer.strokeStart, to: layer.strokeEnd,
                                   miterLimit: layer.lineJoin == .miter ? layer.miterLimit : nil)
        guard fill != 0 || line.isShown else { return }
        let drawn = node.space.rect(path.boundingBox.insetBy(dx: -line.reach, dy: -line.reach))
        mirror.include(drawn)
        guard drawn.intersects(node.space.clip) else { return }
        let key = mirror.resources.path(path)
        func emit() {
            if fill != 0 {
                mirror.emit(.path(GPUIPath(resource: key, color: fill, evenOdd: layer.fillRule == .evenOdd)))
            }
            if line.isShown {
                let cap: GPUIPath.Cap = layer.lineCap == .round ? .round : layer.lineCap == .square ? .square : .butt
                let join: GPUIPath.Join = layer.lineJoin == .round ? .round : layer.lineJoin == .bevel ? .bevel : .miter
                mirror.emit(.path(GPUIPath(resource: key, paint: .stroke, color: stroke, width: Float(layer.lineWidth),
                                           cap: cap, join: join, miterLimit: Float(layer.miterLimit), trimStart: line.start,
                                           trimEnd: line.end, dashPhase: Float(layer.lineDashPhase),
                                           dashes: GPUIShapeStroke.dashes(layer.lineDashPattern?.map(\.floatValue) ?? []))))
            }
        }
        if node.space.local.isIdentity { emit() }
        else { mirror.withLocalSpace(node) { _ in emit() } }
    }

    private func gradient(_ layer: CAGradientLayer, node: GPUIMirrorNode, mirror: GPUIMirror) {
        guard let colors = layer.colors as? [CGColor], GPUIGradientStops.canPaint(colors.count), !node.rect.isEmpty, node.rect.intersects(node.space.clip) else { return }
        var kind = GPUIGradient.Kind.linear
        if layer.type == .radial { kind = .radial }
        if #available(macOS 10.14, *), layer.type == .conic { kind = .sweep }
        let flipped = node.space.flipped
        let locations = layer.locations ?? []
        let stops = GPUIGradientStops.make(colors.count, locations: locations.count, turnsBack: kind == .sweep && !flipped, location: { locations[$0].floatValue }) {
            GPUIGradientStops.color(mirror.color(colors[$0]), alpha: colors[$0].alpha, opaque: mirror.color(colors[$0].copy(alpha: 1)))
        }
        mirror.emit(.gradient(GPUIGradient(kind: kind, rect: node.rect, radii: node.radii,
                                            start: GPUIGradientStops.point(layer.startPoint, flipped: flipped),
                                            end: GPUIGradientStops.point(layer.endPoint, flipped: flipped), stops: stops)))
    }
}
#endif
