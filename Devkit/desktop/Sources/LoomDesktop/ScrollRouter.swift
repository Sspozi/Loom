import Foundation

public enum ScrollAxis: String, Equatable, Sendable {
    case vertical
    case horizontal
}

public struct ScrollTarget: Equatable, Sendable {
    public let id: String
    public let axis: ScrollAxis
    public var offset: Double
    public let maxOffset: Double
    var mapsVerticalWheel = false

    public init(id: String, axis: ScrollAxis, offset: Double, maxOffset: Double) {
        self.id = id
        self.axis = axis
        self.offset = offset.isFinite ? max(0, offset) : 0
        self.maxOffset = maxOffset.isFinite ? max(0, maxOffset) : 0
    }
}

public struct ScrollStep: Equatable, Sendable {
    public let targetID: String
    public let axis: ScrollAxis
    public let newOffset: Double
    public let consumed: Double

    public init(targetID: String, axis: ScrollAxis, newOffset: Double, consumed: Double) {
        self.targetID = targetID
        self.axis = axis
        self.newOffset = newOffset
        self.consumed = consumed
    }
}

public struct ScrollRouteResult: Equatable, Sendable {
    public let lockedAxis: ScrollAxis
    public let steps: [ScrollStep]
    public let unconsumed: Double

    public init(lockedAxis: ScrollAxis, steps: [ScrollStep], unconsumed: Double) {
        self.lockedAxis = lockedAxis
        self.steps = steps
        self.unconsumed = unconsumed
    }
}

public struct ScrollRouter: Equatable, Sendable {
    public var lockedAxis: ScrollAxis?
    public var ownerID: String?
    public var lastEventTime: Double?
    public let gestureTimeout: Double
    private var claimed = false

    public init(gestureTimeout: Double = 0.25) {
        self.gestureTimeout = (gestureTimeout.isFinite && gestureTimeout > 0) ? gestureTimeout : 0.25
    }

    public mutating func reset() {
        lockedAxis = nil
        ownerID = nil
        lastEventTime = nil
        claimed = false
    }

    private func continues(at time: Double) -> Bool {
        guard time.isFinite, let last = lastEventTime else { return false }
        return time >= last && time - last <= gestureTimeout
    }

    public func isLocked(at time: Double) -> Bool { lockedAxis != nil && continues(at: time) }

    public func isClaimed(at time: Double) -> Bool { claimed && continues(at: time) }

    public func isOwned(by id: String, at time: Double) -> Bool { ownerID == id && continues(at: time) }

    public mutating func claim(at time: Double) {
        lockedAxis = .horizontal
        ownerID = nil
        lastEventTime = time
        claimed = true
    }

    public mutating func route(
        chain: [ScrollTarget],
        dx: Double,
        dy: Double,
        precise: Bool,
        time: Double
    ) -> ScrollRouteResult {
        let safeDX = dx.isFinite ? dx : 0
        let safeDY = dy.isFinite ? dy : 0

        let withinGesture = precise && continues(at: time)
        claimed = false

        let captured = withinGesture ? ownerID : nil
        let strip: ScrollTarget?
        if let captured, let owner = chain.first(where: { $0.id == captured }) {
            strip = owner.axis == .horizontal && owner.maxOffset > 0 ? owner : nil
        } else {
            strip = chain.first { $0.axis == .horizontal && $0.maxOffset > 0 }
        }
        let redirect = strip?.mapsVerticalWheel == true && !(withinGesture && lockedAxis == .vertical)
        let axis: ScrollAxis
        if withinGesture, let locked = lockedAxis {
            axis = locked
        } else {
            axis = redirect || abs(safeDX) > abs(safeDY) ? .horizontal : .vertical
            lockedAxis = precise && chain.contains(where: { $0.axis == axis && $0.maxOffset > 0 }) ? axis : nil
            ownerID = nil
        }

        if time.isFinite {
            lastEventTime = time
        }

        let matchingIndices = chain.indices.filter { redirect ? chain[$0].id == strip?.id : chain[$0].axis == axis }
        guard !matchingIndices.isEmpty else {
            if let currentOwner = ownerID, !chain.contains(where: { $0.id == currentOwner }) {
                ownerID = nil
            }
            return ScrollRouteResult(lockedAxis: axis, steps: [], unconsumed: axis == .horizontal ? -safeDX : -safeDY)
        }

        // If the captured owner is still in the chain on the locked axis, start there;
        // if it was removed (e.g. mid-gesture resize/unmount), release capture cleanly.
        let startIdx: Int
        if withinGesture,
           let owner = ownerID,
           let ownerPos = matchingIndices.first(where: { chain[$0].id == owner }) {
            startIdx = ownerPos
        } else {
            if withinGesture { ownerID = nil }
            startIdx = matchingIndices[0]
        }

        let candidateIndices = matchingIndices.filter { $0 >= startIdx }
        let horizontalDelta = redirect && safeDY != 0 ? safeDY : safeDX
        var remaining = axis == .horizontal ? -horizontalDelta : -safeDY
        var steps: [ScrollStep] = []

        if abs(remaining) <= 1e-6 {
            return ScrollRouteResult(lockedAxis: axis, steps: [], unconsumed: 0)
        }

        for idx in candidateIndices {
            let target = chain[idx]
            let startOffset = min(max(0, target.offset), target.maxOffset)
            let clamped = min(max(0, startOffset + remaining), target.maxOffset)
            let consumed = clamped - startOffset
            if abs(consumed) > 1e-6 {
                steps.append(ScrollStep(targetID: target.id, axis: axis, newOffset: clamped, consumed: consumed))
                remaining -= consumed
                if precise, ownerID == nil {
                    ownerID = target.id
                }
            }
            if abs(remaining) <= 1e-6 {
                remaining = 0
                break
            }
        }

        return ScrollRouteResult(lockedAxis: axis, steps: steps, unconsumed: remaining)
    }

    public static func pageOffset(
        offset: Double,
        maxOffset: Double,
        viewportHeight: Double,
        direction: Double
    ) -> Double {
        guard offset.isFinite, maxOffset.isFinite, viewportHeight.isFinite, direction.isFinite else {
            return 0
        }
        let maxClamped = max(0, maxOffset)
        let step = max(0, viewportHeight) * 0.9 * (direction >= 0 ? 1 : -1)
        return min(max(0, offset + step), maxClamped)
    }
}
