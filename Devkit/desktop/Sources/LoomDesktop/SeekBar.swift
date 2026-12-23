import LoomCore

enum SeekBar {
    static func takes(_ e: Element) -> Bool { e.kind == .slider && !e.style.vertical && e.style.lineWidth != nil }

    static func isLinear(_ e: Element) -> Bool { e.style.linear != .null }

    static func hasKnob(_ e: Element) -> Bool { e.kind == .slider && !e.style.vertical && e.style.lineWidth == nil && e.style.knob != nil }

    static func usesControlWidth(_ e: Element) -> Bool {
        guard takes(e), case let .record(options) = e.style.linear else { return false }
        return options["scrubUsesControlWidth"]?.isTruthy ?? false
    }

    static func isLive(_ e: Element) -> Bool {
        guard case let .record(options) = e.style.linear else { return true }
        return options["live"]?.isTruthy ?? true
    }
}
