import Foundation
import LoomGeometry

public enum LoomRuntimeLimits {
    public static let sourceBytes = 1 << 20
    public static let sourceSubscriptions = 32
    public static let actionWork = 1_000_000
    public static let frameWork = 4_000_000
    public static let appExpressionSteps = 4_000_000
    public static let stateBytes = 16 << 20
    public static let stringBytes = 1 << 20
    public static let valueNodes = 1 << 20
    public static let valueDepth = 32
    public static let elements = 100_000
    public static let nativeViews = 256
    public static let evaluationSeconds = 2.0
    public static let bitmapSide = 8192
    public static let bitmapPixels = 4096 * 4096
    public static let longFrameMilliseconds = 250.0
    public static let longFramesInARow = 3
    public static let imageName = 128
    public static let coordinate = 1e7
    public static let fontSize = 1000.0
    public static let actionLocals = 255
    public static let defaultAwaitTimeout = 60.0

    public static func maxAwaitTimeout(for trust: LoomTrust) -> Double {
        trust >= .app ? 3600.0 : 60.0
    }

    public static func maxPendingAwaits(for trust: LoomTrust) -> Int {
        switch trust {
        case .untrusted: return 8
        case .user: return 32
        case .app: return 256
        }
    }

    public static func awaitRate(for trust: LoomTrust) -> (rate: Double, burst: Double)? {
        switch trust {
        case .untrusted: return (10.0, 16.0)
        case .user: return (30.0, 40.0)
        case .app: return nil
        }
    }

    public static func bitmap(width: CGFloat, height: CGFloat, scale: CGFloat, rounding: FloatingPointRoundingRule = .up) -> (width: Int, height: Int)? {
        let w = (width * scale).rounded(rounding), h = (height * scale).rounded(rounding)
        guard w.isFinite, h.isFinite, w >= 1, h >= 1, w <= CGFloat(bitmapSide), h <= CGFloat(bitmapSide) else { return nil }
        let pw = Int(w), ph = Int(h)
        guard pw * ph <= bitmapPixels else { return nil }
        return (pw, ph)
    }

    public static func isSane(_ r: CGRect) -> Bool {
        let bound: CGFloat = 1e9
        return abs(r.origin.x) <= bound && abs(r.origin.y) <= bound && abs(r.size.width) <= bound && abs(r.size.height) <= bound
    }

    public static func isPlainImageName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= imageName && !name.hasPrefix(".") && !name.contains("..") && !name.contains("/") && !name.contains("\\") && !name.contains("~") && name.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value != 0x7f }
    }

    public static func admits(_ value: Value) -> Bool {
        consumed(value) <= valueNodes
    }

    public static func fitsValueBudget(_ values: [Value], maximum: Int = 512 * 1024) -> Bool {
        var bytes = maximum
        func fits(_ value: Value, depth: Int) -> Bool {
            bytes -= 32
            guard bytes >= 0, depth <= 16 else { return false }
            switch value {
            case let .list(items): return items.allSatisfy { fits($0, depth: depth + 1) }
            case let .record(fields): return fields.allSatisfy {
                bytes -= $0.0.utf8.count
                return fits($0.1, depth: depth + 1)
            }
            case let .string(text): bytes -= text.utf8.count
            case .spans: return false
            default: break
            }
            return bytes >= 0
        }
        return values.allSatisfy { fits($0, depth: 0) }
    }

    static func externalSize(_ value: Value, byteLimit: Int = stateBytes) -> Int? {
        var remaining = byteLimit
        return charge(value, &remaining, valueDepth) ? byteLimit - remaining : nil
    }

    static func itemSize(_ value: Value) -> Int? {
        var remaining = stateBytes
        return charge(value, &remaining, valueDepth - 1) ? stateBytes - remaining : nil
    }

    static func itemNodes(_ value: Value) -> Int {
        var budget = valueNodes
        return fits(value, &budget, valueDepth - 1) ? valueNodes - budget : valueNodes + 1
    }

    private static func charge(_ value: Value, _ remaining: inout Int, _ depth: Int) -> Bool {
        remaining -= 16
        guard remaining >= 0, depth >= 0 else { return false }
        switch value {
        case let .string(text):
            guard text.utf8.count <= stringBytes else { return false }
            remaining -= text.utf8.count
        case let .spans(spans):
            remaining -= spans.string.utf8.count
            guard !spans.isPlain else { break }
            for run in spans.rich.runs {
                remaining -= 32 + run.attributeBytes
                guard remaining >= 0 else { return false }
            }
        case let .list(items):
            guard items.count <= VM.collectionLimit else { return false }
            for item in items where !charge(item, &remaining, depth - 1) { return false }
        case let .record(fields):
            guard fields.count <= VM.collectionLimit else { return false }
            for (key, item) in fields {
                guard key.utf8.count <= stringBytes else { return false }
                remaining -= key.utf8.count
                guard charge(item, &remaining, depth - 1) else { return false }
            }
        default: break
        }
        return remaining >= 0
    }

    static func consumed(_ value: Value) -> Int {
        var budget = valueNodes
        return fits(value, &budget, valueDepth) ? valueNodes - budget : valueNodes + 1
    }

    private static func fits(_ value: Value, _ budget: inout Int, _ depth: Int) -> Bool {
        budget -= 1
        guard budget >= 0 else { return false }
        switch value {
        case let .list(items):
            return fits(items, &budget, depth)
        case let .record(fields):
            guard !fields.isEmpty else { return true }
            guard depth > 0 else { return false }
            budget -= fields.count
            guard budget >= 0 else { return false }
            for item in fields.values where item.isCollection {
                budget += 1
                if !fits(item, &budget, depth - 1) { return false }
            }
            return true
        default:
            return true
        }
    }

    private static func fits(_ items: [Value], _ budget: inout Int, _ depth: Int) -> Bool {
        guard !items.isEmpty else { return true }
        guard depth > 0 else { return false }
        budget -= items.count
        guard budget >= 0 else { return false }
        for item in items where item.isCollection {
            budget += 1
            if !fits(item, &budget, depth - 1) { return false }
        }
        return true
    }
}

extension Value {
    var isCollection: Bool {
        switch self {
        case .list, .record: return true
        default: return false
        }
    }
}

struct LoomMeter {
    private var depth = 0
    private var started: UInt64 = 0
    private var busy: UInt64 = 0
    private var left: UInt64 = 0

    var idle: Bool { depth == 0 }
    var closing: Bool { depth == 1 }
    var running: Bool { depth > 0 }

    mutating func enter(at now: UInt64) {
        if depth == 0 {
            if now &- left > 2_000_000 { busy = 0 }
            started = now
        }
        depth += 1
    }

    mutating func leave(at now: UInt64) {
        guard depth > 0 else { return }
        depth -= 1
        if depth == 0 {
            busy &+= now &- started
            left = now
        }
    }

    func expired(at now: UInt64) -> Bool {
        depth > 0 && busy &+ (now &- started) > UInt64(LoomRuntimeLimits.evaluationSeconds * 1e9)
    }
}

extension Value {
    @_spi(LoomTools) public func traceSize(limit: Int) -> Int? {
        LoomRuntimeLimits.externalSize(self, byteLimit: limit)
    }
}
