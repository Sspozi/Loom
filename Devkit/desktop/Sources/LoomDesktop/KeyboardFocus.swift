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

    static func takes(_ name: String, _ e: Element) -> Bool {
        switch name {
        case "space", "enter", "escape": return true
        case "left", "right": return e.kind == .slider || e.kind == .stepSlider
        case "up", "down": return e.kind == .slider && e.style.vertical
        default: return false
        }
    }

    static func presses(_ e: Element) -> Bool {
        ![.slider, .stepSlider, .segments, .chart, .chartPreview, .chartLegend, .pieChart].contains(e.kind) && !(e.kind == .button && e.style.disabled)
    }

    static func change(_ name: String, _ e: Element) -> Double {
        let s = e.style, forward = name == "up" || name == "right" && !s.flipsForRightToLeft || name == "left" && s.flipsForRightToLeft
        let step = e.kind == .stepSlider ? 1 : s.step.flatMap { $0 > 0 ? $0 : nil } ?? (s.maxValue - s.minValue) / 20
        return forward ? step : -step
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
        guard KeyboardFocus.takes(name, e) else { return false }
        hideTooltips()
        loom_host_redraw()
        if name == "escape" {
            unfocus()
        } else if isBusy(e) {
            return true
        } else if name == "space" || name == "enter" {
            guard KeyboardFocus.presses(e) else { return true }
            let center = CGPoint(x: e.frame.width / 2, y: e.frame.height / 2)
            activate(e, center, window(e).apply(center), 0, flipping: e.kind == .toggle ? e : nil)
        } else if !e.style.disabled {
            step(e, to: (e.kind == .stepSlider ? Double(shownStep(e)) : currentValue(e.style)) + KeyboardFocus.change(name, e))
        }
        return true
    }
}
