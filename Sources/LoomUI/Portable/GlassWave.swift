import Foundation
import LoomCore

struct GlassWaveState<Color: Equatable, Space: AnyObject, Target> {
    weak var frameDriver: LoomFrameDriver?
    fileprivate(set) var spec = LoomGlassWaveSpec()
    fileprivate(set) var shapes = LoomGlassWaveShapes()
    fileprivate(set) var atlas: GlassWaveAtlas<Space, Target>?
    fileprivate(set) var draws = 0
    fileprivate(set) var shown: [Float] = []
    fileprivate var visible = false
    fileprivate var dark = false
    fileprivate var palette: [Color] = []
    fileprivate var fade: (from: [Float], elapsed: Double)?
    fileprivate var converted: (palette: [Color], space: Space, values: [Float])?
    fileprivate var stopFrames: (() -> Void)?
    fileprivate var stopObserving: (() -> Void)?

    func stop() {
        stopFrames?()
        stopObserving?()
    }
}

protocol GlassWaveHost: AnyObject {
    associatedtype Color: Equatable
    associatedtype Space: AnyObject
    associatedtype Target
    associatedtype Canvas

    static var isActive: () -> Bool { get }
    static var reducesMotion: () -> Bool { get }
    static var hasGlassSupport: Bool { get }
    static var allowsGlass: Bool { get }

    var state: GlassWaveState<Color, Space, Target> { get set }
    var size: CGSize { get }
    var scale: CGFloat { get }
    var rasterSpace: Space { get }
    var hasStack: Bool { get }
    var hasGlass: Bool { get }

    func insertStack()
    func removeStack()
    func insertGlass() -> Bool
    func removeGlass()
    func clipToBar(_ clips: Bool)
    func place(_ box: CGRect, bar: LoomGlassWaveMaskLayout?)
    func withoutActions(_ changes: () -> Void)
    func observeActivity(_ changed: @escaping () -> Void) -> () -> Void
    func components(of color: Color, in space: Space) -> [Float]
    func makeTarget(width: Int, height: Int, space: Space) -> Target?
    func makeCanvas() -> Canvas?
    func encode(_ drawing: GlassWaveDrawing, into target: Target, on canvas: Canvas) -> Bool
    func submit(_ canvas: Canvas, waitsForSchedule: Bool)
    func show(_ target: Target, rect: CGRect, in pass: GlassWavePass)
    func clearPictures()
    func showPlain(_ target: Target, rect: CGRect) -> (() -> Void)?
}

extension GlassWaveHost {
    var framesRunning: Bool { state.stopFrames != nil }

    var visible: Bool {
        get { state.visible }
        set {
            guard newValue != state.visible else { return }
            state.visible = newValue
            observe(newValue)
            refreshFrames()
            if newValue { redraw() } else { releaseSurfaces() }
        }
    }

    private var animates: Bool {
        LoomGlassWaveRuntimePlan.shouldAnimateWave(
            isFlat: state.spec.flat,
            reducesMotion: Self.reducesMotion(),
            discSettled: state.shapes.disc?.settled,
            specAnimated: state.spec.animated,
            appActive: Self.isActive()
        )
    }

    func reset() {
        visible = false
        releaseSurfaces()
        state = GlassWaveState()
        installGlass(false)
        removeStack()
    }

    func configure(_ e: Element, dark: Bool, color: (ColorRef?) -> Color) {
        let previous = state.spec, next = LoomGlassWaveSpec(e.style.glassWave)
        let restarted = state.shapes.configure(next, after: previous)
        let changed = restarted || next != previous || dark != state.dark
        if !hasStack { insertStack() }
        clipToBar(GlassWaveStatePolicy.usesMask(hasDisc: next.disc != nil))
        state.spec = next
        state.dark = dark
        if state.shapes.hears(e.style.value) { state.shapes.setLevel(e.style.value, of: next) }
        installGlass(GlassWaveStatePolicy.wantsGlass(available: Self.hasGlassSupport, enabled: Self.allowsGlass, flat: next.flat))
        if changed { place() }
        let recolored = recolor((0 ..< 2).map { index in
            let value = next.color(at: index)
            return color(value == .null ? e.effectiveForeground : ColorRef(value))
        })
        refreshFrames()
        if GlassWaveStatePolicy.shouldRedraw(changed: changed, recolored: recolored) { redraw() }
    }

    private func recolor(_ colors: [Color]) -> Bool {
        guard colors != state.palette else { return false }
        let fades = LoomGlassWaveRuntimePlan.shouldFadePalette(
            hadPalette: !state.palette.isEmpty,
            visible: state.visible,
            reducesMotion: Self.reducesMotion(),
            hasDriver: state.frameDriver != nil,
            hadShown: !state.shown.isEmpty
        )
        state.palette = colors
        state.fade = fades ? (state.shown, 0) : nil
        return true
    }

    func resize() {
        place()
        redraw()
    }

    private func place() {
        guard hasStack else { return }
        let size = size
        withoutActions {
            place(CGRect(origin: .zero, size: size), bar: size.width > 0 ? LoomGlassWaveMaskLayout(size: size, spec: state.spec) : nil)
        }
    }

    private func installGlass(_ wanted: Bool) {
        guard wanted != hasGlass else { return }
        withoutActions {
            if wanted, insertGlass() { place() } else { removeGlass() }
        }
    }

    private func releaseSurfaces() {
        state.atlas = nil
        withoutActions(clearPictures)
    }

    private func observe(_ observes: Bool) {
        state.stopObserving?()
        state.stopObserving = observes ? observeActivity { [weak self] in self?.refreshFrames() } : nil
    }

    func refreshFrames() {
        let wanted = state.visible && state.shapes.model != nil && (animates || state.fade != nil)
        guard wanted != framesRunning else { return }
        guard wanted, let driver = state.frameDriver else {
            state.stopFrames?()
            state.stopFrames = nil
            return
        }
        state.stopFrames = driver.loomFrames(maxFps: 0) { [weak self] seconds in self?.step(seconds) }
    }

    func step(_ seconds: Double) {
        let seconds = LoomGlassWaveRuntimePlan.step(seconds)
        if animates {
            state.shapes.advance(by: seconds)
            if state.shapes.disc?.settled == true { refreshFrames() }
        }
        if let fade = state.fade {
            let elapsed = fade.elapsed + seconds
            state.fade = elapsed >= LoomGlassWaveRuntimePlan.colorDuration ? nil : (fade.from, elapsed)
            if state.fade == nil { refreshFrames() }
        }
        redraw()
    }

    private func colors(in space: Space) -> [Float] {
        let target: [Float]
        if let converted = state.converted, converted.space === space, converted.palette == state.palette {
            target = converted.values
        } else {
            target = state.palette.flatMap { GlassWaveStatePolicy.components(components(of: $0, in: space)) }
            state.converted = (state.palette, space, target)
        }
        guard let fade = state.fade else { return target }
        return GlassWaveStatePolicy.mix(fade.from, target, progress: fade.elapsed / LoomGlassWaveRuntimePlan.colorDuration)
    }

    func redraw() {
        guard state.visible, state.shapes.model != nil, state.palette.count == 2,
              let raster = LoomGlassWaveRaster(size: size, scale: scale, disc: state.spec.disc != nil), let canvas = makeCanvas() else { return }
        let space = rasterSpace, passes = GlassWavePass.shown(withGlass: hasGlass), sizes = passes.map(raster.size)
        if state.atlas?.fits(sizes, space: space) != true { state.atlas = GlassWaveAtlas(sizes, space: space, make: makeTarget) }
        guard let atlas = state.atlas else { return }
        let slots = atlas.slots
        state.shown = colors(in: space)
        let mode = GlassWaveStatePolicy.mode(flat: state.spec.flat, hasBackdrop: hasGlass)
        guard let drawing = drawing(passes, in: slots, mode: mode, clears: atlas.isFresh), encode(drawing, into: atlas.target, on: canvas) else { return }
        submit(canvas, waitsForSchedule: true)
        withoutActions {
            for (pass, slot) in zip(passes, slots) { show(atlas.target, rect: atlas.rect(slot), in: pass) }
        }
        state.atlas?.advance()
        state.draws += 1
    }

    private func drawing(_ passes: [GlassWavePass], in slots: [LoomGlassWaveSlot], mode: LoomGlassWaveMode, clears: Bool) -> GlassWaveDrawing? {
        let size = size, spec = state.spec
        return state.shapes.parameters(width: size.width, spec: spec).map {
            GlassWaveDrawing(passes, in: slots, parameters: $0, colors: state.shown, size: size, mode: mode, dark: state.dark, crests: spec.crests, disc: spec.disc != nil, clears: clears)
        }
    }

    func render(_ draw: () -> Void) {
        guard hasGlass, let plain = plainPicture() else { return draw() }
        withoutActions {
            let restore = showPlain(plain.target, rect: plain.rect)
            draw()
            restore?()
        }
    }

    private func plainPicture() -> (target: Target, rect: CGRect)? {
        let sizes = [(width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)))]
        guard !state.shown.isEmpty, let canvas = makeCanvas(), let atlas = GlassWaveAtlas(sizes, space: rasterSpace, make: makeTarget),
              let drawing = drawing([.content], in: atlas.slots, mode: .plain, clears: atlas.isFresh), encode(drawing, into: atlas.target, on: canvas) else { return nil }
        submit(canvas, waitsForSchedule: false)
        return (atlas.target, atlas.rect(atlas.slots[0]))
    }
}
