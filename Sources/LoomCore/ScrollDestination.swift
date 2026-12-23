import Foundation

public struct LoomScrollDestination {
    public let scroll: Element
    public let offset: CGFloat
    public let sticksToBottom: Bool
}

public extension LoomScrollRequest {
    func destination(from element: Element, goal: CGFloat? = nil) -> LoomScrollDestination? {
        destination(from: element, goal: goal, frame: LoomFocusTraversal.absoluteFrame)
    }

    func destination(from element: Element, goal: CGFloat? = nil, frame: (Element) -> CGRect) -> LoomScrollDestination? {
        switch target {
        case let .offset(offset):
            guard element.kind.isScroll else { return nil }
            return .init(scroll: element, offset: element.leadingScrollOffset(offset), sticksToBottom: false)
        case let .by(delta):
            guard element.kind.isScroll else { return nil }
            let position = goal ?? (element.kind == .hscroll ? element.scrollOffset.x : element.scrollOffset.y)
            let current = element.kind == .hscroll ? element.leadingScrollOffset(position) : position
            return .init(scroll: element, offset: element.leadingScrollOffset(current + delta), sticksToBottom: false)
        case let .anchor(anchor, _) where element.kind.isScroll:
            return edge(of: element, isEnd: LoomScrollTargeting.isEndAnchor(anchor))
        case let .anchor(anchor, offset):
            guard let scroll = nearest(to: element, where: { $0.kind.isScroll }),
                  let target = LoomScrollTargeting.elementTargetOffset(
                    elementFrame: frame(element),
                    viewportFrame: frame(scroll),
                    scrollOffset: scroll.scrollOffset,
                    viewportSize: scroll.frame.size,
                    insetTop: scroll.contentInsetTop,
                    insetBottom: scroll.contentInsetBottom,
                    horizontal: scroll.kind == .hscroll,
                    rightToLeft: scroll.rightToLeft,
                    isPager: scroll.isPager,
                    anchor: anchor,
                    offset: offset
                  ) else { return nil }
            return .init(scroll: scroll, offset: target, sticksToBottom: false)
        case let .reveal(gap):
            guard let scroll = nearest(to: element, where: { $0.kind == .scroll }),
                  let target = LoomScrollTargeting.revealRowOffset(
                    rowFrame: frame(element),
                    viewportFrame: frame(scroll),
                    scrollOffsetY: scroll.scrollOffset.y,
                    insetTop: scroll.contentInsetTop,
                    insetBottom: scroll.contentInsetBottom,
                    gap: gap
                  ) else { return nil }
            return .init(scroll: scroll, offset: target, sticksToBottom: false)
        }
    }

    private func edge(of scroll: Element, isEnd: Bool) -> LoomScrollDestination {
        guard scroll.kind == .hscroll else {
            return .init(scroll: scroll, offset: isEnd ? scroll.maxScrollOffset : 0, sticksToBottom: isEnd)
        }
        let end = max(0, scroll.contentSize.width - scroll.frame.width)
        return .init(scroll: scroll, offset: scroll.leadingScrollOffset(isEnd ? end : 0), sticksToBottom: false)
    }

    private func nearest(to element: Element, where matches: (Element) -> Bool) -> Element? {
        var ancestor = element.layoutParent
        while let parent = ancestor, !matches(parent) { ancestor = parent.layoutParent }
        return ancestor
    }
}
