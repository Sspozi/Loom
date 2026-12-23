import Foundation
import LoomCore

extension LoomView {
    var isPassivePreview: Bool {
        var parent = superview
        while let view = parent {
            if (view as? LoomNativeContainerView)?.surface?.passive == true { return true }
            parent = view.superview
        }
        return false
    }

    func focusables(keeping kept: Element? = nil) -> [Element] {
        LoomFocusTraversal.order(in: runtime, keeping: kept, isInteractive: isInteractive)
    }

    func clearFocusOutsideSelection() {
        if let focused, !LoomFocusTraversal.isVisible(focused, in: runtime, forTab: false) { focus(nil) }
    }

    public func absoluteFrame(_ e: Element) -> CGRect {
        LoomFocusTraversal.absoluteFrame(e)
    }

    public func moveFocus(forward: Bool) {
        let items = focusables(keeping: focused)
        if let next = LoomFocusTraversal.next(in: items, after: focused, forward: forward) { focus(next) }
    }

    public func focus(_ e: Element?) {
        let request = FocusPlan.request(e, isPassive: isPassivePreview)
        if request == .ignore { return }
        focused = e
        defer { publishFocusedField() }
        guard let e else {
            focusRing.isHidden = true
            return
        }
        guard takeFirstResponder(for: e) else {
            focusRing.isHidden = true
            focusRing.removeFromSuperlayer()
            return
        }
        revealFocused()
    }

    func holdsFirstResponder(for e: Element) -> Bool {
        FocusPlan.holdsResponder(e, input: focusedInputElement, viewResponds: window?.firstResponder === self)
    }

    func takeFirstResponder(for e: Element) -> Bool {
        let target = FocusPlan.responder(for: e, control: { keyFieldResponder($0) ?? materializedInput($0)?.responder }, field: textField(for:))
        switch target {
        case let .control(responder): window?.makeFirstResponder(responder)
        case let .field(field): window?.makeFirstResponder(field)
        case .view: window?.makeFirstResponder(self)
        }
        return target.keepsRing
    }

    func revealFocused() {
        guard let e = focused else { return }
        LoomFocusTraversal.reveal(e) { ancestor, delta in
            if ancestor.kind == .hscroll { scroll(ancestor, byX: delta) }
            else { scroll(ancestor, by: delta) }
        }
        drawFocusRing(around: e)
    }

    func drawFocusRing(around e: Element) {
        LoomLayerTransaction.begin(animated: false)
        focusRing.borderColor = theme.color(nil, default: "accent").copy(alpha: 0.6)
        if focusRing.superlayer == nil { content.addSublayer(focusRing) }
        focusRing.zPosition = 1000
        placeFocusRing()
        LoomLayerTransaction.commit()
    }

    func placeFocusRing() {
        guard focusRing.superlayer != nil, let e = focused else { return }
        let ring = LoomFocusTraversal.ring(around: e, in: runtime)
        LoomLayerTransaction.begin(animated: false)
        if let ring {
            focusRing.frame = ring.frame
            focusRing.cornerRadius = ring.radius
        }
        focusRing.isHidden = ring == nil
        LoomLayerTransaction.commit()
    }
}
