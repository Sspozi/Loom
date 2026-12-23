import Foundation

public enum SpoilerDustPlan {
    public static let speckleAlpha: [UInt8] = [
        73, 230, 230, 73,
        230, 255, 255, 230,
        230, 255, 255, 231,
        74, 231, 228, 74
    ]

    public static let speckleGray: [UInt8] = [
        255, 254, 254, 255,
        254, 255, 255, 254,
        254, 255, 255, 254,
        255, 254, 255, 255
    ]

    public static let maxBirthRate: Float = 100000
    public static let wordDensity: Float = 0.35
    public static let wordInset: CGFloat = 2
    public static let attractorFalloffFactor: CGFloat = -0.5

    public static let shimmerInitialLocations: [Double] = [0.0, 0.15, 0.3]
    public static let shimmerFromLocations: [Double] = [-0.6, -0.3, 0.0]
    public static let shimmerToLocations: [Double] = [1.0, 1.3, 1.6]

    public enum FreezeStep: Equatable {
        case pause(speed: Float, timeOffset: Double)
        case resetBeforeResume(pausedOffset: Double, speed: Float, timeOffset: Double, beginTime: Double)
    }

    public static func specklePixels(gray: [UInt8] = speckleGray, alpha: [UInt8] = speckleAlpha) -> [UInt8] {
        let count = min(gray.count, alpha.count)
        var data = [UInt8](repeating: 0, count: count * 2)
        for i in 0..<count {
            data[i * 2] = gray[i]
            data[i * 2 + 1] = alpha[i]
        }
        return data
    }

    public static func wordUpdate(for rect: CGRect) -> (wordRect: CGRect, birthRate: Float) {
        let word = CGRect(origin: .zero, size: rect.size).insetBy(dx: wordInset, dy: wordInset)
        let area = word.isNull ? 0 : Float(word.width * word.height)
        return (word.isNull ? .zero : word, min(maxBirthRate, area * wordDensity))
    }

    public static func attractor(for size: CGSize) -> (radius: CGFloat, falloff: CGFloat) {
        let radius = max(size.width, size.height)
        return (radius, radius * attractorFalloffFactor)
    }

    public static func mediaBirthRate(size: CGSize, density: Float, cap: Float?, lifetime: Float) -> Float {
        min(maxBirthRate, Float(size.width * size.height) * density, cap.map { $0 / lifetime } ?? .infinity)
    }

    public static func freezeStep(
        frozen: Bool,
        currentlyFrozen: Bool,
        currentLocalTime: @autoclosure () -> Double,
        currentOffset: Double
    ) -> FreezeStep? {
        guard frozen != currentlyFrozen else { return nil }
        if frozen {
            return .pause(speed: 0, timeOffset: currentLocalTime())
        }
        return .resetBeforeResume(pausedOffset: currentOffset, speed: 1, timeOffset: 0, beginTime: 0)
    }

    public static func resumedBeginTime(localTimeAfterReset: Double, pausedOffset: Double) -> Double {
        localTimeAfterReset - pausedOffset
    }
}
