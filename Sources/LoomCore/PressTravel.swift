import Foundation

public struct LoomPressTravel {
    public static let dragThreshold: CGFloat = 3
    public static let longPressTolerance: CGFloat = 2

    public let start: CGPoint
    public private(set) var isDrag = false

    public init(from start: CGPoint) {
        self.start = start
    }

    public static func reaches(_ p: CGPoint, from start: CGPoint, threshold: CGFloat) -> Bool {
        p != start && hypot(p.x - start.x, p.y - start.y) >= threshold
    }

    public static func isStill(_ p: CGPoint, from start: CGPoint) -> Bool {
        abs(p.x - start.x) <= longPressTolerance && abs(p.y - start.y) <= longPressTolerance
    }

    public mutating func move(to p: CGPoint, threshold: CGFloat) {
        isDrag = isDrag || Self.reaches(p, from: start, threshold: threshold)
    }

    public func allowsLongPress(at p: CGPoint) -> Bool {
        !isDrag && Self.isStill(p, from: start)
    }
}
