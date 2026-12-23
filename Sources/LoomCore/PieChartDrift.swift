public struct PieChartDrift: Equatable {
    private var drifted: Double?
    private var last: Double?

    public init() {}

    public mutating func time(at now: Double, runs: Bool) -> Double {
        let next = (drifted ?? now) + (runs ? last.map { max(0, now - $0) } ?? 0 : 0)
        (drifted, last) = (next, runs ? now : nil)
        return next
    }
}
