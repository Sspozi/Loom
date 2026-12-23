import Foundation
import LoomCore

final class SegmentsBox {
    typealias Key = LoomSegmentsLabels

    let key: Key
    let boxes: [TextBox]
    let sizes: [CGSize]

    var overlappingFrames: [CGRect] {
        let height = key.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
        return LoomSegmentsGeometry.overlappingFrames(labelWidths: sizes.map { $0.width }, height: height)
    }

    var hasIcons: Bool { key.icons.contains { !$0.isEmpty } }

    init(key: Key, boxes: [TextBox]) {
        self.key = key
        self.boxes = boxes
        self.sizes = boxes.enumerated().map { index, box in
            LoomSegmentsGeometry.itemSize(text: box.size, iconCount: key.icons.indices.contains(index) ? key.icons[index].count : 0)
        }
    }
}

extension TextSystem {
    func segmentsBox(_ e: Element) -> SegmentsBox {
        let key = SegmentsBox.Key(e, themed: theme.compactSegmentStyle)
        if let b = e.textLayout as? SegmentsBox, b.key == key { return b }
        let font = key.font(e.effectiveFont)
        let boxes = key.titles.map { box(for: TextKey(text: $0, font: font, lineLimit: 1, align: .start, strike: false, underline: false)) }
        let b = SegmentsBox(key: key, boxes: boxes)
        e.textLayout = b
        return b
    }
}

extension LoomSegmentsTransition {
    var lens: LoomLensAnimation {
        switch self {
        case .immediate, .easeOut: return .immediate
        case let .spring(d): return .spring(duration: d)
        }
    }
}

public enum LoomSegmentsLens {
    public static var enabled: () -> Bool = { !LoomView.input.reducesTransparency }
}

final class LoomSegmentsStage {
    let viewport = LoomLensLayers.plain()
    let selection = LoomLensLayers.plain()

    init() {
        selection.isHidden = true
        selection.masksToBounds = true
        selection.loomContinuousCorners = true
        selection.edgeAntialiasingMask = []
        viewport.addSublayer(selection)
    }
}

final class LoomSelectionLens {
    static let restingBlurRadius: CGFloat = 16

    static var reduceMotion: () -> Bool = { LoomView.input.reducesMotion }

    private(set) var layers: LoomLensLayers?
    var now: () -> TimeInterval = { LoomHostClock.now }
    var schedule: (TimeInterval, DispatchWorkItem) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }
    private let stage: LoomSegmentsStage
    private var requestedMode: Bool?
    private var sources: [SegmentsLayer.Label] = []
    private var plan = LoomSelectionLensPlan()
    private var travel: DispatchWorkItem?
    private var drop: DispatchWorkItem?
    var scale: CGFloat = 2

    init(stage: LoomSegmentsStage) {
        self.stage = stage
    }

    deinit {
        travel?.cancel()
        drop?.cancel()
    }

    var liftsOnPress: Bool { layers != nil && !Self.reduceMotion() }
    var isLifted: Bool { plan.isLifted }
    var hasPending: Bool { travel != nil || drop != nil }

    func adopt(_ label: SegmentsLayer.Label) {
        (layers?.content ?? stage.viewport).addSublayer(label.layer)
    }

    @discardableResult
    func updateMode(content: [SegmentsLayer.Label], permitsLens: Bool = true) -> Bool {
        let enabled = permitsLens && LoomLensLayers.available && LoomSegmentsLens.enabled()
        guard requestedMode != enabled else { return false }
        requestedMode = enabled
        settle()
        let viewport = stage.viewport
        LoomLayerTransaction.still {
            if let layers {
                layers.reset()
                for l in content { viewport.insertSublayer(l.layer, below: layers.root) }
                layers.root.removeFromSuperlayer()
                self.layers = nil
            }
            if enabled, let lens = LoomLensLayers.make() {
                layers = lens
                viewport.addSublayer(lens.root)
                lens.layoutHost(viewport.bounds)
                for l in content { lens.content.addSublayer(l.layer) }
            }
            stage.selection.removeAnimation(forKey: "opacity")
            stage.selection.opacity = layers == nil ? 1 : 0
        }
        return true
    }

    func update(selection frame: CGRect?, lifted: Bool, sources: [SegmentsLayer.Label], transition: LoomSegmentsTransition) {
        plan.request(frame)
        self.sources = sources
        let opacity: Float = layers == nil ? 1 : 0
        if stage.selection.opacity != opacity {
            stage.selection.removeAnimation(forKey: "opacity")
            stage.selection.opacity = opacity
        }
        guard layers != nil else { return }
        let lift = lifted && liftsOnPress
        run(LoomMetalGlass.usable ? plan.updateMetal(lifted: lift, now: now())
            : plan.update(lifted: lift, transition: transition, now: now()))
    }

    private func run(_ step: LoomSelectionLensPlan.Step) {
        if step.cancelsTravel { cancel(&travel) }
        if step.cancelsDrop { cancel(&drop) }
        if let next = step.render { render(selection: next.selection, lifted: next.lifted, animation: next.transition.lens) }
        guard let timer = step.timer else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            switch timer {
            case .travel: self.travel = nil
            case .drop: self.drop = nil
            }
            if let next = self.plan.fire(timer) { self.render(selection: next.selection, lifted: next.lifted, animation: next.transition.lens) }
        }
        switch timer {
        case .travel: travel = work
        case .drop: drop = work
        }
        schedule(step.delay, work)
    }

    private func cancel(_ work: inout DispatchWorkItem?) {
        work?.cancel()
        work = nil
    }

    func render(selection frame: CGRect?, lifted: Bool, animation: LoomLensAnimation) {
        guard let layers else { return }
        layers.layoutHost(stage.viewport.bounds)
        guard let frame = plan.lensFrame(selection: frame, lifted: lifted) else {
            layers.reset()
            return
        }
        let sources = sources.map { label -> LoomLensSource in
            let l = label.layer
            return LoomLensSource(layer: l, frame: l.frame, bounds: l.bounds, magnificationCenter: CGPoint(x: l.frame.midX, y: l.frame.midY))
        }
        layers.update(lensFrame: frame, progress: lifted ? 1 : 0, backingScale: scale, animation: animation, restingBlurRadius: Self.restingBlurRadius, restingTint: stage.selection.backgroundColor, sources: sources)
    }

    private func settle() {
        cancel(&travel)
        cancel(&drop)
        plan.settle()
    }

    func reset() {
        settle()
        layers?.reset()
    }
}

final class SegmentsLayer: LoomLayer {
    final class Label {
        let layer = LoomLensLayers.plain()
        var accessory: Accessory?
        var textSize = CGSize.zero
        var rendered: (serial: UInt64, color: CGColor, scale: CGFloat)?
        var images: (selected: CGImage?, inactive: CGImage?)?

        init() {
            layer.contentsGravity = .center
        }

        func dropAccessory(animated: Bool = false) {
            accessory?.remove(animated: animated)
            accessory = nil
        }
    }

    final class Accessory {
        final class Icon {
            let layer = LoomLensLayers.plain()
            let name: String
            var load = LoomSegmentIconLoad()
            var request: LoomImageRequest?
            var animatesIn = false

            init(name: String) {
                self.name = name
                layer.contentsGravity = .resizeAspect
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            }

            func cancel() {
                load.cancel()
                request?.cancel()
                request = nil
            }

            deinit {
                request?.cancel()
            }
        }

        let text = LoomLensLayers.plain()
        var icons: [Icon] = []

        init() {
            text.contentsGravity = .center
        }

        static func drop(_ icon: Icon, animated: Bool) {
            icon.cancel()
            let layer = icon.layer
            guard animated, layer.superlayer != nil, layer.contents != nil else {
                layer.contents = nil
                layer.removeFromSuperlayer()
                return
            }
            LoomLayerTransaction.begin()
            LoomLayerTransaction.onCompletion {
                layer.contents = nil
                layer.removeFromSuperlayer()
            }
            LoomLensLayers.pop(layer, from: 1, to: 0, duration: 0.25)
            layer.opacity = 0
            LoomLayerTransaction.commit()
        }

        func remove(animated: Bool = false) {
            text.contents = nil
            text.removeFromSuperlayer()
            for icon in icons { Accessory.drop(icon, animated: animated) }
            icons = []
        }
    }

    weak var images: LoomImageSource?
    let stage = LoomSegmentsStage()
    private(set) var labels: [Label] = []
    private var content = LoomSegmentsContent<CGColor>()
    private var state = LoomSegmentsState()
    var accessibilityTabs: [String: LoomSegmentAccessibilityItem] = [:]
    private(set) lazy var lens = LoomSelectionLens(stage: stage)

    weak var renderer: Renderer?
    private(set) var native: LoomGlassSegmentedControl?

    override func commonInit() {
        super.commonInit()
        masksToBounds = false
        addSublayer(stage.viewport)
    }

    var selectedIndex: Int? { state.selectedIndex }
    var scrollOffset: CGFloat { state.scrollOffset }
    var controlHeight: CGFloat { current.layout.controlHeight }
    var maximumScrollOffset: CGFloat { current.layout.maximumScrollOffset }
    var slotFrames: [CGRect] { current.slots }
    var accessories: [Accessory?] { labels.map(\.accessory) }
    var isTracking: Bool { state.isTracking }
    private var compactStyle: LoomCompactSegmentStyle? { state.layout.compactStyle }

    private var current: LoomSegmentsState {
        var state = state
        state.layout.bounds = bounds
        return state
    }

    private func dropNative() {
        guard let native else { return }
        native.unmount()
        renderer?.metalGlass.drop(control: self)
        self.native = nil
        stage.viewport.isHidden = false
    }

    private func configureNative(_ e: Element, theme: LoomTheme) -> Bool {
        let s = e.style
        guard !s.glassSize.isEmpty, LoomMetalGlass.usable, let size = MetalGlassSegmentSize(name: s.glassSize) else {
            dropNative()
            return false
        }
        let titles = LoomSegmentOption.read(s.steps).map(\.title)
        let index = LoomSegmentSelection.nearestIndex(of: s.value, count: titles.count)
        let dark: Bool
        switch LoomSurfaceValues.field(s.backdrop, "appearance")?.text {
        case "dark": dark = true
        case "light": dark = false
        default: dark = theme.isDark
        }
        let key = LoomMetalGlass.stills ? LoomMetalGlass.stillKey : (renderer?.metalGlassKeyWindow ?? true)
        let control: LoomGlassSegmentedControl
        if let n = native {
            control = n
            control.configure(labels: titles, size: size, selected: index, dark: dark, key: key)
        } else {
            control = LoomGlassSegmentedControl(labels: titles, size: size, selected: index ?? 0)
            control.configure(labels: titles, size: size, selected: index, dark: dark, key: key)
            native = control
            state.dropTracking()
            lens.reset()
        }
        stage.viewport.isHidden = true
        if index != nil { state.selectedIndex = index }
        control.mount(on: self)
        if let renderer {
            renderer.metalGlass.register(control: control, owner: self)
            LoomMetalGlass.track(renderer)
            control.redraw = { [weak renderer, weak control] in
                DispatchQueue.main.async { renderer?.drawMetalControl(control) }
            }
            renderer.scheduleMetalGlass()
        }
        let disabledOpacity = s.disabled ? Float(0.45 * s.opacity) : Float(s.opacity)
        if opacity != disabledOpacity { opacity = disabledOpacity }
        return true
    }

    func reset() {
        dropNative()
        state.reset()
        lens.reset()
        stage.selection.removeAllAnimations()
        stage.selection.isHidden = true
        accessibilityTabs = [:]
        for label in labels where label.accessory != nil {
            label.dropAccessory()
            label.rendered = nil
        }
        content.forgetDecorations()
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        if s.disabled { cancelTracking() }
        if configureNative(e, theme: theme) { return }
        let box = e.textLayout as? SegmentsBox
        let options = box == nil ? LoomSegmentOption.read(s.steps) : []
        var next = LoomSegmentsContent<CGColor>()
        next.titles = box?.key.titles ?? options.map(\.title)
        next.icons = LoomSegmentsContent<CGColor>.icons(box?.key.icons ?? options.map(\.icons))
        next.compact = s.compact
        next.compactStyle = box?.key.compactStyle
        next.overlapping = s.overlapping
        next.options = s.overlapping ? s.steps : .null
        let allowsNoSelection = s.overlapping || s.value == -1
        let index = allowsNoSelection ? LoomSegmentSelection.exactIndex(of: s.value, count: next.titles.count)
            : LoomSegmentSelection.nearestIndex(of: s.value, count: next.titles.count)
        let dark = LoomSurfaceValues.field(s.backdrop, "appearance")?.text == "dark"
        let tinted = LoomSegmentsGeometry.isTinted(s.backdrop)
        let color = dark || tinted ? LoomTheme.rgb(0xFFFFFF) : theme.color(.token("text"), default: "text")
        let tint = color.copy(alpha: LoomSegmentsContent<CGColor>.tintAlpha(tinted: tinted, dark: dark || theme.isDark)) ?? color
        next.ink = color
        next.inactiveInk = next.compactStyle.map { theme.color($0.inactiveText, default: "secondary") }
        let change = content.update(to: next, index: index, selected: selectedIndex, isTracking: isTracking)
        switch change.tracking {
        case .continues:
            break
        case .restarts:
            cancelTracking()
            lens.reset()
            state.request(nil)
        case .forgetsPosition:
            cancelTracking()
            state.forgetAppliedPosition()
        }
        state.layout.bounds = bounds
        state.layout.compact = s.compact
        state.layout.compactStyle = next.compactStyle
        state.layout.elementRightToLeft = e.rightToLeft
        state.layout.overlapping = s.overlapping
        lens.scale = contentsScale
        LoomLayerTransaction.still {
            let selection = stage.selection
            selection.cornerRadius = max(0, (controlHeight - state.layout.selectionInset * 2) / 2)
            let selectionColor = compactStyle.map { theme.color($0.selection, default: "surface") } ?? tint
            if selection.backgroundColor != selectionColor { selection.backgroundColor = selectionColor }
            if let compactStyle {
                backgroundColor = theme.color(compactStyle.track, default: "surface")
                cornerRadius = controlHeight / 2
            }
            if change.rebuildsLabels || labels.count != (box?.boxes.count ?? labels.count) { rebuildLabels(box) }
            if let box { drawLabels(box, color: color) }
        }
        for label in labels {
            for icon in label.accessory?.icons ?? [] { loadIcon(icon) }
        }
        let disabledOpacity = s.disabled ? Float(0.45 * s.opacity) : Float(s.opacity)
        if opacity != disabledOpacity { opacity = disabledOpacity }
        perform(state.apply(index: index, position: s.position, count: content.titles.count, resets: change.resets, clears: allowsNoSelection))
    }

    private func perform(_ change: LoomSegmentsState.Change) {
        switch change {
        case .none: return
        case let .layout(transition): updateLayout(transition)
        case let .selection(position, animated): setSelection(position: position, animated: animated)
        }
    }

    private func rebuildLabels(_ box: SegmentsBox?) {
        while labels.count > content.titles.count {
            let label = labels.removeLast()
            label.layer.removeFromSuperlayer()
            label.dropAccessory()
        }
        while labels.count < content.titles.count {
            let label = Label()
            lens.adopt(label)
            labels.append(label)
        }
        state.layout.labelSizes = box?.sizes ?? Array(repeating: .zero, count: labels.count)
        let animated = selectedIndex != nil
        for (i, label) in labels.enumerated() {
            label.rendered = nil
            label.images = nil
            label.textSize = box?.boxes[i].size ?? .zero
            syncAccessory(of: label, names: box != nil && i < content.icons.count ? content.icons[i] : [], animated: animated)
        }
    }

    private func drawLabels(_ box: SegmentsBox, color: CGColor) {
        for (i, (label, b)) in zip(labels, box.boxes).enumerated() {
            let target = label.accessory?.text ?? label.layer
            label.layer.contentsScale = contentsScale
            target.contentsScale = contentsScale
            if let r = label.rendered, r.serial == b.serial, r.color == color, r.scale == contentsScale { continue }
            label.rendered = (b.serial, color, contentsScale)
            target.bounds = CGRect(origin: .zero, size: b.size)
            let selected = TextRasterizer.draw(b, color: color, size: b.size, scale: contentsScale, inset: Insets(), align: .start, space: rasterSpace)
            if let inactiveInk = content.inactiveInk {
                let inactive = TextRasterizer.draw(b, color: inactiveInk, size: b.size, scale: contentsScale, inset: Insets(), align: .start, space: rasterSpace)
                label.images = (selected, inactive)
                target.contents = i == state.highlighted ? selected : inactive
            } else {
                target.contents = selected
            }
        }
    }

    private func syncAccessory(of label: Label, names: [String], animated: Bool) {
        guard !names.isEmpty else {
            label.dropAccessory(animated: animated)
            return
        }
        let accessory: Accessory
        if let existing = label.accessory {
            accessory = existing
        } else {
            accessory = Accessory()
            label.accessory = accessory
            label.layer.contents = nil
            label.layer.addSublayer(accessory.text)
        }
        let (kept, unused) = LoomSegmentIcons.reuse(accessory.icons.map(\.name), for: names)
        let next = zip(names, kept).map { name, place -> Accessory.Icon in
            if let place { return accessory.icons[place] }
            let icon = Accessory.Icon(name: name)
            icon.animatesIn = animated
            label.layer.addSublayer(icon.layer)
            return icon
        }
        for place in unused { Accessory.drop(accessory.icons[place], animated: animated) }
        accessory.icons = next
        for icon in next { loadIcon(icon) }
    }

    private func loadIcon(_ icon: Accessory.Icon) {
        guard let generation = icon.load.begin(scale: contentsScale) else { return }
        icon.request?.cancel()
        icon.request = nil
        icon.layer.contentsScale = contentsScale
        icon.layer.contents = nil
        guard let images, images.handles(icon.name) else { return }
        let size = CGSize(width: LoomSegmentsGeometry.iconSize, height: LoomSegmentsGeometry.iconSize)
        icon.request = images.loadImage(icon.name, size: size, scale: contentsScale) { [weak icon] image, _ in
            guard let icon, icon.load.generation == generation else { return }
            LoomFrameCommit.perform { [weak icon] in
                guard let icon, icon.load.generation == generation else { return }
                let appears = icon.layer.contents == nil && image != nil && icon.animatesIn
                LoomLayerTransaction.still { icon.layer.contents = image }
                if appears { LoomLensLayers.pop(icon.layer, from: 0, to: 1, duration: 0.2) }
            }
        }
    }

    override func layoutContent() {
        if let native {
            native.dirty = true
            renderer?.scheduleMetalGlass()
            return
        }
        updateLayout(.immediate)
    }

    func scrollSegments(to offset: CGFloat) {
        state.layout.bounds = bounds
        perform(state.scroll(to: offset))
    }

    private func setSelection(position: CGFloat, animated: Bool) {
        let movement = state.select(position, animated: animated, now: LoomHostClock.now, reduceMotion: LoomSelectionLens.reduceMotion())
        if movement.transition == .immediate { stage.selection.removeAllAnimations() }
        updateCompactLabels(animated: movement.fadesLabels)
        updateLayout(movement.transition)
    }

    private func updateCompactLabels(animated: Bool) {
        guard let (previous, index) = state.highlight() else { return }
        LoomLayerTransaction.still {
            for target in [previous, index].compactMap({ $0 }) where labels.indices.contains(target) {
                let label = labels[target]
                guard let images = label.images else { continue }
                if animated, !LoomSelectionLens.reduceMotion() { LoomLensLayers.fadeContents(of: label.layer, duration: 0.15) }
                label.layer.contents = target == index ? images.selected : images.inactive
            }
        }
    }

    func updateLayout(_ transition: LoomSegmentsTransition) {
        let size = bounds.size
        if lens.updateMode(content: labels, permitsLens: compactStyle == nil) { state.lifted = false }
        state.layout.bounds = bounds
        let maximumOffset = state.fitViewport()
        var frame: CGRect?
        LoomLayerTransaction.still {
            let viewport = stage.viewport, selection = stage.selection
            viewport.frame = CGRect(origin: .zero, size: size)
            viewport.masksToBounds = maximumOffset > 0
            viewport.cornerRadius = maximumOffset > 0 ? size.height / 2 : 0
            let slots = state.slots
            layoutLabels(in: slots)
            if let position = state.position, !slots.isEmpty {
                let f = state.layout.pillFrame(at: position, slots: slots)
                let t: LoomSegmentsTransition = selection.isHidden ? .immediate : transition
                selection.isHidden = false
                movePill(to: f, transition: t)
                frame = f
            } else {
                selection.isHidden = true
                updateCompactLabels(animated: false)
            }
        }
        lens.update(selection: frame, lifted: state.lifted, sources: labels, transition: transition)
    }

    private func layoutLabels(in slots: [CGRect]) {
        let layout = state.layout
        for (i, (label, slot)) in zip(labels, slots).enumerated() {
            let ls = i < layout.labelSizes.count ? layout.labelSizes[i] : label.layer.bounds.size
            label.layer.frame = layout.labelFrame(size: ls, slot: slot, scale: contentsScale)
            guard let accessory = label.accessory else { continue }
            accessory.text.frame = layout.textFrame(size: label.textSize, label: ls, scale: contentsScale)
            for (k, icon) in accessory.icons.enumerated() {
                icon.layer.frame = layout.iconFrame(at: k, textWidth: label.textSize.width, label: ls, scale: contentsScale)
            }
        }
    }

    private func movePill(to frame: CGRect, transition: LoomSegmentsTransition) {
        let pill = stage.selection
        if transition == .immediate, pill.frame == frame, state.keepsSettling(now: LoomHostClock.now) { return }
        let model = LoomSegmentsPillMotion.Place(origin: pill.position, size: pill.bounds.size)
        LoomLensLayers.run(LoomSegmentsPillMotion(to: frame, model: model, shown: LoomLensLayers.shown(pill), transition: transition), on: pill)
    }

    func hover(at p: CGPoint?) {
        guard let native else { return }
        native.hover(at: p.map { native.localPoint($0, hostBounds: bounds) })
    }

    func press(at p: CGPoint) {
        if let native {
            native.press(at: native.localPoint(p, hostBounds: bounds))
            return
        }
        state.layout.bounds = bounds
        guard state.press(at: p) else { return }
        lens.updateMode(content: labels, permitsLens: compactStyle == nil)
        perform(state.lift(permitted: lens.liftsOnPress))
    }

    func drag(to p: CGPoint) {
        if let native {
            native.drag(to: native.localPoint(p, hostBounds: bounds))
            return
        }
        state.layout.bounds = bounds
        perform(state.drag(to: p))
    }

    func release(at p: CGPoint) -> (index: Int, changed: Bool)? {
        if let native {
            let before = selectedIndex
            guard let index = native.release(at: native.localPoint(p, hostBounds: bounds)) else { return nil }
            state.selectedIndex = index
            return (index, index != before)
        }
        state.layout.bounds = bounds
        let (pick, change) = state.release(at: p)
        perform(change)
        return pick.map { ($0.index, $0.changed) }
    }

    func markAccessibilitySelection(_ id: String) {
        state.request(id)
    }

    func isAccessibilitySelected(id: String, index: Int) -> Bool {
        state.isSelected(id: id, index: index)
    }

    func cancelTracking() {
        if let native {
            if native.model.pressing { native.cancel() }
            return
        }
        state.layout.bounds = bounds
        perform(state.cancel())
    }

    func scrollWheel(deltaX: CGFloat, deltaY: CGFloat, shift: Bool) -> Bool {
        state.layout.bounds = bounds
        guard let change = state.wheel(deltaX: deltaX, deltaY: deltaY, shift: shift) else { return false }
        perform(change)
        return true
    }
}

extension SegmentsLayer: LoomSegmentsWheelTarget {}
