import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

final class Painter {
    let type: Typesetter
    let images: Images
    let animations: Animations
    let tilts: PointerTilts
    let cubes: Cubes
    var palette: Palette { type.palette }
    var scale: CGFloat = 1
    var time = 0.0 {
        didSet {
            active = loom_host_active()
            if active { dustTime = time }
        }
    }
    private var active = false
    private var dustTime = 0.0
    var dustLimit: Int?
    private(set) var particleOverlays: [ObjectIdentifier: ParticleOverlay] = [:]
    private var window = CGRect.zero
    private(set) var screen = CGSize.zero
    var wallpapers: [ObjectIdentifier: WallpaperMotion] = [:]
    var hovered: Element?
    var focusRing: (() -> KeyboardFocus.Ring?)?
    var pressed: Element?
    var scrub: (element: Element, fraction: Double)?
    var presses = PressScales()
    var field: Field?
    var selection: TextSelection?
    var reorder: Reorder?
    private var liftedCanvas: Canvas?
    private var hidesDividers = false
    var timeEntry: TimeEntry?
    var stepChoice: StepChoice?
    var toggleDrag: ToggleDrag?
    let texts = FieldTexts()
    var chartPointer = CGPoint.zero
    var art: ((String, Canvas, CGRect) -> Bool)?
    var menu: EditMenu? {
        didSet {
            if menu == nil, oldValue != nil { closingMenu = oldValue }
        }
    }
    var closingMenu: EditMenu?
    weak var leftPress: Element?
    var fades = PressFades()
    var hostMenu: HostMenu?
    var segmentStrips: [ObjectIdentifier: SegmentStrip] = [:]
    var scrolled: (element: Element, at: Double)?
    let bar = ScrollBar()
    private(set) var strips: [ElementLink] = []
    let swipes: RowSwipes
    var embed: ((String, Element, Canvas, CGRect, Radii) -> Bool)?
    private(set) var wake: Double?
    private var stands: [String: Stand] = [:]
    var voiceBlobs: UInt64 = 0
    var reducesMotion = false
    var trusted = true
    var wall: () -> Double = { Date().timeIntervalSince1970 }
    var fireTimers: [Element] = []

    var followsPointer = false
    var changingNodes: [Bool] = []
    var nativeControls: Set<NodeKind> = []
    private(set) var turn = 0
    private(set) var contentSteps = 0
    let glass = GlassRenderer()
    let glassLabels = GlassLabels()
    var swells: [ObjectIdentifier: PressGlass] = [:]
    var segmented: [ObjectIdentifier: SegmentedGlass] = [:]
    var lenses: [ObjectIdentifier: LensGlass] = [:]
    var grouped: Set<ObjectIdentifier> = []
    var flatPanels = 0
    private(set) var showsGuarded = false
    private var isGuarded = false
    let clock: Clock
    let document: Document

    init(type: Typesetter, images: Images, clock: Clock = Clock(), document: Document) {
        self.document = document
        self.clock = clock
        swipes = RowSwipes(type: type, images: images, clock: clock)
        self.type = type
        self.images = images
        animations = Animations(document)
        tilts = PointerTilts(document)
        cubes = Cubes(document)
    }

    func again(_ seconds: Double) { wake = min(wake ?? seconds, seconds) }

    func paint(_ root: Element, size: CGSize, background: Ink, on canvas: Canvas = Canvas()) -> Double? {
        wake = nil
        (showsGuarded, isGuarded) = (false, false)
        strips.removeAll(keepingCapacity: true)
        presses.removeSettled(at: time)
        fades.update(pressed: pressLook, at: time)
        animations.begin(at: time, size: size, tracking: followsPointer)
        followsPointer = false
        tilts.begin(at: time, reducesMotion: reducesMotion)
        cubes.begin(at: time)
        animations.reordered = reorder.flatMap { $0.isLifted ? $0.container : nil }
        turn &+= 1
        fireTimers.removeAll(keepingCapacity: true)
        let bounds = CGRect(origin: .zero, size: size)
        window = canvas.place.bounds(bounds)
        screen = size
        canvas.fill(bounds, background)
        beginGlass()
        let look = look(root)
        liftedCanvas = nil
        if !look.hidden { draw(root, look, canvas, canvas.t.area(bounds)) }
        if let reorder, let liftedCanvas { lift(reorder, liftedCanvas) }
        if particleOverlays.values.contains(where: { $0.turn != turn }) {
            particleOverlays = particleOverlays.filter { $0.value.turn == turn }
        }
        if !wallpapers.isEmpty { wallpapers = wallpapers.filter { $0.value.turn == turn } }
        if let ring = focusRing?() {
            canvas.fill(ring.frame, Radii(ring.radius).clamped(ring.frame.size), nil, border: 2, borderInk: palette.ink(.token("accent"), "accent").faded(0.6))
        }
        editMenus(on: canvas)
        if let hostMenu { paint(hostMenu, over: root, on: canvas) }
        glass.end()
        return wake
    }

    func look(_ e: Element) -> Look {
        let kept = e.renderObject
        if let known = (kept as? Look) ?? StoryRingState.of(e)?.look, known.stamp == e.styleStamp, known.palette == type.generation { return known }
        let made = Look(e, palette, type.generation)
        if kept == nil || kept is Look { e.renderObject = made }
        made.checkmark = (kept as? Look)?.checkmark
        if changingNodes.indices.contains(Int(e.node)), changingNodes[Int(e.node)] { made.changes = (kept as? Look)?.changes ?? ShownContent(e) }
        return made
    }

    func forEachShown(_ e: Element, backwards: Bool = false, _ body: (Element, Look) -> Bool) {
        let children = e.children
        guard !e.isPager, !children.contains(where: raises) else {
            let sorted = ordered(e)
            for i in sorted.indices {
                let c = sorted[backwards ? sorted.count - 1 - i : i]
                if !body(c, look(c)) { return }
            }
            return
        }
        let chooses = e.kind == .fits || e.kind.isTransparent && e.layoutParentKind == .fits
        for i in children.indices {
            let c = children[backwards ? children.count - 1 - i : i], look = look(c)
            if look.skipped || chooses && !e.hostsChosenAlternative(c) { continue }
            if !body(c, look) { return }
        }
    }

    static func pose(_ e: Element) -> Affine { Cubes.Face(e)?.pose(e.frame) ?? Turn(e).pose(e.frame) }

    static func window(_ e: Element) -> Affine {
        var pose = pose(e), parent = e.parent
        while let x = parent {
            if x.kind.isScroll { pose = pose.then(.translation(-Double(x.scrollOffset.x), -Double(x.scrollOffset.y))) }
            if !x.kind.isTransparent { pose = pose.then(self.pose(x)) }
            parent = x.parent
        }
        return pose
    }

    static func content(_ e: Element) -> Affine {
        e.kind.isScroll ? Affine.translation(-Double(e.scrollOffset.x), -Double(e.scrollOffset.y)).then(window(e)) : window(e)
    }

    func pose(_ e: Element) -> Affine {
        let offset = swipes.offset(e)
        return offset == 0 ? Self.pose(e) : Affine.translation(Double(offset), 0).then(Self.pose(e))
    }

    private func raises(_ e: Element) -> Bool { e.style.zIndex != 0 || e.kind.isTransparent && e.children.contains(where: raises) }

    private func gather(_ e: Element, into siblings: inout [Element]) {
        let lifted = reorder.flatMap { $0.isLifted ? $0.loop : nil }
        for c in e.children where !look(c).skipped && e.hostsChosenAlternative(c) {
            if !c.kind.isTransparent || c.style.zIndex != 0 || c === lifted || e === lifted { siblings.append(c) } else { gather(c, into: &siblings) }
        }
    }

    func ordered(_ e: Element) -> [Element] {
        var children: [Element] = []
        if e.isPager { children = e.layoutChildren.filter { e.pageAttached($0) && !look($0).skipped } } else { gather(e, into: &children) }
        return Element.stackedByDepth(children)
    }

    func below(_ target: Element?, _ e: Element) -> Bool {
        var p: Element? = e
        while let x = p {
            if x === target { return target != nil }
            p = x.parent
        }
        return false
    }

    private func drawChildren(_ e: Element, _ canvas: Canvas, _ visible: Area) {
        if let reorder, reorder.isLifted {
            if e === reorder.container { gap(reorder, canvas) }
            if e === reorder.loop { return drawRows(reorder, canvas, visible) }
        }
        forEachShown(e) { child, look in
            draw(child, look, canvas, visible)
            return true
        }
    }

    private func drawRows(_ reorder: Reorder, _ canvas: Canvas, _ visible: Area) {
        forEachShown(reorder.loop) { row, look in
            if row === reorder.row {
                liftedCanvas = canvas.unturned
            } else {
                var slid = canvas
                let shift = reorder.slide(of: row, at: time)
                slid.t = canvas.t.moved(Double(shift.x), Double(shift.y))
                draw(row, look, slid, visible)
            }
            return true
        }
    }

    private enum BendCapture {
        case idle, active, cancelled
    }

    private var bendCapture = BendCapture.idle
    private var blurDepth = 0

    private func draw(_ e: Element, _ look: Look, _ canvas: Canvas, _ visible: Area) {
        if hidesDividers, e.kind == .divider { return }
        if e.kind.isTransparent { return drawChildren(e, canvas, visible) }
        var c = canvas
        let shown = animated(e), swipe = swipes.swipe(e)
        if look.oneSided, (shown?.turn ?? Turn(e)).facesAway { return }
        let frame = shown?.frame ?? e.frame, side = cubes.face(e), turned = side?.face.pose(frame)
        if let side, let turned {
            if side.moving { again(1.0 / 60) }
            guard side.face.shows(turned) else { return }
        }
        c.alpha *= side?.face.opacity ?? shown?.opacity ?? look.opacity
        let tilt = tilts.tilt(e, palette, type.generation)
        if let tilt {
            if tilt.moving { again(1.0 / 60) }
            guard tilt.visible else { return }
        }
        var beside = c
        dim(e, &c)
        guard c.alpha > 0.001 else { return }
        if turned != nil || shown != nil || swipe != nil || look.moves(e) {
            beside.t = (turned ?? shown?.turn.pose(frame) ?? Self.pose(e)).then(canvas.t)
            c.t = swipe == nil ? beside.t : Affine.translation(Double(swipes.offset(e)), 0).then(beside.t)
        } else {
            c.t = canvas.t.moved(frame.origin.x.native, frame.origin.y.native)
        }
        if let swipe { paint(swipe, under: e, on: beside, at: c.t) }
        defer { if let swipe { paint(swipe, beside) } }
        if let press = presses.current(e, at: time) {
            let anchor = e.style.transformAnchor, x = Double(frame.width * anchor.x), y = Double(frame.height * anchor.y)
            c.t = Affine.translation(-x, -y).then(.scale(press.scale, press.scale)).then(.translation(x, y)).then(c.t)
            c.pressFactor *= press.scale
            if press.isMoving { again(1.0 / 60) }
        }
        if let matrix = tilt?.matrix { c.t = matrix.then(c.t) }
        let resting = c.place
        if !swells.isEmpty, let press = pressState(e) { c.t = Self.swell(press.scale, frame.size).then(c.t) }
        let bounds = CGRect(origin: .zero, size: frame.size)
        let area = c.t.area(bounds), leaf = e.children.isEmpty
        let blur = shown?.blur ?? look.blur
        if (look.clips || leaf) && !area.touches(visible, within: 60 + 3 * blur * c.t.magnitude) { return }
        let wasGuarded = isGuarded
        isGuarded = wasGuarded || look.guarded
        defer { isGuarded = wasGuarded }
        if isGuarded, !showsGuarded { showsGuarded = area.touches(visible) }
        let radii = e.kind == .circle ? look.radii(e, frame.size) : shown?.radii.clamped(frame.size) ?? look.radii(e, frame.size)
        if let color = tilt?.color { c.fill(bounds, radii, color) }
        let blurs = blur > 0 && !blursItself(e)
        if blurs {
            if bendCapture != .idle, area.touches(visible, within: 3 * blur * c.t.magnitude) {
                bendCapture = .cancelled
                return
            }
            blurDepth += 1
            loom_blur_begin()
        }
        defer {
            if blurs {
                _ = loom_blur_end(Float(blur * c.t.magnitude))
                blurDepth -= 1
            }
        }
        let (seen, scrolled) = (showsGuarded, strips.count)
        if let blend = look.blend, !leaf || look.draws || !e.style.pathData.isEmpty {
            let mixed = c.mixed(e, blend) { canvas in
                glass.capture { compose(e, look, shown, canvas, bounds, radii, resting: resting, visible) }
            }
            if mixed { return }
            (showsGuarded, strips) = (seen, Array(strips.prefix(scrolled)))
        }
        let layered = !leaf || shown != nil || look.hasParticleOverlay || look.surface.isSeen || look.draws && ![.text, .image, .media, .svg].contains(e.kind)
        let pictured = c.pictured(visible, fading: layered && c.alpha < canvas.alpha * 0.999) { canvas, visible in
            glass.capture { compose(e, look, shown, canvas, bounds, radii, resting: resting, visible) }
        }
        if pictured { return }
        (showsGuarded, strips) = (seen, Array(strips.prefix(scrolled)))
        compose(e, look, shown, c, bounds, radii, resting: resting, visible)
    }

    private func compose(_ e: Element, _ look: Look, _ shown: Shown?, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, resting: Affine, _ visible: Area) {
        guard let shadow = shadow(e, shown), shadow.followsContent, shadow.ink.a > 0 else {
            return fade(e, look, shown, c, bounds, radii, resting: resting, visible)
        }
        c.shaded(dx: shadow.dx, dy: shadow.dy, radius: shadow.radius, shadow.ink) {
            fade(e, look, shown, c, bounds, radii, resting: resting, visible)
        }
    }

    private func fade(_ e: Element, _ look: Look, _ shown: Shown?, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, resting: Affine, _ visible: Area) {
        let area = c.t.area(bounds)
        if e.style.mask != .null, let strips = maskStrips(e, c, bounds) {
            if area.touches(visible) { again(1.0 / 60) }
            for strip in strips {
                guard strip.area.touches(visible) else { continue }
                c.clipped(to: strip.area) { clipped in
                    var inner = clipped
                    inner.alpha *= strip.alpha
                    paint(e, look, shown, inner, bounds, radii, resting: resting, visible.shared(strip.area))
                }
            }
            return
        }
        paint(e, look, shown, c, bounds, radii, resting: resting, visible)
    }

    private func paint(_ e: Element, _ look: Look, _ shown: Shown?, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, resting: Affine, _ visible: Area) {
        let area = c.t.area(bounds), leaf = e.children.isEmpty
        let paintBorder: (() -> Void)?
        var surface = c
        surface.blend = c.frame == nil && c.mixing !== e ? look.blend : nil
        switch look.surface {
        case _ where shown != nil: paintBorder = box(e, surface, bounds, radii, shown, resting: resting, in: visible)
        case .none: paintBorder = nil
        case let .plain(ink, border, line):
            surface.fill(bounds, radii, ink)
            paintBorder = border > 0 ? { c.fill(bounds, radii, nil, border: border, borderInk: line) } : nil
        case .custom: paintBorder = box(e, surface, bounds, radii, resting: resting, in: visible)
        }
        if look.draws { content(e, look, c, shown == nil ? bounds : contentBounds(e, bounds), shown.flatMap { Self.stretches(e) ? $0.padding : nil } ?? look.padding, radii, visible, shown) }
        if look.hasParticleOverlay {
            if look.bounded {
                c.clipping(bounds, radii) { particleOverlay(e, $0, bounds) }
            } else {
                particleOverlay(e, c, bounds)
            }
        }
        if !leaf {
            if look.groups, glass.enabled { group(e, c) }
            let scrolls = e.kind.isScroll
            if e.isPager, e.pagerOffset == 0 { e.pagerKeep = -1 }
            if e.kind == .hscroll {
                strips.append(e.link)
                _ = e.takeRevealAnimation()
            }
            if look.clips || scrolls {
                func descend(_ clipped: Canvas, _ area: Area, source: Bool = false) {
                    var inner = clipped
                    if scrolls { inner.t = clipped.t.moved(-e.scrollOffset.x.native, -e.scrollOffset.y.native) }
                    let carried = animations.carried
                    if scrolls { animations.carried = animations.scrolled(e) }
                    drawChildren(e, inner, source ? area : visible.shared(area))
                    animations.carried = carried
                }
                if e.kind == .scroll, e.style.bendsBottom, !e.isPager, blurDepth == 0,
                   let bend = ScrollBend(bounds.size, c, look.clips ? c.rounding(bounds, radii) : c.clips) {
                    func bent(_ clipped: Canvas) {
                        if !bend.edge.shared(visible).isEmpty {
                            guard bendCapture == .idle else {
                                bendCapture = .cancelled
                                return
                            }
                            var applied = false
                            clipped.clipped(to: bend.edge) { _ in
                                bendCapture = .active
                                loom_bend_begin()
                                var whole = c
                                whole.clips = []
                                whole.clipped(to: bend.source) { descend($0, bend.source, source: true) }
                                applied = bend.finish(cancelled: bendCapture == .cancelled)
                                bendCapture = .idle
                            }
                            guard applied else {
                                descend(clipped, look.clips ? area : visible)
                                return
                            }
                        }
                        if !bend.head.isEmpty, bend.head.touches(visible) {
                            clipped.clipped(to: bend.head) { descend($0, bend.head) }
                        }
                    }
                    if look.clips {
                        c.clipping(bounds, radii) { bent($0) }
                    } else {
                        bent(c)
                    }
                } else if look.clips {
                    c.clipping(bounds, radii) { descend($0, area) }
                } else {
                    descend(c, visible)
                }
                paintBorder?()
                if scrolls { scroller(e, c) }
                return
            }
            drawChildren(e, c, visible)
        }
        paintBorder?()
    }

    private func particleOverlay(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let id = ObjectIdentifier(e)
        let overlay: ParticleOverlay
        if let kept = particleOverlays[id], kept.owner === e {
            overlay = kept
        } else {
            overlay = ParticleOverlay(e)
            particleOverlays[id] = overlay
        }
        overlay.turn = turn
        guard case let .record(fields) = e.style.particles, fields["style"]?.text == "spoiler" else {
            overlay.dust = nil
            let emitter = overlay.particles ?? Particles()
            overlay.particles = emitter
            particles(e, c, bounds, emitter)
            return
        }
        overlay.particles = nil
        let dust = overlay.dust ?? MediaDust()
        overlay.dust = dust
        let opacity = dust.update(revealed: fields["revealed"]?.isTruthy == true, at: time)
        if dust.fading { again(1.0 / 60) }
        guard opacity > 0 else { return }
        let stationary = fields["stationary"]?.isTruthy == true
        let holes = stationary ? [] : dustHoles(e)
        let ink = Ink(1, 1, 1).faded(opacity)
        dust.draw(bounds, stationary: stationary, time: dustTime, limit: dustLimit, holes: holes) { rect, alpha in
            c.fill(rect, ink.faded(alpha))
        }
        if active { again(Dust.frame) }
    }

    private func dustHoles(_ e: Element) -> [MediaDust.Hole] {
        var holes: [MediaDust.Hole] = []
        func collect(_ parent: Element) {
            forEachShown(parent) { child, look in
                if child.kind.isTransparent {
                    collect(child)
                } else {
                    let shown = animated(child)
                    if look.oneSided, (shown?.turn ?? Turn(child)).facesAway { return true }
                    let frame = shown?.frame ?? child.frame
                    let rect = (shown?.turn.pose(frame) ?? Self.pose(child)).bounds(CGRect(origin: .zero, size: frame.size))
                    let radius = shown?.radii.clamped(frame.size) ?? look.radii(child, frame.size)
                    holes.append(MediaDust.Hole(rect: rect, radii: radius))
                }
                return true
            }
        }
        collect(e)
        return holes
    }

    private static func background(of e: Element?) -> (element: Element, color: ColorRef)? {
        var node = e
        while let x = node {
            if let color = x.style.background { return (x, color) }
            node = x.parent
        }
        return nil
    }

    private func card(_ reorder: Reorder) -> (rect: CGRect, radii: Radii)? {
        var node: Element? = reorder.container
        while let x = node {
            if x.style.clip, x.style.cornerRadius > 0 {
                guard let back = Self.content(reorder.container).inverse else { return nil }
                return (Self.window(x).then(back).bounds(CGRect(origin: .zero, size: x.frame.size)), Radii(x.style, x.frame.size))
            }
            node = x.parent
        }
        return nil
    }

    private func gap(_ reorder: Reorder, _ canvas: Canvas) {
        if reorder.isMoving(at: time) { again(0) }
        guard reorder.hasPlate, let own = Self.background(of: reorder.container) else { return }
        let shift = reorder.gapSlide(at: time), slot = reorder.slot.offsetBy(dx: shift.x, dy: shift.y)
        let ink = palette.ink(Self.background(of: own.element.parent)?.color ?? .token("background"), "background")
        guard let card = card(reorder) else { return canvas.fill(slot, ink) }
        canvas.clipping(card.rect, card.radii) { $0.fill(slot, ink) }
    }

    private func lift(_ reorder: Reorder, _ canvas: Canvas) {
        let slot = reorder.slot, at = reorder.position(at: time)
        var canvas = canvas
        canvas.clips = []
        canvas.t = Affine.translation(Double(at.x - slot.minX), Double(at.y - slot.minY)).then(canvas.t)
        func body(_ canvas: Canvas) {
            if reorder.hasPlate { canvas.fill(slot, palette.ink(Self.background(of: reorder.container)?.color ?? .token("background"), "background")) }
            hidesDividers = true
            drawChildren(reorder.row, canvas, Area(window))
            hidesDividers = false
        }
        canvas.clipping(slot, Radii()) { inner in
            if reorder.hasPlate, let card = card(reorder) { inner.clipping(card.rect, card.radii, body) } else { body(inner) }
        }
    }

    func animated(_ e: Element) -> Shown? {
        guard animations.covers(e) else { return nil }
        let shown = shown(e)
        guard shown.running || e.style.scrub != nil else { return nil }
        if shown.running { again(1.0 / 60) }
        return shown.look
    }

    func shown(_ e: Element) -> (look: Shown, running: Bool) {
        let s = e.style
        return animations.shown(e, Shown(frame: e.frame, padding: Self.stretches(e) ? s.padding : Insets(), opacity: Look.opacity(e), turn: Turn(e), radii: Radii(s, e.frame.size), fill: fill(e), border: Double(s.borderWidth),
                                         edge: Tone(color: s.borderColor, ink: s.borderWidth > 0 ? palette.ink(s.borderColor, "separator") : nil)), palette: palette, reduced: reducesMotion)
    }

    private static func stretches(_ e: Element) -> Bool {
        switch e.kind {
        case .image, .svg, .media, .divider, .progress: return true
        default: return false
        }
    }

    private func contentBounds(_ e: Element, _ bounds: CGRect) -> CGRect {
        if Self.stretches(e) { return bounds }
        switch e.kind {
        case .text:
            let x = e.style.textAlign == .center ? (bounds.width - e.frame.width) / 2 : e.style.textAlign == .end ? bounds.width - e.frame.width : 0
            return CGRect(x: x, y: (bounds.height - e.frame.height) / 2, width: e.frame.width, height: e.frame.height)
        default: return CGRect(origin: .zero, size: e.frame.size)
        }
    }

    private func fill(_ e: Element) -> Tone {
        let s = e.style
        if s.pathData.isEmpty, pressLook === e, let press = s.pressColor { return Tone(color: press, ink: palette.ink(press, "highlight"), state: true) }
        if s.pathData.isEmpty, let hovered, let hover = s.hoverColor, !s.disabled, below(e, hovered), let ink = palette.ink(hover) { return Tone(color: hover, ink: ink, state: true) }
        switch e.kind {
        case .circle, .rect: return Tone(color: s.background ?? s.foreground, ink: palette.ink(s.background ?? s.foreground))
        case .textField: return Tone(color: s.background, ink: nativeControls.contains(.textField) ? palette.ink(s.background) : palette.ink(s.background, "surface"))
        case .searchField: return Tone(color: s.background, ink: palette.ink(s.background, "searchField"))
        case .divider, .slider, .progress, .toggle, .segments, .stepSlider, .radialProgress: return Tone()
        default: return Tone(color: s.background, ink: palette.ink(s.background))
        }
    }

    private func shadow(_ e: Element, _ shown: Shown?) -> (dx: Double, dy: Double, radius: Double, ink: Ink, followsContent: Bool)? {
        guard case let .record(r) = e.style.shadowStyle else { return nil }
        let radius = r["radius"]?.asDouble ?? 6
        let ink = palette.ink(r["color"].flatMap { ColorRef($0) }, "black").faded(shown?.shadowOpacity ?? r["opacity"]?.asDouble ?? 0.18)
        return (r["x"]?.asDouble ?? 0, r["y"]?.asDouble ?? radius / 3, radius, ink, !e.style.pathData.isEmpty || r["path"] == .bool(false))
    }

    private func box(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ shown: Shown? = nil, resting: Affine, in visible: Area) -> (() -> Void)? {
        let s = e.style
        if e.kind == .searchField, s.stripWheel { return nil }
        var radii = radii
        if e.kind == .textField, radii.isZero { radii = Radii(6).clamped(bounds.size) }
        if e.kind == .searchField, radii.isZero { radii = Radii(Double(bounds.height) / 2) }
        if let shadow = shadow(e, shown) {
            if !shadow.followsContent { c.shadow(bounds, radii, dx: shadow.dx, dy: shadow.dy, blur: shadow.radius, shadow.ink) }
        } else if s.shadow > 0 {
            c.shadow(bounds, radii, dx: 0, dy: Double(s.shadow) / 3, blur: Double(s.shadow), Ink(0, 0, 0, shown?.shadowOpacity ?? 0.18))
        }
        let look = glass.enabled && glassSegments(e) == nil ? glassLook(e) : nil
        if !s.pathData.isEmpty {
            if look == nil { flatOutline(e, c, bounds, frame: shown?.pathFrame) }
            path(e, c, bounds, shown)
            if let look { glassPath(e, look, c, resting, bounds, shown) }
            return nil
        }
        let stencil = s.mask.fields?["image"]?.asString.flatMap { images.picture($0) }
        let shader = e.kind == .rect && stencil == nil ? ShaderFill(s.shader) : nil
        let gradient = shader == nil ? Self.gradient(s.gradient, bounds, palette, shown: shown) : nil
        #if os(Android)
        if let gradient, let tint = gradient.stops.first?.ink, gradient.stops.allSatisfy({ $0.ink == tint }),
           let parent = e.parent, parent.style.mask.asString == "content", parent.children.count == 2,
           let mask = parent.children.first(where: { $0.style.maskContent }) {
            var names = Set<String>()
            mask.forEachDescendant { child in
                if !child.style.hidden, !child.style.image.isEmpty { names.insert(child.style.image) }
            }
            if names.count == 1, let name = names.first, case let .vector(vector, _)? = images.art(name) {
                c.vector(vector, bounds, current: tint, tint: tint)
                return nil
            }
        }
        #endif
        let wallpaper = shader == nil && look == nil ? Wallpaper(s.gradient, palette) : nil
        let shimmer = shader == nil && look == nil ? Shimmer(s.gradient, palette, bounds.size) : nil
        let ink = gradient == nil && shader == nil && wallpaper == nil ? (shown?.fill ?? fill(e)).ink : nil
        let backdrop = s.desktopBackdrop, isFlat = look == nil && !(e.kind == .segments && glassSegments(e) != nil), baked = isFlat && GlassLook.isBaked(backdrop)
        if baked {
            if let ink, stencil == nil { c.fill(bounds, radii, ink) }
            BakedGlass(backdrop, palette, corner: Double(s.cornerRadius), size: bounds.size).paint(c, bounds)
        } else if s.backdrop != .null, isFlat {
            let blurred = Backdrop(s.backdrop, palette).map { c.backdrop($0, bounds, radii) } ?? false
            if !blurred, backdrop != .null { surface(backdrop, c, bounds, radii) }
        }
        if let ink, let mask = s.mask.fields, let id = stencil {
            let scale = max(1, mask["assetScale"]?.asDouble ?? 1)
            slices(id, CGSize(width: Double(loom_image_width(id)) / scale, height: Double(loom_image_height(id)) / scale), mask["slice"]?.asString ?? "", c, bounds, ink)
            return nil
        }
        if e.kind == .rect, fill(shader, e, c, bounds, radii, in: visible) { again(1.0 / 60) }
        let sides = s.borderSides.fields
        let border = sides == nil && e.kind != .segments ? shown?.border ?? Double(s.borderWidth) : 0
        let edge = border > 0 ? shown?.edge.ink ?? palette.ink(s.borderColor, "separator") : .clear
        if let look {
            glassFill(e, look, c, resting, bounds, radii, shown, ink, gradient: gradient, border: 0, borderInk: .clear)
        } else if let wallpaper {
            paint(wallpaper, e, c, bounds, radii)
        } else if let shimmer {
            shimmer.paint(c, bounds, radii, at: time)
            if let next = shimmer.nextFrame(at: time), !c.t.area(bounds).shared(visible).isEmpty { again(next) }
        } else {
            c.fill(bounds, radii, baked ? nil : ink, gradient: gradient)
        }
        guard let sides else {
            guard border > 0 else { return nil }
            let values = s.dash.asList ?? s.dash.fields?["pattern"]?.asList ?? s.dash.fields?["value"]?.asList ?? []
            let pattern = values.compactMap { value -> Double? in
                guard let length = value.asDouble, length.isFinite, length >= 0 else { return nil }
                return length
            }
            guard let dash = Self.borderIntervals(pattern) else { return nil }
            return { c.fill(bounds, radii, nil, border: border, borderInk: edge, dash: dash) }
        }
        let line = shown?.edge.ink ?? palette.ink(s.borderColor, "separator")
        func side(_ name: String, within space: CGFloat) -> CGFloat {
            min(space, max(0, CGFloat(sides[name]?.asDouble ?? 0)))
        }
        let top = side("top", within: bounds.height)
        let bottom = side("bottom", within: bounds.height - top)
        let leading = side("leading", within: bounds.width)
        let trailing = side("trailing", within: bounds.width - leading)
        let middle = bounds.height - top - bottom
        let paintSides: (Canvas) -> Void = { canvas in
            if top > 0 { canvas.fill(CGRect(x: 0, y: 0, width: bounds.width, height: top), line) }
            if bottom > 0 { canvas.fill(CGRect(x: 0, y: bounds.height - bottom, width: bounds.width, height: bottom), line) }
            guard middle > 0 else { return }
            if leading > 0 { canvas.fill(CGRect(x: 0, y: top, width: leading, height: middle), line) }
            if trailing > 0 { canvas.fill(CGRect(x: bounds.width - trailing, y: top, width: trailing, height: middle), line) }
        }
        return {
            if !radii.isZero, e.style.clip {
                c.clipping(bounds, radii, paintSides)
            } else {
                paintSides(c)
            }
        }
    }

    static func borderIntervals(_ pattern: [Double]) -> [Double]? {
        guard pattern.contains(0) else { return pattern }
        var intervals: [Double] = []
        for _ in 0..<(pattern.count.isMultiple(of: 2) ? 1 : 2) {
            for length in pattern {
                if intervals.count >= 2, intervals.last == 0 {
                    intervals.removeLast()
                    intervals[intervals.count - 1] += length
                } else {
                    intervals.append(length)
                }
            }
        }
        if intervals.count == 2 {
            if intervals[1] == 0 { return [] }
            if intervals[0] == 0 { return nil }
        }
        return intervals
    }

    func surface(_ value: Value, _ c: Canvas, _ bounds: CGRect, _ own: Radii) {
        let fields = value.fields ?? [:]
        var radii = own
        if radii.isZero, let radius = (fields["radius"] ?? fields["cornerRadius"])?.asDouble { radii = Radii(radius).clamped(bounds.size) }
        guard value.asString == "glass" || fields["material"]?.text == "glass" || fields["tint"] != nil else {
            c.fill(bounds, radii, palette.ink(.token("elevatedBackground"), "card").faded(0.9))
            return
        }
        let coat = panel(fields)
        if fields["shadow"]?.isTruthy ?? true { c.shadow(bounds, radii, dx: 0, dy: 1, blur: 6, Ink(0, 0, 0, 0.12)) }
        c.fill(bounds, radii, coat.fill, border: coat.line == nil ? 0 : 0.5, borderInk: coat.line ?? Ink.clear)
    }

    func panel(_ fields: [String: Value]) -> (fill: Ink, line: Ink?) {
        flatPanels += 1
        let look = fields["appearance"]?.text
        let dark = look == "dark" || (look != "light" && palette.isDark)
        let alpha = fields["tintAlpha"]?.asDouble
        let tint: Ink
        if let parts = fields["tint"]?.asList?.compactMap(\.asDouble), parts.count >= 3 {
            tint = Ink(parts[0], parts[1], parts[2], parts.count > 3 ? parts[3] : 1)
        } else if let named = fields["tint"], named != .null {
            tint = palette.ink(ColorRef(named), "card")
        } else {
            tint = palette.ink(.token("card"), "card").opaque(0.3)
        }
        let coat = alpha.map(tint.opaque) ?? tint
        let base = dark ? Ink(0.17, 0.17, 0.18) : Ink(1, 1, 1)
        let border = fields["border"]?.isTruthy ?? true
        let line = dark ? Ink(1, 1, 1, 0.12) : Ink(0, 0, 0, 0.06)
        return (base.mixed(coat.opaque(1), coat.a).opaque(dark ? 0.94 : 0.97), border ? line : nil)
    }

    static func gradient(_ value: Value, _ bounds: CGRect, _ palette: Palette, shown: Shown? = nil) -> Gradient? {
        guard case let .record(g) = value, case let .list(items)? = g["colors"], !items.isEmpty else { return nil }
        var inks = shown?.gradientColors ?? items.map { palette.ink(ColorRef($0), "clear") }
        if inks.count == 1 { inks.append(inks[0]) }
        var places = shown?.gradientStops ?? (g["stops"] ?? g["locations"])?.asList?.compactMap(\.asDouble) ?? []
        if places.count != inks.count { places = inks.indices.map { Double($0) / Double(inks.count - 1) } }
        #if !os(Android)
        if g["type"]?.asString == "conic" {
            func unit(_ name: String) -> CGPoint? {
                guard let xy = g[name]?.asList, xy.count == 2, let x = xy[0].asDouble, let y = xy[1].asDouble,
                      Float(x).isFinite, Float(y).isFinite else { return nil }
                return CGPoint(x: x, y: y)
            }
            let center = unit("center") ?? unit("start") ?? CGPoint(x: 0.5, y: 0.5)
            let angle: Double
            if shown?.gradientAngle == nil, g["startAngle"] == nil, let end = unit("end") {
                angle = atan2(Double(end.y - center.y), Double(end.x - center.x))
            } else {
                let a = shown?.gradientAngle ?? g["startAngle"]?.asDouble ?? 0
                angle = a.isFinite && a.truncatingRemainder(dividingBy: 2 * .pi) != 0 ? atan2(sin(a), cos(a)) : 0
            }
            return Gradient(stops: zip(places, inks).map { ($0, $1) }, angle: angle, conic: center)
        }
        #endif
        for i in inks.indices where inks[i].a == 0 {
            let near = inks.indices.contains(i - 1) && inks[i - 1].a > 0 ? inks[i - 1] : inks.indices.contains(i + 1) ? inks[i + 1] : inks[i]
            inks[i] = near.opaque(0)
        }
        func point(_ name: String) -> CGPoint? {
            guard let xy = g[name]?.asList, xy.count == 2, let x = xy[0].asDouble, let y = xy[1].asDouble else { return nil }
            return CGPoint(x: x * Double(bounds.width), y: y * Double(bounds.height))
        }
        let w = Double(bounds.width), h = Double(bounds.height)
        if g["type"]?.asString == "radial" {
            let center = point("start") ?? CGPoint(x: w / 2, y: h / 2), end = point("end") ?? CGPoint(x: w, y: h)
            return Gradient(stops: zip(places, inks).map { ($0, $1) }, angle: 0, radial: (center, CGSize(width: abs(end.x - center.x), height: abs(end.y - center.y))))
        }
        var from = point("start"), to = point("end")
        if from == nil || to == nil {
            let angle = (g["angle"]?.asDouble ?? 90) * .pi / 180
            from = CGPoint(x: (0.5 - cos(angle) / 2) * w, y: (0.5 - sin(angle) / 2) * h)
            to = CGPoint(x: (0.5 + cos(angle) / 2) * w, y: (0.5 + sin(angle) / 2) * h)
        }
        guard let from, let to else { return nil }
        return linear(from, to, zip(places, inks).map { ($0, $1) }, bounds.size)
    }

    static func linear(_ from: CGPoint, _ to: CGPoint, _ stops: [(at: Double, ink: Ink)], _ size: CGSize) -> Gradient? {
        guard let last = stops.last?.ink else { return nil }
        let w = Double(size.width), h = Double(size.height)
        let dx = Double(to.x - from.x), dy = Double(to.y - from.y), length = hypot(dx, dy)
        guard length > 0 else { return Gradient(stops: [(0, last), (1, last)], angle: 180) }
        let ux = dx / length, uy = dy / length, span = max(0.001, abs(ux) * w + abs(uy) * h)
        let offset = Double(from.x) * ux + Double(from.y) * uy - (w / 2 * ux + h / 2 * uy - span / 2)
        return Gradient(stops: stops.map { ((offset + $0.at * length) / span, $0.ink) }, angle: atan2(dy, dx) * 180 / .pi + 90)
    }

    func outline(_ e: Element, _ c: Canvas, _ bounds: CGRect, frame: PathFrame? = nil) -> (VectorContent, VectorNode, Canvas)? {
        let s = e.style
        guard let vector = images.path(s.pathData), let node = vector.content.nodes.first(where: { !$0.group && $0.verbCount > 0 }), let box = vector.content.box(node) else { return nil }
        var inner = c
        if s.contentMode != "original", box.width > 0 || box.height > 0 {
            let k = min(box.width > 0 ? Double(bounds.width / box.width) : .infinity, box.height > 0 ? Double(bounds.height / box.height) : .infinity)
            let dx = (Double(bounds.width) - Double(box.width) * k) / 2, dy = (Double(bounds.height) - Double(box.height) * k) / 2
            inner.t = Affine.translation(-Double(box.minX), -Double(box.minY)).then(.scale(k, k)).then(.translation(dx, dy)).then(c.t)
        }
        return (frame?.content ?? vector.content, frame?.node ?? node, inner)
    }

    private func path(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ shown: Shown?) {
        let s = e.style
        guard let (vector, node, inner) = outline(e, c, bounds, frame: shown?.pathFrame) else { return }
        if let ink = shown?.fill.ink ?? palette.ink(s.background ?? s.foreground) {
            loom_path_begin()
            inner.trace(vector, node)
            loom_path_fill(ink.faded(c.alpha).packed, s.fillRule == "evenOdd")
        }
        let border = shown?.border ?? Double(s.borderWidth)
        guard border > 0 else { return }
        loom_path_begin()
        let lengths = (s.dash.asList ?? s.dash.fields?["pattern"]?.asList ?? s.dash.fields?["value"]?.asList ?? []).compactMap(\.asDouble)
        let phase = shown?.dashPhase ?? s.dash.fields?["phase"]?.asDouble ?? 0
        let dash = StrokeDash(lengths, phase: phase, scale: c.t.magnitude / inner.t.magnitude)
        let trim = shown?.pathStroke ?? StrokeTrim(s.stroke)
        let complete = inner.trace(vector, node, stroke: trim, dash: dash)
        if !complete {
            loom_path_begin()
            inner.trace(vector, node, stroke: trim)
        }
        if dash == nil || !complete {
            for length in lengths { loom_path_dash(Float(length * c.t.magnitude)) }
        }
        let caps = ["butt": 0, "round": 1, "square": 2], joins = ["miter": 0, "round": 1, "bevel": 2]
        loom_path_stroke((shown?.edge.ink ?? palette.ink(s.borderColor, "separator")).faded(c.alpha).packed, Float(border * c.t.magnitude), UInt32(caps[s.lineCap] ?? 0), UInt32(joins[s.lineJoin] ?? 0))
    }

    private func content(_ e: Element, _ look: Look, _ c: Canvas, _ bounds: CGRect, _ padding: Insets, _ radii: Radii, _ visible: Area, _ shown: Shown?) {
        let s = e.style
        let inner = CGRect(x: padding.leading, y: padding.top, width: max(0, bounds.width - padding.horizontal), height: max(0, bounds.height - padding.top - padding.bottom))
        switch e.kind {
        case .text: text(e, look, c, inner)
        case .image:
            picture(e, look, c, inner, s.clip ? radii : Radii(), blur: shown?.blur ?? look.blur)
            if !s.checkmark.isEmpty { checkmark(e, look, c, inner, turn: turn) }
        case .svg:
            if let vector = s.vector { c.vector(vector, inner, current: palette.ink(e.effectiveForeground, "text"), tint: palette.ink(s.tint)) }
        case .media: media(e, c, inner, radii)
        case .divider: divider(e, c, inner, shown?.dividerInk)
        case .toggle: toggle(e, c, bounds)
        case .segments: if !drawGlassSegments(e, c) { segments(e, c) }
        case .slider: slider(e, c, inner)
        case .stepSlider: steps(e, c)
        case .progress: progress(e, c, inner)
        case .spinner, .infiniteProgress: spinner(e, c, inner)
        case .radialProgress: radial(e, c, bounds)
        case .pieChart: pieChart(e, c, bounds)
        case .fireTimer: fireTimer(e, c, bounds)
        case .waveform: waveform(e, c, inner)
        case .storyRing: stories(e, look, c, bounds)
        case .textField, .searchField, .tokenField: input(e, c, bounds)
        case .codeField: code(e, c)
        case .colorPicker: ColorPicker.of(e).paint(c, bounds, clip: s.clip ? radii : nil)
        case .chart: chart(e, c, bounds)
        case .chartPreview: chartPreview(e, c, bounds)
        case .chartLegend: chartLegend(e, c, bounds)
        case .particles: particles(e, c, bounds, Particles.of(e))
        case .voiceBlob: voiceBlob(e, c, bounds, visible)
        case .timePicker: if look.clips { c.clipping(bounds, Radii()) { timePicker(e, $0) } } else { timePicker(e, c) }
        case .glassWave: if glassWave(e, c, bounds) { again(1.0 / 60) }
        case .scene3D:
            Log.note("no drawing for \(e.kind)")
        default: break
        }
    }

    private func particles(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ particles: Particles) {
        if particles.update(e, palette, time, in: bounds.size) { again(Particles.frame) }
        for (cell, range) in particles.ranges.enumerated() where !range.isEmpty {
            let name = particles.names[cell], side = CGSize(width: particles.sides[cell], height: particles.sides[cell])
            let art = name.isEmpty ? nil : images.art(name), base = name.isEmpty ? side : images.size(name) ?? side
            for spark in particles.sparks[range] {
                let ink = spark.ink.opaque(1), tint = particles.tinted[cell] ? ink : nil
                let size = CGSize(width: base.width * spark.scale, height: base.height * spark.scale)
                let rect = CGRect(x: spark.x - size.width / 2, y: spark.y - size.height / 2, width: size.width, height: size.height)
                switch art {
                case let .vector(vector, icon)?:
                    var rotated = c
                    rotated.alpha *= spark.ink.a
                    rotated.t = Affine.translation(-spark.x, -spark.y).then(.rotation(spark.turn)).then(.translation(spark.x, spark.y)).then(c.t)
                    rotated.vector(vector, rect, current: ink, tint: tint ?? icon.tint.flatMap { ColorRef(string: $0) }.map { palette.ink($0, "text") })
                case let .bitmap(id, _)?:
                    var faded = c
                    faded.alpha *= spark.ink.a
                    _ = faded.image(id, rect, picture: rect, Radii(), time: time, tint: tint)
                case nil:
                    c.fill(rect, Radii(Double(min(size.width, size.height)) / 2), spark.ink)
                }
            }
        }
    }

    private func text(_ e: Element, _ look: Look, _ c: Canvas, _ inner: CGRect) {
        let s = e.style, text = look.text(e, type, width: inner.width), content = text.content, block = text.block
        let dy = max(0, Double((inner.height - block.size.height) / 2).rounded())
        let y = Double(inner.minY) + dy, x = Double(inner.minX)
        if let selection, selection.element === e {
            for rect in type.placed(e).rects(selection.range) { c.fill(rect, palette.ink(.token("accent"), "accent").faded(0.3)) }
        }
        let placed = Typesetter.Placed(content: content, block: block, align: s.textAlign, width: Double(inner.width), origin: CGPoint(x: x, y: y))
        guard let shown = look.changes else { return draw(placed, e, c) }
        if shown.show(placed, e, type, turn: turn, reducesMotion: reducesMotion, moves: animations.moves(e), at: time) { contentSteps += 1 }
        if let roll = shown.roll {
            c.backgrounds(of: placed)
            for glyph in roll.glyphs(at: time) where glyph.pose.opacity > 0 { draw(glyph, of: placed, c) }
        } else if let swap = shown.swap {
            for (old, pose) in swap.leaving(at: time) {
                draw(old.placed, e, c.moved(Double(old.origin.x - shown.frame.minX), Double(old.origin.y - shown.frame.minY) + pose.offset * Double(e.frame.height), opacity: pose.opacity))
            }
            let pose = swap.entering(at: time)
            if pose.opacity > 0 { draw(placed, e, c.moved(0, pose.offset * Double(e.frame.height), opacity: pose.opacity)) }
        } else {
            return draw(placed, e, c)
        }
        contentSteps += 1
        again(1.0 / 60)
    }

    func draw(_ glyph: LoomCounterRoll.Glyph, of placed: Typesetter.Placed, _ c: Canvas) {
        guard var span = placed.content.spans.first, let baseline = placed.block.baselines.first else { return }
        span.text = glyph.text
        let block = type.block(Typesetter.Key(spans: [span], width: .infinity, limit: 1, lineHeight: placed.content.lineHeight, secret: placed.content.secret))
        let left = Double(placed.origin.x) + placed.block.lead(0, width: placed.width, align: placed.align) + glyph.x
        let x = left + glyph.advance / 2, y = Double(placed.origin.y) + baseline - span.face.size * Self.capHeight / 2
        var c = c.moved(0, glyph.pose.offset * (placed.block.ascent + placed.block.descent), opacity: glyph.pose.opacity)
        c.t = Affine.translation(-x, -y).then(.scale(glyph.pose.scale, glyph.pose.scale)).then(.translation(x, y)).then(c.t)
        c.text(block, x: left, y: Double(placed.origin.y) + baseline - (block.baselines.first ?? baseline), width: glyph.advance, align: .start, tint: placed.content.tint)
    }

    private static let capHeight = 0.7

    func draw(_ placed: Typesetter.Placed, _ e: Element, _ c: Canvas) {
        let block = placed.block, x = placed.origin.x, y = placed.origin.y
        quotes(placed, c)
        c.backgrounds(of: placed)
        c.text(block, x: Double(x), y: Double(y), width: placed.width, align: placed.align, tint: placed.content.tint)
        dust(e, c, placed.content, block, placed.origin, placed.width)
        block.forEachImageRect(placed.content.marks, origin: { line in
            CGPoint(x: block.lead(line, width: placed.width, align: placed.align), y: 0)
        }) { name, rect, shown, height in
            var c = c
            c.alpha *= shown
            let height: Double = height ?? min(rect.width, rect.height * 1.25)
            image(e, face(e, name), c, CGRect(x: x + rect.minX, y: y + rect.midY - height / 2, width: rect.width, height: height), Radii())
        }
    }

    private func dust(_ e: Element, _ c: Canvas, _ content: Typesetter.Content, _ block: TextBlock, _ origin: CGPoint, _ width: Double) {
        let hidden = content.marks.filter { $0.spoiler && $0.shown < 1 }
        guard let shown = hidden.first?.shown else { return }
        let rects = hidden.flatMap { mark in
            block.rects(mark.start, mark.end) { CGPoint(x: Double(origin.x) + block.lead($0, width: width, align: e.style.textAlign), y: Double(origin.y)) }
        }
        Dust(rects, on: c, in: window).paint(c, palette.ink(e.effectiveForeground, "text").faded(1 - shown), time: dustTime)
        if shown > 0 { again(1.0 / 60) } else if active { again(Dust.frame) }
    }

    private func blursItself(_ e: Element) -> Bool {
        guard e.kind == .image, case .bitmap = images.art(e.style.image) else { return false }
        return !e.style.contentMode.hasPrefix("slice") && !e.style.contentMode.hasPrefix("nine")
    }

    private func picture(_ e: Element, _ look: Look, _ c: Canvas, _ rect: CGRect, _ radii: Radii, blur: Double) {
        let next = face(e, e.style.image)
        guard let shown = look.changes else { return image(e, next, c, rect, radii, blur: blur) }
        if shown.show(next, e, images, turn: turn, at: time) { contentSteps += 1 }
        guard let swap = shown.fade else { return image(e, shown.face ?? next, c, rect, radii, blur: blur) }
        for (old, pose) in swap.leaving(at: time) { image(e, old, c.moved(0, 0, opacity: pose.opacity), rect, radii, blur: blur) }
        let entering = swap.entering(at: time).opacity
        if entering > 0 { image(e, shown.face ?? next, c.moved(0, 0, opacity: entering), rect, radii, blur: blur) }
        contentSteps += 1
        again(1.0 / 60)
    }

    func face(_ e: Element, _ name: String) -> ShownContent.Face {
        let s = e.style
        var name = name, tint = palette.ink(s.tint)
        if s.hasStateContent {
            if pressLook != nil, below(pressLook, e) {
                if !s.pressImage.isEmpty { name = s.pressImage }
                tint = palette.ink(s.pressTint) ?? tint
            } else if let target = target(e), let hovered, below(target, hovered) {
                if !s.hoverImage.isEmpty { name = s.hoverImage }
                tint = palette.ink(s.hoverTint) ?? tint
            }
        }
        if case let .record(symbol) = s.symbol, Images.isSymbol(name), images.art(name) == nil {
            name = symbol["fallback"]?.asString ?? ""
            tint = tint ?? palette.ink(e.effectiveForeground, "accent")
        }
        return ShownContent.Face(name: name, tint: tint)
    }

    func image(_ e: Element, _ face: ShownContent.Face, _ c: Canvas, _ rect: CGRect, _ radii: Radii, blur: Double? = nil) {
        let s = e.style, name = face.name
        let tint = face.tint ?? (images.takesInk(name) && !s.originalColors ? palette.ink(e.effectiveForeground, "accent") : nil)
        guard !name.isEmpty, rect.width > 0, rect.height > 0 else { return }
        draw(name, c, rect, radii, mode: s.contentMode, current: palette.ink(e.effectiveForeground, "text"), tint: tint, blur: blur ?? look(e).blur)
    }

    func draw(_ name: String, _ c: Canvas, _ rect: CGRect, _ radii: Radii, mode: String, current: Ink, tint: Ink?, blur: Double = 0) {
        if art?(name, c.unturned, rect) == true { return }
        switch images.art(name) {
        case let .vector(vector, icon)?:
            func body(_ c: Canvas) {
                var c = c
                let size = images.size(name) ?? vector.size
                var placed = Self.placed(size, in: rect, mode: mode)
                if mode == "stretch", size.width > 0, size.height > 0 {
                    c.t = Affine.scale(Double(rect.width / size.width), Double(rect.height / size.height)).then(.translation(Double(rect.minX), Double(rect.minY))).then(c.t)
                    placed = CGRect(origin: .zero, size: size)
                }
                if let base = icon.base {
                    let k = placed.width / CGFloat(base.side), plate = placed.insetBy(dx: k * CGFloat(base.inset), dy: k * CGFloat(base.inset))
                    let radius = base.shape == "circle" ? Double(plate.width) / 2 : base.shape == "round" ? Double(k) * 5 : 0
                    c.fill(plate, Radii(radius), palette.ink(base.color))
                    placed = CGRect(x: placed.midX - vector.size.width * k / 2, y: placed.midY - vector.size.height * k / 2, width: vector.size.width * k, height: vector.size.height * k)
                }
                if icon.flip == true || icon.mirror == true {
                    let x = Double(placed.midX), y = Double(placed.midY)
                    c.t = Affine.translation(-x, -y).then(.scale(icon.mirror == true ? -1 : 1, icon.flip == true ? -1 : 1)).then(.translation(x, y)).then(c.t)
                }
                c.vector(vector, placed, current: current, tint: tint ?? icon.tint.flatMap { ColorRef(string: $0) }.map { palette.ink($0, "text") })
            }
            if mode == "fill" || mode == "center" { c.clipping(rect, radii, body) } else { body(c) }
        case let .bitmap(id, scale)?:
            let size = CGSize(width: Double(loom_image_width(id)) / scale, height: Double(loom_image_height(id)) / scale)
            let soft = blur > 0 && !mode.hasPrefix("slice") && !mode.hasPrefix("nine") && c.blurred(id, rect, picture: Self.placed(size, in: rect, mode: mode), radius: blur, time: time, tint: tint)
            if mode.hasPrefix("slice") || mode.hasPrefix("nine"), size.width > 0 {
                slices(id, size, mode, c, rect, tint)
            } else if !soft, !c.image(id, rect, picture: Self.placed(size, in: rect, mode: mode), radii, time: time, tint: tint) {
                placeholder(name, c, rect, radii)
            }
            if loom_image_duration(id) > 0, loom_image_frame_count(id) > 1 { again(1.0 / 60) }
        case nil: placeholder(name, c, rect, radii)
        }
    }

    private func target(_ e: Element) -> Element? {
        var p: Element? = e
        while let x = p {
            if x.kind == .button || x.style.onTap != nil { return x }
            p = x.parent
        }
        return nil
    }

    private static func placed(_ size: CGSize, in rect: CGRect, mode: String) -> CGRect {
        guard size.width > 0, size.height > 0, mode != "stretch" else { return rect }
        let fit = min(rect.width / size.width, rect.height / size.height), fill = max(rect.width / size.width, rect.height / size.height)
        let k = mode == "fill" ? fill : mode == "center" || mode == "original" ? 1 : fit
        return CGRect(x: rect.midX - size.width * k / 2, y: rect.midY - size.height * k / 2, width: size.width * k, height: size.height * k)
    }

    private func slices(_ id: UInt32, _ size: CGSize, _ mode: String, _ c: Canvas, _ rect: CGRect, _ tint: Ink?) {
        let v = mode.drop { !$0.isNumber }.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }.map { CGFloat($0) }
        let insets = v.count == 4 ? v : v.count == 2 ? [v[0], v[1], v[0], v[1]] : Array(repeating: v.first ?? 0, count: 4)
        let left = min(insets[1], size.width), right = min(insets[3], size.width - left), top = min(insets[0], size.height), bottom = min(insets[2], size.height - top)
        let sx = [0, left, size.width - right, size.width], sy = [0, top, size.height - bottom, size.height]
        let dx = [rect.minX, rect.minX + left, rect.maxX - right, rect.maxX], dy = [rect.minY, rect.minY + top, rect.maxY - bottom, rect.maxY]
        for row in 0..<3 {
            for column in 0..<3 {
                let w = sx[column + 1] - sx[column], h = sy[row + 1] - sy[row]
                let part = CGRect(x: dx[column], y: dy[row], width: dx[column + 1] - dx[column], height: dy[row + 1] - dy[row])
                guard w > 0, h > 0, part.width > 0, part.height > 0 else { continue }
                let kx = part.width / w, ky = part.height / h
                let picture = CGRect(x: part.minX - sx[column] * kx, y: part.minY - sy[row] * ky, width: size.width * kx, height: size.height * ky)
                _ = c.image(id, part, picture: picture, Radii(), time: time, tint: tint)
            }
        }
    }

    private static let pairs: [(UInt32, UInt32)] = [(0xff885e, 0xff516a), (0xffcd6a, 0xffa85c), (0x82b1ff, 0x665fff), (0xa0de7e, 0x54cb68), (0x53edd6, 0x28c9b7), (0x72d5fd, 0x2a9ef1), (0xe0a2f3, 0xd669ed)]

    private enum Stand {
        case empty
        case track
        case person(Gradient, initials: String)

        init(_ name: String) {
            guard name.contains("avatar") || name.contains("photo") || name.contains("peer") else {
                self = name.hasPrefix("icon.") ? .empty : .track
                return
            }
            let hash = name.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
            let pair = Painter.pairs[Int(hash % UInt32(Painter.pairs.count))]
            let gradient = Gradient(stops: [(0, Ink(rgb: pair.0)), (1, Ink(rgb: pair.1))], angle: 180)
            guard let mark = name.firstIndex(of: ":"), name.hasPrefix("avatar") else {
                self = .person(gradient, initials: "")
                return
            }
            self = .person(gradient, initials: name[name.index(after: mark)...].split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
        }
    }

    private func stand(_ name: String) -> Stand {
        if let known = stands[name] { return known }
        if stands.count >= 1024 { stands.removeAll() }
        let made = Stand(name)
        stands[name] = made
        return made
    }

    private func placeholder(_ name: String, _ c: Canvas, _ rect: CGRect, _ radii: Radii) {
        switch stand(name) {
        case .empty: break
        case .track: c.fill(rect, radii, palette.ink(.token("track"), "track").faded(0.6))
        case let .person(gradient, initials):
            let round = abs(rect.width - rect.height) < 1 && radii.isZero ? Radii(Double(rect.width) / 2) : radii
            c.fill(rect, round, nil, gradient: gradient)
            guard !initials.isEmpty else { return }
            let block = type.line(initials, Face(family: Palette.rounded, size: (Double(rect.height) * 0.42).rounded(), weight: 600), Ink(1, 1, 1))
            c.text(block, x: Double(rect.minX), y: Double(rect.midY) - Double(block.size.height) / 2, width: Double(rect.width), align: .center)
        }
    }

    static func source(_ e: Element) -> String { e.style.image.isEmpty ? e.style.text : e.style.image }

    private func media(_ e: Element, _ c: Canvas, _ rect: CGRect, _ radii: Radii) {
        let name = Self.source(e)
        if embed?(name, e, c, rect, radii) == true || art?(name, c.unturned, rect) == true { return }
        guard let id = images.picture(name) else {
            if name.hasPrefix("chat-reaction-emoji:") {
                let block = type.line(String(name.dropFirst(20)), Face(family: Palette.system, size: Double(rect.height) * 0.86, weight: 400), Ink(0, 0, 0))
                c.text(block, x: Double(rect.midX) - Double(block.size.width) / 2, y: Double(rect.midY) - Double(block.size.height) / 2, width: Double(block.size.width), align: .start)
                return
            }
            Log.missing("media", name)
            placeholder(name, c, rect, radii)
            return
        }
        let size = CGSize(width: Double(loom_image_width(id)), height: Double(loom_image_height(id)))
        if !c.image(id, rect, picture: Self.placed(size, in: rect, mode: e.style.contentMode.isEmpty ? "fill" : e.style.contentMode), radii, time: time, tint: palette.ink(e.style.tint)) {
            placeholder(name, c, rect, radii)
        }
        if loom_image_duration(id) > 0, loom_image_frame_count(id) > 1 { again(1.0 / 60) }
    }

    private func divider(_ e: Element, _ c: Canvas, _ slot: CGRect, _ animated: Ink?) {
        let ink = animated ?? palette.ink(e.style.foreground ?? e.style.background, "separator")
        let hair: CGFloat = 0.5
        if e.layoutParentKind == .hstack {
            c.fill(CGRect(x: slot.minX, y: slot.minY, width: min(slot.width, max(hair, slot.width >= 1 && e.style.width != nil ? slot.width : hair)), height: slot.height), ink)
        } else {
            let height = e.style.height ?? hair
            c.fill(CGRect(x: slot.minX, y: slot.maxY - min(slot.height, height), width: slot.width, height: min(slot.height, height)), ink)
        }
    }

    private func toggle(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let drag = toggleDrag.flatMap { $0.element === e && $0.motion.isDragged ? $0.motion : nil }
        let on = drag?.side ?? (e.style.value != 0)
        let k = max(0, min(bounds.width / 44, bounds.height / 24))
        let disabled = e.style.disabled
        let track = CGRect(x: bounds.midX - 22 * k, y: bounds.midY - 10 * k, width: 44 * k, height: 20 * k)
        let ink = disabled ? palette.ink(e.style.disabledTint, "disabledTrack") : on ? palette.ink(e.style.tint, "accent") : palette.ink(e.style.offTint, "toggleOff")
        c.fill(track, Radii(Double(track.height) / 2), ink)
        var knob = CGRect(x: track.minX + (on ? 16 : 2) * k + (drag?.offset ?? 0), y: track.minY + 2 * k, width: 26 * k, height: 16 * k)
        if let lens = liveLens(e) {
            lens.select(on)
            let shift = lens.slid(at: GlassClock.now()) * Double(14 * k) + lens.offset
            knob.origin.x = track.minX + 2 * k + CGFloat(shift)
            if drawLens(lens, e, c, around: CGPoint(x: knob.midX, y: knob.midY)), lens.lifted { return }
        }
        c.shadow(knob, radius: Double(knob.height) / 2, dx: 0, dy: 0.5, blur: 1, Ink(0, 0, 0, 0.2))
        c.fill(knob, Radii(Double(knob.height) / 2), Ink(1, 1, 1, disabled ? 0.6 : 1))
    }

    private static func fraction(_ e: Element) -> CGFloat {
        let s = e.style
        let low = s.minValue, high = s.maxValue
        guard high > low else { return CGFloat(max(0, min(1, s.progress ?? s.value))) }
        return CGFloat(max(0, min(1, ((s.progress ?? s.value) - low) / (high - low))))
    }

    struct KnobSlider {
        let track: CGRect
        let fill: CGRect
        let tick: CGRect?
        let knob: CGRect

        init?(_ e: Element) {
            let s = e.style
            guard e.kind == .slider, !s.vertical, s.lineWidth == nil, let d = s.knob else { return nil }
            let width = max(1, e.frame.width - d)
            let height = e.frame.height
            let span = s.maxValue - s.minValue
            func position(_ value: Double) -> CGFloat {
                let fraction = span > 0 ? max(0, min(1, (value - s.minValue) / span)) : 0
                return d / 2 + width * CGFloat(fraction)
            }
            let current = position(s.value), origin = s.origin.map(position)
            let start = origin ?? d / 2
            let y = floor((height - 2) / 2)
            track = CGRect(x: d / 2, y: y, width: width, height: 2)
            fill = CGRect(x: min(start, current), y: y, width: abs(current - start), height: 2)
            tick = origin.map { CGRect(x: $0 - 2, y: floor((height - 12) / 2), width: 4, height: 12) }
            knob = CGRect(x: current - d / 2, y: floor((height - d) / 2), width: d, height: d)
        }
    }

    private func slider(_ e: Element, _ c: Canvas, _ rect: CGRect) {
        if let slider = KnobSlider(e) {
            let color = palette.ink(e.style.tint ?? e.style.foreground, "accent")
            c.fill(slider.track, palette.ink(e.style.background, "track"))
            c.fill(slider.fill, color)
            if let tick = slider.tick { c.fill(tick, color) }
            let radius = Double(slider.knob.width) / 2
            c.shadow(slider.knob, radius: radius, dx: 0, dy: 0.5, blur: 1.5, Ink(0, 0, 0, 0.5))
            c.fill(slider.knob, Radii(radius), Ink(1, 1, 1))
            return
        }
        let f = scrub.flatMap { $0.element === e ? CGFloat($0.fraction) : nil } ?? Self.fraction(e)
        let tint = palette.ink(e.style.tint, "accent"), off = palette.ink(e.style.offTint, "track")
        if e.style.vertical {
            let x = rect.midX
            c.fill(CGRect(x: x - 2, y: rect.minY, width: 4, height: rect.height), Radii(2), off)
            c.fill(CGRect(x: x - 2, y: rect.maxY - rect.height * f, width: 4, height: rect.height * f), Radii(2), tint)
            c.fill(CGRect(x: x - 8, y: rect.maxY - 8 - (rect.height - 16) * f - 8, width: 16, height: 16), Radii(8), Ink(1, 1, 1))
            return
        }
        let y = rect.midY, knob = CGRect(x: rect.minX + (rect.width - 16) * f, y: y - 8, width: 16, height: 16)
        c.fill(CGRect(x: rect.minX, y: y - 2, width: rect.width, height: 4), Radii(2), off)
        c.fill(CGRect(x: rect.minX, y: y - 2, width: knob.midX - rect.minX, height: 4), Radii(2), tint)
        c.shadow(knob, radius: 8, dx: 0, dy: 1, blur: 2, Ink(0, 0, 0, 0.25))
        c.fill(knob, Radii(8), Ink(1, 1, 1))
    }

    private func progress(_ e: Element, _ c: Canvas, _ rect: CGRect) {
        let radii = Radii(Double(rect.height) / 2)
        c.fill(rect, radii, palette.ink(e.style.background, "track"))
        c.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width * Self.fraction(e), height: rect.height), radii, palette.ink(e.style.tint ?? e.style.foreground, "accent"))
    }

    static func progressArc(_ e: Element, side: Double) -> (radius: Double, width: Double, sweep: Double) {
        let s = e.style
        let width = s.lineWidth.map { Double($0) } ?? max(1.6, 2.25 * side / 50)
        let inset = Double(s.inset) + (s.lineWidth == nil ? 5 : 0)
        let fraction = max(0, min(1, s.progress ?? 0.8))
        return (max(0, side - width - inset) / 2, width, 2 * .pi * fraction)
    }

    private func spinner(_ e: Element, _ c: Canvas, _ rect: CGRect) {
        if e.kind == .spinner {
            spinnerFins(c, rect, palette.ink(DesktopSpinner.colorRef(e), "text"))
            return
        }
        let arc = Self.progressArc(e, side: Double(min(rect.width, rect.height)))
        guard arc.radius > 0, arc.width > 0, arc.sweep > 0 else { return }
        spin(c, rect, radius: arc.radius, width: arc.width, sweep: arc.sweep, palette.ink(e.style.foreground ?? e.style.tint, "accent"))
    }

    func spin(_ c: Canvas, _ rect: CGRect, radius: Double, width: Double, sweep: Double, _ ink: Ink) {
        let from = time.truncatingRemainder(dividingBy: 1) * 2 * .pi
        c.arc(CGPoint(x: rect.midX, y: rect.midY), radius, from, from + sweep, width: width, ink)
        if sweep < 2 * .pi { again(1.0 / 60) }
    }

    private func radial(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let s = e.style, d = bounds.width, half = Double(d) / 2
        let ink = palette.ink(s.foreground ?? s.tint, "white"), lineWidth = s.lineWidth ?? 2
        c.fill(CGRect(x: 0, y: 0, width: d, height: d), Radii(half), palette.ink(s.background))
        func stroke(_ points: [CGPoint], _ width: CGFloat) {
            loom_path_begin()
            c.move(Double(points[0].x), Double(points[0].y))
            for p in points.dropFirst() { c.line(Double(p.x), Double(p.y)) }
            loom_path_stroke(ink.faded(c.alpha).packed, Float(Double(width) * c.t.magnitude), 1, 1)
        }
        func lines(_ g: RadialProgressGlyphGeometry, stem: Bool) {
            for part in stem ? [g.stem, g.first, g.second] : [g.first, g.second] {
                stroke([part.from, part.to].map { CGPoint(x: $0.x, y: $0.y) }, g.lineWidth)
            }
        }
        func icon(_ name: String) {
            guard let size = images.size(name) else { return }
            image(e, face(e, name), c, RadialProgressGlyphGeometry.iconFrame(diameter: d, size: size, offset: s.iconOffset), Radii())
        }
        func ring() {
            let progress = max(0, min(1, Double(s.progress ?? s.value))), shown = s.twist ? max(progress, 0.05) : progress
            let radius = RadialProgressGlyphGeometry.ringPathDiameter(diameter: d, lineWidth: lineWidth, twist: s.twist) / 2
            let turn = s.twist ? time.truncatingRemainder(dividingBy: 2) * .pi : 0
            let end = shown * 2 * .pi
            if shown > 0 { c.arc(CGPoint(x: half, y: half), Double(radius), turn - .pi / 2 + (s.clockwise ? 0 : end), turn - .pi / 2 + (s.clockwise ? end : 2 * .pi), width: Double(lineWidth), ink) }
            if s.twist { again(1.0 / 60) }
        }
        switch s.text {
        case "remote", "download": lines(.arrow(diameter: d), stem: true)
        case "fetching", "loading", "cancel":
            if s.cancelIcon.isEmpty {
                lines(.cross(diameter: d, ringInnerRadius: RadialProgressGlyphGeometry.ringInnerRadius(diameter: d, lineWidth: lineWidth, twist: s.twist)), stem: false)
            } else {
                icon(s.cancelIcon)
            }
            ring()
        case "impossible", "impossibleFetching": ring()
        case "success", "done", "check":
            let check = RadialProgressCheckmark(diameter: d)
            stroke([check.start, check.corner, check.tip].map { CGPoint(x: $0.x, y: $0.y) }, check.lineWidth)
        case "play":
            var inner = c
            let k = Double(RadialProgressPlayShape.scale(diameter: d)), start = RadialProgressPlayShape.start
            inner.t = Affine.translation(-7.5, -9).then(.scale(k, k)).then(.translation(half + 1.5, half)).then(c.t)
            loom_path_begin()
            inner.move(Double(start.x), Double(start.y))
            for step in RadialProgressPlayShape.steps {
                switch step {
                case let .line(to: p): inner.line(Double(p.x), Double(p.y))
                case let .curve(to: p, control1: a, control2: b): inner.cubic(Double(a.x), Double(a.y), Double(b.x), Double(b.y), Double(p.x), Double(p.y))
                }
            }
            loom_path_close()
            loom_path_fill(ink.faded(c.alpha).packed, false)
        case "icon": icon(s.image)
        default: break
        }
    }

    private func waveform(_ e: Element, _ c: Canvas, _ rect: CGRect) {
        guard let peaks = e.style.peaks.asList, !peaks.isEmpty else { return }
        let count = max(1, min(peaks.count, Int(rect.width / 4)))
        let played = Double(Self.fraction(e)) * Double(count)
        let on = palette.ink(e.style.tint, "accent"), off = palette.ink(e.style.offTint, "track")
        for i in 0..<count {
            let peak = max(0, min(1, peaks[i * peaks.count / count].asDouble ?? 0))
            let height = max(2, CGFloat(peak) * rect.height)
            c.fill(CGRect(x: rect.minX + CGFloat(i) * 4, y: rect.maxY - height, width: 2, height: height), Radii(1), Double(i) < played ? on : off)
        }
    }

    private func stories(_ e: Element, _ look: Look, _ c: Canvas, _ bounds: CGRect) {
        let state: StoryRingState
        if let known = StoryRingState.of(e) {
            state = known
        } else {
            state = StoryRingState(e, look, palette: palette, at: time)
            e.renderObject = state
        }
        if state.draw(e, look, c, in: bounds, palette: palette, at: time, reducesMotion: reducesMotion) { again(1.0 / 60) }
    }

    private func input(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let active = field?.element === e ? field : nil
        let layout = FieldLayout(e, type, field: active, texts: texts)
        var c = c
        if let search = layout.search {
            let shift = self.search(e, search, layout.block, c)
            c.t = Affine.translation(shift, 0).then(c.t)
        }
        c.clipping(layout.area, Radii()) { inner in
            if let edit = active?.edit {
                for rect in layout.rects(edit.selection) { inner.fill(rect, palette.ink(.token("accent"), "accent").faded(0.3)) }
            }
            if layout.search?.model.hasText != false { inner.text(layout.block, x: layout.left, y: layout.top, width: Double(layout.area.width), align: layout.align) }
            guard let active else { return }
            let edit = active.edit, phase = max(0, time - active.since)
            for rect in layout.rects(edit.marked ?? 0..<0) {
                inner.fill(CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1), palette.ink(e.effectiveForeground, "text"))
            }
            guard edit.selection.isEmpty else { return }
            if phase.truncatingRemainder(dividingBy: 1) < 0.5 { inner.fill(layout.caret(edit.caret), palette.ink(e.style.caretColor, "accent")) }
            again(0.5 - phase.truncatingRemainder(dividingBy: 0.5) + 0.01)
        }
    }

    private func code(_ e: Element, _ c: Canvas) {
        let active = field?.element === e ? field : nil
        let digits = Array(active?.edit.text ?? texts.text(e))
        let face = Face(family: Palette.monospaced, size: 24, weight: Palette.weight("medium"))
        let ink = palette.ink(.token(e.style.disabled ? "secondary" : "text"), "text")
        for (index, cell) in FieldLayout(e, type, field: active, texts: texts).cells.enumerated() {
            let current = !e.style.disabled && index == active.map { min($0.edit.caret, Field.limit(e) - 1) }
            c.fill(cell, Radii(10), palette.ink(.token("surface"), "surface"), border: current ? 1 : 0, borderInk: palette.ink(.token("accent"), "accent"))
            guard digits.indices.contains(index) else { continue }
            let block = type.line(String(digits[index]), face, ink)
            c.text(block, x: Double(cell.minX), y: Double(cell.midY - block.size.height / 2), width: Double(cell.width), align: .center)
        }
    }

    static func scrollIndicator(_ e: Element) -> CGRect? { ScrollBar.Track(e)?.knob }

    func indicator(_ e: Element) -> Double {
        if bar.shown === e { return 1 }
        guard let scrolled, scrolled.element === e else { return 0 }
        return max(0, min(1, (1.2 - (time - scrolled.at)) / 0.3))
    }

    private func scroller(_ e: Element, _ c: Canvas) {
        let strength = indicator(e)
        guard strength > 0, var knob = Self.scrollIndicator(e) else { return }
        let ink = palette.ink(.token("text"), "text").faded(0.35 * strength)
        if bar.shown === e {
            knob = CGRect(x: knob.minX - 2, y: knob.minY, width: knob.width + 2, height: knob.height)
        } else if let scrolled {
            let age = time - scrolled.at
            again(age < 0.9 ? 0.9 - age : 1.0 / 60)
        }
        c.fill(knob, Radii(Double(knob.width) / 2), ink)
    }
}
