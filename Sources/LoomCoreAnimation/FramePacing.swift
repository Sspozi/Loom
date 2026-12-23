import Foundation

public struct LoomFramePacer {
    public enum Reason {
        case none
        case projected
        case hot
        case late
        case probe
    }

    public static let lowest = 5
    static let lateWindow = 64
    static let lateFrames = 32
    static let lateShare = 8
    static let missedGap: Double = 1.5
    static let hotLoad = 0.8
    static let hotWindow: UInt64 = 0xFFFF_FFFF
    static let hotFrames = 4
    static let warmup: Double = 0.125
    static let warmupFrames = 4
    static let levelGain = 0.3
    static let trendGain = 0.1
    static let peakDecay = 0.9
    static let outlier = 2.0
    static let jump = 0.25
    static let longestFrame: Double = 0.25
    static let horizon: Double = 0.15
    static let headroomMargin = 0.18
    static let projectionFloor = 0.5
    static let projectedFrames = 4
    static let dwell: Double = 1
    static let descent: Double = 0.25
    static let recoverySeconds: Double = 2
    static let longestRecovery: Double = 8
    static let relapse: Double = 4
    static let recoveryFrames = 30
    static let recoveryLoad = 0.55
    static let recoveryWarmShare = 10
    static let probeFrames = 16
    static let staleHistory: Double = 1

    public private(set) var divisor = 1
    public private(set) var transitions = 0
    public private(set) var reason = Reason.none
    public private(set) var recoveryDelay = LoomFramePacer.recoverySeconds
    public private(set) var level: Double = 0
    public private(set) var trend: Double = 0
    public private(set) var peak: Double = 0
    private var late: UInt64 = 0
    private var missedBits: UInt64 = 0
    private var overrunBits: UInt64 = 0
    private var overdueBits: UInt64 = 0
    private var hot: UInt64 = 0
    private var observed = 0
    private var projectedRun = 0
    private var last: Double = 0
    private var changedAt = -Double.infinity
    private var steppedUp = false
    private var warmSince: Double = 0
    private var recoverySince: Double = 0
    private var recoveryCount = 0
    private var recoveryWarm = 0
    private var probe = 0

    public init() {
    }

    public var halved: Bool { divisor > 1 }
    public var lateFrames: Int { late.nonzeroBitCount }
    public var missedFrames: Int { missedBits.nonzeroBitCount }
    public var overrunFrames: Int { overrunBits.nonzeroBitCount }
    public var overdueFrames: Int { overdueBits.nonzeroBitCount }
    public var hotFrames: Int { (hot & LoomFramePacer.hotWindow).nonzeroBitCount }
    public var observedFrames: Int { observed }
    public var probing: Bool { probe > 0 }

    public mutating func resume(at now: Double) {
        if now - last > LoomFramePacer.staleHistory { forget() }
        last = 0
    }

    public mutating func frame(timestamp: Double, period: Double, end: Double, work: Double, nativePeriod: Double) -> Bool {
        let gap = last > 0 ? timestamp - last : 0
        last = timestamp
        let missed = gap > period * LoomFramePacer.missedGap
        let isLate = missed || work > period || end > timestamp + period
        let isHot = work > period * LoomFramePacer.hotLoad
        late = late << 1 | (isLate ? 1 : 0)
        missedBits = missedBits << 1 | (missed ? 1 : 0)
        overrunBits = overrunBits << 1 | (work > period ? 1 : 0)
        overdueBits = overdueBits << 1 | (!missed && work <= period && end > timestamp + period ? 1 : 0)
        hot = hot << 1 | (isHot ? 1 : 0)
        if observed == 0 { warmSince = timestamp }
        if observed < LoomFramePacer.lateWindow { observed += 1 }
        let y = min(work, period * LoomFramePacer.outlier)
        let sample = min(work, LoomFramePacer.longestFrame)
        if observed == 1, level == 0 {
            level = y
            trend = 0
            peak = sample
        } else if abs(y - level - trend) > period * LoomFramePacer.jump {
            level = y
            trend = 0
            peak = max(sample, peak * LoomFramePacer.peakDecay)
        } else {
            let previous = level
            level = previous + trend + LoomFramePacer.levelGain * (y - previous - trend)
            trend += LoomFramePacer.trendGain * (level - previous - trend)
            peak = max(sample, peak * LoomFramePacer.peakDecay)
        }
        if probe > 0 {
            probe -= 1
            if isLate || isHot { return step(to: divisor + 1, at: timestamp, .probe) }
        }
        let floor = period * LoomFramePacer.projectionFloor
        let projected = level + max(0, trend) * (LoomFramePacer.horizon / period)
        let short = projected > period * (1 - LoomFramePacer.headroomMargin)
        projectedRun = short && level > floor && work > floor ? projectedRun + 1 : 0
        let warm = observed >= LoomFramePacer.warmupFrames && timestamp - warmSince >= LoomFramePacer.warmup
        let wait = steppedUp ? LoomFramePacer.dwell : LoomFramePacer.descent
        if divisor < LoomFramePacer.lowest, warm, timestamp - changedAt >= wait {
            let lateShare = observed >= LoomFramePacer.lateFrames && lateFrames * LoomFramePacer.lateShare >= observed
            let why: Reason? = projectedRun >= LoomFramePacer.projectedFrames ? .projected
                : hotFrames >= LoomFramePacer.hotFrames ? .hot
                : lateShare ? .late : nil
            if let why { return step(to: fitting(peak, nativePeriod: nativePeriod), at: timestamp, why) }
        }
        return divisor > 1 ? recover(timestamp: timestamp, missed: missed, work: work, nativePeriod: nativePeriod) : false
    }

    public func fitting(_ demand: Double, nativePeriod: Double) -> Int {
        var k = divisor + 1
        while k < LoomFramePacer.lowest, demand > Double(k) * nativePeriod * (1 - LoomFramePacer.headroomMargin) { k += 1 }
        return k
    }

    private mutating func recover(timestamp: Double, missed: Bool, work: Double, nativePeriod: Double) -> Bool {
        let budget = Double(divisor - 1) * nativePeriod
        if missed || work > budget {
            restartRecovery(at: timestamp)
            return false
        }
        recoveryCount += 1
        if work > budget * LoomFramePacer.recoveryLoad { recoveryWarm += 1 }
        guard timestamp - recoverySince >= recoveryDelay, timestamp - changedAt >= LoomFramePacer.dwell,
              recoveryCount >= LoomFramePacer.recoveryFrames else { return false }
        guard recoveryWarm * LoomFramePacer.recoveryWarmShare <= recoveryCount else {
            restartRecovery(at: timestamp)
            return false
        }
        divisor -= 1
        transitions += 1
        reason = .none
        changedAt = timestamp
        steppedUp = true
        forget()
        last = 0
        probe = LoomFramePacer.probeFrames
        restartRecovery(at: timestamp)
        return true
    }

    private mutating func step(to target: Int, at timestamp: Double, _ why: Reason) -> Bool {
        if steppedUp {
            let relapsed = timestamp - changedAt < LoomFramePacer.relapse
            recoveryDelay = relapsed ? min(LoomFramePacer.longestRecovery, recoveryDelay * 2) : LoomFramePacer.recoverySeconds
        }
        divisor = min(LoomFramePacer.lowest, max(divisor + 1, target))
        transitions += 1
        reason = why
        changedAt = timestamp
        steppedUp = false
        probe = 0
        late = 0
        missedBits = 0
        overrunBits = 0
        overdueBits = 0
        hot = 0
        observed = 0
        trend = 0
        projectedRun = 0
        last = 0
        restartRecovery(at: timestamp)
        return true
    }

    private mutating func forget() {
        late = 0
        missedBits = 0
        overrunBits = 0
        overdueBits = 0
        hot = 0
        observed = 0
        level = 0
        trend = 0
        peak = 0
        projectedRun = 0
    }

    private mutating func restartRecovery(at timestamp: Double) {
        recoverySince = timestamp
        recoveryCount = 0
        recoveryWarm = 0
    }
}

public enum LoomFrameRateMode: Equatable {
    case auto
    case native
    case fixed(Double)

    public init?(setting: String?) {
        guard let setting = setting?.lowercased() else { return nil }
        switch setting {
        case "auto": self = .auto
        case "native", "max": self = .native
        default:
            guard let rate = Double(setting), rate.isFinite, rate > 0 else { return nil }
            self = rate >= 120 ? .native : .fixed(rate)
        }
    }

    public func divisor(top: Double) -> Int? {
        switch self {
        case .auto: return nil
        case .native: return 1
        case .fixed(let rate):
            guard rate.isFinite, rate > 0, top.isFinite, top > 0 else { return 1 }
            let ratio = (top / rate).rounded()
            return Int(min(Double(LoomFramePacer.lowest), max(1, ratio)))
        }
    }
}

public struct LoomFrameSample {
    public let timestamp: Double
    public let target: Double
    public let start: Double
    public let end: Double
    public let nativeRate: Double
    public let divisor: Int
    public var reason = "none"
    public var missedFrames = 0
    public var overrunFrames = 0
    public var overdueFrames = 0
    public var hotFrames = 0
    public var paced = false
    public var capped = false

    public init(timestamp: Double, target: Double, start: Double, end: Double, nativeRate: Double, divisor: Int) {
        self.timestamp = timestamp
        self.target = target
        self.start = start
        self.end = end
        self.nativeRate = nativeRate
        self.divisor = divisor
    }
}
