import LoomGeometry

public struct LoomWheelAxis {
    public enum Axis: Equatable {
        case horizontal
        case vertical
    }

    public struct Move: Equatable {
        public let axis: Axis
        public let distance: CGFloat
    }

    public static let decision: CGFloat = 4

    public private(set) var axis: Axis?
    private var travel = CGPoint.zero
    private var held = CGPoint.zero

    public init() {}

    public mutating func move(dx: CGFloat, dy: CGFloat, ended: Bool = false) -> Move? {
        if let axis { return Move(axis: axis, distance: axis == .horizontal ? dx : dy) }
        travel.x += abs(dx)
        travel.y += abs(dy)
        held.x += dx
        held.y += dy
        guard max(travel.x, travel.y) >= Self.decision || ended else { return nil }
        let chosen = travel.x > travel.y ? Axis.horizontal : .vertical
        axis = chosen
        return Move(axis: chosen, distance: chosen == .horizontal ? held.x : held.y)
    }
}
