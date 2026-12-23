import AppKit
import LoomCore

public struct LoomRevealIcon {
    let layer: CALayer
    let size: CGSize
    let verticalOffset: CGFloat
    let setPlaying: (Bool) -> Void

    public init(layer: CALayer, size: CGSize, verticalOffset: CGFloat, setPlaying: @escaping (Bool) -> Void) {
        self.layer = layer
        self.size = size
        self.verticalOffset = verticalOffset
        self.setPlaying = setPlaying
    }
}

public typealias LoomRevealIconFactory = (_ action: String, _ color: CGColor, _ maxSide: CGFloat, _ displayScale: CGFloat) -> LoomRevealIcon?

final class LoomSwipeDragSession {
    weak var element: Element?
    let width: CGFloat
    var samples = LoomSwipeSamples()

    init(element: Element, width: CGFloat) {
        self.element = element
        self.width = width
    }
}

struct LoomSwipeHeldEvent {
    let event: NSEvent
    let point: CGPoint
}

extension LoomSwipeValue {
    var object: NSObject {
        switch kind {
        case .point: return NSValue(point: CGPoint(x: a, y: b))
        case .size: return NSValue(rect: CGRect(x: 0, y: 0, width: a, height: b))
        case .number: return NSNumber(value: Float(a))
        case .translation: return NSValue(caTransform3D: CATransform3DMakeTranslation(a, 0, 0))
        case .scale: return NSNumber(value: Double(a))
        }
    }
}

extension LoomSwipeTrack {
    var animationValues: [NSObject] {
        values.map { isScalar && $0.kind != .number ? NSNumber(value: Double($0.a)) : $0.object }
    }
}

struct LoomSwipeOption: Equatable {
    var id: String
    var title: String
    var icon: String
    var color: CGColor
    var iconColor: CGColor
    var textColor: CGColor
    var destructive: Bool
    var fill: Bool
    var closeOnUpdate: Bool
    var animationGroup: String?

    init(_ fields: LoomSwipeOptionFields, theme: LoomTheme) {
        id = fields.id
        title = fields.title
        icon = fields.icon
        color = theme.color(fields.color, default: "accent")
        iconColor = theme.color(fields.iconColor, default: "white")
        textColor = theme.color(fields.textColor, default: "secondary")
        destructive = fields.destructive
        fill = fields.fill
        closeOnUpdate = fields.closeOnUpdate
        animationGroup = fields.animationGroup
    }

    var animationKey: String { animationGroup ?? id }
}

extension LoomSwipeOptionLists {
    func options(direction: CGFloat, rightToLeft: Bool, theme: LoomTheme) -> [LoomSwipeOption] {
        options(direction: direction, rightToLeft: rightToLeft).map { LoomSwipeOption($0, theme: theme) }
    }
}

final class LoomSwipeButton {
    let option: LoomSwipeOption
    let slot = CALayer()
    let background = CALayer()
    let highlight = CALayer()
    let iconClip = CALayer()
    let icon = CALayer()
    let title = CALayer()
    let image: CGImage?
    let animatedIcon: LoomRevealIcon?
    let titleSize: CGSize
    var displaysTitleInsidePill: Bool { image == nil && animatedIcon == nil }
    var highlighted = false
    private(set) var iconPlaying = false

    init(option: LoomSwipeOption, image: CGImage?, animatedIcon: LoomRevealIcon?, scale: CGFloat) {
        self.option = option
        self.image = image
        self.animatedIcon = animatedIcon
        let inside = image == nil && animatedIcon == nil
        let font = LoomFont.systemFont(ofSize: inside ? 13 : 11, weight: .medium)
        let (titleImage, size) = LoomSwipeButton.titleImage(option.title, font: font, color: inside ? option.iconColor : option.textColor, scale: scale)
        titleSize = size
        for l in [slot, background, highlight, iconClip, icon, title] {
            l.anchorPoint = .zero
            l.contentsScale = scale
            l.actions = LoomSwipeSession.noActions
            l.edgeAntialiasingMask = []
        }
        slot.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        slot.allowsGroupOpacity = true
        background.backgroundColor = option.color
        highlight.backgroundColor = LoomSwipeButton.dimmed(option.color)
        highlight.opacity = 0
        iconClip.masksToBounds = true
        if #available(macOS 10.15, *) {
            background.cornerCurve = .continuous
            highlight.cornerCurve = .continuous
            iconClip.cornerCurve = .continuous
        }
        icon.contents = image
        icon.contentsGravity = .resizeAspect
        if let animatedIcon { icon.addSublayer(animatedIcon.layer) }
        title.contents = titleImage
        title.contentsGravity = .resize
        slot.addSublayer(background)
        slot.addSublayer(highlight)
        iconClip.addSublayer(icon)
        slot.addSublayer(iconClip)
        slot.addSublayer(title)
    }

    var placed: LoomSwipeLayout.Button {
        let icon = animatedIcon.map { LoomSwipeLayout.Icon(size: $0.size, offset: $0.verticalOffset, fits: false) }
            ?? image.map { LoomSwipeLayout.Icon(size: CGSize(width: CGFloat($0.width) / slot.contentsScale, height: CGFloat($0.height) / slot.contentsScale)) }
        return LoomSwipeLayout.Button(titleSize: titleSize, icon: icon)
    }

    func setIconPlaying(_ playing: Bool) {
        guard let animatedIcon, iconPlaying != playing else { return }
        iconPlaying = playing
        animatedIcon.setPlaying(playing)
    }

    static func dimmed(_ c: CGColor) -> CGColor {
        let color = (NSColor(cgColor: c) ?? .black).usingColorSpace(.deviceRGB) ?? .black
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: s, brightness: max(0, min(1, b * 0.9)), alpha: a).cgColor
    }

    static func titleImage(_ text: String, font: LoomFont, color: CGColor, scale: CGFloat) -> (CGImage?, CGSize) {
        let scale = max(1, scale)
        let line = LoomCoreTextBackend.line(text, font: font, ink: color)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let pw = max(1, Int(ceil(width * scale))), ph = max(1, Int(ceil((ascent + descent) * scale)))
        let size = CGSize(width: CGFloat(pw) / scale, height: CGFloat(ph) / scale)
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: LoomBitmap.rowBytes(pw), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return (nil, size) }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(false)
        ctx.setShouldSmoothFonts(false)
        ctx.scaleBy(x: scale, y: scale)
        ctx.textPosition = CGPoint(x: 0, y: descent)
        CTLineDraw(line, ctx)
        return (ctx.makeImage(), size)
    }
}

final class LoomSwipeSession {
    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "sublayerTransform": NSNull(), "transform": NSNull(), "contents": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull(), "hidden": NSNull()]
    static let frameRate = LoomSwipeScene.frameRate
    static let continuationLead = 0.04

    weak var element: Element?
    weak var row: CALayer?
    var run: LoomSwipeRun
    var optionLists: LoomSwipeOptionLists
    private(set) var options: [LoomSwipeOption]
    private(set) var buttons: [LoomSwipeButton]
    private(set) var layout: LoomSwipeLayout
    private let pills: Bool
    let container = CALayer()
    let containerFollowsRow: Bool
    let surfaceFollowsRow: Bool
    var surface: CALayer?
    var surfaceInset: CGFloat = 0
    let rowSize: CGSize
    let size: CGSize
    let scale: CGFloat
    var generation = 0
    var tracking = false
    var pressed: Int?
    var delivering = false
    var completion: (() -> Void)?
    var appliedOrigin: CGPoint = .zero
    weak var probeLayer: CALayer?
    var probeKey = ""
    var applied: [LoomSwipeValue?] = []
    var animated: [Bool] = []
    var targets: [Target] = []
    weak var view: LoomView?
    var timer: CFRunLoopTimer?
    var timerGeneration = 0
    var timerFire: CFTimeInterval = .infinity
    var idlePending = false
    var idleDeadline: CFTimeInterval = 0
    private struct NativePlacement {
        weak var view: NSView?
        var x: CGFloat
    }
    private var nativePlacements: [NativePlacement] = []
    private static let nativeAnimationKey = "loom.reveal.nativePosition"

    init(element: Element, row: CALayer, direction: CGFloat, optionLists: LoomSwipeOptionLists, options: [LoomSwipeOption], images: (String) -> CGImage?, animatedIcon: LoomRevealIconFactory?, pills: Bool, surface: (CGColor, CGFloat, CGFloat)?, scale: CGFloat, trailingInset: CGFloat) {
        self.element = element
        self.row = row
        containerFollowsRow = !row.masksToBounds
        surfaceFollowsRow = containerFollowsRow && !(row is FlatLayer) && row.contents == nil
        run = LoomSwipeRun(direction: direction, time: CACurrentMediaTime())
        self.optionLists = optionLists
        self.options = options
        self.pills = pills
        self.scale = max(1, scale)
        rowSize = row.bounds.size
        size = CGSize(width: max(0, rowSize.width - max(0, trailingInset)), height: rowSize.height)
        (buttons, layout) = Self.makeButtons(options, direction: direction, size: size, scale: self.scale, pills: pills, images: images, animatedIcon: animatedIcon)
        container.anchorPoint = .zero
        container.masksToBounds = true
        container.edgeAntialiasingMask = []
        container.actions = LoomSwipeSession.noActions
        container.zPosition = 2
        if let (color, radius, inset) = surface {
            let l = CALayer()
            l.actions = LoomSwipeSession.noActions
            l.anchorPoint = .zero
            l.zPosition = surfaceFollowsRow ? -2 : 0
            if #available(macOS 10.15, *) { l.cornerCurve = .continuous }
            l.backgroundColor = color
            l.cornerRadius = radius
            l.opacity = 0
            surfaceInset = inset
            self.surface = l
        }
        installButtons(animated: false)
    }

    private static func makeButtons(_ options: [LoomSwipeOption], direction: CGFloat, size: CGSize, scale: CGFloat, pills: Bool, images: (String) -> CGImage?, animatedIcon: LoomRevealIconFactory?) -> ([LoomSwipeButton], LoomSwipeLayout) {
        let titleFont = LoomFont.systemFont(ofSize: 11, weight: .medium)
        let titleLineHeight = ceil(titleFont.ascender - titleFont.descender + titleFont.leading)
        let iconMaxSide = LoomSwipeMetrics.metrics(for: size.height, hasVisualIcons: true, scale: 0.8, titleLineHeight: titleLineHeight).iconMaxSide
        let buttons = options.map { option in
            LoomSwipeButton(option: option, image: option.icon.isEmpty ? nil : images(option.icon),
                            animatedIcon: animatedIcon?(option.id, option.color, iconMaxSide, scale), scale: scale)
        }
        let placed = buttons.map(\.placed)
        let metrics = LoomSwipeMetrics.fitting(height: size.height, buttons: placed, pills: pills, titleLineHeight: titleLineHeight)
        return (buttons, LoomSwipeLayout(metrics: metrics, buttons: placed, direction: direction, size: size, scale: scale))
    }

    var direction: CGFloat { run.direction }
    var motion: LoomSwipeMotion { run.motion }
    var time: CFTimeInterval { run.time }
    var rest: LoomSwipeRun.Rest? { run.rest }
    var closingAfterOptionsUpdate: Bool { run.awaitsUpdate }

    private func installButtons(animated: Bool) {
        for index in layout.drawingOrder { container.addSublayer(buttons[index].slot) }
        run.configure(layout.parameters(isDestructive: primary?.destructive ?? false), animated: animated)
    }

    func matchesOptionStructure(_ updated: [LoomSwipeOption]) -> Bool {
        options.map(\.animationKey) == updated.map(\.animationKey) && options.map(\.destructive) == updated.map(\.destructive)
    }

    func replaceOptions(_ updated: [LoomSwipeOption], images: (String) -> CGImage?, animatedIcon: LoomRevealIconFactory?, animated shouldAnimate: Bool) {
        dropAnimations()
        for button in buttons {
            button.setIconPlaying(false)
            button.slot.removeFromSuperlayer()
        }
        pressed = nil
        targets.removeAll()
        applied.removeAll()
        animated.removeAll()
        options = updated
        (buttons, layout) = Self.makeButtons(updated, direction: direction, size: size, scale: scale, pills: pills, images: images, animatedIcon: animatedIcon)
        installButtons(animated: shouldAnimate)
        applyCurrent()
    }

    var primary: LoomSwipeOption? { direction > 0 ? options.first : options.last }

    func catchUp(to now: CFTimeInterval) { run.catchUp(to: now) }

    func close(at now: CFTimeInterval, animated: Bool) {
        tracking = false
        completion = nil
        run.close(at: now, animated: animated)
    }

    var offset: CGFloat { layout.header(motion).offset }

    func scene(at origin: CGPoint) -> LoomSwipeScene {
        LoomSwipeScene(layout: layout, hasRow: row != nil, hasSurface: surface != nil, stripFollowsRow: containerFollowsRow, surfaceFollowsRow: surfaceFollowsRow, rowOrigin: origin)
    }

    private func layer(_ part: LoomSwipePart) -> CALayer? {
        switch part {
        case .row: return row
        case .strip: return container
        case .surface: return surface
        case let .slot(i): return buttons[i].slot
        case let .background(i): return buttons[i].background
        case let .icon(i): return buttons[i].icon
        case let .title(i): return buttons[i].title
        }
    }

    private func aliases(_ part: LoomSwipePart) -> [CALayer] {
        guard case let .background(i) = part else { return [] }
        return [buttons[i].highlight, buttons[i].iconClip]
    }

    var rowOrigin: CGPoint {
        guard let row = row else { return .zero }
        return CGPoint(x: row.position.x - row.anchorPoint.x * row.bounds.width, y: row.position.y - row.anchorPoint.y * row.bounds.height)
    }

    func attach() {
        guard let row = row, let parent = row.superlayer else { return }
        if containerFollowsRow {
            if container.superlayer !== row { row.addSublayer(container) }
        } else if container.superlayer !== parent {
            parent.insertSublayer(container, above: row)
        }
        if let s = surface {
            if surfaceFollowsRow {
                if s.superlayer !== row { row.insertSublayer(s, at: 0) }
            } else if s.superlayer !== parent {
                parent.insertSublayer(s, below: row)
            }
            let origin: CGPoint = surfaceFollowsRow ? .zero : rowOrigin
            s.bounds = CGRect(x: 0, y: 0, width: max(0, size.width - 2 * surfaceInset), height: max(0, size.height - 2 * surfaceInset))
            s.position = CGPoint(x: origin.x + surfaceInset, y: origin.y + surfaceInset)
        }
    }

    func detach() {
        for button in buttons { button.setIconPlaying(false) }
        container.removeFromSuperlayer()
        surface?.removeFromSuperlayer()
        placeNativeViews(offset: 0)
        nativePlacements.removeAll()
        if let row = row {
            row.removeAnimation(forKey: "loom.reveal.transform")
            row.transform = CATransform3DIdentity
        }
    }

    func syncNativeViews(_ views: [NSView]) -> Bool {
        let changed = nativePlacements.count != views.count || zip(nativePlacements, views).contains { $0.view !== $1 }
        if changed {
            for placement in nativePlacements where !views.contains(where: { $0 === placement.view }) {
                placement.view?.layer?.removeAnimation(forKey: Self.nativeAnimationKey)
            }
        }
        let offset = row?.transform.m41 ?? 0
        nativePlacements = views.map { NativePlacement(view: $0, x: $0.frame.minX - offset) }
        return changed
    }

    private func placeNativeViews(offset: CGFloat, animation: CAKeyframeAnimation? = nil) {
        for placement in nativePlacements {
            guard let view = placement.view, view.superview != nil else { continue }
            let origin = CGPoint(x: placement.x + offset, y: view.frame.minY)
            if view.frame.origin != origin { view.setFrameOrigin(origin) }
            if let animation, let layer = view.layer {
                layer.add(animation, forKey: Self.nativeAnimationKey)
            } else {
                view.layer?.removeAnimation(forKey: Self.nativeAnimationKey)
            }
        }
    }

    struct Target {
        let layer: CALayer
        let aliases: [CALayer]
        let property: LoomSwipeProperty

        var animationKey: String { "loom.reveal." + property.rawValue }

        func set(_ c: LoomSwipeValue) {
            Target.set(layer, property, c)
            for l in aliases { Target.set(l, property, c) }
        }

        static func set(_ l: CALayer, _ property: LoomSwipeProperty, _ c: LoomSwipeValue) {
            switch c.kind {
            case .point: l.position = CGPoint(x: c.a, y: c.b)
            case .size: l.bounds = CGRect(x: 0, y: 0, width: c.a, height: c.b)
            case .translation: l.transform = CATransform3DMakeTranslation(c.a, 0, 0)
            case .scale: l.setValue(c.object, forKeyPath: property.rawValue)
            case .number:
                if property == .opacity { l.opacity = Float(c.a) } else { l.cornerRadius = c.a }
            }
        }

        func add(_ a: CAAnimation) {
            layer.add(a, forKey: animationKey)
            for l in aliases { l.add(a, forKey: animationKey) }
        }

        func remove() {
            layer.removeAnimation(forKey: animationKey)
            for l in aliases { l.removeAnimation(forKey: animationKey) }
        }
    }

    func render(now: CFTimeInterval) {
        updateIcons(motion)
        generation += 1
        run.rest = nil
        idlePending = false
        if motion.isAtRest {
            renderNow(now)
            return
        }
        if motion.state == .dragging {
            applyCurrent()
            awaitIdle(now)
            return
        }
        let generation = self.generation
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self = self, self.generation == generation else { return }
            self.renderNow(now)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func updateIcons(_ motion: LoomSwipeMotion) {
        for i in buttons.indices where buttons[i].animatedIcon != nil {
            buttons[i].setIconPlaying(LoomSwipeScene.iconShouldPlay(motion, index: i, layout: layout, playing: buttons[i].iconPlaying))
        }
    }

    func settled(_ remaining: Double) {
        idlePending = false
        guard remaining > 0 else {
            guard let view = view else { return }
            catchUp(to: max(CACurrentMediaTime(), time))
            view.restReveal(self)
            return
        }
        timerGeneration = generation
        arm(in: remaining)
    }

    func awaitIdle(_ now: CFTimeInterval) {
        idleDeadline = now + run.idleDelay
        idlePending = true
        let current = CACurrentMediaTime()
        if timerFire > current, timerFire <= idleDeadline { return }
        arm(in: max(0, idleDeadline - current))
    }

    func arm(in remaining: Double) {
        timerFire = CACurrentMediaTime() + remaining
        let fire = CFAbsoluteTimeGetCurrent() + remaining
        if let t = timer {
            CFRunLoopTimerSetNextFireDate(t, fire)
            return
        }
        let t = CFRunLoopTimerCreateWithHandler(nil, fire, 1_000_000, 0, 0) { [weak self] _ in self?.timerFired() }
        CFRunLoopAddTimer(CFRunLoopGetMain(), t, .commonModes)
        timer = t
    }

    func timerFired() {
        timer.map { CFRunLoopTimerSetNextFireDate($0, CFAbsoluteTimeGetCurrent() + 1_000_000) }
        timerFire = .infinity
        if idlePending {
            guard motion.state == .dragging, let view = view, view.isLiveReveal(self) else {
                idlePending = false
                return
            }
            let remaining = idleDeadline - CACurrentMediaTime()
            if remaining > 0.0005 {
                arm(in: remaining)
                return
            }
            idlePending = false
            renderNow(time)
            return
        }
        guard timerGeneration == generation, let view = view, view.isLiveReveal(self) else { return }
        catchUp(to: max(CACurrentMediaTime(), time))
        view.restReveal(self)
    }

    func invalidateTimer() {
        if let t = timer { CFRunLoopTimerInvalidate(t) }
        timer = nil
        timerFire = .infinity
        idlePending = false
    }

    deinit {
        invalidateTimer()
    }

    func applyCurrent() {
        guard row != nil else { return }
        attach()
        let origin = rowOrigin
        appliedOrigin = origin
        prepareTargets(origin)
        var i = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scene(at: origin).emit(motion) { _, _, value in
            if i < targets.count {
                if animated[i] {
                    targets[i].remove()
                    animated[i] = false
                    targets[i].set(value)
                    applied[i] = value
                } else if applied[i] != value || i == 0 && targets[i].layer.transform.m41 != value.a {
                    targets[i].set(value)
                    applied[i] = value
                }
            }
            i += 1
        }
        placeNativeViews(offset: offset)
        CATransaction.commit()
        probeLayer = nil
    }

    func prepareTargets(_ origin: CGPoint) {
        guard targets.isEmpty else { return }
        scene(at: origin).emit(motion) { part, property, _ in
            if let layer = layer(part) { targets.append(Target(layer: layer, aliases: aliases(part), property: property)) }
        }
        applied = Array(repeating: nil, count: targets.count)
        animated = Array(repeating: false, count: targets.count)
    }

    func dropAnimations() {
        guard animated.contains(true) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in animated.indices where animated[i] {
            targets[i].remove()
            animated[i] = false
        }
        placeNativeViews(offset: offset)
        CATransaction.commit()
        probeLayer = nil
    }

    func renderNow(_ now: CFTimeInterval) {
        guard row != nil else { return }
        attach()
        let origin = rowOrigin
        appliedOrigin = origin
        prepareTargets(origin)
        let sim = scene(at: origin).simulate(motion, horizon: 600, animatedIcons: buttons.indices.filter { buttons[$0].animatedIcon != nil }, playing: buttons.map(\.iconPlaying))
        let generation = self.generation
        for change in sim.iconChanges {
            let delay = now + Double(change.step) / Self.frameRate - CACurrentMediaTime()
            if delay <= 0 {
                buttons[change.index].setIconPlaying(change.playing)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.buttons[change.index].setIconPlaying(change.playing)
                }
            }
        }
        let duration = Double(sim.steps) / LoomSwipeSession.frameRate
        run.rest = LoomSwipeRun.Rest(motion: sim.motion, time: now + duration)
        probeLayer = nil
        let start = sim.steps > 0 ? container.convertTime(now, from: nil) : 0
        var timesCache: [[Int]: [NSNumber]] = [:]
        func keyTimes(_ track: LoomSwipeTrack) -> [NSNumber] {
            let steps = track.steps
            if let times = timesCache[steps] { return times }
            let times = LoomSwipeTrack.keyTimes(steps, duration: sim.steps).map { NSNumber(value: $0) }
            timesCache[steps] = times
            return times
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<min(sim.tracks.count, targets.count) {
            let t = targets[i]
            let track = sim.tracks[i]
            let final = track.last
            if track.animates {
                if applied[i] != final || i == 0 && t.layer.transform.m41 != final.a { t.set(final) }
                applied[i] = final
                animated[i] = true
                let a = CAKeyframeAnimation(keyPath: track.keyPath(t.property))
                a.values = track.animationValues
                a.keyTimes = keyTimes(track)
                a.duration = duration
                a.beginTime = start
                a.calculationMode = .linear
                t.add(a)
                if probeLayer == nil {
                    probeLayer = t.layer
                    probeKey = t.animationKey
                }
            } else {
                let wasAnimated = animated[i]
                if wasAnimated {
                    t.remove()
                    animated[i] = false
                }
                if wasAnimated || applied[i] != final || i == 0 && t.layer.transform.m41 != final.a {
                    t.set(final)
                    applied[i] = final
                }
            }
        }
        if !nativePlacements.isEmpty, let translation = sim.tracks.first {
            let offset = translation.last.a
            let animation: CAKeyframeAnimation?
            if translation.animates {
                let motion = CAKeyframeAnimation(keyPath: "position.x")
                motion.values = translation.values.map { NSNumber(value: Double($0.a - offset)) }
                motion.keyTimes = keyTimes(translation)
                motion.isAdditive = true
                motion.duration = duration
                motion.beginTime = start
                motion.calculationMode = .linear
                animation = motion
            } else {
                animation = nil
            }
            placeNativeViews(offset: offset, animation: animation)
        }
        CATransaction.commit()
        if sim.steps == 0 {
            settled(0)
            return
        }
        settled(max(0, now + duration - (sim.motion.isAtRest ? 0 : LoomSwipeSession.continuationLead) - CACurrentMediaTime()))
    }
}

extension LoomView {
    func revealElement(at p: CGPoint) -> Element? {
        hit(runtime.root, p, { element in
            guard !element.style.disabled, element.style.onReveal != nil, case let .record(options) = element.style.reveal,
                  LoomSwipeOptionLists.isOffered(options), revealEdgeClaims(element, options, at: p) else { return false }
            return !LoomSwipeOptionLists.drags(options) || !overflowingStrip(at: p)
        })?.0
    }

    func overflowingStrip(at p: CGPoint) -> Bool {
        deepestElement(at: p) { $0.kind == .hscroll && !$0.style.pager && $0.contentSize.width > $0.frame.width + 1 } != nil
    }

    static func isSwipeDrag(_ e: Element) -> Bool {
        guard case let .record(options) = e.style.reveal else { return false }
        return LoomSwipeOptionLists.drags(options)
    }

    private func beginSwipeDrag(_ e: Element, direction: CGFloat) -> Bool {
        guard case let .record(options) = e.style.reveal, !e.style.disabled, e.style.onReveal != nil,
              LoomSwipeOptionLists.allowsDrag(options, direction: direction, rightToLeft: e.rightToLeft) else { return false }
        if let s = revealSession {
            revealSession = nil
            closeOther(s, CACurrentMediaTime())
        }
        if swipeDrag != nil { finishSwipeDrag(cancelled: true) }
        let session = LoomSwipeDragSession(element: e, width: rect(of: e).width)
        swipeDrag = session
        session.samples.add(0, at: revealSampleClock())
        emitSwipeDrag(session, phase: "began", translation: 0, velocity: 0)
        return true
    }

    private func updateSwipeDrag(_ s: LoomSwipeDragSession, translation: CGFloat, velocity: CGFloat?) {
        let now = revealSampleClock()
        s.samples.add(translation, at: now)
        emitSwipeDrag(s, phase: "changed", translation: translation, velocity: velocity ?? s.samples.velocity(at: now))
    }

    func finishSwipeDrag(translation: CGFloat? = nil, velocity: CGFloat? = nil, cancelled: Bool) {
        guard let s = swipeDrag else { return }
        swipeDrag = nil
        let now = revealSampleClock()
        let v = velocity ?? s.samples.velocity(at: now)
        emitSwipeDrag(s, phase: cancelled ? "cancelled" : "ended", translation: translation ?? s.samples.translation, velocity: v)
    }

    private func emitSwipeDrag(_ s: LoomSwipeDragSession, phase: String, translation: CGFloat, velocity: CGFloat) {
        guard let e = s.element, let action = e.style.onReveal else { return }
        let report = LoomSwipeSamples.report(phase: phase, translation: translation, velocity: velocity, width: s.width, rightToLeft: e.rightToLeft)
        runtime.perform(action: action, on: e, arguments: [report])
    }

    func revealEdgeClaims(_ row: Element, _ options: LoomRecord, at p: CGPoint) -> Bool {
        LoomSwipeOptionLists.edgeClaims(options) {
            let frame = rect(of: row)
            return (p.x - frame.minX, frame.width)
        }
    }

    func revealEdgeBlocksPaging(_ row: Element, at p: CGPoint) -> Bool {
        guard case let .record(options) = row.style.reveal else { return false }
        return revealEdgeClaims(row, options, at: p)
    }

    public var isRevealActive: Bool { revealSession != nil }

    public var isRevealOpen: Bool { revealSession?.motion.wantsOpen ?? false }

    public var isTrackingReveal: Bool { revealSession?.tracking == true }

    @discardableResult public func beginReveal(at p: CGPoint, direction: CGFloat) -> Bool {
        guard let e = revealElement(at: p) else { return false }
        return beginReveal(e, direction: direction)
    }

    @discardableResult func beginReveal(_ e: Element, direction: CGFloat) -> Bool {
        if LoomView.isSwipeDrag(e) { return beginSwipeDrag(e, direction: direction) }
        let now = CACurrentMediaTime()
        let row = e.renderObject as? CALayer
        if let s = revealSession, s.element !== e || s.row !== row {
            revealSession = nil
            closeOther(s, now)
        }
        if revealSession == nil, let i = closingReveals.firstIndex(where: { $0.element === e && $0.row === row }) {
            revealSession = closingReveals.remove(at: i)
        }
        if let s = revealSession {
            guard !s.delivering else { return false }
            switch s.run.resume(toward: direction, at: now) {
            case .refused: return false
            case .ended: finishReveal(s)
            case .continues: break
            }
        }
        if revealSession == nil {
            guard let row = e.renderObject as? CALayer, row.superlayer != nil else { return false }
            guard case let .record(rec) = e.style.reveal else { return false }
            let lists = LoomSwipeOptionLists(rec)
            let r = lists.options(direction: direction, rightToLeft: e.rightToLeft, theme: theme)
            guard !r.isEmpty else { return false }
            let theme = self.theme
            let surface = rec["surface"].flatMap { ColorRef($0) }.flatMap { theme.colorOrNil($0) }.map { ($0, CGFloat(rec["surfaceRadius"]?.asFiniteDouble ?? 14), CGFloat(rec["surfaceInset"]?.asFiniteDouble ?? 3)) }
            let session = LoomSwipeSession(element: e, row: row, direction: direction, optionLists: lists, options: r, images: { theme.images?($0) }, animatedIcon: makeRevealIcon, pills: rec["style"]?.asString == "pills", surface: surface, scale: window?.loomRasterScale ?? 2, trailingInset: CGFloat(rec["trailingInset"]?.asFiniteDouble ?? 0))
            _ = session.syncNativeViews(revealNativeViews(in: e))
            revealSession = session
        }
        guard let s = revealSession else { return false }
        s.completion = nil
        s.tracking = true
        s.run.begin()
        updateReveal(translation: 0)
        return true
    }

    public func updateReveal(translation: CGFloat, velocity: CGFloat? = nil) {
        if let d = swipeDrag {
            updateSwipeDrag(d, translation: translation, velocity: velocity)
            return
        }
        guard let s = revealSession, s.motion.state == .dragging else { return }
        let now = CACurrentMediaTime()
        let turned = s.run.drag(to: translation, velocity: velocity, sampledAt: revealSampleClock(), now: now, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if turned { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        settleReveal(s, now)
    }

    public func endReveal(translation: CGFloat, velocity: CGFloat? = nil, cancelled: Bool = false) {
        if swipeDrag != nil {
            finishSwipeDrag(translation: translation, velocity: velocity, cancelled: cancelled)
            return
        }
        guard let s = revealSession, s.motion.state == .dragging else { return }
        let now = CACurrentMediaTime()
        s.tracking = false
        let commit = s.run.lift(at: translation, velocity: velocity, sampledAt: revealSampleClock(), now: now, cancelled: cancelled, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if commit, let option = s.primary, deliverReveal(s, option) { return }
        settleReveal(s, now)
    }

    func closeOther(_ s: LoomSwipeSession, _ now: CFTimeInterval) {
        closingReveals.append(s)
        guard s.motion.state != .filling else { return }
        s.pressed = nil
        s.close(at: now, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        settleReveal(s, now)
    }

    func isLiveReveal(_ s: LoomSwipeSession) -> Bool {
        revealSession === s || closingReveals.contains { $0 === s }
    }

    func finishAllReveals() {
        revealWheel.reset()
        revealWheelCandidate = nil
        finishSwipeDrag(cancelled: true)
        if let s = revealSession { finishReveal(s) }
        for s in closingReveals { finishReveal(s) }
    }

    public func closeReveal(animated: Bool = true) {
        if swipeDrag != nil { finishSwipeDrag(cancelled: true) }
        guard let s = revealSession, s.motion.state != .filling else { return }
        let now = CACurrentMediaTime()
        s.close(at: now, animated: animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        settleReveal(s, now)
    }

    public func fillReveal() {
        guard let s = revealSession else { return }
        let now = CACurrentMediaTime()
        s.tracking = false
        s.completion = { [weak self, weak s] in
            DispatchQueue.main.asyncAfter(deadline: .now() + LoomSwipeRun.fillHold) {
                guard let self = self, let s = s, self.isLiveReveal(s), s.motion.state == .filling else { return }
                let now = CACurrentMediaTime()
                s.close(at: now, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                self.settleReveal(s, now)
            }
        }
        s.run.fill(s.size.width, at: now, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        settleReveal(s, now)
    }

    func settleReveal(_ s: LoomSwipeSession, _ now: CFTimeInterval) {
        s.view = self
        s.render(now: now)
    }

    func restReveal(_ s: LoomSwipeSession) {
        if s.motion.state == .closed {
            finishReveal(s)
            return
        }
        if s.motion.isAtRest {
            s.dropAnimations()
            if let c = s.completion {
                s.completion = nil
                c()
            }
        } else {
            settleReveal(s, s.time)
        }
    }

    func finishReveal(_ s: LoomSwipeSession) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.detach()
        CATransaction.commit()
        s.generation += 1
        s.invalidateTimer()
        if revealSession === s { revealSession = nil }
        closingReveals.removeAll { $0 === s }
    }

    @discardableResult private func deliverReveal(_ s: LoomSwipeSession, _ option: LoomSwipeOption) -> Bool {
        guard !s.delivering, !s.closingAfterOptionsUpdate, s.motion.state != .filling, let e = s.element, !isBusy(e) else { return false }
        s.delivering = true
        if option.fill {
            fillReveal()
        } else if option.closeOnUpdate {
            s.run.awaitUpdate()
            settleReveal(s, CACurrentMediaTime())
            DispatchQueue.main.asyncAfter(deadline: .now() + LoomSwipeRun.updateTimeout) { [weak self, weak s] in
                guard let self, let s, self.revealSession === s, s.closingAfterOptionsUpdate else { return }
                self.closeReveal()
            }
        } else {
            closeReveal(animated: true)
        }
        if let a = e.style.onReveal { runtime.perform(action: a, on: e, arguments: [.string(option.id)]) }
        s.delivering = false
        return true
    }

    private func revealButton(_ s: LoomSwipeSession, _ p: CGPoint) -> Int? {
        guard s.container.superlayer != nil else { return nil }
        let presentation = s.motion.isAtRest ? nil : s.container.presentation()
        let drawingLayer = presentation ?? s.container
        let coordinateSpace = presentation == nil ? content : content.presentation() ?? content
        let local = drawingLayer.convert(p, from: coordinateSpace)
        guard drawingLayer.bounds.contains(local) else { return nil }
        return s.layout.button(at: local) {
            let slot = s.buttons[$0].slot
            let shown = presentation == nil ? slot : slot.presentation() ?? slot
            return (shown.frame, CGFloat(shown.opacity), shown.sublayerTransform.m11)
        }
    }

    private func highlightReveal(_ b: LoomSwipeButton, _ on: Bool) {
        guard b.highlighted != on else { return }
        b.highlighted = on
        let from = b.highlight.presentation()?.opacity ?? b.highlight.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        b.highlight.removeAnimation(forKey: "opacity")
        b.highlight.opacity = on ? 1 : 0
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = from
            a.toValue = on ? 1 : 0
            a.duration = on ? 0.08 : 0.18
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            b.highlight.add(a, forKey: "opacity")
        }
        CATransaction.commit()
    }

    func revealMouseDown(_ p: CGPoint) -> Bool {
        guard let s = revealSession, !s.tracking else { return false }
        if let i = revealButton(s, p) {
            s.pressed = i
            highlightReveal(s.buttons[i], true)
            return true
        }
        let inside = s.element.map { drawnContains($0, p) } ?? false
        closeReveal(animated: true)
        return inside
    }

    func revealMouseDragged(_ p: CGPoint) -> Bool {
        guard let s = revealSession, let i = s.pressed, i < s.buttons.count else { return false }
        highlightReveal(s.buttons[i], revealButton(s, p) == i)
        return true
    }

    func revealMouseUp(_ p: CGPoint) -> Bool {
        guard let s = revealSession, let i = s.pressed else { return false }
        s.pressed = nil
        for b in s.buttons { highlightReveal(b, false) }
        if revealButton(s, p) == i, i < s.options.count { deliverReveal(s, s.options[i]) }
        return true
    }

    public func handleRevealScrollWheel(_ event: NSEvent, at point: CGPoint?) -> Bool {
        let phase = LoomEventPhase(rawValue: event.phase.rawValue), momentum = LoomEventPhase(rawValue: event.momentumPhase.rawValue)
        if !momentum.isEmpty { return revealWheel.consumesMomentum(momentum) }
        if phase == .mayBegin {
            return !requiresHorizontalRevealStart && point.flatMap { revealElement(at: $0) } != nil
        }
        let dy = event.scrollingDeltaY
        let dx = revealWheelDelta(event)
        if phase == .began {
            if revealWheel.isTracking { closeReveal() }
            revealWheel.reset()
            let canStart = LoomSwipeWheel<LoomSwipeHeldEvent>.canStart(dx: dx, dy: dy, needsHorizontal: requiresHorizontalRevealStart)
            revealWheelCandidate = canStart ? point.flatMap { revealElement(at: $0) } : nil
        } else if let step = revealWheel.track(phase, dx: dx, needsHorizontal: requiresHorizontalRevealStart) {
            switch step {
            case .ignore: break
            case .report: onClaimedRevealScroll?(event)
            case let .update(translation):
                updateReveal(translation: translation)
                onClaimedRevealScroll?(event)
            case let .end(translation, updates, cancelled, consumes):
                if updates { updateReveal(translation: translation) }
                endReveal(translation: translation, cancelled: cancelled)
                return consumes
            }
            return true
        }
        if requiresHorizontalRevealStart, phase == .ended || phase == .cancelled { return false }
        guard revealSession != nil || revealWheelCandidate != nil else { return false }
        let vertical = LoomSwipeWheel<LoomSwipeHeldEvent>.isVertical(dx: dx, dy: dy)
        guard let row = revealWheelCandidate else {
            if vertical && isRevealOpen { closeReveal() }
            return false
        }
        if dx == 0 && dy == 0 {
            if phase == .began, let point {
                revealWheel.hold(LoomSwipeHeldEvent(event: event, point: point))
                return true
            }
            if phase == .changed || phase == .stationary { return true }
        }
        revealWheelCandidate = nil
        if let direction = LoomSwipeWheel<LoomSwipeHeldEvent>.direction(dx: dx, dy: dy, phase: phase),
           revealSession?.element === row || allowsRevealDirection?(row.rightToLeft ? -direction : direction) != false,
           beginReveal(row, direction: direction) {
            pendingReveal = nil
            layerScroll?.yieldTouch()
            if let translation = revealWheel.begin(dx: dx, needsHorizontal: requiresHorizontalRevealStart) { updateReveal(translation: translation) }
            onClaimedRevealScroll?(event)
            return true
        }
        if let held = revealWheel.release(), vertical { scrollWheelAfterReveal(held.event, at: held.point) }
        if vertical && isRevealOpen { closeReveal() }
        return false
    }

    private func revealWheelDelta(_ event: NSEvent) -> CGFloat {
        let inverted = revealScrollInverted?() ?? LoomView.isScrollInverted
        return inverted ? event.scrollingDeltaX : -event.scrollingDeltaX
    }

    func syncReveal() {
        if let s = revealSession { syncReveal(s) }
        for s in closingReveals { syncReveal(s) }
    }

    func syncReveal(_ s: LoomSwipeSession) {
        guard let e = s.element, let row = s.row, e.renderObject as? CALayer === row, row.superlayer != nil else {
            finishReveal(s)
            return
        }
        let nativesChanged = s.syncNativeViews(revealNativeViews(in: e))
        guard row.bounds.size == s.rowSize else {
            finishReveal(s)
            return
        }
        guard !e.style.disabled, e.style.onReveal != nil, case let .record(record) = e.style.reveal else { finishReveal(s); return }
        let lists = LoomSwipeOptionLists(record)
        if s.optionLists != lists {
            let updated = lists.options(direction: s.direction, rightToLeft: e.rightToLeft, theme: theme)
            guard s.matchesOptionStructure(updated) else { finishReveal(s); return }
            s.optionLists = lists
            if updated != s.options {
                let now = CACurrentMediaTime()
                s.catchUp(to: now)
                s.replaceOptions(updated, images: { theme.images?($0) }, animatedIcon: makeRevealIcon, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                if s.closingAfterOptionsUpdate { closeReveal() } else { settleReveal(s, now) }
                return
            }
            if s.closingAfterOptionsUpdate {
                closeReveal()
                return
            }
        }
        let offsetChanged = s.applied.first.flatMap { $0 }.map { $0.a != row.transform.m41 } ?? false
        let expectedParent = s.containerFollowsRow ? row : row.superlayer
        let expectedSurfaceParent = s.surfaceFollowsRow ? row : row.superlayer
        let surfaceMoved = s.surface.map { $0.superlayer !== expectedSurfaceParent } ?? false
        guard nativesChanged || offsetChanged || !s.surfaceFollowsRow && s.rowOrigin != s.appliedOrigin || s.container.superlayer !== expectedParent || surfaceMoved || s.rest != nil && !s.motion.isAtRest && (s.probeLayer.map { $0.animation(forKey: s.probeKey) == nil } ?? false) else { return }
        let now = CACurrentMediaTime()
        s.catchUp(to: now)
        settleReveal(s, now)
    }

    private func revealNativeViews(in element: Element) -> [NSView] {
        var views: [NSView] = []
        func collect(_ element: Element) {
            if let view = nativeControl(for: element)?.view ?? textField(for: element), view.superview != nil {
                view.wantsLayer = true
                views.append(view)
            }
            for child in element.children { collect(child) }
        }
        collect(element)
        return views
    }
}
