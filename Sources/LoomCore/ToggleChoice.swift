public struct LoomToggleChoice {
    public private(set) weak var toggle: Element?
    public let side: Bool
    private var stamp: UInt32?

    public init(_ toggle: Element, side: Bool) {
        self.toggle = toggle
        self.side = side
    }

    public static func isKept(by toggle: Element, in pressed: Element) -> Bool {
        !toggle.style.controlled && !toggle.style.disabled && !pressed.style.disabled
    }

    public mutating func outlivesRender() -> Bool {
        guard let toggle else { return false }
        if let stamp { return stamp == toggle.styleStamp }
        stamp = toggle.styleStamp
        return side != (toggle.style.value != 0)
    }
}
