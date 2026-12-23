public struct LoomKeyframeSettle: Equatable {
    public static let tracks = ["opacity", "scale", "scaleX", "scaleY", "rotation", "x", "y"]

    public let tracks: [String]
    public let duration: Double

    public init?(leaving frames: LoomKeyframes, maximumDuration: Double = .infinity) {
        guard frames.settle > 0 else { return nil }
        tracks = Self.tracks.filter { frames.values[$0] != nil }
        duration = min(frames.settle, maximumDuration)
        if tracks.isEmpty { return nil }
    }

    public func moves(_ track: String) -> Bool { tracks.contains(track) }

    public func share(after elapsed: Double) -> Double? {
        guard elapsed < duration else { return nil }
        return max(0, elapsed / duration)
    }

    public static func degrees(from shown: Double, to model: Double, share: Double) -> Double {
        let start = shown.remainder(dividingBy: 360), end = model.remainder(dividingBy: 360)
        return start + (end - start) * share
    }
}
