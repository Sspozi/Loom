import Foundation

public enum LoomGlideFollow {
    public static func keyframes(times pathTimes: [TimeInterval], offsets pathOffsets: [CGFloat], origin: CGFloat = 0, kinks: [CGFloat], base: CGFloat,
                                 position: (CGFloat) -> CGFloat?) -> (times: [TimeInterval], values: [CGFloat]) {
        let count = min(pathTimes.count, pathOffsets.count)
        guard count > 0 else { return ([], []) }
        var times: [TimeInterval] = []
        var values: [CGFloat] = []
        times.reserveCapacity(count + kinks.count * 2)
        values.reserveCapacity(count + kinks.count * 2)
        var last = base
        var crossings: [CGFloat] = []
        crossings.reserveCapacity(kinks.count)
        for index in 0 ..< count {
            let time = pathTimes[index]
            let track = origin + pathOffsets[index]
            if index > 0 {
                let previous = origin + pathOffsets[index - 1]
                let previousTime = pathTimes[index - 1]
                crossings.removeAll(keepingCapacity: true)
                for kink in kinks where (previous - kink) * (track - kink) < 0 {
                    crossings.append((kink - previous) / (track - previous))
                }
                if crossings.count > 1 { crossings.sort() }
                for progress in crossings {
                    last = position(previous + (track - previous) * progress) ?? last
                    times.append(previousTime + (time - previousTime) * Double(progress))
                    values.append(last - base)
                }
            }
            last = position(track) ?? last
            times.append(time)
            values.append(last - base)
        }
        return (times, values)
    }
}

package struct LoomGlideTrail: Equatable {
    package enum Step: Equatable {
        case stop
        case keep
        case shift(CGFloat, LoomGlideTrail)
        case install(LoomGlideTrail)
    }

    package let times: [TimeInterval]
    package let positions: [CGFloat]
    package let base: CGFloat
    package let begin: TimeInterval
    package let span: TimeInterval

    package var keyTimes: [Double] { times.map { ($0 - times[0]) / span } }

    package func matches(_ times: [TimeInterval], _ values: [CGFloat], base: CGFloat) -> Bool {
        guard times.count == self.times.count, values.count == positions.count else { return false }
        for index in times.indices where abs(times[index] - self.times[index]) > 0.000001 || abs(values[index] + base - positions[index]) > 0.001 {
            return false
        }
        return true
    }

    package static func step(from current: LoomGlideTrail?, times: [TimeInterval], values: [CGFloat], base: CGFloat, begin: (TimeInterval) -> TimeInterval) -> Step {
        guard let first = times.first, let last = times.last, values.contains(where: { abs($0) > 0.01 }) else { return .stop }
        if let current, current.matches(times, values, base: base) {
            let shift = current.base - base
            return shift == 0 ? .keep : .shift(shift, current)
        }
        return .install(LoomGlideTrail(times: times, positions: values.map { $0 + base }, base: base, begin: begin(first), span: max(last - first, 1.0 / 240)))
    }
}
