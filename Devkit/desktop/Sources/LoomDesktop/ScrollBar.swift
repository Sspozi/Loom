import Foundation
import LoomCore

final class ScrollBar {
    static let reach: CGFloat = 12

    struct Track {
        private static let margin: CGFloat = 2
        private static let shortest: CGFloat = 24

        let element: Element
        let top: CGFloat
        let length: CGFloat
        let knobHeight: CGFloat

        init?(_ e: Element) {
            guard ScrollBar.scrolls(e), e.style.scrollIndicators, e.maxScrollOffset > 0 else { return nil }
            let insets = e.styleScrollerInsets
            element = e
            top = max(0, insets?.top ?? 0)
            length = e.frame.height - top - max(0, insets?.bottom ?? 0)
            guard length > Self.margin * 2 else { return nil }
            knobHeight = min(length - Self.margin * 2, max(Self.shortest, length * e.frame.height / e.contentSize.height))
        }

        private var travel: CGFloat { length - Self.margin * 2 - knobHeight }

        var knob: CGRect {
            let progress = min(1, max(0, element.scrollOffset.y / element.maxScrollOffset))
            return CGRect(x: element.frame.width - 8, y: top + Self.margin + travel * progress, width: 6, height: knobHeight)
        }

        func contains(_ p: CGPoint) -> Bool { p.x >= element.frame.width - ScrollBar.reach && p.y >= top && p.y < top + length }

        func offset(at y: CGFloat, grab: CGFloat) -> CGFloat {
            guard travel > 0 else { return element.scrollOffset.y }
            return min(1, max(0, (y - top - Self.margin - knobHeight * grab) / travel)) * element.maxScrollOffset
        }
    }

    private(set) weak var shown: Element?
    private(set) weak var held: Element?
    private(set) var isPressed = false
    private var grab: CGFloat = 0
    var pointer = CGPoint.zero
    var isFrozen = false

    func target(at p: CGPoint, in screen: Screen) -> (track: Track, at: CGPoint)? {
        #if os(Android)
        return nil
        #else
        guard !isFrozen else { return nil }
        let hits = screen.scrollAndCover(at: p)
        guard let (e, at) = hits.scroll, let track = Track(e), track.contains(at),
              let front = hits.cover?.element else { return nil }
        return sequence(first: front, next: \.parent).contains { $0 === e } ? (track, at) : nil
        #endif
    }

    static func scrolls(_ e: Element) -> Bool { e.kind == .scroll || e.kind == .tokenField && !e.style.disabled }

    static func covers(_ e: Element) -> Bool {
        let s = e.style
        return Screen.interactive(e) || e.kind == .media || s.onDrag != nil || s.background != nil || s.backdrop != .null || s.swallowsScroll
    }

    func show(_ e: Element?) -> Element? {
        guard shown !== e else { return nil }
        defer { shown = e }
        return shown
    }

    func press(at p: CGPoint, jumps: Bool, in screen: Screen) -> (element: Element, offset: CGFloat)? {
        release()
        guard let (track, at) = target(at: p, in: screen) else { return nil }
        let e = track.element, knob = track.knob
        isPressed = true
        pointer = p
        if at.y >= knob.minY, at.y <= knob.maxY {
            (held, grab) = (e, (at.y - knob.minY) / knob.height)
            return (e, e.scrollOffset.y)
        }
        if jumps {
            (held, grab) = (e, 0.5)
            return (e, track.offset(at: at.y, grab: grab))
        }
        let page = max(1, e.frame.height - e.contentInsetTop - e.contentInsetBottom - 24)
        return (e, min(e.maxScrollOffset, max(0, e.scrollOffset.y + (at.y < knob.minY ? -page : page))))
    }

    func offset(at y: CGFloat) -> CGFloat? {
        guard let held, let track = Track(held) else { return nil }
        let offset = track.offset(at: y, grab: grab)
        return abs(offset - held.scrollOffset.y) > 0.01 ? offset : nil
    }

    func letGo() { held = nil }

    func release() {
        held = nil
        isPressed = false
        isFrozen = false
    }
}
