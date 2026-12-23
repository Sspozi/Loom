import LoomCore
import LoomGeometry

struct TitleWheel {
    private weak var element: Element?
    private var wheel = LoomWheelAxis()
    private var point = CGPoint.zero
    private var time = 0.0

    mutating func move(_ e: Element, dx: Double, dy: Double, at p: CGPoint, time now: Double, timeout: Double) -> LoomWheelAxis.Move? {
        if element !== e || now < time || now - time > timeout { (element, wheel) = (e, LoomWheelAxis()) }
        (point, time) = (p, now)
        return wheel.move(dx: CGFloat(dx), dy: CGFloat(dy))
    }

    mutating func finish() -> (point: CGPoint, dx: Double, dy: Double)? {
        defer { self = TitleWheel() }
        guard element != nil, wheel.axis == nil, let move = wheel.move(dx: 0, dy: 0, ended: true), move.distance != 0 else { return nil }
        return move.axis == .horizontal ? (point, Double(move.distance), 0) : (point, 0, Double(move.distance))
    }
}
