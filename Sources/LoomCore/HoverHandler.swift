import Foundation

public final class LoomHoverHandler {
    public enum Cause {
        case move
        case content
    }

    private weak var current: Element?
    private var kept: Element?
    private let keepsElement: Bool
    private var lastPoint = CGPoint.zero

    public init(keepsElement: Bool = false) {
        self.keepsElement = keepsElement
    }

    public private(set) var element: Element? {
        get { current }
        set {
            current = newValue
            if keepsElement { kept = newValue }
        }
    }

    public func update(_ found: (element: Element, local: CGPoint)?, cause: Cause, leavingAt leave: (Element) -> CGPoint?,
                       perform: (Int32, Element, [Value]) -> Void, searchAgain: () -> Void) {
        let next = found?.element
        guard element !== next else {
            if let found, found.element.style.hoverPoint, cause == .move || found.local != lastPoint { send(true, to: found.element, at: found.local, perform) }
            return
        }
        guard let old = element, old.style.onHover != nil else {
            element = next
            if let found { send(true, to: found.element, at: found.local, perform) }
            return
        }
        element = cause == .move ? next : nil
        send(false, to: old, at: leave(old), perform)
        if cause == .content {
            if element == nil { searchAgain() }
        } else if let found {
            send(true, to: found.element, at: found.local, perform)
        }
    }

    private func send(_ hovering: Bool, to e: Element, at local: CGPoint?, _ perform: (Int32, Element, [Value]) -> Void) {
        guard let action = e.style.onHover else { return }
        guard e.style.hoverPoint else { return perform(action, e, [.bool(hovering)]) }
        if let local { lastPoint = local }
        perform(action, e, [.bool(hovering), .double(Double(lastPoint.x)), .double(Double(lastPoint.y))])
    }
}
