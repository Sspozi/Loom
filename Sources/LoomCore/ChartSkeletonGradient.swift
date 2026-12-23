import Foundation

public struct ChartSkeletonGradient {
    private let phase: Double

    public init(phase: Double) {
        self.phase = phase
    }

    public func stops(in rect: CGRect, width: CGFloat) -> [(position: Double, intensity: Double)] {
        let from = rect.minX / width
        let to = rect.maxX / width
        guard from.isFinite, to.isFinite, from < to else { return [] }

        func stop(_ location: CGFloat) -> (position: Double, intensity: Double) {
            let x = Double((location * width) / width)
            return (Double((location - from) / (to - from)), max(0, 1 - abs(x - phase) * 2))
        }

        var stops = [stop(from)]
        for bend in [phase - 0.5, phase, phase + 0.5] where bend > Double(from) && bend < Double(to) {
            stops.append(stop(CGFloat(bend)))
        }
        stops.append(stop(to))
        return stops
    }
}
