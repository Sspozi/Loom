import Foundation
import LoomCore

public enum LoomRevealEdge: String, Equatable {
    case top
    case bottom
}

public enum LoomRevealMode: Equatable {
    case centered(flash: Bool)
    case minimal(edge: LoomRevealEdge, previous: String?)
}

public final class LoomPendingReveal {
    public let id: String
    public let mode: LoomRevealMode
    public var waitingForLazyRows = false
    private var placementCompletion: (() -> Void)?

    public init(id: String, mode: LoomRevealMode, placementCompletion: (() -> Void)? = nil) {
        self.id = id
        self.mode = mode
        self.placementCompletion = placementCompletion
    }

    public func takePlacementCompletion() -> (() -> Void)? {
        defer { placementCompletion = nil }
        return placementCompletion
    }

    func leave(for next: LoomPendingReveal?) {
        if next !== self { takePlacementCompletion()?() }
    }

    enum Step: Equatable {
        case reschedule
        case wait
        case center(flash: Bool)
        case place(edge: LoomRevealEdge, previous: String?)
    }

    var isMinimal: Bool {
        if case .minimal = mode { return true }
        return false
    }

    func isDue(isPresent: @autoclosure () -> Bool) -> Bool {
        (isMinimal && !waitingForLazyRows) || isPresent()
    }

    func recheck(canPlace: @autoclosure () -> Bool) -> Bool {
        guard isMinimal else { return true }
        guard canPlace() else { return false }
        waitingForLazyRows = false
        return true
    }

    func step(replacedBy current: LoomPendingReveal?, isPresent: @autoclosure () -> Bool, realizes: @autoclosure () -> Bool) -> Step {
        guard let current, current.id == id, current.mode == mode else { return .reschedule }
        switch mode {
        case let .centered(flash):
            return .center(flash: flash)
        case let .minimal(edge, previous):
            guard current === self else { return .reschedule }
            guard isPresent() || (!waitingForLazyRows && realizes()) else {
                waitingForLazyRows = true
                return .wait
            }
            return .place(edge: edge, previous: previous)
        }
    }
}

public enum LoomMinimalRevealMath {
    public static func animationStart(
        presentedOffset: CGFloat?,
        target: CGFloat,
        viewportHeight: CGFloat,
        maxScrollOffset: CGFloat
    ) -> (offset: CGFloat, near: Bool)? {
        guard let presentedOffset else { return nil }
        if abs(presentedOffset - target) <= viewportHeight {
            return (presentedOffset, true)
        }
        let from = presentedOffset < target ? target - viewportHeight : target + viewportHeight
        return (min(max(0, from), maxScrollOffset), false)
    }

    public static func targetOffset(
        rowMinY: CGFloat,
        rowHeight: CGFloat,
        viewportMinY: CGFloat,
        viewportHeight: CGFloat,
        scrollOffsetY: CGFloat,
        contentSizeHeight: CGFloat,
        insetTop: CGFloat,
        insetBottom: CGFloat,
        maxScrollOffset: CGFloat,
        edge: LoomRevealEdge,
        previousHeight: CGFloat
    ) -> (offset: CGFloat, canAnimate: Bool) {
        let height = max(0, viewportHeight - insetBottom)
        let documentHeight = max(viewportHeight, contentSizeHeight - insetTop - insetBottom)
        let adjustedRowMinY = (rowMinY - viewportMinY + scrollOffsetY - insetTop).rounded()
        let relativeInset = edge == .top ? -previousHeight : previousHeight
        let edgeY = edge == .top ? adjustedRowMinY : adjustedRowMinY - (height - rowHeight)
        let roundedY = min(max(edgeY + relativeInset, -insetTop), documentHeight - height).rounded()
        let clippedY = min(roundedY, documentHeight - viewportHeight + insetBottom)
        let addition = edge == .top ? -insetTop : 0
        let offset = clippedY + addition + insetTop
        return (min(max(0, offset), maxScrollOffset), offset >= 0)
    }
}

struct LoomMinimalRevealAlignment {
    let row: Element
    let scroll: Element
    let edge: LoomRevealEdge
    let previous: Element?
    let presentedOffset: CGFloat?

    static func scroll(hiding row: Element) -> Element? {
        guard !row.style.hidden, let scroll = LoomRevealFlashGeometry.scrollAncestor(row) else { return nil }
        let frame = LoomFocusTraversal.absoluteFrame(row)
        let viewport = LoomFocusTraversal.absoluteFrame(scroll)
        let geometry = LoomRevealGeometry(viewport: viewport.height, insetTop: scroll.contentInsetTop, insetBottom: scroll.contentInsetBottom, contentHeight: scroll.contentSize.height, scale: 1)
        return geometry.shows(rowY: frame.minY - viewport.minY, rowHeight: frame.height, offset: scroll.scrollOffset.y) ? nil : scroll
    }

    func animationStart() -> (offset: CGFloat, near: Bool)? {
        LoomMinimalRevealMath.animationStart(
            presentedOffset: presentedOffset,
            target: scroll.scrollOffset.y,
            viewportHeight: scroll.frame.height,
            maxScrollOffset: scroll.maxScrollOffset
        )
    }

    var target: (offset: CGFloat, canAnimate: Bool) {
        let frame = LoomFocusTraversal.absoluteFrame(row)
        let viewport = LoomFocusTraversal.absoluteFrame(scroll)
        return LoomMinimalRevealMath.targetOffset(
            rowMinY: frame.minY,
            rowHeight: frame.height,
            viewportMinY: viewport.minY,
            viewportHeight: viewport.height,
            scrollOffsetY: scroll.scrollOffset.y,
            contentSizeHeight: scroll.contentSize.height,
            insetTop: scroll.contentInsetTop,
            insetBottom: scroll.contentInsetBottom,
            maxScrollOffset: scroll.maxScrollOffset,
            edge: edge,
            previousHeight: previous?.frame.height ?? 0
        )
    }

    var nextOffset: CGFloat? {
        let offset = target.offset
        return offset == scroll.scrollOffset.y ? nil : offset
    }
}
