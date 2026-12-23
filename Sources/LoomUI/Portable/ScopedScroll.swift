import Foundation
import LoomCore

struct LoomScopedScroll {
    let owner: Element?
    private let stacks: [Element]

    init?(of scroll: Element, hasLayer: (Element) -> Bool, isScroll: (Element) -> Bool, isHostedElsewhere: (Element) -> Bool) {
        var stacks: [Element] = []
        var node = scroll.parent
        while let view = node {
            if hasLayer(view) {
                var above = view.parent
                while let ancestor = above {
                    if isScroll(ancestor) { return nil }
                    above = ancestor.parent
                }
                owner = view
                self.stacks = stacks
                return
            }
            guard view.renderObject == nil else { return nil }
            if !view.kind.isTransparent {
                guard Self.isPlainStack(view), !isHostedElsewhere(view) else { return nil }
                stacks.append(view)
            }
            node = view.parent
        }
        owner = nil
        self.stacks = stacks
    }

    private static func isPlainStack(_ e: Element) -> Bool {
        (e.kind == .vstack || e.kind == .hstack || e.kind == .zstack) && !e.style.hidden && !e.style.aboveNatives && !e.style.belowNatives
    }

    func offset(placing place: (Element, CGRect) -> CGRect) -> CGPoint {
        var offset = CGPoint.zero
        for stack in stacks.reversed() {
            offset = place(stack, stack.frame.offsetBy(dx: offset.x, dy: offset.y)).origin
        }
        return offset
    }
}
