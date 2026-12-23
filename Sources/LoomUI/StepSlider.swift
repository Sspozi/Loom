import Foundation
import LoomCore
import LoomCoreAnimationCA
import LoomNavigation

final class StepSliderBox {
    struct Key: Equatable {
        let titles: [String]
        let markers: [CGFloat]
    }

    let key: Key
    let titles: [TextBox]
    let markers: [TextBox]

    init(key: Key, titles: [TextBox], markers: [TextBox]) {
        self.key = key
        self.titles = titles
        self.markers = markers
    }
}

extension TextSystem {
    func stepSliderBox(_ e: Element) -> StepSliderBox {
        let read = LoomStepOption.read(e.style.steps)
        let key = StepSliderBox.Key(titles: read.titled ? read.options.map(\.title) : [], markers: LoomStepOption.markers(e.style.markers))
        if let b = e.textLayout as? StepSliderBox, b.key == key { return b }
        func text(_ string: String, size: CGFloat) -> TextBox {
            box(for: TextKey(text: string, font: FontSpec(size: size), lineLimit: 1, align: .start, strike: false, underline: false))
        }
        let b = StepSliderBox(key: key, titles: key.titles.map { text($0, size: 12) }, markers: key.markers.map { text("A", size: $0) })
        e.textLayout = b
        return b
    }
}

extension LoomStepSliderMotion {
    static var reduceMotion: () -> Bool = { LoomMotionPreferences.reduceMotion }
}

final class StepSliderLayer: LoomLayer {
    let accentLine = CALayer()
    let grayLine = CALayer()
    let thumb = CALayer()
    let lensHost = LoomLensLayers.plain()
    private(set) var lens: LoomLensLayers?
    private(set) var squares: [CALayer] = []
    private(set) var dots: [CALayer] = []
    private(set) var titleLayers: [CALayer] = []
    private(set) var imageLayers: [CALayer] = []
    private(set) var markerLayers: [CALayer] = []
    private(set) var geometry: LoomStepSliderGeometry?
    private(set) var pendingSelect: DispatchWorkItem?
    private var state = LoomStepSliderState()
    private var options: [LoomStepOption] = []
    private var titled = false
    private var ink = LoomStepSliderInk<CGColor>()
    private var insets = Insets()
    private var box: StepSliderBox?
    private var colors: (accent: CGColor, gray: CGColor, text: CGColor, card: CGColor, border: CGColor)?
    private var images: ((String) -> CGImage?)?
    private var mirrored = false
    private var textsMirrored = false
    var now: () -> CFTimeInterval = { CACurrentMediaTime() }
    var schedule: (TimeInterval, DispatchWorkItem) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }
    var lensEnabled: () -> Bool = { LoomControlLens.enabled() && LoomLensLayers.available }

    override func commonInit() {
        super.commonInit()
        for l in [accentLine, grayLine, thumb] { l.delegate = LoomActionlessDelegate.shared }
        grayLine.anchorPoint = CGPoint(x: 1, y: 0)
        thumb.backgroundColor = LoomTheme.rgb(0xffffff)
        thumb.cornerRadius = LoomStepSliderGeometry.thumbSize.height / 2
        thumb.borderWidth = 0.5
        if #available(macOS 10.15, *) { thumb.cornerCurve = .continuous }
        thumb.zPosition = 1
        lensHost.zPosition = 2
        addSublayer(accentLine)
        addSublayer(grayLine)
        addSublayer(thumb)
        addSublayer(lensHost)
    }

    var current: Int { state.current }
    var tracking: Bool { state.tracking }
    var lifted: Bool { state.lifted }
    var dragPosition: CGFloat? { state.dragPosition }
    var stepRects: [CGRect] { geometry?.stepRects ?? [] }

    func accessibilityValue() -> String? {
        options.indices.contains(current) ? options[current].label : nil
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let read = LoomStepOption.read(e.style.steps)
        let nextColors = (accent: theme.color(nil, default: "accent"), gray: theme.color(nil, default: "secondary"), text: theme.color(nil, default: "text"), card: theme.color(nil, default: "card"), border: theme.color(nil, default: "separator"))
        let nextBox = e.textLayout as? StepSliderBox
        let nextMirrored = e.style.flipsForRightToLeft
        let changed = read.options != options || read.titled != titled || insets != e.style.padding || box !== nextBox || !sameColors(nextColors) || nextMirrored != mirrored
        mirrored = nextMirrored
        options = read.options
        titled = read.titled
        insets = e.style.padding
        box = nextBox
        colors = nextColors
        images = theme.images
        if e.style.disabled {
            cancelTracking()
            cancelPendingSelection()
        }
        if state.show(e.style.value, count: options.count, changed: changed, at: now()) { layoutContent() }
    }

    private func sameColors(_ c: (accent: CGColor, gray: CGColor, text: CGColor, card: CGColor, border: CGColor)) -> Bool {
        guard let colors else { return false }
        return colors.accent == c.accent && colors.gray == c.gray && colors.text == c.text && colors.card == c.card && colors.border == c.border
    }

    override func layoutContent() {
        guard let colors else { return }
        let markerWidths = (box?.markers ?? []).map { $0.size.width }
        let g = LoomStepSliderGeometry(size: bounds.size, count: options.count, insets: insets, titled: titled, markerWidths: markerWidths, scale: contentsScale)
        geometry = g
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lensHost.bounds = bounds
        lensHost.position = .zero
        lens?.layoutHost(lensHost.bounds)
        guard g.count > 0 else {
            for l in [accentLine, grayLine, thumb] { l.isHidden = true }
            sync(&squares, 0)
            sync(&dots, 0)
            sync(&titleLayers, 0)
            sync(&imageLayers, 0)
            sync(&markerLayers, 0)
            ink = LoomStepSliderInk()
            lens?.reset()
            CATransaction.commit()
            return
        }
        for l in [accentLine, grayLine, thumb] { l.isHidden = false }
        accentLine.backgroundColor = colors.accent
        accentLine.frame = g.lineRect
        grayLine.backgroundColor = colors.gray
        grayLine.position = CGPoint(x: g.lineEnd, y: g.lineY)
        thumb.borderColor = colors.border
        sync(&squares, g.count)
        sync(&dots, g.count)
        for i in 0..<g.count {
            squares[i].backgroundColor = colors.card
            squares[i].frame = g.squareRect(i)
            dots[i].frame = g.dotRect(i)
            dots[i].cornerRadius = LoomStepSliderGeometry.dot / 2
        }
        layoutTexts(g, colors: colors)
        counterMirrorTexts()
        showPosition()
        CATransaction.commit()
        updateLens(from: nil, animation: .immediate)
    }

    private func sync(_ layers: inout [CALayer], _ count: Int) {
        while layers.count > count { layers.removeLast().removeFromSuperlayer() }
        while layers.count < count {
            let l = LoomLensLayers.plain()
            l.contentsGravity = .center
            insertSublayer(l, below: thumb)
            layers.append(l)
        }
    }

    private func layoutTexts(_ g: LoomStepSliderGeometry, colors: (accent: CGColor, gray: CGColor, text: CGColor, card: CGColor, border: CGColor)) {
        let markers = box?.markers ?? []
        let titles = box?.titles ?? []
        let labels = LoomStepSliderLabels(titles: titles.count, options: options)
        let shown = labels.titles == .none ? [] : titles
        sync(&markerLayers, markers.count)
        sync(&titleLayers, shown.count)
        sync(&imageLayers, labels.pictures.count)
        if ink.changes(texts: (markers + shown).map(\.serial), images: labels.images, colors: [colors.text, colors.gray], scale: contentsScale) {
            for (i, b) in markers.enumerated() { paint(markerLayers[i], b, colors.text) }
            for (i, b) in shown.enumerated() { paint(titleLayers[i], b, colors.gray) }
        }
        for (i, b) in markers.enumerated() { markerLayers[i].frame = g.markerRect(i, size: b.size) }
        let scale = max(1, contentsScale)
        let pictures = labels.pictures.map { images?($0) }
        let sizes = pictures.map { $0.map { CGSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale) } }
        let placed = labels.frames(in: g, titles: shown.map(\.size), pictures: sizes)
        for (layer, frame) in zip(titleLayers, placed.titles) { layer.frame = frame }
        for (i, layer) in imageLayers.enumerated() {
            layer.contents = pictures[i]
            layer.contentsScale = scale
            layer.frame = placed.pictures[i]
        }
    }

    private func counterMirrorTexts() {
        guard mirrored || textsMirrored else { return }
        textsMirrored = mirrored
        let transform = mirrored ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        for layer in markerLayers + titleLayers + imageLayers where !CATransform3DEqualToTransform(layer.transform, transform) {
            layer.transform = transform
        }
    }

    private func paint(_ layer: CALayer, _ box: TextBox, _ color: CGColor) {
        layer.contentsScale = contentsScale
        layer.contents = TextRasterizer.draw(box, color: color, size: box.size, scale: contentsScale, inset: Insets(), align: .start, space: rasterSpace)
    }

    private func showPosition() {
        guard let g = geometry, g.count > 0, let colors else { return }
        let position = state.target
        func color(_ passed: Bool) -> CGColor { passed ? colors.accent : colors.gray }
        thumb.frame = g.thumbRect(at: position)
        grayLine.bounds = CGRect(x: 0, y: 0, width: g.remainder(after: position), height: 2)
        for (i, dot) in dots.enumerated() { dot.backgroundColor = color(LoomStepSliderGeometry.isPassed(i, at: position)) }
        guard let settle = state.settle(at: now()) else {
            for l in [thumb, grayLine] + dots { l.removeAnimation(forKey: "stepSettle") }
            return
        }
        let begin = convertTime(settle.begin, from: nil)
        func play(_ a: CAAnimation, on layer: CALayer) {
            a.duration = LoomStepSliderMotion.settle.duration
            a.beginTime = begin
            a.fillMode = .backwards
            layer.add(a, forKey: "stepSettle")
        }
        let move = CAKeyframeAnimation(keyPath: "position.x")
        move.values = settle.positions.map(g.centerX)
        move.calculationMode = .linear
        play(move, on: thumb)
        play(LoomStepSliderMotion.settle.animation(keyPath: "bounds.size.width", from: g.remainder(after: settle.from), to: grayLine.bounds.width), on: grayLine)
        for (i, dot) in dots.enumerated() {
            guard let track = settle.dotTrack(i) else {
                dot.removeAnimation(forKey: "stepSettle")
                continue
            }
            let a = CAKeyframeAnimation(keyPath: "backgroundColor")
            a.values = track.passed.map(color)
            a.keyTimes = track.times.map { NSNumber(value: $0) }
            a.calculationMode = .discrete
            play(a, on: dot)
        }
    }

    private func updateLens(from previous: CGRect?, animation: LoomLensAnimation) {
        guard let g = geometry, g.count > 0, lensEnabled() else {
            if let lens {
                self.lens = nil
                lens.reset()
                lens.root.removeFromSuperlayer()
            }
            setThumbOpacity(1, animated: false)
            return
        }
        let pose = state.lensPose(in: g, from: previous)
        if pose.isLifted, lens == nil, let created = LoomLensLayers.make() {
            lens = created
            lensHost.addSublayer(created.root)
            created.layoutHost(lensHost.bounds)
            created.update(lensFrame: pose.start, progress: 0, backingScale: contentsScale, animation: .immediate, restingBlurRadius: 0, restingTint: nil, sources: [])
        }
        guard let lens else {
            setThumbOpacity(1, animated: false)
            return
        }
        lens.layoutHost(lensHost.bounds)
        lens.update(lensFrame: pose.frame, progress: pose.progress, backingScale: contentsScale, animation: animation, restingBlurRadius: 0, restingTint: nil, sources: [])
        setThumbOpacity(pose.thumbOpacity(covered: lens.hasSurface), animated: true)
    }

    private func setThumbOpacity(_ opacity: Float, animated: Bool) {
        guard thumb.opacity != opacity else { return }
        let previous = thumb.presentation()?.opacity ?? thumb.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumb.opacity = opacity
        if animated {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = previous
            a.toValue = opacity
            a.duration = LoomStepSliderMotion.fadeDuration
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            thumb.add(a, forKey: "stepFade")
        } else {
            thumb.removeAnimation(forKey: "stepFade")
        }
        CATransaction.commit()
    }

    private func cancelPendingSelection() {
        pendingSelect?.cancel()
        pendingSelect = nil
        state.dropCommit()
    }

    @discardableResult
    func press(at p: CGPoint) -> Bool {
        guard let g = geometry, let from = state.press(at: p, in: g, lifts: lensEnabled(), reduceMotion: LoomStepSliderMotion.reduceMotion(), time: now()) else { return false }
        cancelPendingSelection()
        LoomLayerTransaction.still { showPosition() }
        updateLens(from: g.thumbRect(at: from), animation: .spring(duration: LoomStepSliderMotion.lensDuration))
        return true
    }

    func drag(to p: CGPoint) {
        guard let g = geometry, state.drag(toX: p.x, in: g) else { return }
        LoomLayerTransaction.still { showPosition() }
        updateLens(from: nil, animation: .immediate)
    }

    func release(commit: @escaping (Int) -> Void) {
        guard let release = state.release(reduceMotion: LoomStepSliderMotion.reduceMotion(), time: now()) else { return }
        LoomLayerTransaction.still { showPosition() }
        updateLens(from: geometry?.thumbRect(at: release.from), animation: .spring(duration: LoomStepSliderMotion.lensDuration))
        guard release.changes else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pendingSelect = nil
            commit(release.index)
        }
        pendingSelect = work
        schedule(LoomStepSliderMotion.applyDelay, work)
    }

    func cancelTracking() {
        guard state.cancelPress() else { return }
        LoomLayerTransaction.still { showPosition() }
        lens?.reset()
        setThumbOpacity(1, animated: false)
    }

    func step(_ delta: Int) -> Int? {
        guard let next = state.step(delta) else { return nil }
        cancelPendingSelection()
        LoomLayerTransaction.still { showPosition() }
        updateLens(from: nil, animation: .immediate)
        return next
    }

    func reset() {
        cancelPendingSelection()
        state = LoomStepSliderState()
        ink = LoomStepSliderInk()
        box = nil
        colors = nil
        geometry = nil
        options = []
        lens?.reset()
        lens?.root.removeFromSuperlayer()
        lens = nil
        thumb.opacity = 1
        for l in [thumb, grayLine] + dots { l.removeAllAnimations() }
    }
}
