import Foundation

public enum Value: Hashable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case list([Value])
    case record(LoomRecord)
    case spans(LoomParsedSpans)

    @_disfavoredOverload
    @inline(__always)
    public static func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }

    @inlinable
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var isTruthy: Bool {
        switch self {
        case .null: return false
        case let .bool(b): return b
        case let .int(i): return i != 0
        case let .double(d): return d != 0
        case let .string(s): return !s.isEmpty
        case let .list(l): return !l.isEmpty
        case let .record(r): return !r.isEmpty
        case let .spans(s): return !s.isEmpty
        }
    }

    public var asDouble: Double? {
        switch self {
        case let .int(i): return Double(i)
        case let .double(d): return d
        case let .bool(b): return b ? 1 : 0
        case let .string(s): return Double(s)
        default: return nil
        }
    }

    @inlinable
    public var asFiniteDouble: Double? {
        guard let value = asDouble, value.isFinite else { return nil }
        return value
    }

    public var asCoordinate: CGFloat? {
        guard let value = asDouble, !value.isNaN else { return nil }
        return CGFloat(max(-LoomRuntimeLimits.coordinate, min(LoomRuntimeLimits.coordinate, value)))
    }

    @inlinable
    public var asFiniteFloat: Float? {
        guard let value = asFiniteDouble else { return nil }
        let narrowed = Float(value)
        return narrowed.isFinite ? narrowed : nil
    }

    @inlinable
    public func clampedFloat(in range: ClosedRange<Double>) -> Float? {
        asFiniteDouble.map { Float(min(max($0, range.lowerBound), range.upperBound)) }
    }

    @inlinable
    public func clampedFloat(limit: Double) -> Float? {
        clampedFloat(in: -limit...limit)
    }

    public var asInt: Int? {
        switch self {
        case let .int(i): return i
        case let .double(d): return d.isFinite && Swift.abs(d) < 9.2e18 ? Int(d) : nil
        case let .bool(b): return b ? 1 : 0
        case let .string(s): return Int(s)
        default: return nil
        }
    }

    public var asString: String? {
        if case let .string(s) = self { return s }
        return nil
    }

    public var asList: [Value]? {
        if case let .list(l) = self { return l }
        return nil
    }

    public var text: String {
        switch self {
        case .null: return ""
        case let .bool(b): return b ? "true" : "false"
        case let .int(i): return String(i)
        case let .double(d):
            if d.rounded() == d, abs(d) < 9.2e18 { return String(Int(d)) }
            return String(d)
        case let .string(s): return s
        case let .spans(s): return s.string
        case .list, .record:
            var out = ""
            var budget = LoomRuntimeLimits.stringBytes
            Value.append(self, to: &out, budget: &budget)
            return out
        }
    }

    private static func append(_ value: Value, to out: inout String, budget: inout Int) {
        func emit(_ s: String) {
            guard budget > 0 else { return }
            let n = s.utf8.count
            if n <= budget {
                out += s
                budget -= n
            } else {
                out += String(decoding: s.utf8.prefix(budget), as: UTF8.self)
                budget = 0
            }
        }
        switch value {
        case let .list(l):
            emit("[")
            for (i, item) in l.enumerated() {
                guard budget > 0 else { return }
                if i > 0 { emit(", ") }
                append(item, to: &out, budget: &budget)
            }
            emit("]")
        case let .record(r):
            emit("{")
            for (i, (key, item)) in r.enumerated() {
                guard budget > 0 else { return }
                if i > 0 { emit(", ") }
                emit(key + ": ")
                append(item, to: &out, budget: &budget)
            }
            emit("}")
        default:
            emit(value.text)
        }
    }
}

extension Value: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(arrayLiteral elements: Value...) { self = .list(elements) }
    public init(dictionaryLiteral elements: (String, Value)...) {
        self = .record(LoomRecord(pairs: elements))
    }
}

extension Array where Element == Value {
    @inlinable
    public func finiteDouble(at index: Int) -> Double? {
        indices.contains(index) ? self[index].asFiniteDouble : nil
    }

    @inlinable
    public func finiteFloat(at index: Int) -> Float? {
        indices.contains(index) ? self[index].asFiniteFloat : nil
    }

    @inlinable
    public func clampedFloat(at index: Int, in range: ClosedRange<Double>) -> Float? {
        indices.contains(index) ? self[index].clampedFloat(in: range) : nil
    }

    @inlinable
    public func clampedFloat(at index: Int, limit: Double) -> Float? {
        clampedFloat(at: index, in: -limit...limit)
    }
}

public struct SlotSet: Hashable {
    public private(set) var bits: UInt64
    private var overflowRun: [UInt64]

    public init() { bits = 0; overflowRun = [] }
    public init(_ slot: Int) { self.init(); insert(slot) }

    public static let empty = SlotSet()

    public var overflow: [UInt64] {
        guard let first = overflowRun.first else { return [] }
        return [UInt64](repeating: 0, count: Int(truncatingIfNeeded: first)) + overflowRun.dropFirst()
    }

    public var isEmpty: Bool { bits == 0 && overflowRun.isEmpty }

    private var firstOverflowWord: Int { Int(truncatingIfNeeded: overflowRun[0]) }

    public mutating func insert(_ slot: Int) {
        guard slot >= 0 else { return }
        if slot < 64 {
            bits |= 1 << UInt64(slot)
            return
        }
        let word = slot / 64 - 1
        let bit: UInt64 = 1 << UInt64(slot % 64)
        guard !overflowRun.isEmpty else {
            overflowRun = [UInt64(word), bit]
            return
        }
        extendOverflowRun(from: word, to: word + 1)
        overflowRun[word - firstOverflowWord + 1] |= bit
    }

    private mutating func extendOverflowRun(from start: Int, to end: Int) {
        let first = firstOverflowWord
        if start < first {
            var run = [UInt64](repeating: 0, count: first - start + 1)
            run[0] = UInt64(start)
            run.append(contentsOf: overflowRun.dropFirst())
            overflowRun = run
        }
        let missing = end - (firstOverflowWord + overflowRun.count - 1)
        if missing > 0 { overflowRun.append(contentsOf: repeatElement(0, count: missing)) }
    }

    public func contains(_ slot: Int) -> Bool {
        guard slot >= 0 else { return false }
        if slot < 64 { return bits & (1 << UInt64(slot)) != 0 }
        guard !overflowRun.isEmpty else { return false }
        let index = slot / 64 - firstOverflowWord
        return index >= 1 && index < overflowRun.count && overflowRun[index] & (1 << UInt64(slot % 64)) != 0
    }

    public mutating func formUnion(_ other: SlotSet) {
        bits |= other.bits
        guard !other.overflowRun.isEmpty else { return }
        guard !overflowRun.isEmpty else {
            overflowRun = other.overflowRun
            return
        }
        let otherFirst = other.firstOverflowWord
        extendOverflowRun(from: otherFirst, to: otherFirst + other.overflowRun.count - 1)
        let offset = otherFirst - firstOverflowWord
        for i in 1..<other.overflowRun.count { overflowRun[i + offset] |= other.overflowRun[i] }
    }

    @inline(__always)
    public func intersects(_ other: SlotSet) -> Bool {
        if bits & other.bits != 0 { return true }
        guard !overflowRun.isEmpty, !other.overflowRun.isEmpty else { return false }
        let first = firstOverflowWord
        let otherFirst = other.firstOverflowWord
        let start = max(first, otherFirst)
        let end = min(first + overflowRun.count, otherFirst + other.overflowRun.count) - 1
        guard start < end else { return false }
        for word in start..<end where overflowRun[word - first + 1] & other.overflowRun[word - otherFirst + 1] != 0 { return true }
        return false
    }

    public func subtracting(_ other: SlotSet) -> SlotSet {
        var out = self
        out.bits &= ~other.bits
        guard !out.overflowRun.isEmpty, !other.overflowRun.isEmpty else { return out }
        let first = out.firstOverflowWord
        let otherFirst = other.firstOverflowWord
        for index in 1..<out.overflowRun.count {
            let word = first + index - 1
            let otherIndex = word - otherFirst + 1
            if otherIndex >= 1 && otherIndex < other.overflowRun.count { out.overflowRun[index] &= ~other.overflowRun[otherIndex] }
        }
        out.trimOverflowRun()
        return out
    }

    private mutating func trimOverflowRun() {
        while overflowRun.count > 1, overflowRun.last == 0 { overflowRun.removeLast() }
        while overflowRun.count > 1, overflowRun[1] == 0 {
            overflowRun.remove(at: 1)
            overflowRun[0] += 1
        }
        if overflowRun.count == 1 { overflowRun = [] }
    }

    public func isOnly(_ slot: Int) -> Bool {
        guard slot >= 0 else { return false }
        let bit: UInt64 = 1 << UInt64(slot % 64)
        if slot < 64 { return bits == bit && overflowRun.isEmpty }
        return bits == 0 && overflowRun.count == 2 && overflowRun[0] == UInt64(slot / 64 - 1) && overflowRun[1] == bit
    }

    public var slots: [Int] {
        var r: [Int] = []
        for i in 0..<64 where bits & (1 << UInt64(i)) != 0 { r.append(i) }
        guard !overflowRun.isEmpty else { return r }
        let first = firstOverflowWord
        for index in 1..<overflowRun.count {
            let word = overflowRun[index]
            for i in 0..<64 where word & (1 << UInt64(i)) != 0 { r.append((first + index) * 64 + i) }
        }
        return r
    }
}
