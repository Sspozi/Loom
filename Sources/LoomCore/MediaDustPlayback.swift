import Foundation

package struct MediaDustPlayback {
    package enum Change: Equatable {
        case none
        case cut(opacity: Float)
        case fadeOut(duration: Double, stopsAfter: Double)
        case fadeIn(duration: Double)
    }

    package static let revealDuration: Double = 0.3
    package static let hideDuration: Double = 0.4

    package private(set) var revealed = false
    package private(set) var windowFrozen = false
    package private(set) var generation: UInt64 = 0
    private var fadedOut = false

    package init() {}

    package var frozen: Bool { fadedOut || windowFrozen }

    package mutating func freezeWindow(_ next: Bool) -> Bool {
        guard next != windowFrozen else { return false }
        windowFrozen = next
        return true
    }

    package mutating func setRevealed(_ next: Bool, animated: Bool) -> Change {
        guard next != revealed else { return .none }
        revealed = next
        generation &+= 1
        guard animated else {
            fadedOut = next
            return .cut(opacity: next ? 0 : 1)
        }
        if next { return .fadeOut(duration: Self.revealDuration, stopsAfter: Self.revealDuration + 0.05) }
        fadedOut = false
        return .fadeIn(duration: Self.hideDuration)
    }

    package mutating func fadeEnded(_ ended: UInt64) -> Bool {
        guard revealed, generation == ended else { return false }
        fadedOut = true
        return true
    }
}

package enum MediaDustWander {
    package static let stops = 35

    package static func positions<Generator: RandomNumberGenerator>(in size: CGSize, share: CGFloat, using random: inout Generator) -> [CGPoint] {
        let dx = size.width * share
        let dy = size.height * share
        return (0 ..< stops).map { _ in
            CGPoint(x: dx < size.width - dx ? CGFloat.random(in: dx ..< (size.width - dx), using: &random) : size.width / 2,
                    y: dy < size.height - dy ? CGFloat.random(in: dy ..< (size.height - dy), using: &random) : size.height / 2)
        }
    }
}
