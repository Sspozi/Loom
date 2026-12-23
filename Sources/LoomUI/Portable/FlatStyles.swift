import LoomCore

extension Flattener {
    enum Scope {
        case row
        case drawnRoot
        case child
    }

    static func hasFlatStyles(_ e: Element, scope: Scope, drawsItself: (Element) -> Bool) -> Bool {
        let s = e.style
        if needsOwnLayer(s, isDrawnShape: scope == .drawnRoot) || s.flipsForRightToLeft { return false }
        if s.hasStateContent || s.crossfade > 0 || s.hardEdges || s.aboveNatives || s.belowNatives { return false }
        switch e.kind {
        case .text:
            if !s.secretText.isEmpty || s.selectable || !s.counter.isEmpty || s.roll != .null || drawsItself(e) { return false }
        case .image:
            if !s.checkmark.isEmpty || drawsItself(e) { return false }
        default:
            break
        }
        if scope != .child, !hasFlatKinds(e) { return false }
        for c in e.children where blendsAsGroup(c) || !hasFlatStyles(c, scope: .child, drawsItself: drawsItself) { return false }
        return true
    }
}
