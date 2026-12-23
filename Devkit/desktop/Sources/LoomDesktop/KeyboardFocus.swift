import CLoomHost
import Foundation
import LoomCore

enum KeyboardFocus {
    struct Ring {
        let frame: CGRect
        let radius: Double
    }

    static func stops(at e: Element) -> Bool {
        let s = e.style
        guard !s.disabled else { return false }
        if Field.takes(e) || e.kind == .timePicker { return true }
        switch e.kind {
        case .colorPicker: return false
        case .button, .toggle, .slider, .stepSlider, .segments, .chart, .chartPreview, .chartLegend, .pieChart: return Screen.interactive(e)
        default: return s.onTap != nil || s.onLongPress != nil
        }
    }

    static func presses(_ e: Element) -> Bool {
        ![.slider, .stepSlider, .segments, .chart, .chartPreview, .chartLegend, .pieChart].contains(e.kind) && !(e.kind == .button && e.style.disabled)
    }
}

extension Screen {
    func tabStops(keeping current: Element?) -> [Element] {
        LoomFocusTraversal.order(in: runtime, keeping: current, isInteractive: KeyboardFocus.stops).filter { $0 === current || KeyboardFocus.stops(at: $0) }
    }

    var focusRing: KeyboardFocus.Ring? {
        guard let e = focused else { return nil }
        let frame = window(e).bounds(CGRect(origin: .zero, size: e.frame.size))
        var ring = frame.insetBy(dx: -3, dy: -3), parent = e.parent
        let radius = max(4, min(Double(e.style.cornerRadius) + 3, Double(ring.height) / 2))
        while let x = parent {
            if x.kind.isScroll {
                let port = window(x).bounds(CGRect(origin: .zero, size: x.frame.size))
                guard port.intersects(frame) else { return nil }
                ring = ring.intersection(port.insetBy(dx: -3, dy: -3))
            }
            parent = x.parent
        }
        return KeyboardFocus.Ring(frame: ring, radius: radius)
    }

    func operate(_ name: String) -> Bool {
        guard let e = focused else { return nestedScreens.contains { $0.operate(name) } }
        guard let action = LoomFocusedControlKey.action(for: name, on: e) else { return false }
        hideTooltips()
        loom_host_redraw()
        switch action {
        case .clear:
            unfocus()
        case _ where isBusy(e):
            return true
        case .activate:
            guard KeyboardFocus.presses(e) else { return true }
            let center = CGPoint(x: e.frame.width / 2, y: e.frame.height / 2)
            activate(e, center, window(e).apply(center), 0, flipping: e.kind == .toggle ? e : nil)
        case let .adjust(direction):
            guard !e.style.disabled else { return true }
            let style = e.style
            let isStepSlider = e.kind == .stepSlider
            let current = isStepSlider ? Double(shownStep(e)) : currentValue(style)
            let increment = isStepSlider ? 1 : style.step.flatMap { $0 > 0 ? $0 : nil } ?? (style.maxValue - style.minValue) / 20
            step(e, to: current + Double(direction) * increment)
        }
        return true
    }
}
