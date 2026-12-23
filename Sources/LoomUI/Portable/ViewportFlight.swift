import Foundation
import LoomCore

struct LoomViewportFlight {
    struct Pose {
        let translation: CGPoint
        let mirrored: Bool
    }

    private let rowX, rowY, rowScaleX, rowScaleY, bubbleX, bubbleY, bubbleWidth, bubbleHeight: [Double]?
    let count: Int

    init?(bubble: LoomKeyframes?, row: LoomKeyframes?) {
        let bubble = bubble?.values, row = row?.values
        (rowX, rowY, rowScaleX, rowScaleY) = (row?["x"], row?["y"], row?["scaleX"], row?["scaleY"])
        (bubbleX, bubbleY, bubbleWidth, bubbleHeight) = (bubble?["x"], bubble?["y"], bubble?["width"], bubble?["height"])
        count = [rowX, rowY, rowScaleX, rowScaleY, bubbleX, bubbleY, bubbleWidth, bubbleHeight].reduce(0) { max($0, $1?.count ?? 0) }
        guard count >= 2 else { return nil }
    }

    static func landing(_ frames: LoomKeyframes, maximumDuration: Double) -> Double? {
        frames.since.map { $0 + min(frames.delay, maximumDuration) + min(frames.duration, maximumDuration) }
    }

    func frames(resting: CGRect, rowCenter: CGPoint, bubble: Pose?, row: Pose?) -> [CGRect] {
        let rowBase = row?.translation ?? .zero, bubbleBase = bubble?.translation ?? .zero
        let rowSign: Double = row?.mirrored == true ? -1 : 1, bubbleSign: Double = bubble?.mirrored == true ? -1 : 1
        let centerX = Double(rowCenter.x), centerY = Double(rowCenter.y)
        return (0..<count).map { index in
            func sample(_ track: [Double]?, _ fallback: Double) -> Double? {
                track.map { $0.isEmpty ? fallback : $0[min(index, $0.count - 1)] }
            }
            let rowShiftX = sample(rowX, 0).map { $0 * rowSign - Double(rowBase.x) } ?? 0
            let rowShiftY = sample(rowY, 0).map { $0 - Double(rowBase.y) } ?? 0
            let shiftX = sample(bubbleX, Double(bubbleBase.x)).map { $0 * bubbleSign - Double(bubbleBase.x) } ?? 0
            let shiftY = sample(bubbleY, Double(bubbleBase.y)).map { $0 - Double(bubbleBase.y) } ?? 0
            let width = sample(bubbleWidth, Double(resting.width)).map { max(0.01, $0) } ?? Double(resting.width)
            let height = sample(bubbleHeight, Double(resting.height)).map { max(0.01, $0) } ?? Double(resting.height)
            let scaleX = sample(rowScaleX, 1).map { max(0.01, $0) } ?? 1, scaleY = sample(rowScaleY, 1).map { max(0.01, $0) } ?? 1
            return CGRect(x: centerX + (Double(resting.minX) + shiftX - centerX) * scaleX + rowShiftX,
                          y: centerY + (Double(resting.minY) + shiftY - centerY) * scaleY + rowShiftY,
                          width: width * scaleX, height: height * scaleY)
        }
    }

    static func contentsRect(layerRect: CGRect, attached: CGRect, contentsFlipped: Bool) -> CGRect {
        let top = (layerRect.minY - attached.minY) / attached.height, height = layerRect.height / attached.height
        return CGRect(x: (layerRect.minX - attached.minX) / attached.width, y: contentsFlipped ? top : 1 - top - height,
                      width: layerRect.width / attached.width, height: height)
    }
}

struct LoomViewportFlightPlan {
    let frames: LoomKeyframes
    let flight: LoomViewportFlight
    let since: Double
    let duration: Double
    let delay: Double

    init?(bubble: LoomKeyframes?, row: LoomKeyframes?, now: @autoclosure () -> Double, maximumDuration: Double) {
        guard let frames = bubble ?? row, let since = frames.since, let landing = LoomViewportFlight.landing(frames, maximumDuration: maximumDuration),
              !(now() >= landing), let flight = LoomViewportFlight(bubble: bubble, row: row) else { return nil }
        self.frames = frames
        self.flight = flight
        self.since = since
        duration = min(frames.duration, maximumDuration)
        delay = min(frames.delay, maximumDuration)
    }

    var times: [Double]? {
        guard let times = frames.times, times.count == flight.count else { return nil }
        return times
    }

    func signature(resting: CGRect, attached: CGRect, contentsFlipped: Bool) -> String {
        "\(since):\(duration):\(delay):\(resting.minX):\(resting.minY):\(resting.width):\(resting.height):\(attached.minX):\(attached.minY):\(attached.width):\(attached.height):\(contentsFlipped):\(flight.count)"
    }
}
