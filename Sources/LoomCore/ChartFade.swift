import Foundation

public struct ChartFade {
    public static let duration = 0.22
    private static let curve = LoomTimingCurve(.named("easeOut"))

    private var start: Double?

    public init() {}

    public static func runs(_ options: ChartOptions, reduceMotion: @autoclosure () -> Bool) -> Bool {
        options.animated && !reduceMotion()
    }

    public mutating func progress(at time: Double) -> Double? {
        let start = start ?? time
        self.start = start
        return time - start < Self.duration ? Self.curve.value(at: max(0, (time - start) / Self.duration)) : nil
    }
}
