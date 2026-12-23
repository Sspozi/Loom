import AppKit
import LoomCore

final class LoomGlassLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomGlassOutlineMask: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

enum LoomGlassTemplates {
    static let side: CGFloat = LoomGlassTemplatePlan.side
    static var cache: [LoomGlassKey: Data] = [:]

    static var available: Bool = {
        #if arch(x86_64)
        return false
        #else
        return NSClassFromString("NSGlassEffectView") != nil
        #endif
    }()

    static func data(_ key: LoomGlassKey) -> Data? {
        if let d = cache[key] { return d }
        guard available, let cls = NSClassFromString("NSGlassEffectView") as? NSView.Type else { return nil }
        let rect = NSRect(x: 0, y: 0, width: side, height: side)
        let origin = (NSApp?.keyWindow?.screen ?? NSScreen.main)?.frame.origin ?? .zero
        let window = NSWindow(contentRect: rect.offsetBy(dx: origin.x, dy: origin.y), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        let glass = cls.init(frame: rect)
        glass.setValue(side / 2, forKey: "cornerRadius")
        if #available(macOS 10.14, *) {
            glass.appearance = NSAppearance(named: key.dark ? .darkAqua : .aqua)
        }
        let adaptive = Selector(("set_adaptiveAppearance:"))
        if glass.responds(to: adaptive) {
            glass.setValue(LoomGlassTemplatePlan.adaptiveAppearanceValue(dark: key.dark), forKey: "_adaptiveAppearance")
        }
        if key.tint.count == 4 {
            glass.setValue(NSColor(srgbRed: key.tint[0], green: key.tint[1], blue: key.tint[2], alpha: key.tint[3]), forKey: "tintColor")
        }
        window.contentView = glass
        glass.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        defer { window.contentView = nil }
        guard let layer = glass.layer, let sdf = find(layer), let parts = sdf.sublayers, !parts.isEmpty else { return nil }
        strip(sdf)
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: Array(sdf.sublayers ?? []), requiringSecureCoding: false) else { return nil }
        if LoomGlassTemplatePlan.shouldEvictCache(count: cache.count) { cache.removeAll() }
        cache[key] = data
        return data
    }

    private static func find(_ l: CALayer) -> CALayer? {
        let name = NSStringFromClass(type(of: l))
        if LoomGlassTemplatePlan.isCustomSDFLayer(className: name) { return l }
        for s in l.sublayers ?? [] { if let f = find(s) { return f } }
        return nil
    }

    private static func strip(_ l: CALayer) {
        for s in l.sublayers ?? [] {
            if LoomGlassTemplatePlan.isPortalLayer(className: NSStringFromClass(type(of: s))) { s.removeFromSuperlayer() } else { strip(s) }
        }
    }

    static func clone(_ key: LoomGlassKey) -> [CALayer]? {
        guard let d = data(key) else { return nil }
        let u = try? NSKeyedUnarchiver(forReadingFrom: d)
        u?.requiresSecureCoding = false
        return u?.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? [CALayer]
    }
}

final class LoomGlass {
    let root = LoomGlassLayer()
    private(set) var key: LoomGlassKey?
    private var sized: [CALayer] = []
    private var rounded: [CALayer] = []
    private var backdrop: CALayer?
    private var size: CGSize = .zero
    private var radius: CGFloat = -1
    private var fallback = false
    private var fill: CAShapeLayer?

    init() {
        root.anchorPoint = .zero
        root.masksToBounds = false
        root.isGeometryFlipped = true
    }

    func configure(key: LoomGlassKey, tint: CGColor, border: CGColor) {
        guard key != self.key else { return }
        self.key = key
        root.sublayers = nil
        fill = nil
        sized = []
        rounded = []
        backdrop = nil
        size = .zero
        radius = -1
        if !key.shaped, let parts = LoomGlassTemplates.clone(key) {
            fallback = false
            root.backgroundColor = nil
            root.borderWidth = 0
            root.backgroundFilters = nil
            func walk(_ l: CALayer) {
                l.delegate = LoomActionlessDelegate.shared
                if LoomGlassTemplatePlan.matchesTemplateSize(l.frame) { sized.append(l) }
                if LoomGlassTemplatePlan.matchesTemplateCornerRadius(l.cornerRadius) { rounded.append(l) }
                if (l.filters as? [NSObject])?.contains(where: { ($0.value(forKey: "name") as? String) == LoomGlassTemplatePlan.backdropFilterName }) == true { backdrop = l }
                for s in l.sublayers ?? [] { walk(s) }
            }
            for p in parts {
                walk(p)
                if !sized.contains(where: { $0 === p }) { sized.append(p) }
                root.addSublayer(p)
            }
        } else {
            fallback = true
            root.backgroundColor = tint
            root.borderColor = border
            root.borderWidth = 0.5
            if let f = LoomAlphaFilter.blur(20) { root.backgroundFilters = [f] }
            root.masksToBounds = true
        }
    }

    static func metrics(_ size: CGSize) -> (bleed: CGFloat, refraction: CGFloat, refractionHeight: CGFloat) {
        LoomGlassMetrics.metrics(size)
    }

    func layout(size: CGSize, radius: CGFloat, curve: LoomCurve?) {
        let r = max(0, min(radius, min(size.width, size.height) / 2))
        guard size != self.size || r != self.radius else { return }
        let fromSize = self.size, fromRadius = self.radius
        let animate = curve != nil && fromSize != .zero
        self.size = size
        self.radius = r
        let rect = CGRect(origin: .zero, size: size)
        root.frame = rect
        if fallback {
            if animate, let c = curve {
                root.add(c.animation(keyPath: "cornerRadius", from: fromRadius), forKey: "cornerRadius")
            }
            root.cornerRadius = r
            return
        }
        for l in sized {
            if animate, let c = curve {
                let from = l.presentation() ?? l
                l.add(c.animation(keyPath: "bounds", from: NSValue(rect: from.bounds)), forKey: "bounds")
                l.add(c.animation(keyPath: "position", from: NSValue(point: from.position)), forKey: "position")
            }
            l.frame = rect
        }
        for l in rounded {
            if animate, let c = curve {
                l.add(c.animation(keyPath: "cornerRadius", from: (l.presentation() ?? l).cornerRadius), forKey: "cornerRadius")
            }
            l.cornerRadius = r
        }
        if let b = backdrop {
            let m = LoomGlass.metrics(size)
            let values: [(String, CGFloat)] = [("inputBleedAmount", m.bleed), ("inputBleedHeight", m.bleed), ("inputInnerRefractionAmount", m.refraction), ("inputInnerRefractionHeight", m.refractionHeight)]
            let old = animate ? LoomGlass.metrics(fromSize) : m
            let oldValues: [CGFloat] = [old.bleed, old.bleed, old.refraction, old.refractionHeight]
            for (i, (name, v)) in values.enumerated() {
                let path = "filters.glassBackground.\(name)"
                if animate, let c = curve, oldValues[i] != v {
                    b.add(c.animation(keyPath: path, from: oldValues[i]), forKey: path)
                }
                b.setValue(v, forKeyPath: path)
            }
        }
    }

    func outline(_ path: CGPath?, tint: CGColor?) {
        guard fallback else { return }
        guard let path, let tint else {
            if let fill {
                fill.removeFromSuperlayer()
                self.fill = nil
                root.backgroundColor = tint
                root.borderWidth = 0.5
                root.masksToBounds = true
            }
            return
        }
        let layer = fill ?? LoomGlassOutlineMask()
        if fill == nil {
            fill = layer
            root.insertSublayer(layer, at: 0)
        }
        root.backgroundColor = nil
        root.borderWidth = 0
        root.masksToBounds = false
        layer.frame = root.bounds
        layer.path = path
        layer.fillColor = tint
    }

    func reset() {
        root.removeFromSuperlayer()
        for l in sized { l.removeAllAnimations() }
        for l in rounded { l.removeAllAnimations() }
        backdrop?.removeAllAnimations()
        root.removeAllAnimations()
    }
}

final class LoomRootLayer: CALayer {
    var pinned = Set<ObjectIdentifier>()

    func isPinned(_ layer: CALayer) -> Bool {
        !pinned.isEmpty && pinned.contains(ObjectIdentifier(layer))
    }

    override var sublayers: [CALayer]? {
        get { super.sublayers }
        set { super.sublayers = pinned.isEmpty ? newValue : newValue?.filter { !isPinned($0) } }
    }

    override func addSublayer(_ layer: CALayer) {
        if isPinned(layer) { return }
        super.addSublayer(layer)
    }

    override func insertSublayer(_ layer: CALayer, at idx: UInt32) {
        if isPinned(layer) { return }
        super.insertSublayer(layer, at: idx)
    }

    override func insertSublayer(_ layer: CALayer, above sibling: CALayer?) {
        if isPinned(layer) { return }
        super.insertSublayer(layer, above: sibling)
    }

    override func insertSublayer(_ layer: CALayer, below sibling: CALayer?) {
        if isPinned(layer) { return }
        super.insertSublayer(layer, below: sibling)
    }

    override func replaceSublayer(_ old: CALayer, with new: CALayer) {
        if isPinned(new) {
            old.removeFromSuperlayer()
            return
        }
        super.replaceSublayer(old, with: new)
    }
}

final class LoomGlassHostLayer: CALayer {}

final class LoomGlassHostView: NSView {
    override var isFlipped: Bool { true }
    override func makeBackingLayer() -> CALayer { LoomGlassHostLayer() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func menu(for event: NSEvent) -> NSMenu? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { nil }
}

final class LoomHostedGlassSlot {
    private(set) var standaloneHost: LoomGlassHostView?
    private(set) weak var layer: CALayer?
    let glass: LoomHostedGlass
    let poolKey: String
    var spec: LoomGlassSpec?
    var backdrop = Value.null
    var cornerRadius: CGFloat = 0
    var size: CGSize = .zero
    var generation = -1
    weak var group: LoomGlassTier?
    weak var owner: CALayer?
    var placed: CGRect = .null
    var placedLayers: [CALayer] = []
    var pendingPlacement: (work: DispatchWorkItem, heldFrame: CGRect, pressAnchors: [ObjectIdentifier: CGPoint])?
    var refreshPlacement = false
    var pressTransform: CATransform3D?
    var placementPressScale: CGFloat = 1
    var placementPressAnchor: CGPoint = .zero
    var heldSize: CGSize?
    var settleGeneration = 0

    init(_ glass: LoomHostedGlass, poolKey: String) {
        self.glass = glass
        self.poolKey = poolKey
    }

    private(set) lazy var host = glass.providesHost ? glass.view : makeStandaloneHost()

    private func makeStandaloneHost() -> LoomGlassHostView {
        let wrapper = LoomGlassHostView(frame: .zero)
        standaloneHost = wrapper
        return wrapper
    }

    func mount(in renderer: Renderer, owner: LoomLayer) -> CALayer? {
        guard let view = renderer.hostView, let root = view.layer as? LoomRootLayer else { return nil }
        let surface = glass.view
        if layer == nil {
            if #available(macOS 14.0, *) { host.clipsToBounds = false }
            host.wantsLayer = true
            host.layer?.masksToBounds = false
            host.layerContentsRedrawPolicy = .never
            host.autoresizesSubviews = false
            layer = host.layer
        }
        guard let layer else { return nil }
        if let wrapper = standaloneHost, surface.superview !== wrapper { wrapper.addSubview(surface) }
        root.pinned.insert(ObjectIdentifier(layer))
        if host.superview !== view { view.addSubview(host) }
        if layer.superlayer !== owner || owner.sublayers?.first !== layer { owner.insertSublayer(layer, at: 0) }
        return layer
    }

    func resizeWrapper(_ size: CGSize) {
        standaloneHost?.frame = CGRect(origin: .zero, size: size)
    }

    func unmount(from root: LoomRootLayer?) {
        guard let layer else { return }
        root?.pinned.remove(ObjectIdentifier(layer))
        host.removeFromSuperview()
        layer.removeFromSuperlayer()
        if standaloneHost == nil {
            layer.mask = nil
            layer.cornerRadius = 0
            layer.masksToBounds = false
        }
        self.layer = nil
    }
}

extension Renderer {
    static func glassSpec(_ v: Value, _ e: Element, theme: LoomTheme) -> LoomGlassSpec {
        let spec = LoomGlassSpecPolicy(v, cornerRadius: e.style.cornerRadius,
                                       backgroundLightness: lightness(theme.color(.token("background"), default: "background")))
        var tint = spec.tint.map { glassTint($0, theme: theme) }
        if let alpha = spec.colorAlpha { tint = tint?.copy(alpha: alpha) ?? tint }
        return LoomGlassSpec(radius: spec.radius, tint: tint, tintAlpha: spec.tintAlpha, appearance: spec.appearance,
                             shadow: spec.shadow, border: spec.border, forceBlur: spec.forceBlur, customTint: spec.customTint)
    }

    static func glassTint(_ t: Value, theme: LoomTheme) -> CGColor {
        switch LoomGlassSpecPolicy.glassTint(t) {
        case let .srgb(r, g, b, a): return CGColor.loomSRGB(red: r, green: g, blue: b, alpha: a)
        case let .themed(ref, token): return theme.color(ref, default: token)
        }
    }

    static func lightness(_ c: CGColor) -> CGFloat {
        guard let rgb = c.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components, rgb.count >= 3 else { return 1 }
        return LoomGlassSpecPolicy.lightness(rgb)
    }

    static func glassTransition(_ curve: LoomCurve) -> LoomGlassTransition {
        switch curve.kind {
        case let .timing(name): return LoomGlassTransition(duration: curve.duration, timingFunction: curve.timingFunction(name))
        case let .bezier(a, b, c, d): return LoomGlassTransition(duration: curve.duration, timingFunction: CAMediaTimingFunction(controlPoints: Float(a), Float(b), Float(c), Float(d)))
        case .spring: return LoomGlassTransition(duration: curve.duration, timingFunction: CAMediaTimingFunction(name: .easeOut))
        }
    }

    func applyHostedGlass(_ l: LoomLayer, _ e: Element, _ v: Value, factory: LoomGlassFactory) {
        guard hostView?.layer is LoomRootLayer else { return }
        let size = l.bounds.size
        let cornerRadius = e.style.cornerRadius
        if let slot = l.surface?.hostedGlass,
           LoomHostedGlassPoolPolicy.canSkip(blends: slot.group?.owner?.blends == true, sameGeneration: slot.generation == themeGeneration,
                                             sameRadius: slot.cornerRadius == cornerRadius, sameBackdrop: slot.backdrop == v) {
            slot.size = size
            return
        }
        let spec = Renderer.glassSpec(v, e, theme: theme)
        let key = LoomHostedGlassPoolPolicy.poolKey(appearance: spec.appearance, forceBlur: spec.forceBlur)
        let surface = l.surfaceIfNeeded()
        let isNewMember = surface.hostedGlass == nil
        var replaced: LoomHostedGlassSlot?
        if let existing = surface.hostedGlass, existing.poolKey != key {
            if existing.group?.owner?.blends == true {
                replaced = existing
            } else {
                recycleHostedGlass(existing)
                surface.hostedGlass = nil
            }
        }
        let slot: LoomHostedGlassSlot
        if let existing = surface.hostedGlass, replaced == nil {
            slot = existing
        } else if LoomHostedGlassPoolPolicy.allowsReuse(LoomSurfaceValues.field(v, "reuse")),
                  var list = hostedGlassPool[key],
                  let match = LoomHostedGlassPoolPolicy.reuseIndex(in: list, matchesSpec: { $0.spec == spec }, matchesTint: { $0.spec?.tint == spec.tint }) {
            let reused = list.remove(at: match)
            hostedGlassPool[key] = list.isEmpty ? nil : list
            slot = reused
            surface.hostedGlass = slot
        } else {
            guard let made = factory(spec) else { return }
            slot = LoomHostedGlassSlot(made, poolKey: key)
            surface.hostedGlass = slot
        }
        slot.backdrop = v
        slot.cornerRadius = cornerRadius
        if isNewMember { observeBlendingGlassChange(e, structureChanged: true) }
        if LoomHostedGlassPoolPolicy.shouldQueue(newMember: isNewMember, motionPass: glassMotionPassStart != nil,
                                                 composing: composer != nil, inGroup: nearestBlendingGlassGroup(e) != nil) {
            slot.owner = l
            pendingBlendingGlass.append((l, slot, spec))
            return
        }
        placeHostedGlass(slot, on: l, element: e, spec: spec, replacing: replaced)
    }

    func placeHostedGlass(_ slot: LoomHostedGlassSlot, on l: LoomLayer, element e: Element, spec: LoomGlassSpec, replacing replaced: LoomHostedGlassSlot? = nil) {
        let size = l.bounds.size
        let v = slot.backdrop
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let old = replaced, let tier = old.group { replaceBlendingGlass(old, with: slot, in: tier) }
        let tier = slot.group?.owner?.blends == true ? slot.group : enclosingPooledGlassGroup(e, l, v).flatMap { joinGlassGroup(slot, $0, owner: l) }
        if let tier {
            slot.owner = l
            let blends = tier.owner?.blends == true
            if LoomHostedGlassPoolPolicy.needsUpdate(blends: blends, resized: slot.size != size, specChanged: slot.spec != spec,
                                                     generationChanged: slot.generation != themeGeneration) {
                let layout: LoomHostedGlassLayout = LoomHostedGlassPoolPolicy.groupLayout(blends: blends, deferred: .deferred, grouped: .grouped)
                slot.glass.update(spec, size: size, transition: nil, layout: layout)
                slot.spec = spec
                slot.generation = themeGeneration
                slot.refreshPlacement = blends
            }
            slot.size = size
            if !blends { placeGlassMember(slot, in: tier) }
            CATransaction.commit()
            return
        }
        if let g = slot.group { leaveGlassGroup(slot, from: g) }
        slot.owner = l
        guard let hl = slot.mount(in: self, owner: l) else {
            CATransaction.commit()
            return
        }
        let clip = LoomSurfaceValues.field(v, "clip")?.isTruthy == true
        if hl.masksToBounds != clip { hl.masksToBounds = clip }
        let radius = LoomHostedGlassPoolPolicy.clipRadius(spec.radius, size: size, clip: clip)
        if hl.cornerRadius != radius { hl.cornerRadius = radius }
        if clip, #available(macOS 10.15, *), hl.cornerCurve != .continuous { hl.cornerCurve = .continuous }
        let resized = slot.size != size
        if resized {
            slot.resizeWrapper(size)
        }
        if LoomHostedGlassPoolPolicy.needsUpdate(blends: false, resized: resized, specChanged: slot.spec != spec,
                                                 generationChanged: slot.generation != themeGeneration) {
            let morphs = resized && slot.size != .zero && l.animating
            if morphs, !e.style.pathData.isEmpty, let curve = l.curve {
                let held = LoomHostedGlassPoolPolicy.heldSize(current: slot.heldSize ?? slot.size, target: size)
                slot.glass.update(spec, size: held, transition: nil)
                slot.heldSize = held == size ? nil : held
                if held != size { settleHeldGlass(slot, owner: l, after: curve.delay + curve.duration) }
            } else {
                slot.glass.update(spec, size: size, transition: morphs ? l.curve.map(Renderer.glassTransition) : nil)
                slot.heldSize = nil
            }
            slot.spec = spec
            slot.size = size
            slot.generation = themeGeneration
        }
        switch LoomHostedGlassPoolPolicy.mask(e.style.mask, images: theme.images, hasPath: !e.style.pathData.isEmpty) {
        case let .image(image):
            let mask = hl.mask.flatMap { $0 is LoomGlassOutlineMask ? nil : $0 } ?? CALayer()
            mask.frame = CGRect(origin: .zero, size: size)
            mask.contents = image
            if hl.mask !== mask { hl.mask = mask }
        case .outline:
            shapeGlass(hl, l, e)
        case .none:
            if hl.mask != nil { hl.mask = nil }
        }
        CATransaction.commit()
    }

    private func settleHeldGlass(_ slot: LoomHostedGlassSlot, owner l: LoomLayer, after delay: Double) {
        let generation = LoomHostedGlassPoolPolicy.advanceSettlement(&slot.settleGeneration)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) { [weak slot, weak l] in
            guard let slot, let l, slot.settleGeneration == generation, slot.owner === l, slot.heldSize != nil, let spec = slot.spec else { return }
            slot.heldSize = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            slot.glass.update(spec, size: slot.size, transition: nil)
            CATransaction.commit()
        }
    }

    func glassOutline(_ l: CALayer, _ e: Element) -> CGPath? {
        let data = e.style.pathData
        guard !data.isEmpty, let path = LoomPathData.path(data) else { return nil }
        var fit = LoomEffects.fit(path.boundingBoxOfPath, in: l.bounds)
        return path.copy(using: &fit)
    }

    func shapeGlass(_ target: CALayer, _ l: LoomLayer, _ e: Element, offset: CGFloat = 0) {
        guard let outline = glassOutline(l, e) else {
            if target.mask is LoomGlassOutlineMask { target.mask = nil }
            return
        }
        let shiftValues = LoomHostedGlassPoolPolicy.shift(offset: offset, flipped: target.isGeometryFlipped, height: target.bounds.height)
        var shift = CGAffineTransform(a: 1, b: 0, c: 0, d: shiftValues.scaleY, tx: shiftValues.x, ty: shiftValues.y)
        let path = outline.copy(using: &shift) ?? outline
        let mask = target.mask as? LoomGlassOutlineMask ?? LoomGlassOutlineMask()
        let frame = CGRect(origin: .zero, size: target.bounds.size)
        if mask.frame != frame { mask.frame = frame }
        if let (curve, old) = LoomHostedGlassPoolPolicy.outlineAnimation(
            animating: l.animating, geometryOnly: l.geometryOnly, curve: l.curve,
            previous: (mask.presentation() ?? mask).path, path: path, elementCount: LoomSurfaceValues.elementCount
        ) {
            mask.add(curve.animation(keyPath: "path", from: old), forKey: "path")
        }
        if mask.path != path { mask.path = path }
        if target.mask !== mask { target.mask = mask }
    }

    func recycleHostedGlass(_ slot: LoomHostedGlassSlot) {
        if let g = slot.group {
            if g.owner?.blends == true { g.owner?.membershipDirty = true }
            leaveGlassGroup(slot, from: g)
        }
        slot.owner = nil
        slot.unmount(from: hostView?.layer as? LoomRootLayer)
        slot.size = .zero
        slot.generation = -1
        slot.heldSize = nil
        LoomHostedGlassPoolPolicy.advanceSettlement(&slot.settleGeneration)
        guard LoomHostedGlassPoolPolicy.canRecycle(reuse: LoomSurfaceValues.field(slot.backdrop, "reuse"),
                                                  count: hostedGlassPool[slot.poolKey]?.count ?? 0) else { return }
        hostedGlassPool[slot.poolKey, default: []].append(slot)
    }

    func applyGlass(_ l: LoomLayer, _ e: Element) {
        if l.pressTransform != nil, !LoomGlassTouch.isInteractive(e) {
            LoomGlassTouch.apply(l, nil, spring: nil)
        }
        let nativeSegments = e.kind == .segments && !e.style.glassSize.isEmpty && LoomMetalGlass.usable
        let wrapsSegments = e.kind == .segments && !nativeSegments && (e.textLayout as? SegmentsBox)?.key.compactStyle == nil
        let v = nativeSegments ? Value.null : wrapsSegments ? LoomSegmentsGeometry.glass(e.style.backdrop) : e.style.backdrop
        let mode = GlassSurfaceMode(glass: LoomSurfaceValues.field(v, "material")?.text == "glass",
                                    baked: Renderer.bakesGlass(v), metal: LoomMetalGlass.usable, hosted: glassFactory != nil)
        mode.clearUnused { part in
            switch part {
            case .baked: dropBakedGlass(l)
            case .metal:
                if let m = l.surface?.metalGlass { recycleMetalGlass(m, from: l) }
            case .legacy:
                if let g = l.surface?.glass {
                    recycleGlass(g)
                    l.surface?.glass = nil
                }
            case .hosted:
                if let h = l.surface?.hostedGlass {
                    recycleHostedGlass(h)
                    l.surface?.hostedGlass = nil
                }
            case .tracking:
                parkedHostedGlass.removeObject(forKey: l)
                liveHostedGlass.removeObject(forKey: l)
            }
        }
        switch mode {
        case .none: return
        case .baked: return applyBakedGlass(l, e, v)
        case .metal: return applyMetalGlass(l, e, v)
        case .hosted:
            guard let factory = glassFactory, !parksHostedGlass(l, e) else { return }
            parkedHostedGlass.removeObject(forKey: l)
            applyHostedGlass(l, e, v, factory: factory)
            if l.surface?.hostedGlass != nil, hostedGlassParkable { liveHostedGlass.setObject(e, forKey: l) }
            return
        case .legacy: break
        }
        let dark: Bool
        switch LoomSurfaceValues.field(v, "appearance")?.text {
        case "dark": dark = true
        case "light": dark = false
        default: dark = theme.isDark
        }
        var tint: CGColor
        if let t = LoomSurfaceValues.field(v, "tint"), t != .null {
            tint = Renderer.glassTint(t, theme: theme)
            if let a = LoomSurfaceValues.field(v, "tintAlpha")?.asDouble { tint = tint.copy(alpha: CGFloat(a)) ?? tint }
        } else {
            let a = LoomSurfaceValues.field(v, "tintAlpha")?.asDouble ?? 0.3
            let base = theme.color(ColorRef(.string("card")), default: "card")
            tint = base.copy(alpha: CGFloat(a)) ?? base
        }
        let srgb = tint.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil) ?? tint
        let comps = (srgb.components ?? []).map { ($0 * 1000).rounded() / 1000 }
        let rgba = comps.count == 2 ? [comps[0], comps[0], comps[0], comps[1]] : comps
        let border = dark ? LoomTheme.rgb(0xFFFFFF, 0.10) : LoomTheme.rgb(0, 0.04)
        let key = LoomGlassKey(dark: dark, tint: rgba, shaped: !e.style.pathData.isEmpty)
        let surface = l.surfaceIfNeeded()
        let g: LoomGlass
        if let existing = surface.glass {
            g = existing
        } else if var list = glassPool[key], let reused = list.popLast() {
            glassPool[key] = list.isEmpty ? nil : list
            g = reused
            surface.glass = g
        } else {
            g = LoomGlass()
            surface.glass = g
        }
        if g.root.superlayer !== l { l.insertSublayer(g.root, at: 0) }
        g.configure(key: key, tint: tint, border: border)
        let radius = LoomSurfaceValues.number(v, "radius", "cornerRadius", default: e.style.cornerRadius > 0 ? e.style.cornerRadius : 16)
        g.layout(size: l.bounds.size, radius: radius, curve: l.animating ? l.curve : nil)
        shapeGlass(g.root, l, e)
        g.outline((g.root.mask as? LoomGlassOutlineMask)?.path, tint: tint)
    }

    static var lazyHostedGlass = ProcessInfo.processInfo.environment["TG_LOOM_LAZY_GLASS"] == "1"
    static let hostedGlassAttach: CGFloat = 120
    static let hostedGlassKeep: CGFloat = 240
    static let hostedGlassStep: CGFloat = 40

    var tracksHostedGlass: Bool { parkedHostedGlass.count > 0 || liveHostedGlass.count > 0 }

    private var hostedGlassParkable: Bool { LoomHostedGlassParkingPolicy.hostedGlassParkable(lazy: Renderer.lazyHostedGlass, blendingGlassGroupCount: blendingGlassGroupCount) }

    private func parksHostedGlass(_ l: LoomLayer, _ e: Element) -> Bool {
        guard let v = glassVisible, hostedGlassParkable else { return false }
        guard LoomHostedGlassParkingPolicy.parksHostedGlass(frame: e.frame, visible: v, hosted: l.surface?.hostedGlass != nil,
                                                           keep: Renderer.hostedGlassKeep, attach: Renderer.hostedGlassAttach) else { return false }
        parkHostedGlass(l, e)
        return true
    }

    private func parkHostedGlass(_ l: LoomLayer, _ e: Element) {
        if let slot = l.surface?.hostedGlass {
            recycleHostedGlass(slot)
            l.surface?.hostedGlass = nil
        }
        liveHostedGlass.removeObject(forKey: l)
        parkedHostedGlass.setObject(e, forKey: l)
    }

    private func hostedGlassNear(_ l: LoomLayer, _ e: Element, _ visible: CGRect, margin: CGFloat) -> Bool {
        if let near = LoomHostedGlassParkingPolicy.hostedGlassNear(e, margin: margin) { return near }
        return l.convert(l.bounds, to: root).intersects(visible.insetBy(dx: -margin, dy: -margin))
    }

    func noteHostedGlassScroll(_ e: Element) {
        LoomHostedGlassParkingPolicy.noteHostedGlassScroll(e, scrolls: &hostedGlassScrolls, travel: &hostedGlassTravel)
    }

    func updateHostedGlass(visible: CGRect) {
        guard hostedGlassParkable else { return }
        guard LoomHostedGlassParkingPolicy.shouldUpdate(visible: visible, lastChecked: hostedGlassChecked,
                                                       travel: hostedGlassTravel, step: Renderer.hostedGlassStep) else { return }
        hostedGlassChecked = visible
        hostedGlassTravel = 0
        if liveHostedGlass.count > 0, let live = liveHostedGlass.keyEnumerator().allObjects as? [LoomLayer] {
            for l in live {
                guard let e = liveHostedGlass.object(forKey: l), e.renderObject === l, let slot = l.surface?.hostedGlass, slot.group?.owner?.blends != true else {
                    liveHostedGlass.removeObject(forKey: l)
                    continue
                }
                guard e.rendered, !hostedGlassNear(l, e, visible, margin: Renderer.hostedGlassKeep) else { continue }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                parkHostedGlass(l, e)
                CATransaction.commit()
            }
        }
        guard parkedHostedGlass.count > 0, let layers = parkedHostedGlass.keyEnumerator().allObjects as? [LoomLayer] else { return }
        for l in layers {
            guard let e = parkedHostedGlass.object(forKey: l), e.renderObject === l else {
                parkedHostedGlass.removeObject(forKey: l)
                continue
            }
            guard e.rendered, hostedGlassNear(l, e, visible, margin: Renderer.hostedGlassAttach) else { continue }
            parkedHostedGlass.removeObject(forKey: l)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyGlass(l, e)
            CATransaction.commit()
        }
    }

    func recycleGlass(_ g: LoomGlass) {
        g.reset()
        guard let key = g.key, LoomHostedGlassParkingPolicy.shouldRecycle(poolCount: glassPool[key]?.count ?? 0) else { return }
        glassPool[key, default: []].append(g)
    }
}

final class LoomPressedGlass {
    weak var element: Element?
    weak var layer: CALayer?
    var press: CATransform3D
    let views = NSHashTable<NSView>.weakObjects()

    init(element: Element, layer: CALayer, press: CATransform3D) {
        self.element = element
        self.layer = layer
        self.press = press
    }
}

extension LoomView {
    func followGlassPress(_ glass: Element, press: CATransform3D?, spring: LoomSpring?) {
        let id = ObjectIdentifier(glass)
        let entry: LoomPressedGlass?
        let inside: [NSView]
        if let press, let layer = glass.renderObject as? CALayer {
            let pressed: LoomPressedGlass
            if let existing = pressedGlass[id], existing.element === glass {
                pressed = existing
            } else {
                pressed = LoomPressedGlass(element: glass, layer: layer, press: press)
                for e in renderer.controls.values where LoomView.isInside(e, glass) {
                    if let view = nativeView(for: e) { pressed.views.add(view) }
                }
            }
            pressed.layer = layer
            pressed.press = press
            pressedGlass[id] = pressed
            entry = pressed
            inside = pressed.views.allObjects
        } else {
            guard let removed = pressedGlass.removeValue(forKey: id) else { return }
            entry = nil
            inside = removed.views.allObjects
        }
        for view in inside { followPress(view, entry, spring: spring) }
    }

    func dropReleasedGlass() {
        for (key, entry) in pressedGlass where entry.element == nil || entry.layer == nil {
            pressedGlass[key] = nil
            for view in entry.views.allObjects { followPress(view, nil, spring: nil) }
        }
    }

    static func isInside(_ e: Element, _ ancestor: Element) -> Bool {
        LoomGlassPressGeometry.isInside(e, ancestor)
    }

    func pressedGlass(over e: Element) -> LoomPressedGlass? {
        GlassInteractionPlan.pressedAncestor(over: e, parent: { $0.parent }) { x in
            guard let entry = pressedGlass[ObjectIdentifier(x)], entry.element === x, entry.layer != nil else { return nil }
            return entry
        }
    }

    func unpressedFrame(_ r: CGRect, by glass: LoomPressedGlass, in content: CALayer?) -> CGRect {
        let p = glass.press
        guard let l = glass.layer, let parent = l.superlayer, p.m11 != 0, p.m22 != 0 else { return r }
        let space = content ?? renderer.root
        let (c, t) = LoomView.pressGeometry(l, parent, p, in: space)
        return LoomGlassPressGeometry.unpressedFrame(r, center: c, translation: t, scaleX: p.m11, scaleY: p.m22)
    }

    static func pressGeometry(_ l: CALayer, _ parent: CALayer, _ p: CATransform3D, in space: CALayer) -> (center: CGPoint, translation: CGPoint) {
        let c = space.convert(l.position, from: parent)
        let o = space.convert(CGPoint.zero, from: parent)
        let m = space.convert(CGPoint(x: p.m41, y: p.m42), from: parent)
        return (c, GlassInteractionPlan.pressOffset(origin: o, moved: m))
    }

    func followPress(_ view: NSView, _ glass: LoomPressedGlass?, spring: LoomSpring?) {
        guard let layer = view.layer else { return }
        var target = CATransform3DIdentity
        if let glass, let l = glass.layer, let parent = l.superlayer, let space = layer.superlayer ?? view.superview?.layer {
            let p = glass.press
            let (c, t) = LoomView.pressGeometry(l, parent, p, in: space)
            let translation = LoomGlassPressGeometry.translation(position: layer.position, center: c, offset: t, scaleX: p.m11, scaleY: p.m22)
            target.m11 = p.m11
            target.m22 = p.m22
            target.m41 = translation.x
            target.m42 = translation.y
        }
        if LoomGlassTouchPolicy.shouldSkipFollowPress(hasSpring: spring != nil, transformsEqual: CATransform3DEqualToTransform(layer.transform, target)) { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = layer.presentation()?.transform ?? layer.transform
        if spring != nil { layer.removeAnimation(forKey: LoomGlassTouch.key) }
        layer.transform = target
        if LoomGlassTouchPolicy.shouldAnimatePress(hasSpring: spring != nil, transformsEqual: CATransform3DEqualToTransform(from, target)), let spring {
            let curve = LoomCurve(kind: .spring(mass: Double(spring.mass), stiffness: Double(spring.stiffness), damping: Double(spring.damping)), duration: 0, delay: 0)
            let a = curve.animation(keyPath: "transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: target))
            a.fillMode = .both
            layer.add(a, forKey: LoomGlassTouch.key)
        }
        CATransaction.commit()
    }
}

extension LoomHostedSubviewPressModel.Change {
    func animate(in view: LoomView, key: String) {
        let center = view.convertToLayer(CGPoint(x: region.rect.midX, y: region.rect.midY))
        for subview in view.subviews where region.rect.contains(subview.frame) {
            guard let layer = subview.layer else { continue }
            let target = CATransform3D(region.transform(center: center, anchor: layer.position))
            let spring = LoomView.pressSpring(keyPath: "transform", on: pressed)
            let values = GlassPressDispatchPolicy.endpoints(pressed: pressed, identity: CATransform3DIdentity, target: target)
            spring.fromValue = NSValue(caTransform3D: values.from)
            spring.toValue = NSValue(caTransform3D: values.to)
            layer.add(spring, forKey: key)
        }
    }
}

extension LoomView {
    public func hostedGlassView(id: String) -> NSView? {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return nil }
        return l.surface?.hostedGlass?.glass.view
    }
}
