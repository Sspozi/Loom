import CLoomHost
import Foundation
import LoomCore

enum GlassClock {
    static var override: (() -> Double)?
    static var frameTime = 0.0
    private static var stamp = ContinuousClock.now

    static func frame(_ time: Double) {
        frameTime = time
        stamp = ContinuousClock.now
    }

    static func now() -> Double {
        if let override { return override() }
        if GlassHost.capturing { return frameTime }
        let passed = stamp.duration(to: ContinuousClock.now).components
        return frameTime + Double(passed.seconds) + Double(passed.attoseconds) * 1e-18
    }
}

struct GlassLabel {
    var x = 0
    var y = 0
    var width = 0
    var height = 0
    var advance = 0.0
    var coverage: [UInt8] = []
}

final class GlassLabels {
    var rasterize: (String, Double, CGPoint, Bool) -> GlassLabel = { text, scale, at, light in
        let made = loom_label_mask(text, Palette.system, Float(MetalGlassSegmentedLayout.fontSize), 400, Float(scale), Float(at.x), Float(at.y), light)
        var label = GlassLabel(x: Int(made.x), y: Int(made.y), width: Int(made.width), height: Int(made.height), advance: Double(made.advance))
        let count = label.width * label.height
        if count > 0 {
            var pixels = [UInt8](repeating: 0, count: count)
            if loom_label_mask_copy(&pixels, count) { label.coverage = pixels }
        }
        return label
    }
    private var cache: [String: GlassLabel] = [:]

    private func label(_ text: String, scale: Double, at: CGPoint, light: Bool) -> GlassLabel {
        let fx = Double(at.x) * scale, fy = Double(at.y) * scale
        let wholeX = fx.rounded(.down), wholeY = fy.rounded(.down)
        let key = "\(light)|\(scale)|\(Int((fx - wholeX) * 16))|\(Int((fy - wholeY) * 16))|\(text)"
        var made: GlassLabel
        if let kept = cache[key] {
            made = kept
        } else {
            made = rasterize(text, scale, at, light)
            made.x -= Int(wholeX)
            made.y -= Int(wholeY)
            if cache.count > 256 { cache.removeAll() }
            cache[key] = made
        }
        made.x += Int(wholeX)
        made.y += Int(wholeY)
        return made
    }

    func advance(_ text: String, scale: Double) -> Double { label(text, scale: scale, at: .zero, light: false).advance }

    func mask(_ text: String, scale: Double, at: CGPoint, light: Bool) -> GlassProgramMask? {
        let made = label(text, scale: scale, at: at, light: light)
        guard made.width > 0, made.coverage.count == made.width * made.height else { return nil }
        return GlassProgramMask(coverage: made.coverage, width: made.width, height: made.height,
                                rect: CGRect(x: Double(made.x) / scale, y: Double(made.y) / scale, width: Double(made.width) / scale, height: Double(made.height) / scale))
    }
}

final class SegmentedGlass {
    weak var element: Element?
    let model: MetalGlassSegmentedLens
    private var labels: [String]
    private var size: MetalGlassSegmentSize
    private var applied: Int?
    private var released: Int?
    var origin = CGPoint.zero

    init(_ element: Element, layout: MetalGlassSegmentedLayout, selected: Int?) {
        self.element = element
        labels = layout.labels
        size = layout.size
        model = MetalGlassSegmentedLens(layout: layout, selected: selected ?? 0)
        applied = selected
    }

    func configure(labels: [String], size: MetalGlassSegmentSize, selected: Int?, layout: () -> MetalGlassSegmentedLayout) {
        if labels != self.labels || size != self.size {
            self.labels = labels
            self.size = size
            model.setLayout(layout(), selected: selected ?? model.selected)
            applied = selected
            released = nil
        }
        guard let selected, !model.pressing else { return }
        if selected != (released ?? applied) { model.setSelected(selected, animated: applied != nil, time: GlassClock.now()) }
        released = nil
        applied = selected
    }

    func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }

    func press(_ p: CGPoint) {
        let q = local(p)
        model.mouseDown(x: Double(q.x), y: Double(q.y), time: GlassClock.now())
    }

    func drag(_ p: CGPoint) {
        let q = local(p)
        model.mouseDragged(x: Double(q.x), y: Double(q.y), time: GlassClock.now())
    }

    func release(_ p: CGPoint) -> Int? {
        guard model.pressing else { return nil }
        let q = local(p)
        model.mouseUp(x: Double(q.x), y: Double(q.y), time: GlassClock.now())
        let index = model.releasedSelection ?? model.selected
        released = index
        return index
    }

    func hover(_ p: CGPoint?) -> Bool {
        if let p { return model.pointerMoved(x: Double(local(p).x), time: GlassClock.now()) }
        return model.pointerExited(time: GlassClock.now())
    }

    func cancel() {
        if model.pressing { model.cancel(time: GlassClock.now()) }
    }

    func index(at p: CGPoint) -> Int? {
        let q = local(p)
        return model.layout.pillFrames.firstIndex { q.x >= $0.minX - 2.5 && q.x < $0.maxX + 2.5 }
    }
}

final class PressGlass {
    weak var element: Element?
    var press: MetalGlassPress

    init(_ element: Element, at local: CGPoint) {
        self.element = element
        press = MetalGlassPress(width: Double(element.frame.width), height: Double(element.frame.height))
        press.press(at: local, time: GlassClock.now())
    }

    func state(at t: Double) -> (state: MetalGlassPress.State, moving: Bool) {
        let now = press.state(at: t)
        let moving = [0.02, 0.05, 0.11].contains { offset in
            let later = press.state(at: t + offset)
            return abs(later.scale - now.scale) > 1e-4 || abs(later.glowOpacity - now.glowOpacity) > 1e-3 || abs(later.bigGlowOpacity - now.bigGlowOpacity) > 1e-3
                || abs(later.glowSize - now.glowSize) > 0.05 || hypot(later.glowCenter.x - now.glowCenter.x, later.glowCenter.y - now.glowCenter.y) > 0.05
        }
        return (now, moving)
    }
}

final class LensGlass {
    static let slide = MetalGlassSpring(response: 0.47, dampingFraction: 0.7)

    weak var element: Element?
    private(set) var lifted = false
    private var width = MetalGlassSpringValue(0)
    private var height = MetalGlassSpringValue(0)
    private var progress = MetalGlassSpringValue(0)
    private var position: MetalGlassSpringValue
    private var on: Bool
    var offset = 0.0

    init(_ element: Element, on: Bool) {
        self.element = element
        self.on = on
        position = MetalGlassSpringValue(on ? 1 : 0)
    }

    func select(_ value: Bool) {
        guard value != on else { return }
        on = value
        position.retarget(value ? 1 : 0, spring: Self.slide, at: GlassClock.now())
    }

    func lift(_ value: Bool, rest: CGSize, lifted size: CGSize) {
        guard value != lifted else { return }
        lifted = value
        let t = GlassClock.now(), q = MetalGlassPress.clockStep
        if value && progress.target == 0 && progress.isSettled(at: t) {
            width = MetalGlassSpringValue(Double(rest.width))
            height = MetalGlassSpringValue(Double(rest.height))
        }
        let spring: MetalGlassSpring = value ? .lift : .drop
        let goal = value ? size : rest
        width.retarget(Double(goal.width), spring: spring, at: t, quantum: q)
        height.retarget(Double(goal.height), spring: spring, at: t, quantum: q)
        progress.retarget(value ? 1 : 0, spring: spring, at: t, quantum: q)
    }

    func slid(at t: Double) -> Double { position.value(at: t) }

    func shown(at t: Double) -> (progress: Double, size: CGSize) {
        (min(1, max(0, progress.value(at: t))), CGSize(width: max(0, width.value(at: t)), height: max(0, height.value(at: t))))
    }

    func moving(at t: Double) -> Bool { ![width, height, progress, position].allSatisfy { $0.isSettled(at: t) } }

    func settle(by shift: Double) {
        let t = GlassClock.now()
        position = MetalGlassSpringValue(position.value(at: t) + shift)
        position.retarget(on ? 1 : 0, spring: Self.slide, at: t)
    }

    func resting(at t: Double) -> Bool { !lifted && !moving(at: t) && progress.target == 0 }
}

extension GlassRenderer {
    static func glow(_ state: MetalGlassPress.State) -> [Double] {
        let little = state.glowOpacity > MetalGlassVibrant.visibleGlow
        return [state.scale, state.bigGlowOpacity > MetalGlassVibrant.visibleGlow ? state.bigGlowOpacity : 0] +
            (little ? [state.glowOpacity, state.glowSize, Double(state.glowCenter.x), Double(state.glowCenter.y)] : [0, 0, 0, 0])
    }

    func lens(_ element: Element, rect: CGRect, progress: Double, dark: Bool) -> Bool {
        let key = GlassKey(numbers: [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height), progress, dark ? 1 : 0], text: [])
        return draw(GlassCacheID(element: ObjectIdentifier(element), part: 2), key) {
            let canvas = Self.canvas, scale = GlassHost.scale
            guard let plan = GlassProgramBuilder.lensPlan(rect: rect, canvas: canvas, scale: scale) else { return rect.intersects(Self.visible) ? nil : [] }
            return Self.program(plan) { $0.lens(rect: rect, canvas: canvas, scale: scale, progress: progress, dark: dark, plan: plan) }
        }
    }

    func segmented(_ element: Element, _ frame: GlassProgramSegmented, labels: GlassLabels) -> Bool {
        let st = frame.state
        let numbers: [Double] = [Double(frame.origin.x), Double(frame.origin.y), st.p, Double(st.rect.minX), Double(st.rect.minY), Double(st.rect.width), Double(st.rect.height),
                                 Double(st.selected), st.lifted ? 1 : 0, st.clonesGrouped ? 1 : 0, Double(st.lensScale.width), Double(st.lensScale.height),
                                 Double(st.pillLayers), st.labelScale, frame.dark ? 1 : 0, frame.key ? 1 : 0] + Self.glow(st.platter)
        return draw(GlassCacheID(element: ObjectIdentifier(element), part: 3), GlassKey(numbers: numbers, text: [frame.layout.size.rawValue] + frame.layout.labels)) {
            let scale = GlassHost.scale
            guard let (plan, _) = frame.plan(canvas: Self.canvas, scale: scale, gamma: Self.gamma) else {
                return CGRect(origin: frame.origin, size: frame.layout.controlSize).intersects(Self.visible) ? nil : []
            }
            let masks = frame.layout.labels.indices.map { i -> GlassProgramMask? in
                let at = GlassProgramSegmented.labelBaseline(frame.layout, index: i)
                return labels.mask(frame.layout.labels[i], scale: scale, at: CGPoint(x: at.x + frame.origin.x, y: at.y + frame.origin.y), light: frame.dark)
            }
            return Self.program(plan) { $0.segmented(frame, plan: plan, labels: masks) }
        }
    }
}
