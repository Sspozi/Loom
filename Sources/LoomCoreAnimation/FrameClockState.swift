import Foundation

public struct LoomFrameRatePreference: Equatable, Sendable {
    public let minimum: Float
    public let maximum: Float
    public let preferred: Float

    public init(minimum: Float, maximum: Float, preferred: Float) {
        self.minimum = minimum
        self.maximum = maximum
        self.preferred = preferred
    }

    public static func steady(_ rate: Float) -> LoomFrameRatePreference {
        LoomFrameRatePreference(minimum: rate, maximum: rate, preferred: rate)
    }

    public static func fast(screenRate: Float, lowPower: Bool) -> LoomFrameRatePreference? {
        guard !lowPower, screenRate >= 80 else { return nil }
        let top = min(120, screenRate)
        return LoomFrameRatePreference(minimum: 80, maximum: top, preferred: top)
    }

    public static func resolve(wantsFast: Bool, pacedRate: Float?, maxRate: Float, screenRate: Float, lowPower: Bool) -> LoomFrameRatePreference? {
        if wantsFast {
            if let pacedRate { return .steady(pacedRate) }
            return .fast(screenRate: screenRate, lowPower: lowPower)
        }
        let rate = pacedRate ?? maxRate
        return rate > 0 ? LoomFrameRatePreference(minimum: min(rate, 10), maximum: rate, preferred: rate) : nil
    }
}

public enum LoomFrameClockPolicy {
    public static let untrustedFrameRate: Double = 30
    public static let minFramePeriod: Double = 1.0 / 480
    public static let maxFramePeriod: Double = 0.1

    public static func clampedFramePeriod(_ delta: Double) -> Double {
        min(max(delta, minFramePeriod), maxFramePeriod)
    }

    public static func clampedRequestedFps(_ maxFps: Double, untrusted: Bool) -> Double {
        var fps = maxFps.isFinite ? max(0, maxFps) : 0
        if untrusted { fps = fps > 0 ? min(fps, untrustedFrameRate) : untrustedFrameRate }
        return fps
    }

    public static func clampedBenchRate(_ rate: Int) -> Int {
        min(max(rate, 1), 240)
    }

    public static func topRate(cap: Float, screenRate: Float) -> Float {
        min(cap, screenRate)
    }

    public static func divisor(screenRate: Float, pacedScreenRate: Float, fixedDivisor: Int?, systemCapped: Bool, pacerDivisor: Int) -> Int {
        guard screenRate >= pacedScreenRate else { return 1 }
        if let fixedDivisor { return fixedDivisor }
        return max(systemCapped ? 2 : 1, pacerDivisor)
    }

    public static func pacedRate(divisor: Int, topRate: Float, requestedRate: Float) -> Float? {
        guard divisor > 1 else { return nil }
        let rate = topRate / Float(divisor)
        return requestedRate > rate ? rate : nil
    }

    public static func shouldPace(isAutoMode: Bool, screenRate: Float, pacedScreenRate: Float, requestedRate: Float, topRate: Float) -> Bool {
        isAutoMode && screenRate >= pacedScreenRate && requestedRate > topRate / Float(LoomFramePacer.lowest)
    }

    public static func desiredTimerRate(wantsFast: Bool, screenRate: Float, maxRate: Float, pacedRate: Float?) -> Double {
        let rate = wantsFast ? Double(max(60, screenRate)) : maxRate > 0 ? Double(maxRate) : 60
        return pacedRate.map { min(rate, Double($0)) } ?? rate
    }
}

public final class LoomFrameClockRegistry {
    final class Subscriber {
        let interval: Double
        let fast: Bool
        let tick: (Double) -> Void
        var last: Double? { didSet { paused = 0 } }
        var paused: Double = 0

        init(maxFps: Double, fast: Bool, tick: @escaping (Double) -> Void) {
            self.interval = maxFps > 0 ? 1 / maxFps : 0
            self.fast = fast
            self.tick = tick
        }

        func wait(at now: Double) -> Double {
            guard let last, interval > 0 else { return 0 }
            return interval * 0.9 - (now - last)
        }
    }

    private var subscribers: [Int: Subscriber] = [:]
    private var nextId = 0

    public init() {}

    public var count: Int { subscribers.count }
    public var isEmpty: Bool { subscribers.isEmpty }

    public var maxRate: Float {
        let intervals = subscribers.values.map { $0.interval }
        guard !intervals.contains(0) else { return 0 }
        return Float(1 / (intervals.min() ?? 1 / 60))
    }

    public var wantsFast: Bool {
        subscribers.values.contains { $0.fast }
    }

    public func requestedRate(screenRate: Float) -> Float {
        if wantsFast { return screenRate }
        let rate = maxRate
        return rate > 0 ? rate : screenRate
    }

    public func nextTick(after now: Double) -> Double? {
        subscribers.values.map { now + $0.wait(at: now) }.min()
    }

    public func add(maxFps: Double, fast: Bool = false, initialTimestamp: Double? = nil, tick: @escaping (Double) -> Void) -> Int {
        let id = nextId
        nextId += 1
        let subscriber = Subscriber(maxFps: maxFps, fast: fast, tick: tick)
        subscriber.last = initialTimestamp
        subscribers[id] = subscriber
        return id
    }

    public func remove(_ id: Int) {
        subscribers[id] = nil
    }

    public func resetLastTimestamps(to timestamp: Double?) {
        for subscriber in subscribers.values { subscriber.last = timestamp }
    }

    public func pause(for seconds: Double) {
        for subscriber in subscribers.values { subscriber.paused += seconds }
    }

    public func deliver(at now: Double, ordered: Bool, bracket: ((Bool, () -> Void) -> Void)? = nil, onSubscriberTick: ((Int, Bool, () -> Void) -> Void)? = nil, afterTicks: (() -> Void)? = nil) {
        let snapshot = subscribers
        let shared = snapshot.count > 1
        func notify(_ id: Int, _ subscriber: Subscriber) {
            guard subscriber.wait(at: now) <= 0 else { return }
            let dt = subscriber.last.map { now - $0 - subscriber.paused } ?? 0
            subscriber.last = now
            let invoke = { subscriber.tick(dt) }
            if let onSubscriberTick {
                onSubscriberTick(id, subscriber.fast, invoke)
            } else {
                invoke()
            }
        }
        let body = {
            if ordered {
                for id in snapshot.keys.sorted() {
                    if let subscriber = snapshot[id] { notify(id, subscriber) }
                }
            } else {
                for (id, subscriber) in snapshot { notify(id, subscriber) }
            }
            afterTicks?()
        }
        if let bracket {
            bracket(shared, body)
        } else {
            body()
        }
    }
}
