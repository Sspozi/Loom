import Foundation
import Synchronization

public final class LoomShape {
    public let id: UInt32
    public let keys: [String]
    let keysHash: Int
    private let lookup: [String: Int]?

    fileprivate init(id: UInt32, keys: [String]) {
        self.id = id
        self.keys = keys
        var h = Hasher()
        h.combine(keys)
        self.keysHash = h.finalize()
        if keys.count > LoomShape.linearLimit {
            var d: [String: Int] = [:]
            d.reserveCapacity(keys.count)
            for (i, k) in keys.enumerated() { d[k] = i }
            lookup = d
        } else {
            lookup = nil
        }
    }

    static let linearLimit = 12

    public var count: Int { keys.count }

    @inline(__always)
    public func index(of key: String) -> Int? {
        if let lookup { return lookup[key] }
        for i in 0..<keys.count where keys[i] == key { return i }
        return nil
    }

    public static let empty = LoomShape(id: 1, keys: [])

    static func detached(sorted keys: [String]) -> LoomShape {
        keys.isEmpty ? empty : LoomShape(id: UInt32.max, keys: keys)
    }

    private struct InternKey: Hashable {
        let keys: [String]

        static func == (a: Self, b: Self) -> Bool {
            a.keys.elementsEqual(b.keys, by: LoomText.identical)
        }

        func hash(into h: inout Hasher) {
            for key in keys {
                h.combine(key.utf8.count)
                for byte in key.utf8 { h.combine(byte) }
            }
        }
    }

    static let lock = NSLock()
    private static var table: [InternKey: LoomShape] = [InternKey(keys: []): empty]
    private static var nextId: UInt32 = 2
    static let internLimit = 1 << 14
    private static var recentShapes = [LoomShape?](repeating: nil, count: 16)

    private static var pairOrders = [[Int]](repeating: [], count: linearLimit + 1)

    fileprivate static func recentPairs(_ count: Int) -> (LoomShape?, [Int]) {
        lock.lock()
        defer { lock.unlock() }
        return (recentShapes[count], pairOrders[count])
    }

    fileprivate static func rememberOrder(_ order: [Int]) {
        lock.lock()
        defer { lock.unlock() }
        pairOrders[order.count] = order
    }

    public static func of(sorted keys: [String]) -> LoomShape {
        if keys.isEmpty { return empty }
        lock.lock()
        defer { lock.unlock() }
        let recent = recentShapes[keys.count & 15]
        let key = InternKey(keys: keys)
        if let s = recent, InternKey(keys: s.keys) == key { return s }
        if let s = table[key] {
            remember(s, at: keys.count & 15)
            return s
        }
        let s = LoomShape(id: nextId, keys: keys)
        nextId &+= 1
        if nextId == 0 { nextId = 2 }
        if table.count < internLimit { table[key] = s }
        remember(s, at: keys.count & 15)
        return s
    }

    private static func remember(_ s: LoomShape, at i: Int) {
        var list: [LoomShape?] = []
        swap(&list, &recentShapes)
        list[i] = s
        swap(&list, &recentShapes)
    }

    static func recent(count: Int) -> LoomShape? {
        lock.lock()
        defer { lock.unlock() }
        let recent = recentShapes[count & 15]
        return recent
    }

    public static func of(_ keys: [String]) -> LoomShape {
        if keys.count < 2 { return of(sorted: keys) }
        var sorted = keys
        sorted.sort()
        var count = 1
        for i in 1..<sorted.count where sorted[i] != sorted[count - 1] {
            if count != i { sorted[count] = sorted[i] }
            count += 1
        }
        if count < sorted.count { sorted.removeLast(sorted.count - count) }
        return of(sorted: sorted)
    }

    public static func builder(_ keys: [String]) -> LoomShapeBuilder { LoomShapeBuilder(keys) }

    func inserting(_ key: String) -> (shape: LoomShape, at: Int) {
        var at = 0
        while at < keys.count, keys[at] < key { at += 1 }
        var k = keys
        k.insert(key, at: at)
        return (LoomShape.of(sorted: k), at)
    }

    func removing(at i: Int) -> LoomShape {
        var k = keys
        k.remove(at: i)
        return LoomShape.of(sorted: k)
    }
}

public struct LoomShapeBuilder {
    public let shape: LoomShape
    let source: [Int]
    let identity: Bool

    public init(_ keys: [String]) {
        let literal = LoomRecordLiteral(keys)
        shape = literal.shape
        source = literal.source
        identity = literal.isPlain
    }

    public func make(_ values: [Value]) -> Value {
        .record(record(values))
    }

    public func make(_ values: Value...) -> Value { .record(record(values)) }

    public func record(_ values: [Value]) -> LoomRecord {
        if identity, values.count == shape.count { return LoomRecord(shape: shape, values: values) }
        return LoomRecord(shape: shape, values: LoomRecordLiteral.permuted(values, 0, source))
    }
}

public final class LoomRecordLiteral: Hashable {
    public let keys: [String]
    public let shape: LoomShape
    let source: [Int]
    let isPlain: Bool

    public init(_ keys: [String]) {
        self.keys = keys
        let shape = LoomShape.of(keys)
        self.shape = shape
        if keys == shape.keys {
            self.source = Array(keys.indices)
            self.isPlain = true
            return
        }
        var source = [Int](repeating: -1, count: shape.count)
        for (i, k) in keys.enumerated() {
            if let index = shape.index(of: k) { source[index] = i }
        }
        self.source = source
        self.isPlain = false
    }

    static func permuted(_ values: [Value], _ base: Int, _ source: [Int]) -> [Value] {
        var out: [Value] = []
        out.reserveCapacity(source.count)
        let end = values.count
        for j in source {
            let i = base + j
            out.append(i < end ? values[i] : .null)
        }
        return out
    }

    @inline(__always)
    func make(_ values: ValueBuffer, from base: Int) -> LoomRecord {
        let end = Swift.min(values.count, base + shape.count)
        if isPlain { return LoomRecord(shape: shape, values: base < end ? Array(values[base..<end]) : []) }
        var out: [Value] = []
        out.reserveCapacity(source.count)
        for j in source {
            out.append(values.at(base + j) ?? .null)
        }
        return LoomRecord(shape: shape, values: out)
    }

    @inline(__always)
    func make(_ values: [Value], from base: Int) -> LoomRecord {
        if isPlain, base == 0, values.count == shape.count { return LoomRecord(shape: shape, values: values) }
        if isPlain { return LoomRecord(shape: shape, values: Array(values[base..<Swift.min(values.count, base + shape.count)])) }
        return LoomRecord(shape: shape, values: LoomRecordLiteral.permuted(values, base, source))
    }

    public static func == (a: LoomRecordLiteral, b: LoomRecordLiteral) -> Bool { a.keys == b.keys }
    public func hash(into h: inout Hasher) { h.combine(keys) }
}

public class LoomFieldSite: Hashable {
    public let name: String

    fileprivate init(_ name: String) {
        self.name = name
    }

    public static func make(_ name: String) -> LoomFieldSite {
        if #available(macOS 15, *) { return CachedFieldSite(name) }
        return LoomFieldSite(name)
    }

    fileprivate var cache: UInt64 {
        get { 0 }
        set {}
    }

    @inline(__always)
    public func read(_ r: LoomRecord) -> Value {
        let c = cache
        if UInt32(truncatingIfNeeded: c >> 32) == r.shape.id {
            let i = Int(UInt32(truncatingIfNeeded: c))
            return i < r.values.count ? r.values[i] : .null
        }
        return miss(r)
    }

    @inline(__always)
    func read(value: Value) -> Value? {
        let c = cache
        guard let id = value.recordShapeID else { return nil }
        if UInt32(truncatingIfNeeded: c >> 32) == id { return value.recordField(Int(UInt32(truncatingIfNeeded: c))) }
        guard case let .record(r) = value else { return nil }
        return miss(r)
    }

    private func miss(_ r: LoomRecord) -> Value {
        let shape = r.shape
        let index = shape.index(of: name)
        if shape.id != UInt32.max {
            cache = UInt64(shape.id) << 32 | UInt64(index.map(UInt32.init) ?? UInt32.max)
        }
        guard let index else { return .null }
        return r.values[index]
    }

    public static func == (a: LoomFieldSite, b: LoomFieldSite) -> Bool { a.name == b.name }
    public func hash(into h: inout Hasher) { h.combine(name) }
}

@available(macOS 15, *)
private final class CachedFieldSite: LoomFieldSite {
    private let word = Atomic<UInt64>(0)

    override var cache: UInt64 {
        get { word.load(ordering: .relaxed) }
        set { word.store(newValue, ordering: .relaxed) }
    }
}

public struct LoomRecord: Hashable, Sequence {
    public private(set) var shape: LoomShape
    public private(set) var values: [Value]

    public init(shape: LoomShape, values: [Value]) {
        precondition(values.count == shape.count)
        self.shape = shape
        self.values = values
    }

    public init() {
        shape = .empty
        values = []
    }

    public init(_ dictionary: [String: Value]) {
        guard !dictionary.isEmpty else {
            shape = .empty
            values = []
            return
        }
        if let s = LoomShape.recent(count: dictionary.count), s.count == dictionary.count {
            var vals: [Value] = []
            vals.reserveCapacity(s.count)
            for k in s.keys {
                guard let i = dictionary.index(forKey: k), LoomText.identical(dictionary[i].key, k) else { break }
                vals.append(dictionary[i].value)
            }
            if vals.count == s.count {
                shape = s
                values = vals
                return
            }
        }
        let pairs = dictionary.sorted { $0.key < $1.key }
        shape = LoomShape.of(sorted: pairs.map { $0.key })
        values = pairs.map { $0.value }
    }

    public init(pairs: [(String, Value)]) {
        guard !pairs.isEmpty else {
            self.init()
            return
        }
        if pairs.count <= LoomShape.linearLimit {
            let (last, order) = LoomShape.recentPairs(pairs.count)
            if let recent = last, recent.count == pairs.count, !order.isEmpty {
                var index = 0
                while index < order.count, LoomText.identical(pairs[order[index]].0, recent.keys[index]) { index += 1 }
                if index == order.count {
                    func field(_ i: Int) -> Value { pairs[order[i]].1 }
                    let values: [Value]
                    switch order.count {
                    case 5: values = [field(0), field(1), field(2), field(3), field(4)]
                    case 6: values = [field(0), field(1), field(2), field(3), field(4), field(5)]
                    case 7: values = [field(0), field(1), field(2), field(3), field(4), field(5), field(6)]
                    case 8: values = [field(0), field(1), field(2), field(3), field(4), field(5), field(6), field(7)]
                    default: values = order.map { pairs[$0].1 }
                    }
                    self.init(shape: recent, values: values)
                    return
                }
            }
            if let recent = last, recent.count == pairs.count,
               let first = pairs.firstIndex(where: { LoomText.identical($0.0, recent.keys[0]) }) {
                let keys = recent.keys
                func index(_ slot: Int) -> Int? {
                    let key = keys[slot]
                    return pairs.firstIndex(where: { LoomText.identical($0.0, key) })
                }
                switch pairs.count {
                case 1:
                    self.init(shape: recent, values: [pairs[first].1])
                    return
                case 2:
                    if let second = index(1) {
                        self.init(shape: recent, values: [pairs[first].1, pairs[second].1])
                        return
                    }
                case 3:
                    if let second = index(1), let third = index(2) {
                        self.init(shape: recent, values: [pairs[first].1, pairs[second].1, pairs[third].1])
                        return
                    }
                case 4:
                    if let second = index(1), let third = index(2), let fourth = index(3) {
                        self.init(shape: recent, values: [pairs[first].1, pairs[second].1, pairs[third].1, pairs[fourth].1])
                        return
                    }
                default:
                    var indices: [Int] = []
                    indices.reserveCapacity(pairs.count)
                    indices.append(first)
                    for key in keys.dropFirst() {
                        guard let index = pairs.firstIndex(where: { LoomText.identical($0.0, key) }) else { break }
                        indices.append(index)
                    }
                    if indices.count == pairs.count {
                        LoomShape.rememberOrder(indices)
                        self.init(shape: recent, values: indices.map { pairs[$0].1 })
                        return
                    }
                }
            }
            let shape = LoomShape.of(pairs.map { $0.0 })
            let values = shape.keys.map { key in
                pairs.lastIndex(where: { $0.0 == key }).map { pairs[$0].1 } ?? .null
            }
            self.init(shape: shape, values: values)
            return
        }
        self.init(Dictionary(pairs, uniquingKeysWith: { $1 }))
    }

    public var count: Int { values.count }
    public var isEmpty: Bool { values.isEmpty }
    public var keys: [String] { shape.keys }

    public subscript(key: String) -> Value? {
        get { shape.index(of: key).map { values[$0] } }
        set {
            if let i = shape.index(of: key) {
                if let newValue {
                    values[i] = newValue
                } else {
                    shape = shape.removing(at: i)
                    values.remove(at: i)
                }
            } else if let newValue {
                let (s, at) = shape.inserting(key)
                shape = s
                values.insert(newValue, at: at)
            }
        }
    }

    mutating func takeList(at index: Int) -> [Value]? {
        guard index >= 0, index < values.count else { return nil }
        var value = Value.null
        swap(&value, &values[index])
        if case let .list(list) = value { return list }
        values[index] = value
        return nil
    }

    mutating func putValue(_ value: Value, at index: Int) {
        values[index] = value
    }

    public var dictionary: [String: Value] {
        var d: [String: Value] = [:]
        d.reserveCapacity(values.count)
        for (k, v) in zip(shape.keys, values) { d[k] = v }
        return d
    }

    public func merging(_ other: LoomRecord) -> LoomRecord {
        var r = self
        for (k, v) in other { r[k] = v }
        return r
    }

    public func merging(_ other: [String: Value]) -> LoomRecord {
        var r = self
        for (k, v) in other { r[k] = v }
        return r
    }

    public func merging(_ other: [String: Value], uniquingKeysWith combine: (Value, Value) -> Value) -> LoomRecord {
        var r = self
        for (k, v) in other { r[k] = r[k].map { combine($0, v) } ?? v }
        return r
    }

    public struct Iterator: IteratorProtocol {
        let record: LoomRecord
        var i = 0
        public mutating func next() -> (key: String, value: Value)? {
            guard i < record.values.count else { return nil }
            defer { i += 1 }
            return (record.shape.keys[i], record.values[i])
        }
    }

    public func makeIterator() -> Iterator { Iterator(record: self) }

    @inline(__always)
    public func sameStorage(as other: LoomRecord) -> Bool {
        shape === other.shape && LazyEdit.sameListStorage(values, other.values)
    }

    public static func == (a: LoomRecord, b: LoomRecord) -> Bool {
        guard a.shape === b.shape || (a.shape.id != UInt32.max && a.shape.id == b.shape.id) || a.shape.keys == b.shape.keys else { return false }
        return a.values == b.values
    }

    public func hash(into h: inout Hasher) {
        h.combine(shape.keysHash)
        h.combine(values)
    }
}

extension LoomRecord: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, Value)...) {
        self.init(pairs: elements)
    }
}

extension Value {
    @inline(__always)
    var recordShapeID: UInt32? {
        if case let .record(r) = self { return r.shape.id }
        return nil
    }

    @inline(__always)
    func listElement(_ i: Int) -> Value? {
        if case let .list(l) = self { return i < l.count ? l[i] : .null }
        return nil
    }

    @inline(__always)
    func recordField(_ i: Int) -> Value {
        if case let .record(r) = self { return i < r.values.count ? r.values[i] : .null }
        return .null
    }
}
