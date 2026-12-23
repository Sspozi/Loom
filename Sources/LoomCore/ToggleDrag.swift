import Foundation

public struct LoomToggleDrag {
    public static let threshold: CGFloat = 3
    public static let travel: CGFloat = 14
    public static let stretch: CGFloat = 3

    private let start: CGPoint
    private let initial: Bool
    private let asked: Bool?
    public private(set) var isDragged = false
    public private(set) var side: Bool
    public private(set) var offset: CGFloat = 0

    public init(at start: CGPoint, shown: Bool, value: Bool) {
        self.start = start
        initial = shown
        asked = shown == value ? nil : shown
        side = shown
    }

    @discardableResult
    public mutating func move(to p: CGPoint, unit: CGFloat, mirrored: Bool = false) -> Bool {
        let dx = (p.x - start.x) * (mirrored ? -1 : 1)
        isDragged = isDragged || hypot(dx, p.y - start.y) >= Self.threshold
        guard isDragged else { return false }
        let travel = max(Self.travel * unit, 0.001)
        let position = (initial ? 1 : 0) + dx / travel
        side = position == 0.5 ? initial : position > 0.5
        let displacement = (position - (side ? 1 : 0)) * travel
        let limit = Self.stretch * unit
        offset = limit > 0 ? displacement / (abs(displacement) + limit) * limit : 0
        return true
    }

    public func turns(to shown: Bool, from value: Bool) -> Bool { shown != asked ?? value }
}
