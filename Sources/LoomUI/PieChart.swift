import LoomCore

final class PieChartLayer: LoomLayer {
    typealias Model = PieChartModel<CGColor, LoomCoreTextBackend.Label, CGImage>
    typealias Item = Model.Item

    final class Section: CALayer {
        let shape = CAShapeLayer()
        let gradient = CAGradientLayer()
        let stroke = CAShapeLayer()
        let label = CALayer()
        var state = PieChartSectionState<CGColor, CGImage>()
        var particleBox: CALayer?

        override init() {
            super.init()
            setup()
        }

        override init(layer: Any) {
            super.init(layer: layer)
        }

        required init?(coder: NSCoder) { nil }

        private func setup() {
            delegate = LoomActionlessDelegate.shared
            for l in [shape, gradient, stroke, label] as [CALayer] { l.delegate = LoomActionlessDelegate.shared }
            shape.fillColor = CGColor(gray: 1, alpha: 1)
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.locations = PieChartSectionPlan.gradientLocations.map { NSNumber(value: Double($0)) }
            stroke.fillColor = nil
            stroke.lineCap = .round
            mask = shape
            addSublayer(gradient)
            addSublayer(stroke)
            addSublayer(label)
        }

        func update(color c: CGColor, size: CGSize, path: CGPath, strokePath: CGPath, strokeColor: CGColor, strokeWidth: CGFloat, scale: CGFloat) {
            let bounds = CGRect(origin: .zero, size: size)
            if shape.frame != bounds {
                shape.frame = bounds
                gradient.frame = bounds
                stroke.frame = bounds
            }
            for l in [shape, gradient, stroke] as [CALayer] where l.contentsScale != scale { l.contentsScale = scale }
            stroke.path = strokePath
            if stroke.strokeColor != strokeColor { stroke.strokeColor = strokeColor }
            if stroke.lineWidth != strokeWidth { stroke.lineWidth = strokeWidth }
            if state.recolors(c) {
                let n = LoomTheme.deviceRGB(c) ?? CGColor(gray: 1, alpha: 1)
                let darker = LoomTheme.brightness(n, PieChartSectionPlan.edgeBrightnessFactor) ?? n
                gradient.colors = [darker, n, n, n, darker]
            }
            shape.path = path
        }

        func updateLabel(_ text: String?, fontSize: CGFloat, color: CGColor, center: CGPoint, scale: CGFloat, space: CGColorSpace) {
            guard let text = text else {
                if !label.isHidden { label.isHidden = true }
                return
            }
            if label.isHidden { label.isHidden = false }
            if state.redrawsLabel(.init(text: text, fontSize: fontSize, color: color, scale: scale)) {
                let image = PieChartText.labelImage(text, size: fontSize, color: color, scale: scale, space: space)
                label.bounds = CGRect(origin: .zero, size: image.size)
                label.contents = image.image
            }
            label.position = center
        }

        func updateParticles(_ image: CGImage?, imageScale: CGFloat, frozen: Bool) {
            let factor = PieChartSectionPlan.particleScale(imageScale)
            let change = state.showParticles(image, scale: factor)
            guard change == .show, let image else {
                if change == .remove {
                    particleBox?.removeFromSuperlayer()
                    particleBox = nil
                }
                if let particleBox { SpoilerDust.freeze(particleBox, frozen) }
                return
            }
            let box: CALayer
            if let existing = particleBox {
                box = existing
            } else {
                let r = CAReplicatorLayer()
                r.delegate = LoomActionlessDelegate.shared
                r.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
                r.instanceCount = PieChartParticles.instances
                r.instanceTransform = CATransform3DMakeRotation(PieChartSectionPlan.replicatorAngle(instances: PieChartParticles.instances), 0, 0, 1)
                r.instanceDelay = PieChartParticles.delay
                insertSublayer(r, above: gradient)
                particleBox = r
                box = r
                let begin = r.convertTime(CACurrentMediaTime(), from: nil) - PieChartParticles.lead
                for track in PieChartParticles.tracks {
                    let p = CALayer()
                    p.delegate = LoomActionlessDelegate.shared
                    r.addSublayer(p)
                    PieChartParticles.animate(p, track, begin: begin)
                }
            }
            let size = PieChartSectionPlan.particleSize(pixelWidth: image.width, pixelHeight: image.height, imageScale: factor)
            for p in box.sublayers ?? [] {
                p.contents = image
                p.bounds = CGRect(origin: .zero, size: size)
            }
            SpoilerDust.freeze(box, frozen)
        }
    }

    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "transform": NSNull(), "contents": NSNull(), "hidden": NSNull(), "frame": NSNull(), "anchorPoint": NSNull(), "sublayers": NSNull(), "mask": NSNull(), "contentsScale": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull(), "path": NSNull(), "colors": NSNull(), "strokeColor": NSNull(), "lineWidth": NSNull(), "fillColor": NSNull()]

    private let chart = CALayer()
    let total = CounterLayer()
    private var sections: [String: Section] = [:]
    private(set) var model = Model()
    private var drawn: (Model, CGSize, CGFloat, Int)?
    private var totalKey: (String, CGFloat)?
    private var totalBox: CounterBox?

    override func commonInit() {
        super.commonInit()
        chart.delegate = LoomActionlessDelegate.shared
        total.actions = PieChartLayer.noActions
        total.clip.masksToBounds = true
        addSublayer(chart)
        addSublayer(total)
    }

    func reset() {
        stopTicking()
        countUp = PieChartCountUp()
        started = false
        tooltip?.removeFromSuperlayer()
        leaving?.removeFromSuperlayer()
        tooltip = nil
        leaving = nil
        hoverPoint = nil
        hovered = nil
        hovering = PieChartHover()
        for s in sections.values { s.removeFromSuperlayer() }
        sections = [:]
        model = Model()
        drawn = nil
        totalKey = nil
        total.reset()
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        var m = Model()
        m.items = Model.items(s.steps, color: { theme.color($0, default: "accent") }, badge: { PieChartText.badge($0, theme: theme) }, particle: { theme.images?($0) })
        m.text = s.text
        m.stroke = theme.color(s.borderColor, default: "background")
        m.strokeWidth = s.lineWidth ?? 1
        m.textColor = theme.color(s.foreground, default: "text")
        m.labelColor = theme.color(s.tint, default: "white")
        m.tooltipTint = theme.color(PieChartBubble.tint, default: "card")
        m.dark = theme.isDark
        m.particleScale = theme.resolvedImageScale(fallback: max(1, contentsScale))
        let previous = model
        model = m
        startCountUp(from: previous)
        redraw()
        if let hoverPoint { hover(hoverPoint, animated: false) }
    }

    override func layoutContent() {
        redraw()
    }

    static var reduceMotion: () -> Bool = { LoomMotionPreferences.reduceMotion }

    private var countUp = PieChartCountUp()
    private var countGeneration = 0
    private var stopFrames: (() -> Void)?

    var counting: [String: Model.Count] { countUp.counts }
    var isCounting: Bool { countUp.isRunning }

    private func startCountUp(from previous: Model) {
        guard !PieChartLayer.reduceMotion() else {
            countUp.cancel()
            return
        }
        countUp.begin(model, from: previous, animated: started, at: convertTime(CACurrentMediaTime(), from: nil))
        if countUp.isRunning { startTicking() }
    }

    func tick(at time: CFTimeInterval) {
        let countsChanged = countUp.advance(model, to: time)
        let frame = hovering.frame(at: time)
        let tick = PieChartTickPolicy(countsChanged: countsChanged, isCounting: countUp.isRunning, frame: frame,
                                     shownHoverFrame: shownHoverFrame, hoverFrameCount: hovering.frames)
        if tick.shouldLayout(isOnScreen: isOnScreen) {
            layoutSections(size: bounds.size, scale: max(1, contentsScale), time: time)
            switch tick.hoverAction(hasHoverPoint: hoverPoint != nil, idChanged: hoverPoint.flatMap { item(at: $0)?.id } != hovered) {
            case .none: break
            case .rehover: hover(hoverPoint)
            case .repositionTooltip:
                if let tooltip, let hovered, let point = tooltipOrigin(hovered) { tooltip.position = point }
            }
        }
        if PieChartTickPolicy.shouldStopTicking(isDone: tick.done, shownHoverFrame: shownHoverFrame, hoverFrameCount: hovering.frames) {
            stopTicking()
        }
    }

    var isOnScreen: Bool {
        var root: CALayer = self
        while let s = root.superlayer {
            if s.masksToBounds, !s.bounds.intersects(convert(bounds, to: s)) { return false }
            root = s
        }
        return root.bounds.intersects(convert(bounds, to: root))
    }

    private func startTicking() {
        guard stopFrames == nil else { return }
        var host: CALayer? = superlayer
        while let l = host, !((l.delegate as AnyObject?) is LoomView) { host = l.superlayer }
        guard let view = (host?.delegate as AnyObject?) as? LoomView else {
            countGeneration += 1
            let generation = countGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.countGeneration == generation, self.countUp.isRunning else { return }
                self.startTicking()
            }
            return
        }
        stopFrames = view.loomFrames(maxFps: 0) { [weak self] _ in
            guard let self = self else { return }
            self.tick(at: self.convertTime(CACurrentMediaTime(), from: nil))
        }
    }

    private func stopTicking() {
        countGeneration += 1
        stopFrames?()
        stopFrames = nil
    }

    var isTicking: Bool { stopFrames != nil }

    deinit {
        stopFrames?()
    }

    private var started = false

    private func redraw() {
        let size = bounds.size
        let scale = max(1, contentsScale)
        started = true
        if let d = drawn, d.0 == model, d.1 == size, d.2 == scale, d.3 == countUp.steps { return }
        drawn = (model, size, scale, countUp.steps)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chart.frame = CGRect(origin: .zero, size: size)
        layoutSections(size: size, scale: scale, force: true)
        layoutTotal(size: size, scale: scale)
        CATransaction.commit()
    }

    typealias HoverState = PieChartHoverPresentationPolicy.HoverState

    private var hoverPoint: CGPoint?
    private(set) var hovered: String?
    private var hovering = PieChartHover()

    var isHoverAnimating: Bool { hovering.isRunning(at: convertTime(CACurrentMediaTime(), from: nil)) }

    private var shownHoverFrame = 0

    private func resimulateHover(at now: CFTimeInterval) {
        hovering.retarget(model.items.map { $0.id }, selected: hovered, at: now)
        shownHoverFrame = 0
        if PieChartHoverPresentationPolicy.shouldFinishImmediatelyOnRetarget(frameCount: hovering.frames, isOnScreen: isOnScreen) {
            hovering.finish(at: now)
        }
        if PieChartHoverPresentationPolicy.shouldStartTickingOnRetarget(frameCount: hovering.frames) { startTicking() }
    }

    func simulateHover(from state: HoverState) -> [HoverState] {
        let ids = model.items.map { $0.id }
        let (sel, rad, count) = LoomPieChartSimulation.simulate(ids.map { state.selection[$0] ?? 0 }, ids.map { state.radius[$0] ?? 0 }, selected: hovered.flatMap { ids.firstIndex(of: $0) })
        return PieChartHoverPresentationPolicy.projectHoverFrames(ids: ids, selection: sel, radius: rad, count: count)
    }

    private func slice(_ id: String) -> LoomPieChartSimulation.SliceRange? {
        guard let sector = sections[id]?.state.outline?.sector else { return nil }
        return .init(id: id, start: Double(sector.start), end: Double(sector.end))
    }

    func item(at point: CGPoint) -> Item? {
        model.item(at: point, size: bounds.size, slice: slice)
    }

    var particlesFrozen = false {
        didSet {
            guard particlesFrozen != oldValue else { return }
            let frozen = particlesFrozen || PieChartLayer.reduceMotion()
            for section in sections.values {
                if let box = section.particleBox { SpoilerDust.freeze(box, frozen) }
            }
        }
    }

    func click(at point: CGPoint) -> String? {
        hoverPoint = nil
        let id = model.click(at: point, size: bounds.size, slice: slice)
        hideTooltip()
        return id
    }

    func hover(_ point: CGPoint?, animated: Bool = true) {
        hoverPoint = point
        let id = point.flatMap { item(at: $0)?.id }
        let idChanged = id != hovered
        if idChanged {
            hovered = id
            resimulateHover(at: convertTime(CACurrentMediaTime(), from: nil))
        }
        if PieChartHoverPresentationPolicy.shouldRelayoutOnHoverChange(idChanged: idChanged, isTicking: isTicking) {
            layoutSections(size: bounds.size, scale: max(1, contentsScale))
        }
        updateTooltip(animated: animated)
    }

    final class Tooltip: CALayer {
        let material = LoomMaterial()
        let text = CALayer()
        var key: (LoomCoreTextBackend.Label, CGFloat, CGColor?, Bool)?

        override init() {
            super.init()
            delegate = LoomActionlessDelegate.shared
            text.delegate = LoomActionlessDelegate.shared
            cornerRadius = PieChartBubble.cornerRadius
            loomContinuousCorners = true
            masksToBounds = true
            text.anchorPoint = .zero
            addSublayer(material.root)
            addSublayer(text)
        }

        override init(layer: Any) {
            super.init(layer: layer)
        }

        required init?(coder: NSCoder) { nil }
    }

    private(set) var tooltip: Tooltip?
    private var leaving: Tooltip?

    func tooltipOrigin(_ id: String) -> CGPoint? {
        guard let range = slice(id) else { return nil }
        return PieChartLayout(size: bounds.size, strokeWidth: model.strokeWidth).tooltipOrigin(range)
    }

    private func updateTooltip(animated: Bool) {
        guard let id = hovered, let item = model.items.first(where: { $0.id == id }), let badge = item.badge, let point = tooltipOrigin(id) else {
            hideTooltip()
            return
        }
        let scale = max(1, contentsScale)
        let current: Tooltip
        if let t = tooltip {
            current = t
        } else {
            current = Tooltip()
            tooltip = current
            addSublayer(current)
            if animated {
                current.add(PieChartLayer.fade(from: 0, to: 1), forKey: "opacity")
            }
        }
        let tint = model.tooltipTint ?? CGColor(gray: 1, alpha: 0.8)
        let line = PieChartText.badgeLine(badge)
        let metrics = PieChartBubble(label: line.labelSize)
        if let k = current.key, k.0 == badge, k.1 == scale, k.2 == tint, k.3 == model.dark {
        } else {
            current.key = (badge, scale, tint, model.dark)
            current.text.contentsScale = scale
            current.text.bounds = CGRect(origin: .zero, size: line.labelSize)
            current.text.contents = PieChartText.image(line, size: line.labelSize, color: CGColor(gray: 0, alpha: 1), scale: scale, space: rasterSpace)
            if let material = LoomMaterialTemplates.material("window") {
                current.material.configure(key: LoomMaterialKey(material: material, dark: model.dark), tint: tint)
            }
        }
        current.bounds.size = metrics.size
        current.position = point
        current.text.position = metrics.textPosition
        current.material.layout(size: metrics.materialSize, radius: 0, curve: nil)
        if current.material.root.position != metrics.materialOrigin { current.material.root.position = metrics.materialOrigin }
    }

    private func hideTooltip() {
        guard let t = tooltip else { return }
        tooltip = nil
        leaving?.removeFromSuperlayer()
        leaving = t
        let from = t.presentation()?.opacity ?? t.opacity
        t.opacity = 0
        t.add(PieChartLayer.fade(from: from, to: 0), forKey: "opacity")
    }

    static func fade(from: Float, to: Float) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = 0.2
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return a
    }

    private func layoutSections(size: CGSize, scale: CGFloat, time: CFTimeInterval? = nil, force: Bool = false) {
        let layout = PieChartLayout(size: size, strokeWidth: model.strokeWidth)
        let chartFrame = layout.chartFrame
        let stroke = model.stroke ?? CGColor(gray: 1, alpha: 1)
        let labelColor = model.labelColor ?? CGColor(gray: 1, alpha: 1)
        let now = time ?? convertTime(CACurrentMediaTime(), from: nil)
        if !hovering.ids.elementsEqual(model.items.lazy.map(\.id)) { resimulateHover(at: now) }
        let frame = hovering.frame(at: now)
        shownHoverFrame = frame
        let (sectors, total) = layout.sectors(model, counting: countUp.counts) { hovering.shrink($0, frame: frame) }
        for sector in sectors {
            let item = model.items[sector.index]
            let section: Section
            if let current = sections[item.id] {
                section = current
            } else {
                section = Section()
                sections[item.id] = section
                chart.addSublayer(section)
            }
            if section.frame != chartFrame { section.frame = chartFrame }
            let redraw = section.state.redraw(.init(sector: sector, inner: layout.innerRadius, strokeWidth: model.strokeWidth, color: item.color, stroke: stroke, scale: scale), force: force)
            if redraw == .nothing { continue }
            if redraw == .outline {
                section.update(color: item.color, size: chartFrame.size, path: CGPath.arcs(layout.ring(sector)), strokePath: CGPath.arcs([layout.wedge(sector)], from: layout.center),
                               strokeColor: stroke, strokeWidth: model.strokeWidth, scale: scale)
            }
            section.updateParticles(item.particle, imageScale: model.particleScale, frozen: particlesFrozen || PieChartLayer.reduceMotion())
            let (fontSize, labelCenter) = layout.label(sector.middle, sector.radius)
            section.updateLabel(layout.percentage(sector.count, total: total), fontSize: fontSize, color: labelColor, center: labelCenter, scale: scale, space: rasterSpace)
        }
        if sectors.count != sections.count {
            let active = sectors.map { model.items[$0.index].id }
            for id in PieChartHoverPresentationPolicy.staleSectionIDs(existing: sections.keys, active: active) {
                sections[id]?.removeFromSuperlayer()
                sections[id] = nil
            }
        }
    }

    private func layoutTotal(size: CGSize, scale: CGFloat) {
        let color = model.textColor ?? CGColor(gray: 0, alpha: 1)
        let limit = PieChartSectionPlan.totalLimit(for: size)
        let counter: CounterBox
        if !LoomPieChartLabelPlan.shouldRebuildTotal(currentText: totalKey?.0, currentLimit: totalKey?.1, nextText: model.text, nextLimit: limit, hasBox: totalBox != nil), let current = totalBox {
            counter = current
        } else {
            counter = PieChartText.counterBox(model.text, limit: limit)
            totalKey = (model.text, limit)
            totalBox = counter
        }
        let frame = PieChartSectionPlan.totalFrame(containerSize: size, counterSize: counter.size)
        if total.frame != frame { total.frame = frame }
        if total.contentsScale != scale { total.contentsScale = scale }
        if total.rasterSpace !== rasterSpace { total.rasterSpace = rasterSpace }
        total.show(counter, color: color, inset: Insets(), align: .start, reversed: false)
    }
}

private extension CGPath {
    static func arcs(_ arcs: [PieChartArc], from origin: CGPoint? = nil) -> CGPath {
        let path = CGMutablePath()
        if let origin { path.move(to: origin) }
        for arc in arcs { path.addArc(center: arc.center, radius: arc.radius, startAngle: arc.start, endAngle: arc.end, clockwise: arc.reversed) }
        path.closeSubpath()
        return path
    }
}

extension PieChartParticles {
    static func animate(_ layer: CALayer, _ track: Track, begin: CFTimeInterval) {
        guard let frames = PieChartParticleKeyframes(track) else { return }
        layer.position = frames.initial.position
        layer.opacity = frames.initial.alpha
        layer.transform = CATransform3DMakeScale(frames.initial.scale, frames.initial.scale, 1)
        let times = frames.discreteTimes.map { NSNumber(value: $0) }
        let path = CAKeyframeAnimation(keyPath: "position")
        path.values = frames.positions.map { NSValue(point: $0) }
        path.keyTimes = frames.positionTimes.map { NSNumber(value: $0) }
        let alpha = CAKeyframeAnimation(keyPath: "opacity")
        alpha.values = frames.alphas.map { NSNumber(value: $0) }
        alpha.keyTimes = times
        alpha.calculationMode = .discrete
        let scale = CAKeyframeAnimation(keyPath: "transform")
        scale.values = frames.scales.map { NSValue(caTransform3D: CATransform3DMakeScale($0, $0, 1)) }
        scale.keyTimes = times
        scale.calculationMode = .discrete
        for (key, a) in [("cycle", path), ("alpha", alpha), ("scale", scale)] as [(String, CAKeyframeAnimation)] {
            a.duration = frames.duration
            a.beginTime = begin
            a.repeatCount = .infinity
            layer.add(a, forKey: key)
        }
    }
}

enum PieChartText {
    struct Line {
        let box: TextBox
        let labelSize: CGSize
    }

    private static let baseFont = Style().font
    private static var fonts: [CGFloat: LoomFont] = [:]
    private static var digitWidths: [CGFloat: CGFloat] = [:]

    static func font(_ size: CGFloat) -> LoomFont {
        if let f = fonts[size] { return f }
        let f: LoomFont
        if let rounded = LoomFont.boldSystemFont(ofSize: size).loomRounded(size: size) {
            f = rounded
        } else {
            f = LoomFont.named(".SFCompactRounded-Semibold", size: size) ?? .systemFont(ofSize: size, weight: .heavy)
        }
        if fonts.count > PieChartSectionPlan.fontCacheLimit { fonts.removeAll() }
        fonts[size] = f
        return f
    }

    static func box(_ text: String, size: CGFloat, align: Align, width: CGFloat = .greatestFiniteMagnitude) -> TextBox {
        let font = font(size)
        let (lh, spacing) = LoomTypesetter.lineHeight(font)
        var line = LoomCoreTextBackend.line(text, font: font, fromContext: true)
        var w = LoomTypesetter.lineWidth(line)
        var truncated = false
        if w > width {
            let token = LoomCoreTextBackend.line("\u{2026}", font: font, fromContext: true)
            line = LoomCoreTextBackend.truncated(line, width: max(0, width), 0, token: token) ?? token
            w = min(width, LoomTypesetter.lineWidth(line))
            truncated = true
        }
        let x = LoomPieChartLabelPlan.alignedOriginX(lineWidth: w, centered: align == .center)
        var spec = baseFont
        spec.size = size
        let key = TextKey(text: text, font: spec, lineLimit: 1, align: align, strike: false, underline: false)
        let b = TextBox(key: key, width: width, lines: [line], origins: [CGPoint(x: x, y: LoomPieChartLabelPlan.baselineY(lineHeight: lh, spacing: spacing))], size: CGSize(width: ceil(w), height: lh))
        b.string = text as NSString
        b.lineHeight = lh
        b.truncated = truncated
        return b
    }

    static func badge(_ v: Value, theme: LoomTheme) -> LoomCoreTextBackend.Label? {
        if case .string = v { return .init(spans: .list([.record(["text": v])]), theme: theme) }
        return .init(spans: v, theme: theme)
    }

    static func badgeLine(_ string: LoomCoreTextBackend.Label) -> Line {
        let font = string.firstFont ?? LoomFont.systemFont(ofSize: 13)
        let (lh, spacing) = LoomTypesetter.lineHeight(font)
        let line = string.line
        let w = LoomTypesetter.lineWidth(line)
        var spec = baseFont
        spec.size = font.pointSize
        let key = TextKey(text: string.string, font: spec, lineLimit: 0, align: .start, strike: false, underline: false)
        let b = TextBox(key: key, width: .greatestFiniteMagnitude, lines: [line], origins: [CGPoint(x: 0, y: LoomPieChartLabelPlan.baselineY(lineHeight: lh, spacing: spacing))], size: CGSize(width: ceil(w), height: lh))
        b.string = string.string as NSString
        b.lineHeight = lh
        return Line(box: b, labelSize: CGSize(width: ceil(w), height: lh + spacing))
    }

    static func line(_ text: String, size: CGFloat) -> Line {
        let b = box(text, size: size, align: .start)
        let spacing = LoomTypesetter.lineHeight(font(size)).spacing
        return Line(box: b, labelSize: CGSize(width: b.size.width, height: ceil(b.size.height + spacing)))
    }

    static func digitWidth(_ size: CGFloat) -> CGFloat {
        if let w = digitWidths[size] { return w }
        let font = font(size)
        var width: CGFloat = 0
        for digit in 0...9 {
            let line = LoomCoreTextBackend.line("\(digit)", font: font)
            width = max(width, ceil(LoomTypesetter.lineWidth(line)))
        }
        if digitWidths.count > PieChartSectionPlan.fontCacheLimit { digitWidths.removeAll() }
        digitWidths[size] = width
        return width
    }

    static func measure(_ text: String, size: CGFloat, width: CGFloat) -> PieChartTotal<TextBox> {
        let (lh, spacing) = LoomTypesetter.lineHeight(font(size))
        return PieChartTotal(text, fontSize: size, width: width, digitWidth: digitWidth(size), height: lh + spacing) { character, remaining in
            let b = box(character, size: size, align: .center, width: remaining)
            return (b, b.size.width)
        }
    }

    static func counterBox(_ text: String, limit: CGFloat) -> CounterBox {
        let total = counter(text, limit: limit)
        let font = font(total.fontSize)
        let baseline = total.cells.first?.glyph.origins.first?.y ?? 0
        var spec = baseFont
        spec.size = total.fontSize
        let key = CounterBox.Key(text: text, font: spec, count: text)
        return CounterBox(key: key, segments: total.segments, boxes: total.cells.map { $0.glyph }, offsets: total.cells.map { $0.x }, advances: total.cells.map { $0.advance }, size: total.size, baseline: baseline, mid: baseline - font.capHeight / 2, morphHeight: font.ascender - font.descender)
    }

    static func counter(_ text: String, limit: CGFloat) -> PieChartTotal<TextBox> {
        PieChartTotal.fitting(limit) { size, width in measure(text, size: size, width: width) }
    }

    private struct LabelKey: Hashable {
        let text: String
        let size: CGFloat
        let color: CGColor
        let scale: CGFloat
        let space: CGColorSpace
    }

    private static var labels: [LabelKey: (image: CGImage?, size: CGSize)] = [:]

    static func labelImage(_ text: String, size: CGFloat, color: CGColor, scale: CGFloat, space: CGColorSpace) -> (image: CGImage?, size: CGSize) {
        let key = LabelKey(text: text, size: size, color: color, scale: scale, space: space)
        if let hit = labels[key] { return hit }
        let l = line(text, size: size)
        let made = (image(l, size: l.labelSize, color: color, scale: scale, space: space), l.labelSize)
        if labels.count >= PieChartSectionPlan.labelCacheLimit { labels.removeAll(keepingCapacity: true) }
        labels[key] = made
        return made
    }

    static func image(_ line: Line, size: CGSize, color: CGColor, scale: CGFloat, space: CGColorSpace) -> CGImage? {
        render(size: size, scale: scale, space: space) { ctx in
            line.box.draw(in: ctx, color: color, height: line.box.size.height)
        }
    }

    private static func render(size: CGSize, scale: CGFloat, space: CGColorSpace, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let pixels = LoomPieChartLabelPlan.pixelSize(pointSize: size, scale: scale, sideLimit: LoomRuntimeLimits.bitmapSide),
              let bitmap = LoomBitmap(width: pixels.width, height: pixels.height, space: space) else { return nil }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: CGFloat(pixels.height))
        ctx.scaleBy(x: scale, y: -scale)
        draw(ctx)
        return bitmap.makeImage()
    }
}
