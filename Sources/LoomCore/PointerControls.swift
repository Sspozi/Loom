import Foundation

public extension Element {
    func isDescendant(of ancestor: Element) -> Bool {
        var p = parent
        while let x = p {
            if x === ancestor { return true }
            p = x.parent
        }
        return false
    }

    func isPointerControl(scrollOnly: Bool = false, isInteractive: (Element) -> Bool) -> Bool {
        if kind.isScroll || kind == .list || kind == .hlist { return true }
        if scrollOnly { return false }
        return isInteractive(self) || style.onPress != nil || kind == .textField || kind.isFieldInput
    }

    func isBelowControl(scrollOnly: Bool = false, isInteractive: @escaping (Element) -> Bool, hit: ((Element) -> Bool) -> Element?) -> Bool {
        guard let top = hit({ $0 === self || $0.isDescendant(of: self) || $0.isPointerControl(scrollOnly: scrollOnly, isInteractive: isInteractive) }) else { return false }
        return top !== self && !top.isDescendant(of: self)
    }
}
