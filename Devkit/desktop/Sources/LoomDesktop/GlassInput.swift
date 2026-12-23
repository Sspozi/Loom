import CLoomHost
import Foundation
import LoomCore

extension Screen {
    func segmentFrames(of e: Element) -> [CGRect] { painter.segmentFrames(of: e) }

    func pressGlass(_ p: CGPoint) {
        guard painter.glass.enabled, let found = hit(p, { !$0.kind.isTransparent }), let target = Self.pressTarget(found.element),
              let local = window(target).inverse?.apply(p) else { return }
        let id = ObjectIdentifier(target)
        if let held = painter.swells[id], held.element === target {
            held.press.press(at: local, time: GlassClock.now())
        } else {
            painter.swells[id] = PressGlass(target, at: local)
        }
        pressingGlass = target
        loom_host_redraw()
    }

    static func pressTarget(_ e: Element) -> Element? {
        var next: Element? = e
        while let x = next {
            if GlassLook.interactive(x) { return x }
            next = x.parent
        }
        return ancestorPressed(e)
    }

    private static func ancestorPressed(_ e: Element) -> Element? {
        for child in e.children {
            if GlassLook.interactive(child), child.style.backdrop.fields?["ancestorPress"]?.isTruthy == true { return child }
            if child.kind.isTransparent, let found = ancestorPressed(child) { return found }
        }
        return nil
    }

    func liftStep(_ e: Element) {
        guard painter.glass.enabled, e.kind == .stepSlider, !e.style.disabled, !e.style.vertical else { return }
        lens(e).lift(true, rest: LoomStepSliderGeometry.thumbSize, lifted: LoomStepSliderGeometry.liftedThumbSize)
        stepping = e
    }

    func lens(_ e: Element) -> LensGlass {
        let id = ObjectIdentifier(e)
        if let held = painter.lenses[id], held.element === e { return held }
        let made = LensGlass(e, on: isOn(e))
        painter.lenses[id] = made
        return made
    }

    func dragGlass(_ p: CGPoint) -> Bool {
        if let e = segmenting, let control = painter.glassControl(e), let at = window(e).inverse?.apply(p) {
            control.drag(at)
            return true
        }
        if let e = pressingGlass, let held = painter.swells[ObjectIdentifier(e)], let at = window(e).inverse?.apply(p) {
            held.press.drag(to: at, time: GlassClock.now())
            loom_host_redraw()
        }
        dragToggle(p)
        return false
    }

    func releaseGlass(_ p: CGPoint, modifiers: UInt32) -> Bool {
        if let e = pressingGlass, let held = painter.swells[ObjectIdentifier(e)] {
            held.press.endPress(at: window(e).inverse?.apply(p) ?? held.press.pointer, time: GlassClock.now())
        }
        pressingGlass = nil
        if let e = segmenting {
            segmenting = nil
            if let control = painter.glassControl(e), let at = window(e).inverse?.apply(p), let index = control.release(at) {
                if Double(index) != currentValue(e.style).rounded(.towardZero) { change(e, .int(index)) }
                if let action = e.style.onTap { runtime.perform(action: action, on: e, arguments: [.int(index)], directInput: true) }
            }
            return true
        }
        if let e = stepping {
            stepping = nil
            painter.lenses[ObjectIdentifier(e)]?.lift(false, rest: LoomStepSliderGeometry.thumbSize, lifted: LoomStepSliderGeometry.liftedThumbSize)
        }
        return releaseToggle(p, modifiers: modifiers)
    }

    func cancelGlass() {
        for child in nested.values { child.cancelGlass() }
        if let e = pressingGlass, let held = painter.swells[ObjectIdentifier(e)] {
            held.press.endPress(at: held.press.pointer, time: GlassClock.now())
        }
        if let e = segmenting { painter.glassControl(e)?.cancel() }
        if let e = stepping {
            painter.lenses[ObjectIdentifier(e)]?.lift(false, rest: LoomStepSliderGeometry.thumbSize, lifted: LoomStepSliderGeometry.liftedThumbSize)
        }
        if painter.toggleDrag?.motion.isDragged == true { painter.pressed = nil }
        let dropped = dropToggle()
        if pressingGlass != nil || segmenting != nil || stepping != nil || dropped { loom_host_redraw() }
        pressingGlass = nil
        segmenting = nil
        stepping = nil
    }

    func hoverSegments(_ p: CGPoint?, top: Element?) {
        guard painter.glass.enabled else { return }
        let next = top.flatMap { painter.glassControl($0) == nil ? nil : $0 }
        if let old = hoveredSegments, old !== next { _ = painter.glassControl(old)?.hover(nil) }
        hoveredSegments = next
        if let next, let p, let at = window(next).inverse?.apply(p) { _ = painter.glassControl(next)?.hover(at) }
    }
}
