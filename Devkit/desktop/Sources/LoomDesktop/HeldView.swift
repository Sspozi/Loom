import LoomCore

struct HeldView {
    private(set) var element: Element
    private let anchor: LoomLazyAnchor?

    init(_ element: Element, in runtime: LoomRuntime) {
        self.element = element
        anchor = LoomLazyAnchor.capture(for: element, in: runtime)
    }

    @discardableResult
    mutating func follow(in runtime: LoomRuntime) -> Element? {
        guard let anchor else { return LoomLazyAnchor.isAttached(element, in: runtime) ? element : nil }
        element = anchor.resolve(current: element, in: runtime)
        return element
    }
}
