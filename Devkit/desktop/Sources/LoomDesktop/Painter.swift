import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

struct ShownChildren: Sequence, IteratorProtocol {
    private let painter: Painter
    private let parent: Element
    private let children: [Element]
    private let isSorted: Bool
    private let chooses: Bool
    private let cutting: Bool
    private let pinned: Element?
    private let step: Int
    private var index: Int

    init(painter: Painter, parent: Element, children: [Element], isSorted: Bool, backwards: Bool, cutting: Bool) {
        self.cutting = cutting
        self.painter = painter
        self.parent = parent
        self.children = children
        self.isSorted = isSorted
        pinned = isSorted ? nil : painter.pin(of: parent)?.row
        chooses = !isSorted && (parent.kind == .fits || parent.kind.isTransparent && parent.layoutParentKind == .fits)
        step = backwards ? -1 : 1
        index = backwards ? children.count - 1 : 0
    }

    mutating func next() -> (element: Element, look: Look)? {
        while index >= 0, index < children.count {
            let child = children[index], look = painter.look(child)
            index += step
            if isSorted || child !== pinned && !(look.skipped && !(cutting && look.cuts)) && (!chooses || parent.hostsChosenAlternative(child)) { return (child, look) }
        }
        return nil
    }
}

final class Painter {
    let type: Typesetter
    let images: Images
    let animations: Animations
    let tilts: PointerTilts
    let cubes: Cubes
    let headers: LoomHeaderPins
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
    var effectClocks: [ObjectIdentifier: EffectClock] = [:]
    private weak var shaded: Element?
    private var window = CGRect.zero
    private(set) var screen = CGSize.zero
    var wallpapers: [ObjectIdentifier: WallpaperMotion] = [:]
    var hovered: Element?
    var focusRing: (() -> KeyboardFocus.Ring?)?
    var overlays: ((Canvas) -> Double?)?
    var pressed: Element?
    var scrub: (element: Element, fraction: Double)?
    var media = 0.0
    var presses = PressScales()
    var ripples = Ripples()
    var field: Field?
    var selection: TextSelection?
    var reorder: Reorder?
    private var liftedCanvas: Canvas?
    private var hidesDividers = false
    private var isCalm = false
    var timeEntry: TimeEntry?
    var stepChoice: StepChoice?
    var toggleDrag: ToggleDrag?
    var toggleChoices: [ObjectIdentifier: LoomToggleChoice] = [:]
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
    var hoverColored: Element?
    var hoverContent: Element?
    let hoverColors: Bool
    let stateContent: Bool
    var fades = PressFades()
    var hostMenu: HostPanel?
    var segmentStrips: [ObjectIdentifier: SegmentStrip] = [:]
    var scrolled: (element: Element, at: Double)?
    let bar = ScrollBar()
    private(set) var strips: [ElementLink] = []
    let swipes: RowSwipes
    var embed: ((String, Element, Canvas, CGRect, Radii) -> Bool)?
    private(set) var wake: Double?
    private(set) var paced: Double?
    private var stands: [String: Stand] = [:]
    var voiceBlobs: UInt64 = 0
    var reducesMotion = false
    var isFixture = false
    var trusted = true
    var silhouetteLimit: CGFloat = 64
    var wall: () -> Double = { Date().timeIntervalSince1970 }
    var fireTimers: [Element] = []
    let mediaPlayers = MediaPlayers()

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
    private let stacks: Bool
    private let usesBlend: Bool
    private let usesMask: Bool

    init(type: Typesetter, images: Images, clock: Clock = Clock(), document: Document) {
        self.document = document
        self.clock = clock
        func uses(_ keys: Set<PropKey>) -> Bool { document.nodes.contains { $0.props.contains { keys.contains($0.key) } } }
        hoverColors = uses([.hoverColor])
        stateContent = uses([.hoverImage, .pressImage, .hoverTint, .pressTint])
        swipes = RowSwipes(type: type, images: images, clock: clock)
        self.type = type
        self.images = images
        animations = Animations(document)
        tilts = PointerTilts(document)
        cubes = Cubes(document)
        stacks = uses([.zIndex])
        usesBlend = uses([.blend])
        usesMask = uses([.mask])
        headers = LoomHeaderPins(document)
    }

    func again(_ seconds: Double) { wake = min(wake ?? seconds, seconds) }

    func pace(_ seconds: Double) {
        if seconds > 0.05 { again(seconds) } else { paced = min(paced ?? seconds, seconds) }
    }

    func paint(_ root: Element, size: CGSize, background: Ink, on canvas: Canvas = Canvas()) -> Double? {
        (wake, paced) = (nil, nil)
        (showsGuarded, isGuarded) = (false, false)
        strips.removeAll(keepingCapacity: true)
        presses.removeSettled(at: time)
        fades.update(pressed: pressLook, at: time)
        ripples.removeSettled(at: time)
        animations.begin(at: time, size: size, tracking: followsPointer)
        followsPointer = false
        tilts.begin(at: time, reducesMotion: reducesMotion)
        cubes.begin(at: time)
        animations.reordered = reorder.flatMap { $0.drag.isActive ? $0.container : nil }
        turn &+= 1
        isCalm = tilts.isEmpty && cubes.isEmpty && swipes.isEmpty && presses.isEmpty && pressed == nil && fades.isEmpty && reorder == nil
        fireTimers.removeAll(keepingCapacity: true)
        mediaPlayers.inActiveWindow = glass.keyWindow()
        let bounds = CGRect(origin: .zero, size: size)
        window = canvas.place.bounds(bounds)
        screen = size
        canvas.fill(bounds, background)
        beginGlass()
        let look = look(root)
        liftedCanvas = nil
        if !look.hidden { draw(root, look, canvas, canvas.t.area(bounds)) }
        if let reorder, let liftedCanvas { lift(reorder, liftedCanvas) }
        if !effectClocks.isEmpty { effectClocks = effectClocks.filter { $0.value.isNeeded } }
        if particleOverlays.values.contains(where: { $0.turn != turn }) {
            particleOverlays = particleOverlays.filter { $0.value.turn == turn }
        }
        if !wallpapers.isEmpty { wallpapers = wallpapers.filter { $0.value.turn == turn } }
        if let ring = focusRing?() {
            canvas.fill(ring.frame, Radii(ring.radius).clamped(ring.frame.size), nil, border: 2, borderInk: palette.ink(.token("accent"), "accent").faded(0.6))
        }
        if let next = overlays?(canvas) { again(next) }
        editMenus(on: canvas)
        hostMenu?.paint(with: self, over: root, on: canvas)
        glass.end()
        return wake
    }

    func look(_ e: Element) -> Look {
        let kept = e.renderObject
        if let known = (kept as? Look) ?? StoryRingState.of(e)?.look, known.stamp == e.styleStamp, known.palette == type.generation { return known }
        let made = Look(e, palette, type.generation)
        if kept == nil || kept is Look { e.renderObject = made }
        made.checkmark = (kept as? Look)?.checkmark
        if SeekBar.isLinear(e) { made.linear = (kept as? Look)?.linear }
        if changingNodes.indices.contains(Int(e.node)), changingNodes[Int(e.node)] { made.changes = (kept as? Look)?.changes ?? ShownContent(e) }
        return made
    }

    func showsPlainly(_ e: Element) -> Bool {
        guard !(stacks && e.raisesChildren) else { return false }
        switch e.kind {
        case .fits, .hscroll: return false
        case .forEach: return e.layoutParentKind != .fits && pin(of: e) == nil
        case .conditional, .group, .bind: return e.layoutParentKind != .fits
        default: return !headers.mayPin(in: e)
        }
    }

    func shownChildren(_ e: Element, backwards: Bool = false, cutting: Bool = false) -> ShownChildren {
        let isSorted = e.isPager || stacks && e.raisesChildren
        return ShownChildren(painter: self, parent: e, children: isSorted ? ordered(e) : e.children, isSorted: isSorted, backwards: backwards, cutting: cutting)
    }

    static func pose(_ e: Element) -> Affine { Cubes.Face(e)?.pose(e.frame) ?? Turn(e).pose(e.frame) }

    static func window(_ e: Element) -> Affine {
        var pose = pose(e), child = e
        while let x = child.parent {
            pose = pose.pinned(child, in: x)
            if x.kind.isScroll { pose = pose.then(.translation(-Double(x.scrollOffset.x), -Double(x.scrollOffset.y))) }
            if !x.kind.isTransparent { pose = pose.then(self.pose(x)) }
            child = x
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

    private func gather(_ e: Element, into siblings: inout [Element]) {
        let lifted = reorder.flatMap { $0.drag.isActive ? $0.loop : nil }, pinned = pin(of: e)?.row
        for c in e.children where c !== pinned && !look(c).skipped && e.hostsChosenAlternative(c) {
            if !c.kind.isTransparent || c.style.zIndex != 0 || c === lifted || e === lifted { siblings.append(c) } else { gather(c, into: &siblings) }
        }
    }

    func ordered(_ e: Element) -> [Element] {
        var children: [Element] = []
        if e.isPager { children = e.layoutChildren.filter { e.pageAttached($0) && !look($0).skipped } } else { gather(e, into: &children) }
        return Element.stackedByDepth(children)
    }

    func below(_ target: Element?, _ e: Element) -> Bool {
        target.map { e === $0 || e.isDescendant(of: $0) } ?? false
    }

    private func drawChildren(_ e: Element, _ canvas: Canvas, _ visible: Area) {
        if isCalm, !usesBlend, showsPlainly(e) {
            for child in e.children {
                let look = look(child)
                if !look.skipped { draw(child, look, canvas, visible) }
            }
            return
        }
        if let reorder, reorder.drag.isActive {
            if e === reorder.container { gap(reorder, canvas) }
            if e === reorder.loop { return drawRows(reorder, canvas, visible) }
        }
        defer {
            for pin in pins(in: e) { draw(pin.row, look(pin.row), pin.canvas(canvas), visible) }
        }
        guard usesBlend, e.children.contains(where: { look($0).cuts }) else {
            for (child, look) in shownChildren(e) { draw(child, look, canvas, visible) }
            return
        }
        let area = canvas.t.area(CGRect(origin: .zero, size: e.frame.size)).shared(visible)
        guard !area.isEmpty else { return }
        func paint(cutting: Bool) {
            for (child, look) in shownChildren(e, cutting: cutting) {
                if look.cuts { cut(child, look, canvas, visible) } else { draw(child, look, canvas, visible) }
            }
        }
        let grouped = canvas.grouped(area, clears: true) {
            paint(cutting: true)
            canvas.finish(.over)
        }
        if !grouped { paint(cutting: false) }
    }

    private func drawRows(_ reorder: Reorder, _ canvas: Canvas, _ visible: Area) {
        for (row, look) in shownChildren(reorder.loop) {
            if row === reorder.row {
                liftedCanvas = canvas.unturned
            } else {
                var slid = canvas
                let shift = reorder.slide(of: row, at: time)
                slid.t = canvas.t.moved(Double(shift.x), Double(shift.y))
                draw(row, look, slid, visible)
            }
        }
    }

    private enum BendCapture {
        case idle, active, cancelled
    }

    private var bendCapture = BendCapture.idle
    private var blurDepth = 0
    private var maskOwner: Element?

    func draw(_ e: Element, _ look: Look, _ canvas: Canvas, _ visible: Area) {
        if hidesDividers, e.kind == .divider { return }
        if e.kind.isTransparent { return drawChildren(e, canvas, visible) }
        var c = canvas
        if isCalm, look.isPlain, !isGuarded, swells.isEmpty, !e.rightToLeft, canvas.t.isStraight, animations.leaves(e) {
            let frame = e.frame, leaf = !e.hasChildren
            c.t = canvas.t.moved(frame.origin.x.native, frame.origin.y.native)
            if look.isFrameOnly { return leaf ? () : drawChildren(e, c, visible) }
            let bounds = CGRect(origin: .zero, size: frame.size)
            if (look.clips || leaf) && !c.t.area(bounds).touches(visible, within: 60) { return }
            return paint(e, look, nil, c, bounds, look.radii(e, frame.size), resting: c.place, visible)
        }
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
        let opacity = c.alpha
        dim(e, &c)
        guard c.alpha > 0.001 else { return }
        if turned != nil || shown != nil || swipe != nil || look.moves(e) {
            c.t = (turned ?? shown?.turn.pose(frame) ?? Self.pose(e)).then(canvas.t)
        } else {
            c.t = canvas.t.moved(frame.origin.x.native, frame.origin.y.native)
        }
        let beside = swipe.map { (swipe: $0, canvas: c.opaque(opacity)) }
        if let beside {
            c.t = Affine.translation(Double(swipes.offset(e)), 0).then(c.t)
            paint(beside.swipe, under: e, on: beside.canvas, at: c.t)
        }
        defer { if let beside { paint(beside.swipe, beside.canvas) } }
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
        let area = c.t.area(bounds), leaf = !e.hasChildren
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
        if !c.t.isStraight {
            if c.turned(visible, { compose(e, look, shown, $0, bounds, radii, resting: resting, $1) }) { return }
            rewind(seen, scrolled)
        }
        if let blend = look.blend, !leaf || look.draws || !e.style.pathData.isEmpty {
            let mixed = c.mixed(e, blend) { canvas in
                glass.capture { compose(e, look, shown, canvas, bounds, radii, resting: resting, visible) }
            }
            if mixed { return }
            rewind(seen, scrolled)
        }
        if c.alpha < canvas.alpha * 0.999, !leaf || shown != nil || look.hasParticleOverlay || look.surface.isSeen || look.draws && ![.text, .image, .media, .svg].contains(e.kind) {
            let faded = c.faded { canvas in
                glass.capture { compose(e, look, shown, canvas, bounds, radii, resting: resting, visible) }
            }
            if faded { return }
            rewind(seen, scrolled)
        }
        compose(e, look, shown, c, bounds, radii, resting: resting, visible)
    }

    private func rewind(_ seen: Bool, _ scrolled: Int) {
        showsGuarded = seen
        if strips.count > scrolled { strips.removeLast(strips.count - scrolled) }
    }

    private func compose(_ e: Element, _ look: Look, _ shown: Moving?, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, resting: Affine, _ visible: Area) {
        guard look.hasShadowStyle, let shadow = shadow(e, shown), shadow.followsContent, shadow.ink.a > 0 else {
            return draw(e, look, shown, c, bounds, radii, resting: resting, visible)
        }
        c.shaded(dx: shadow.dx, dy: shadow.dy, radius: shadow.radius, shadow.ink) {
            draw(e, look, shown, c, bounds, radii, resting: resting, visible)
        }
    }

    private func draw(_ e: Element, _ look: Look, _ shown: Moving?, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, resting: Affine, _ visible: Area) {
        let shades = EffectShade.layers(of: e, look, c, bounds, visible, in: self)
        if !shades.isEmpty, bendCapture != .idle, c.t.area(bounds).touches(visible) {
            bendCapture = .cancelled
            return
        }
        let outside = shaded, visible = shades.last?.visible ?? visible
        if !shades.isEmpty {
            castShadow(e, c, bounds, boxRadii(e, bounds, radii), shown)
            guard !visible.isEmpty else { return }
            shaded = e
            for shade in shades { shade.begin() }
        }
        defer {
            if !shades.isEmpty {
                shaded = outside
                for shade in shades.reversed() where shade.finish(e, in: self) { again(1.0 / 60) }
            }
        }
        let hasMask = usesMask && look.hasMask
        if hasMask, let strips = maskStrips(e, c, bounds) {
            if c.t.area(bounds).touches(visible) { again(1.0 / 60) }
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
        if hasMask, let mask = mask(e, bounds) {
            if shown == nil, fills(mask, e, look, c, bounds, radii), !mask.isImage { return }
            if !(mask.isImage && fills(mask, e, look, c, bounds, radii)) {
                return masked(e, mask, c, bounds, visible) {
                    let outer = maskOwner
                    maskOwner = e
                    paint(e, look, shown, c, bounds, radii, resting: resting, visible)
                    maskOwner = outer
                }
            }
        }
        paint(e, look, shown, c, bounds, radii, resting: resting, visible)
    }

    private func paint(_ e: Element, _ look: Look, _ shown: Moving?, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, resting: Affine, _ visible: Area) {
        let leaf = !e.hasChildren
        var paintBorder: (() -> Void)?
        var plainBorder: (width: Double, ink: Ink)?
        var surface = c
        surface.blend = c.frame == nil && c.mixing !== e ? look.blend : nil
        switch look.surface {
        case _ where shown != nil: paintBorder = box(e, surface, bounds, radii, shown, resting: resting, in: visible)
        case .none: break
        case let .plain(ink, border, line):
            surface.fill(bounds, radii, ink)
            if border > 0 { plainBorder = (border, line) }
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
                let area = c.t.area(bounds)
                func descend(_ clipped: Canvas, _ area: Area, source: Bool = false) {
                    var inner = clipped
                    if scrolls { (inner.t, inner.viewport) = (clipped.t.moved(-e.scrollOffset.x.native, -e.scrollOffset.y.native), c.place) }
                    let carried = animations.carried
                    if scrolls { animations.carried = animations.scrolled(e) }
                    drawChildren(e, inner, source ? area : visible.shared(area))
                    animations.carried = carried
                }
                if e.kind == .scroll, look.bendsBottom, !e.isPager, blurDepth == 0,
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
                if let border = plainBorder { c.fill(bounds, radii, nil, border: border.width, borderInk: border.ink) } else { paintBorder?() }
                if scrolls { scroller(e, c) }
                return
            }
            drawChildren(e, c, visible)
        }
        if let border = plainBorder { c.fill(bounds, radii, nil, border: border.width, borderInk: border.ink) } else { paintBorder?() }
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
        var specks = Specks(c, ink, within: Area(MediaDust.area(bounds, stationary: stationary)))
        dust.draw(bounds, stationary: stationary, time: dustTime, limit: dustLimit, holes: holes) { specks.add(x: $0, y: $1, side: $2, $3) }
        specks.paint()
        if active { again(Dust.frame) }
    }

    private func dustHoles(_ e: Element) -> [MediaDust.Hole] {
        var holes: [MediaDust.Hole] = []
        func collect(_ parent: Element) {
            for (child, look) in shownChildren(parent) {
                if child.kind.isTransparent {
                    collect(child)
                } else {
                    let shown = animated(child)
                    if look.oneSided, (shown?.turn ?? Turn(child)).facesAway { continue }
                    let frame = shown?.frame ?? child.frame
                    let rect = (shown?.turn.pose(frame) ?? Self.pose(child)).bounds(CGRect(origin: .zero, size: frame.size))
                    let radius = shown?.radii.clamped(frame.size) ?? look.radii(child, frame.size)
                    holes.append(MediaDust.Hole(rect: rect, radii: radius))
                }
            }
        }
        collect(e)
        return holes
    }

    private func ripple(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii) {
        guard let color = e.style.ripple else { return }
        for wave in ripples.current(e) {
            guard let ink = palette.ink(color), ink.a > 0 else { return }
            c.circle(wave.center, wave.radius(at: time), in: bounds, radii, ink.faded(wave.opacity(at: time)))
            if wave.isMoving(at: time) { again(1.0 / 60) }
        }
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

    func animated(_ e: Element) -> Moving? {
        animations.follow(e)
        guard animations.covers(e), !isFixture || e.style.scrub != nil else { return nil }
        let rest = Animations.Rest(frame: e.frame, stamp: e.styleStamp, palette: type.generation, pressed: pressLook === e, hovered: hoverColored === e)
        if animations.rests(e, rest) { return nil }
        let shown = shown(e)
        guard shown.running || e.style.scrub != nil else {
            animations.settle(e, rest)
            return nil
        }
        if shown.running, !animations.stands(e) { again(1.0 / 60) }
        return Moving(shown.look)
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

    func ink(_ e: Element) -> Ink? { fill(e).ink }

    private func fill(_ e: Element) -> Tone {
        let s = e.style
        if s.pathData.isEmpty, pressLook === e, let press = s.pressColor { return Tone(color: press, ink: palette.ink(press, "highlight"), state: true) }
        if s.pathData.isEmpty, hoverColored === e, !s.disabled, let hover = s.hoverColor, let ink = palette.ink(hover) { return Tone(color: hover, ink: ink, state: true) }
        switch e.kind {
        case .circle, .rect: return Tone(color: s.background ?? s.foreground, ink: palette.ink(s.background ?? s.foreground))
        case .textField: return Tone(color: s.background, ink: nativeControls.contains(.textField) ? palette.ink(s.background) : palette.ink(s.background, "surface"))
        case .searchField: return Tone(color: s.background, ink: palette.ink(s.background, "searchField"))
        case .divider, .slider, .progress, .toggle, .segments, .stepSlider, .radialProgress: return Tone()
        default: return Tone(color: s.background, ink: palette.ink(s.background))
        }
    }

    private func shadow(_ e: Element, _ shown: Moving?) -> (dx: Double, dy: Double, radius: Double, ink: Ink, followsContent: Bool)? {
        guard case let .record(r) = e.style.shadowStyle else { return nil }
        let radius = r["radius"]?.asDouble ?? 6
        let ink = palette.ink(r["color"].flatMap { ColorRef($0) }, "black").faded(shown?.shadowOpacity ?? r["opacity"]?.asDouble ?? 0.18)
        return (r["x"]?.asDouble ?? 0, r["y"]?.asDouble ?? radius / 3, radius, ink, !e.style.pathData.isEmpty || r["path"] == .bool(false))
    }

    private func boxRadii(_ e: Element, _ bounds: CGRect, _ radii: Radii) -> Radii {
        guard radii.isZero else { return radii }
        switch e.kind {
        case .textField: return Radii(6).clamped(bounds.size)
        case .searchField: return Radii(Double(bounds.height) / 2)
        default: return radii
        }
    }

    private func castShadow(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ shown: Moving?) {
        let s = e.style
        if let shadow = shadow(e, shown) {
            if !shadow.followsContent { c.shadow(bounds, radii, dx: shadow.dx, dy: shadow.dy, blur: shadow.radius, shadow.ink) }
        } else if s.shadow > 0 {
            c.shadow(bounds, radii, dx: 0, dy: Double(s.shadow) / 3, blur: Double(s.shadow), Ink(0, 0, 0, shown?.shadowOpacity ?? 0.18))
        }
    }

    private func box(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ shown: Moving? = nil, resting: Affine, in visible: Area) -> (() -> Void)? {
        let s = e.style
        if e.kind == .searchField, s.stripWheel { return nil }
        let radii = boxRadii(e, bounds, radii)
        defer { ripple(e, c, bounds, radii) }
        if shaded !== e { castShadow(e, c, bounds, radii, shown) }
        let look = glass.enabled && glassSegments(e) == nil ? glassLook(e) : nil
        if !s.pathData.isEmpty {
            if look == nil { flatOutline(e, c, bounds, frame: shown?.pathFrame) }
            path(e, c, bounds, shown)
            if let look { glassPath(e, look, c, resting, bounds, shown) }
            return nil
        }
        let stencil = e === maskOwner ? nil : s.mask.fields?["image"]?.asString.flatMap { images.picture($0) }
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
        let backdrop = e.kind == .segments ? e.glassBackdrop : s.desktopBackdrop, isFlat = look == nil && !(e.kind == .segments && glassSegments(e) != nil), baked = isFlat && GlassLook.isBaked(backdrop)
        if baked {
            if let ink, stencil == nil { c.fill(bounds, radii, ink) }
            BakedGlass(backdrop, palette, corner: Double(s.cornerRadius), size: bounds.size).paint(c, bounds)
        } else if s.backdrop != .null, isFlat {
            let blurred = Backdrop(s.backdrop, palette).map { c.backdrop($0, bounds, radii) } ?? false
            if !blurred, backdrop != .null { surface(backdrop, c, bounds, radii) }
        }
        if let ink, let mask = s.mask.fields, let id = stencil {
            let scale = max(1, mask["assetScale"]?.asDouble ?? 1)
            self.stencil(id, CGSize(width: Double(loom_image_width(id)) / scale, height: Double(loom_image_height(id)) / scale), mask["slice"]?.asString ?? "", c, bounds, ink)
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
            shimmer.paint(c, bounds, radii, at: isFixture ? nil : time)
            if !isFixture, let next = shimmer.nextFrame(at: time), !c.t.area(bounds).shared(visible).isEmpty { again(next) }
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

    static func gradient(_ value: Value, _ bounds: CGRect, _ palette: Palette, shown: Moving? = nil) -> Gradient? {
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
        return linear(from, stretched(from, to, bounds.size), zip(places, inks).map { ($0, $1) }, bounds.size)
    }

    static func stretched(_ from: CGPoint, _ to: CGPoint, _ size: CGSize) -> CGPoint {
        let w = Double(size.width), h = Double(size.height)
        guard w > 0, h > 0 else { return to }
        let x = Double(to.x - from.x) / w, y = Double(to.y - from.y) / h, length = x * x + y * y
        guard length > 0 else { return to }
        let dx = x / w / length, dy = y / h / length, reach = dx * dx + dy * dy
        return CGPoint(x: Double(from.x) + dx / reach, y: Double(from.y) + dy / reach)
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

    private func path(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ shown: Moving?) {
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
        loom_path_stroke((shown?.edge.ink ?? palette.ink(s.borderColor, "separator")).faded(c.alpha).packed, Float(border * c.t.magnitude), UInt32(LoomStrokeCap(named: s.lineCap).rawValue), UInt32(LoomStrokeJoin(named: s.lineJoin).rawValue))
    }

    private func content(_ e: Element, _ look: Look, _ c: Canvas, _ bounds: CGRect, _ padding: Insets, _ radii: Radii, _ visible: Area, _ shown: Moving?) {
        let s = e.style
        let inner = CGRect(x: padding.leading, y: padding.top, width: max(0, bounds.width - padding.horizontal), height: max(0, bounds.height - padding.top - padding.bottom))
        switch e.kind {
        case .text: text(e, look, c, inner)
        case .image:
            picture(e, look, c, inner, s.clip ? radii : Radii(), blur: shown?.blur ?? look.blur)
            if !s.checkmark.isEmpty { checkmark(e, look, c, inner, turn: turn) }
        case .svg:
            if let vector = s.vector {
                let stockStroke = s.stroke == .null && s.lineCap.isEmpty && s.lineJoin.isEmpty
                let stroke = stockStroke ? nil : VectorStroke(trim: StrokeTrim(s.stroke), capOverride: s.lineCap, joinOverride: s.lineJoin)
                c.vector(vector, inner, current: palette.ink(e.effectiveForeground, "text"), tint: palette.ink(s.tint), stroke: stroke, clipToFrame: true)
            }
        case .media: media(e, c, inner, radii)
        case .divider: divider(e, c, inner, shown?.dividerInk)
        case .toggle: toggle(e, c, bounds)
        case .segments: if !drawGlassSegments(e, c) { segments(e, c) }
        case .slider where SeekBar.isLinear(e): linear(e, look, c, bounds, visible)
        case .slider: slider(e, c, e.style.vertical ? bounds : inner)
        case .stepSlider: steps(e, c)
        case .progress: progress(e, c, inner)
        case .spinner, .infiniteProgress: spinner(e, c, inner)
        case .radialProgress: radial(e, c, bounds)
        case .pieChart: pieChart(e, c, bounds)
        case .fireTimer: fireTimer(e, c, bounds)
        case .waveform: waveform(e, c, inner)
        case .storyRing: stories(e, look, c, bounds)
        case .textField, .searchField: input(e, c, bounds)
        case .tokenField:
            tokens(e, c, bounds) { input(e, $0, bounds) }
            scroller(e, c)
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
        let s = e.style, text = look.text(e, type, width: inner.width, ink: s.counter.isEmpty ? state(of: e)?.tint : nil), content = text.content, block = text.block
        let dy = max(0, Double((inner.height - block.size.height) / 2).rounded())
        let y = Double(inner.minY) + dy, x = Double(inner.minX)
        if let selection, selection.element === e {
            let ink = glass.keyWindow() ? palette.colors["selection"] ?? palette.ink(.token("accent"), "accent").faded(0.3) : Ink(rgb: 0xaaaaaa)
            for rect in type.placed(e).rects(selection.range) { c.fill(rect, ink) }
        }
        let placed = Typesetter.Placed(content: content, block: block, align: s.textAlign, width: Double(inner.width), origin: CGPoint(x: x, y: y))
        guard let shown = look.changes else { return draw(placed, e, c) }
        if shown.show(placed, e, type, turn: turn, reducesMotion: reducesMotion, moves: animations.moves(e), at: time) { contentSteps += 1 }
        if let roll = shown.roll, s.glyphRange.isNull {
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
        drawText(block, c, x: left, y: Double(placed.origin.y) + baseline - (block.baselines.first ?? baseline), width: glyph.advance, align: .start, tint: placed.content.tint)
    }

    private func drawText(_ block: TextBlock, _ c: Canvas, x: Double, y: Double, width: Double, align: Align, tint: Ink?) {
        c.text(block, x: x, y: y, width: width, align: align, tint: tint)
        for strike in block.strikes {
            let left = x + block.lead(strike.line, width: width, align: align)
            c.fill(strike.rect.offsetBy(dx: left, dy: y), tint ?? strike.ink)
        }
    }

    private static let capHeight = 0.7

    func draw(_ placed: Typesetter.Placed, _ e: Element, _ c: Canvas) {
        let block = placed.block, x = placed.origin.x, y = placed.origin.y
        quotes(placed, c)
        c.backgrounds(of: placed)
        if !e.style.glyphRange.isNull, let piece = type.piece(e.style.glyphRange, of: placed) {
            c.textPiece(piece, of: placed)
        } else {
            drawText(block, c, x: Double(x), y: Double(y), width: placed.width, align: placed.align, tint: placed.content.tint)
        }
        dust(e, c, placed.content, block, placed.origin, placed.width)
        drawAttachments(placed, on: c) { name, c, rect in
            let face = face(e, name)
            if isFixture, art == nil, images.art(face.name) == nil { return }
            image(e, face, c, rect, Radii())
        }
    }

    func draw(_ placed: Typesetter.Placed, at origin: CGPoint, current: Ink, on c: Canvas) {
        let placed = Typesetter.Placed(content: placed.content, block: placed.block, align: placed.align, width: placed.width, origin: origin)
        c.backgrounds(of: placed)
        drawText(placed.block, c, x: Double(origin.x), y: Double(origin.y), width: placed.width, align: placed.align, tint: placed.content.tint)
        drawAttachments(placed, on: c) { name, c, rect in
            guard !name.isEmpty, rect.width > 0, rect.height > 0 else { return }
            draw(name, c, rect, Radii(), mode: "fit", current: current, tint: images.takesInk(name) ? current : nil)
        }
    }

    private func drawAttachments(_ placed: Typesetter.Placed, on c: Canvas, picture: (String, Canvas, CGRect) -> Void) {
        let block = placed.block, x = placed.origin.x, y = placed.origin.y
        block.forEachImageRect(placed.content.marks, origin: { line in
            CGPoint(x: block.lead(line, width: placed.width, align: placed.align), y: 0)
        }) { name, rect, shown, height in
            var c = c
            c.alpha *= shown
            let height: Double = height ?? min(rect.width, rect.height * 1.25)
            picture(name, c, CGRect(x: x + rect.minX, y: y + rect.midY - height / 2, width: rect.width, height: height))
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
        return LoomImagePlacement(e.style.contentMode)?.insets == nil
    }

    private func picture(_ e: Element, _ look: Look, _ c: Canvas, _ rect: CGRect, _ radii: Radii, blur: Double) {
        let next = face(e, e.style.image), (c, rect, radii) = symbolPlace(e, next.name, c, rect, radii)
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
        let state = state(of: e)
        var name = name, tint = state?.tint ?? palette.ink(s.tint)
        if let image = state?.image, !image.isEmpty { name = image }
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
        if isFixture, art == nil, images.art(name) == nil {
            if case .record = s.symbol { return }
            return standIn(c, rect, tint ?? palette.ink(e.effectiveForeground, "accent"))
        }
        draw(name, c, rect, radii, mode: s.contentMode, current: palette.ink(e.effectiveForeground, "text"), tint: tint, blur: blur ?? look(e).blur, gray: s.linearGray && tint == nil, sampling: LoomImageSampling(s.sampling))
    }

    func draw(_ name: String, _ c: Canvas, _ rect: CGRect, _ radii: Radii, mode: String, current: Ink, tint: Ink?, blur: Double = 0, gray: Bool = false, sampling: LoomImageSampling = .linear) {
        if art?(name, c, rect) == true || hosted(name, c, rect, radii, mode: mode, tint: tint) { return }
        let placement = LoomImagePlacement(mode) ?? .fit
        switch gray ? images.gray(name) : images.art(name) {
        case let .vector(vector, icon)?:
            func ink(_ ink: Ink) -> Ink { gray ? Ink(rgba: LoomLinearGray.rgba(ink.packed)) : ink }
            let size = images.size(name) ?? vector.size
            func body(_ c: Canvas, _ picture: CGRect) {
                var c = c, placed = picture
                let x = picture.width / size.width, y = picture.height / size.height
                if size.width > 0, size.height > 0, abs(x - y) > 1e-9 {
                    c.t = Affine.scale(Double(x), Double(y)).then(.translation(Double(picture.minX), Double(picture.minY))).then(c.t)
                    placed = CGRect(origin: .zero, size: size)
                }
                if let base = icon.base {
                    let k = placed.width / CGFloat(base.side), plate = placed.insetBy(dx: k * CGFloat(base.inset), dy: k * CGFloat(base.inset))
                    let radius = base.shape == "circle" ? Double(plate.width) / 2 : base.shape == "round" ? Double(k) * 5 : 0
                    c.fill(plate, Radii(radius), palette.ink(base.color).map(ink))
                    placed = CGRect(x: placed.midX - vector.size.width * k / 2, y: placed.midY - vector.size.height * k / 2, width: vector.size.width * k, height: vector.size.height * k)
                }
                if icon.flip == true || icon.mirror == true {
                    let x = Double(placed.midX), y = Double(placed.midY)
                    c.t = Affine.translation(-x, -y).then(.scale(icon.mirror == true ? -1 : 1, icon.flip == true ? -1 : 1)).then(.translation(x, y)).then(c.t)
                }
                c.vector(vector, placed, current: ink(current), tint: tint ?? icon.tint.flatMap { ColorRef(string: $0) }.map { ink(palette.ink($0, "text")) })
            }
            let parts = parts(placement, of: size, in: rect, on: c)
            switch placement {
            case .fit, .stretch: parts.forEach { body(c, $0.picture) }
            default: c.clipping(rect, radii) { c in parts.forEach { part in c.clipping(part.target, Radii()) { body($0, part.picture) } } }
            }
        case let .bitmap(id, scale)?:
            let size = CGSize(width: Double(loom_image_width(id)) / scale, height: Double(loom_image_height(id)) / scale)
            let parts = parts(placement, of: size, in: rect, on: c), sliced = placement.insets != nil
            let soft = blur > 0 && !sliced && c.blurred(id, rect, picture: parts[0].picture, radius: blur, time: time, tint: tint)
            if sliced, size.width > 0 {
                c.clipping(rect, radii) { c in parts.forEach { _ = c.image(id, $0.target, picture: $0.picture, Radii(), time: time, tint: tint) } }
            } else if !soft, !c.image(sampled(id, sampling, c, parts[0].picture), parts[0].target, picture: parts[0].picture, radii, time: time, tint: tint) {
                placeholder(name, c, rect, radii)
            }
            if loom_image_duration(id) > 0, loom_image_frame_count(id) > 1 { pace(1.0 / 60) }
        case nil: placeholder(name, c, rect, radii)
        }
    }

    func state(of e: Element) -> (image: String, tint: Ink?)? {
        let s = e.style
        guard s.hasStateContent, let target = Self.stateTarget(e), !target.style.disabled else { return nil }
        if pressLook === target { return (s.pressImage, s.pressImage.isEmpty ? palette.ink(s.pressTint) : nil) }
        guard hoverContent === target else { return nil }
        return (s.hoverImage, s.hoverImage.isEmpty ? palette.ink(s.hoverTint) : nil)
    }

    private static func takesState(_ e: Element) -> Bool { e.kind == .button || e.style.onTap != nil }

    private static func stateTarget(_ e: Element) -> Element? { sequence(first: e, next: \.parent).first(where: takesState) }

    func changesContent(_ e: Element) -> Bool {
        func holds(_ e: Element) -> Bool {
            e.style.hasStateContent || shownChildren(e).contains { !Self.takesState($0.element) && holds($0.element) }
        }
        return Self.takesState(e) && holds(e)
    }

    private func parts(_ placement: LoomImagePlacement, of size: CGSize, in rect: CGRect, on c: Canvas) -> [(target: CGRect, picture: CGRect)] {
        guard case let .viewport(attached) = placement else { return placement.parts(of: size, in: rect) }
        guard let scroll = c.viewport?.inverse else { return [(rect, rect)] }
        let box = c.place.then(scroll).bounds(rect), x = rect.width / box.width, y = rect.height / box.height
        guard box.width > 0, box.height > 0 else { return [(rect, rect)] }
        return [(rect, CGRect(x: rect.minX - (box.minX - attached.minX) * x, y: rect.minY - (box.minY - attached.minY) * y, width: attached.width * x, height: attached.height * y))]
    }

    func stencil(_ id: UInt32, _ size: CGSize, _ mode: String, _ c: Canvas, _ rect: CGRect, _ ink: Ink) {
        for (target, picture) in (LoomImagePlacement(mode) ?? .fit).parts(of: size, in: rect) {
            _ = c.image(id, target, picture: picture, Radii(), time: time, tint: ink)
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

    private func standIn(_ c: Canvas, _ rect: CGRect, _ ink: Ink) {
        let turn = 2 * Double.pi / 180, reach = 0.3
        c.fill((0..<180).map { step in
            CGPoint(x: Double(rect.midX) + cos(Double(step) * turn) * Double(rect.width) * reach, y: Double(rect.midY) + sin(Double(step) * turn) * Double(rect.height) * reach)
        }, ink)
    }

    private func placeholder(_ name: String, _ c: Canvas, _ rect: CGRect, _ radii: Radii) {
        guard !isFixture else { return }
        switch stand(name) {
        case .empty: break
        case .track: c.fill(rect, radii, palette.ink(.token("track"), "track").faded(0.6))
        case let .person(gradient, initials):
            let round = abs(rect.width - rect.height) < 1 && radii.isZero ? Radii(Double(rect.width) / 2) : radii
            c.fill(rect, round, nil, gradient: gradient)
            guard !initials.isEmpty else { return }
            let face = Face(family: Palette.rounded, size: (Double(rect.height) * 0.42).rounded(), weight: 600)
            let block = type.line(initials, face, Ink(1, 1, 1))
            let top = Double(rect.midY) + face.size * Self.capHeight / 2 - (block.baselines.first ?? 0)
            c.text(block, x: Double(rect.minX), y: top, width: Double(rect.width), align: .center)
        }
    }

    static func source(_ e: Element) -> String { e.style.image.isEmpty ? e.style.text : e.style.image }

    func hosted(_ name: String, _ c: Canvas, _ rect: CGRect, _ radii: Radii, mode: String, tint: Ink?) -> Bool {
        guard let picture = images.host?(name, rect.size) else { return false }
        let size = CGSize(width: Double(loom_image_width(picture.id)), height: Double(loom_image_height(picture.id)))
        if size.width > 0 { _ = c.image(picture.id, rect, picture: (LoomImagePlacement(mode) ?? .fit).rect(of: size, in: rect), radii, time: time, tint: tint) }
        if let next = picture.next { pace(next) }
        return true
    }

    func media(_ name: String, _ c: Canvas, _ rect: CGRect, _ radii: Radii, mode: String = "fit", tint: Ink? = nil) {
        guard let resolved = mediaPicture(name, c, rect, radii, mode: mode, tint: tint)?.name else { return }
        draw(resolved, c, rect, radii, mode: mode, current: palette.ink(.token("text"), "text"), tint: tint)
    }

    private func mediaPicture(_ name: String, _ c: Canvas, _ rect: CGRect, _ radii: Radii, mode: String, tint: Ink?, useRegistry: Bool = false) -> (name: String, id: UInt32, registered: (image: LoomLottieImage, revision: Int)?)? {
        if art?(name, c, rect) == true || hosted(name, c, rect, radii, mode: mode, tint: tint) { return nil }
        let source = mediaPlayers.source(name)
        if useRegistry, let source, source.isData, source.kind == "lottie" {
            if let registered = images.registeredPicture(source) { return (name, registered.image.id, registered) }
        } else {
            if let id = images.picture(name) { return (name, id, nil) }
            if let identity = source?.identity, let id = images.picture(identity) { return (identity, id, nil) }
        }
        if name.hasPrefix("chat-reaction-emoji:") {
            let block = type.line(String(name.dropFirst(20)), Face(family: Palette.system, size: Double(rect.height) * 0.86, weight: 400), Ink(0, 0, 0))
            c.text(block, x: Double(rect.midX) - Double(block.size.width) / 2, y: Double(rect.midY) - Double(block.size.height) / 2, width: Double(block.size.width), align: .start)
            return nil
        }
        Log.missing("media", name)
        placeholder(name, c, rect, radii)
        return nil
    }

    private func media(_ e: Element, _ c: Canvas, _ rect: CGRect, _ radii: Radii) {
        let name = Self.source(e)
        let mode = e.style.contentMode.isEmpty ? "fill" : e.style.contentMode, tint = palette.ink(e.style.tint)
        if embed?(name, e, c, rect, radii) == true { return }
        guard let resolved = mediaPicture(name, c, rect, radii, mode: mode, tint: tint, useRegistry: true) else {
            return
        }
        let id = resolved.id, registered = resolved.registered
        let size = CGSize(width: Double(loom_image_width(id)), height: Double(loom_image_height(id))), played = mediaPlayers.show(e, name, id, revision: registered?.revision, at: time)
        let picture = (LoomImagePlacement(mode) ?? .fill).rect(of: size, in: rect)
        if !c.image(sampled(id, LoomImageSampling(e.style.sampling), c, picture, registered: registered?.image), rect, picture: picture, radii, time: played?.time ?? time, tint: tint) {
            placeholder(name, c, rect, radii)
        }
        if played?.moves ?? (loom_image_duration(id) > 0 && loom_image_frame_count(id) > 1) { pace(1.0 / 60) }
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

    func toggleChoice(_ e: Element) -> Bool? {
        guard let choice = toggleChoices[ObjectIdentifier(e)], choice.toggle === e else { return nil }
        return choice.side
    }

    func settleToggles() {
        for key in toggleChoices.keys where toggleChoices[key]?.outlivesRender() != true { toggleChoices[key] = nil }
    }

    private func toggle(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let drag = toggleDrag.flatMap { $0.element === e && $0.motion.isDragged ? $0.motion : nil }
        let on = drag?.side ?? toggleChoice(e) ?? (e.style.value != 0)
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
