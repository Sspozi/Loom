import Foundation

enum SplitInteractionPolicy {
    static func transition(minimize: Bool, prepare: (Bool) -> Void, next: @autoclosure () -> LoomSplitState,
                           current: @autoclosure () -> LoomSplitState, notice: (Bool) -> Void, setState: (LoomSplitState) -> Void) {
        prepare(minimize)
        if minimize {
            setState(.minimisize)
            notice(true)
        } else {
            let layout = next()
            notice(current() == layout)
            setState(layout)
        }
    }

    static func slides(animated: Bool, visible: @autoclosure () -> Bool, resizing: @autoclosure () -> Bool,
                       reduced: @autoclosure () -> Bool) -> Bool {
        animated && visible() && !resizing() && !reduced()
    }

    static func previous(single: Bool, origin: CGPoint?, presentation: CGPoint?, oldLeading: CGFloat, leading: CGFloat,
                         position: @autoclosure () -> CGPoint) -> CGPoint? {
        guard single, let origin, oldLeading != leading else { return nil }
        var previous = position()
        previous.x += oldLeading - leading + (presentation?.x ?? origin.x) - origin.x
        return previous
    }

    static func resize<Cursor>(custom: @autoclosure () -> Cursor?, minimized: @autoclosure () -> Bool,
                               right: @autoclosure () -> Bool, leftCursor: @autoclosure () -> Cursor, rightCursor: @autoclosure () -> Cursor) -> Cursor {
        if let cursor = custom() { return cursor }
        return minimized() == right() ? leftCursor() : rightCursor()
    }

    static func sidebar(_ point: CGPoint, right: Bool, maxX: @autoclosure () -> CGFloat, fixed: @autoclosure () -> CGFloat,
                        accessory: @autoclosure () -> CGFloat) -> CGPoint {
        guard right else { return point }
        return CGPoint(x: maxX() - point.x + fixed() - accessory(), y: point.y)
    }

    static func visible<Window>(clock: Bool, window: @autoclosure () -> Window?, assumed: @autoclosure () -> Bool,
                                showing: (Window) -> Bool, minimized: (Window) -> Bool,
                                hidden: @autoclosure () -> Bool, empty: @autoclosure () -> Bool) -> Bool {
        if clock { return true }
        guard let window = window() else { return false }
        return assumed() || (showing(window) && !minimized(window) && !hidden() && !empty())
    }

    static func trailing(target: CGFloat, requested: Bool, resizing: @autoclosure () -> Bool, clear: () -> Void,
                         current: @autoclosure () -> CGFloat, setTarget: (CGFloat) -> Void, visible: @autoclosure () -> Bool) -> Bool? {
        let animate = requested && !resizing()
        clear()
        guard target != current() else { return nil }
        setTarget(target)
        return animate && visible()
    }

    static func apply<Pane>(inLayout: Bool, needsLayout: @autoclosure () -> Bool, pane: @autoclosure () -> Pane?, schedule: () -> Void) -> Pane? {
        guard !inLayout else { return nil }
        guard !needsLayout(), let pane = pane() else {
            schedule()
            return nil
        }
        return pane
    }
}
