import CLoomHost
import Foundation
import LoomCore

extension Painter {
    func beginGlass() {
        glass.begin()
        grouped = []
        flatPanels = 0
        swells = swells.filter { $0.value.element != nil }
        segmented = segmented.filter { $0.value.element != nil }
        lenses = lenses.filter { $0.value.element != nil }
        segmentStrips = segmentStrips.filter { $0.value.element != nil }
    }

    func glassFill(_ e: Element, _ look: GlassLook, _ c: Canvas, _ resting: Affine, _ bounds: CGRect, _ radii: Radii, _ shown: Moving?, _ ink: Ink?, gradient: Gradient?, border: Double, borderInk: Ink) {
        c.fill(bounds, radii, ink, gradient: gradient)
        if !grouped.contains(ObjectIdentifier(e)), !single(e, look, c, resting, bounds, corner: shown?.radii.tl) { surface(e.style.backdrop, c, bounds, radii) }
        if border > 0 { c.fill(bounds, radii, nil, border: border, borderInk: borderInk) }
    }

    func glassPath(_ e: Element, _ look: GlassLook, _ c: Canvas, _ resting: Affine, _ bounds: CGRect, _ shown: Moving?) {
        if !grouped.contains(ObjectIdentifier(e)), !single(e, look, c, resting, bounds, corner: shown?.radii.tl, frame: shown?.pathFrame) { flatOutline(e, c, bounds, frame: shown?.pathFrame) }
    }

    func flatOutline(_ e: Element, _ c: Canvas, _ bounds: CGRect, frame: PathFrame?) {
        let backdrop = e.style.desktopBackdrop
        guard GlassPanel.covers(backdrop),
              let (vector, node, inner) = outline(e, c, bounds, frame: frame) else { return }
        let flat = GlassLook.isBaked(backdrop) ? nil : panel(backdrop)
        loom_path_begin()
        inner.trace(vector, node)
        loom_path_fill((flat?.fill ?? BakedGlass(backdrop, palette, size: bounds.size).inside).faded(c.alpha).packed, e.style.fillRule == "evenOdd")
        guard let line = flat?.line else { return }
        loom_path_begin()
        inner.trace(vector, node)
        loom_path_stroke(line.faded(c.alpha).packed, Float(0.5 * c.t.magnitude), 0, 0)
    }

    static func isShift(_ t: Affine) -> Bool {
        abs(t.a - 1) < 1e-6 && abs(t.d - 1) < 1e-6 && abs(t.b) < 1e-6 && abs(t.c) < 1e-6
    }

    static func follows(_ t: Affine, _ factor: Double) -> Bool {
        abs(t.a - factor) < 1e-6 && abs(t.d - factor) < 1e-6 && abs(t.b) < 1e-6 && abs(t.c) < 1e-6
    }

    static func swell(_ scale: Double, _ size: CGSize) -> Affine {
        let w = Double(size.width) / 2, h = Double(size.height) / 2
        return Affine.translation(-w, -h).then(.scale(scale, scale)).then(.translation(w, h))
    }

    func glassLook(_ e: Element) -> GlassLook? {
        guard var look = GlassLook.of(e, palette, keyWindow: glass.keyWindow(), pressed: swells[ObjectIdentifier(e)]?.press.pressed == true) else { return nil }
        if look.contentLensing {
            Log.note("contentLensing is not drawn here, the children are drawn as they are")
            look.contentLensing = false
        }
        return look
    }

    func pressState(_ e: Element) -> MetalGlassPress.State? {
        let id = ObjectIdentifier(e)
        guard glass.enabled, let held = swells[id], held.element === e else { return nil }
        let (state, moving) = held.state(at: GlassClock.now())
        if moving { again(Painter.glassFrame) }
        if !state.active && !held.press.pressed {
            swells[id] = nil
            return nil
        }
        return state
    }

    static let glassFrame = 1.0 / 120

    func answersWithGlass(_ e: Element) -> Bool {
        glass.enabled && (lenses[ObjectIdentifier(e)] != nil || Screen.pressTarget(e) != nil)
    }

    func member(_ e: Element, _ look: GlassLook, _ base: Affine, _ bounds: CGRect, factor: Double, corner: Double?, frame: PathFrame? = nil) -> GlassMember? {
        guard Self.follows(base, factor) else { return nil }
        var look = look
        let fields = e.style.backdrop.fields
        if let corner, corner > 0, fields?["radius"] == nil, fields?["cornerRadius"] == nil { look.radius = min(corner, Double(min(bounds.width, bounds.height)) / 2) }
        look.radius *= factor
        let press = swells[ObjectIdentifier(e)].flatMap { _ in pressState(e) }
        let shown = press.map { Self.swell($0.scale, bounds.size).then(base) } ?? base
        let rect = shown.bounds(bounds)
        var made = GlassMember(element: e, rect: rect, look: look, press: press)
        let data = e.style.pathData
        if !data.isEmpty {
            guard let vector = images.path(data), let node = vector.content.nodes.first(where: { !$0.group && $0.verbCount > 0 }),
                  let path = GlassPath(vector.content, node, into: rect, frame: frame) else { return nil }
            made.path = path
        }
        return made
    }

    func single(_ e: Element, _ look: GlassLook, _ c: Canvas, _ resting: Affine, _ bounds: CGRect, corner: Double?, frame: PathFrame? = nil) -> Bool {
        guard let made = member(e, look, resting, bounds, factor: c.pressFactor, corner: corner, frame: frame) else { return false }
        func paint() -> Bool { glass.glass([made], id: ObjectIdentifier(e), spacing: nil, opacity: c.alpha) }
        guard look.clip, made.path == nil else { return paint() }
        var drawn = false
        c.clipping(bounds, Radii()) { _ in drawn = paint() }
        return drawn
    }

    func group(_ container: Element, _ c: Canvas) {
        let apart = container.style.glassGroup == 0
        var members: [GlassMember] = []
        var tiers = LoomGlassTiers<GlassMember>()
        func cover(_ e: Element, _ t: Affine) {
            guard apart, !e.style.hidden else { return }
            guard !e.kind.isTransparent else { return e.children.forEach { cover($0, t) } }
            let shown = animations.covers(e) ? self.shown(e).look : nil, frame = shown?.frame ?? e.frame
            let resting = Affine.translation(Double(swipes.offset(e)), 0).then(shown?.turn.pose(frame) ?? Self.pose(e)).then(t)
            tiers.cover(resting.bounds(CGRect(origin: .zero, size: frame.size)))
            if !e.style.clip && !e.kind.isScroll { e.children.forEach { cover($0, resting) } }
        }
        func join(_ made: GlassMember, _ role: LoomBlendingGlassRole) -> Bool {
            guard apart else {
                members.append(made)
                return true
            }
            return !role.isInteractive && tiers.add(made, frame: made.rect, capacity: MetalGlassUniforms.maxElements) { $0.sharesPass(with: made) }
        }
        func collect(_ e: Element, _ t: Affine, _ factor: Double) {
            for child in ordered(e) {
                let s = child.style
                if s.hidden { continue }
                var t = t
                if let reorder, reorder.drag.isActive {
                    if child === reorder.row { continue }
                    if child.parent === reorder.loop {
                        let shift = reorder.slide(of: child, at: time)
                        t = t.moved(Double(shift.x), Double(shift.y))
                    }
                }
                if child.kind.isTransparent {
                    collect(child, t, factor)
                    continue
                }
                if LoomGlassMembership.isPlainLeaf(child) {
                    cover(child, t)
                    continue
                }
                let role = LoomBlendingGlassRole(child, in: document, mergesPaths: true, isRaised: false)
                let shown = role.isBlocked ? nil : animated(child)
                let opaque = shown?.opacity ?? Double(s.opacity) > 0.999
                if role.isBlocked || !opaque || s.hidesBackface && (shown?.turn ?? Turn(child)).facesAway || cubes.rest(child) != nil {
                    cover(child, t)
                    continue
                }
                let frame = shown?.frame ?? child.frame, bounds = CGRect(origin: .zero, size: frame.size)
                var resting = Affine.translation(Double(swipes.offset(child)), 0).then(shown?.turn.pose(frame) ?? Self.pose(child)).then(t), factor = factor
                if let press = presses.current(child, at: time) {
                    let x = Double(frame.width * s.transformAnchor.x), y = Double(frame.height * s.transformAnchor.y)
                    resting = Affine.translation(-x, -y).then(.scale(press.scale, press.scale)).then(.translation(x, y)).then(resting)
                    factor *= press.scale
                }
                var joined = false
                if role.canJoin, let look = glassLook(child), glassSegments(child) == nil, let made = member(child, look, resting, bounds, factor: factor, corner: shown?.radii.tl, frame: shown?.pathFrame) {
                    joined = join(made, role)
                }
                if role.isBoundary || role.blocksChildren(joined: joined) {
                    cover(child, t)
                    continue
                }
                collect(child, resting, factor)
            }
            for pin in pins(in: e) { collect(pin.row, t.moved(0, Double(pin.dy)), factor) }
        }
        if container.kind.isScroll {
            let carried = animations.carried
            animations.carried = animations.scrolled(container)
            collect(container, Affine.translation(-Double(container.scrollOffset.x), -Double(container.scrollOffset.y)).then(c.place), c.pressFactor)
            animations.carried = carried
        } else {
            collect(container, c.place, c.pressFactor)
        }
        let passes = apart ? tiers.tiers : [Array(members.prefix(MetalGlassUniforms.maxElements))]
        for (tier, drawn) in passes.enumerated() where !drawn.isEmpty {
            guard glass.glass(drawn, id: ObjectIdentifier(container), tier: tier, spacing: Double(container.style.glassGroup), opacity: c.alpha) else { return }
            grouped.formUnion(drawn.map { ObjectIdentifier($0.element) })
        }
    }

    func glassSegments(_ e: Element) -> MetalGlassSegmentSize? {
        guard glass.enabled, e.kind == .segments, !e.style.glassSize.isEmpty, !e.style.disabled, e.style.opacity >= 1 else { return nil }
        return MetalGlassSegmentSize(name: e.style.glassSize)
    }

    func glassControl(_ e: Element) -> SegmentedGlass? {
        guard let held = segmented[ObjectIdentifier(e)], held.element === e else { return nil }
        return held
    }

    func drawGlassSegments(_ e: Element, _ c: Canvas) -> Bool {
        let id = ObjectIdentifier(e)
        guard let size = glassSegments(e), Self.isShift(c.place), c.alpha > 0.999 else {
            segmented[id] = nil
            return false
        }
        let titles = LoomSegmentOption.read(e.style.steps).map(\.title)
        guard !titles.isEmpty else { return false }
        let scale = GlassHost.scale
        let layout = { MetalGlassSegmentedLayout(labels: titles, advances: titles.map { self.glassLabels.advance($0, scale: scale) }, size: size) }
        let selected = LoomSegmentSelection.nearestIndex(of: e.style.value, count: titles.count)
        let control = glassControl(e) ?? SegmentedGlass(e, layout: layout(), selected: selected)
        control.configure(labels: titles, size: size, selected: selected, layout: layout)
        let shape = control.model.layout.controlSize
        control.origin = CGPoint(x: ((e.frame.width - shape.width) / 2).rounded(), y: ((e.frame.height - shape.height) / 2).rounded())
        let state = control.model.state(at: GlassClock.now())
        let dark = GlassLook.appearance(e.style.backdrop, palette)
        let frame = GlassProgramSegmented(layout: control.model.layout, state: state, dark: dark, key: glass.keyWindow(),
                                          origin: CGPoint(x: c.t.tx + Double(control.origin.x), y: c.t.ty + Double(control.origin.y)))
        guard glass.segmented(e, frame, labels: glassLabels) else {
            segmented[id] = nil
            return false
        }
        segmented[id] = control
        if state.animating { again(Painter.glassFrame) }
        return true
    }

    func segmentFrames(of e: Element) -> [CGRect] {
        if let control = glassControl(e) {
            return control.model.layout.pillFrames.map { $0.offsetBy(dx: control.origin.x, dy: control.origin.y) }
        }
        return segmentsLayout(e).slots
    }

    func liveLens(_ e: Element) -> LensGlass? {
        let id = ObjectIdentifier(e)
        guard glass.enabled, let lens = lenses[id], lens.element === e else { return nil }
        if lens.resting(at: GlassClock.now()) {
            lenses[id] = nil
            return nil
        }
        if lens.moving(at: GlassClock.now()) { again(Painter.glassFrame) }
        return lens
    }

    func drawLens(_ lens: LensGlass, _ e: Element, _ c: Canvas, around center: CGPoint) -> Bool {
        let (progress, size) = lens.shown(at: GlassClock.now())
        guard Self.isShift(c.place), c.alpha > 0.999, lens.lifted || progress > 0.001, size.width >= 2, size.height >= 2 else { return false }
        let rect = c.t.bounds(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height))
        return glass.lens(e, rect: rect, progress: progress, dark: false)
    }

    func drawGlassStep(_ e: Element, _ c: Canvas, _ knob: CGRect) -> Bool {
        guard let lens = liveLens(e) else { return false }
        return drawLens(lens, e, c, around: CGPoint(x: knob.midX, y: knob.midY)) && lens.lifted
    }
}
