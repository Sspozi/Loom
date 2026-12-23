import CLoomHost
import Foundation
import LoomCore

struct ToggleDrag {
    let element: Element
    var motion: LoomToggleDrag
}

extension Screen {
    private static func unit(_ e: Element) -> CGFloat { max(0, min(e.frame.width / 44, e.frame.height / 24)) }

    private static func lift(_ lens: LensGlass, _ lifted: Bool, _ k: CGFloat) {
        lens.lift(lifted, rest: CGSize(width: 26 * k, height: 16 * k), lifted: CGSize(width: 40 * k, height: 24 * k))
    }

    func liftToggle(_ e: Element, _ p: CGPoint) -> Bool {
        let found = e.kind == .toggle ? e : hit(p, { $0.kind == .toggle && !$0.style.disabled })?.element
        guard let toggle = found, !toggle.style.disabled, painter.below(e, toggle), let local = window(toggle).inverse?.apply(p) else { return false }
        painter.toggleDrag = ToggleDrag(element: toggle, motion: LoomToggleDrag(at: local, shown: isOn(toggle), value: currentValue(toggle.style) != 0))
        if painter.glass.enabled {
            let lens = lens(toggle)
            lens.offset = 0
            Self.lift(lens, true, Self.unit(toggle))
        }
        return true
    }

    func dragToggle(_ p: CGPoint) {
        guard let e = painter.toggleDrag?.element, let local = window(e).inverse?.apply(p) else { return }
        painter.toggleDrag?.motion.move(to: local, unit: Self.unit(e))
        guard let motion = painter.toggleDrag?.motion, motion.isDragged else { return }
        painter.lenses[ObjectIdentifier(e)]?.offset = Double(motion.offset)
        loom_host_redraw()
    }

    @discardableResult
    func dropToggle() -> Bool {
        guard let e = painter.toggleDrag?.element else { return false }
        painter.toggleDrag = nil
        if let lens = painter.lenses[ObjectIdentifier(e)] {
            let k = Self.unit(e)
            Self.lift(lens, false, k)
            if lens.offset != 0 { lens.settle(by: lens.offset / Double(max(LoomToggleDrag.travel * k, 0.001))) }
            lens.offset = 0
        }
        return true
    }

    func cancelToggle() -> Bool {
        var cancelled = false
        for child in nested.values where child.cancelToggle() { cancelled = true }
        guard dropToggle() else { return cancelled }
        painter.pressed = nil
        endPress()
        loom_host_redraw()
        return true
    }

    func releaseToggle(_ p: CGPoint, modifiers: UInt32) -> Bool {
        let drag = painter.toggleDrag
        dropToggle()
        guard let drag, drag.motion.isDragged else { return false }
        let pressed = painter.pressed
        painter.pressed = nil
        guard let e = pressed, !e.style.tapOnPress, !isBusy(e), !drag.element.style.disabled, LoomLazyAnchor.isAttached(e, in: runtime), painter.below(e, drag.element),
              drag.motion.turns(to: drag.motion.side, from: currentValue(drag.element.style) != 0),
              let local = window(e).inverse?.apply(p) else { return true }
        activate(e, local, p, modifiers, flipping: drag.element, to: drag.motion.side)
        return true
    }

    func isOn(_ toggle: Element) -> Bool { painter.toggleChoice(toggle) ?? (currentValue(toggle.style) != 0) }

    func activate(_ e: Element, _ local: CGPoint, _ p: CGPoint, _ modifiers: UInt32, flipping toggle: Element?, to side: Bool? = nil) {
        guard let toggle else { return activate(e, local, p, modifiers) }
        let side = side ?? !isOn(toggle), isKept = toggle.style.binding == nil && LoomToggleChoice.isKept(by: toggle, in: e)
        activate(e, local, p, modifiers, turning: side)
        if isKept { painter.toggleChoices[ObjectIdentifier(toggle)] = LoomToggleChoice(toggle, side: side) }
    }
}
