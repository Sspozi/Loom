import Foundation
import LoomCore

public struct LoomRowPinSpec: Equatable {
    public enum Edge: String {
        case top
        case bottom
    }

    public let id: String
    public enum Reach: Equatable {
        case row(Value)
        case before(Value)
        case end
    }

    public let from: Value
    public let reach: Reach
    public let line: CGFloat
    public let edge: Edge
    public let top: CGFloat
    public let bottom: CGFloat
    public let level: Int

    public init?(_ value: Value) {
        guard case let .record(fields) = value, let from = fields["from"], from != .null else { return nil }
        func number(_ name: String) -> CGFloat { fields[name]?.asFiniteDouble.map { CGFloat($0) } ?? 0 }
        self.from = from
        if let until = fields["until"] {
            reach = until == .null ? .end : .before(until)
        } else {
            reach = .row(fields["to"].flatMap { $0 == .null ? nil : $0 } ?? from)
        }
        id = fields["id"]?.asString ?? ""
        line = number("line")
        edge = fields["edge"]?.asString.flatMap(Edge.init) ?? .top
        top = number("top")
        bottom = number("bottom")
        level = fields["level"]?.asInt ?? 0
    }

    public func pin(in rows: LoomPinRows, height: CGFloat, viewport: CGFloat) -> LoomSpanPin? {
        guard let first = rows.index(of: from), let end = end(in: rows, from: first) else { return nil }
        return LoomSpanPin(start: rows.origin + rows.offsets[first] + top,
                           end: rows.origin + end - bottom,
                           height: height,
                           line: edge == .top ? line : viewport - line - height)
    }

    private func end(in rows: LoomPinRows, from first: Int) -> CGFloat? {
        switch reach {
        case .end:
            return rows.bottom(of: rows.offsets.count - 1)
        case let .row(key):
            guard let last = key == from ? first : rows.index(of: key), last >= first else { return nil }
            return rows.bottom(of: last)
        case let .before(key):
            guard let next = rows.index(of: key), next > first else { return nil }
            return rows.offsets[next]
        }
    }
}

public struct LoomPinRows {
    public let offsets: [CGFloat]
    public let heights: [CGFloat]
    public let origin: CGFloat
    private let indices: [Value: Int]

    public init(offsets: [CGFloat], heights: [CGFloat], origin: CGFloat, indices: [Value: Int]) {
        self.offsets = offsets
        self.heights = heights
        self.origin = origin
        self.indices = indices
    }

    public func index(of key: Value) -> Int? {
        indices[key].flatMap { $0 < min(offsets.count, heights.count) ? $0 : nil }
    }

    func bottom(of row: Int) -> CGFloat? {
        offsets.indices.contains(row) && heights.indices.contains(row) ? offsets[row] + heights[row] : nil
    }

    public func rows(from top: CGFloat, to bottom: CGFloat) -> ClosedRange<Int>? {
        guard !offsets.isEmpty, offsets.count == heights.count else { return nil }
        func first(_ passes: (Int) -> Bool) -> Int {
            var lower = 0, upper = offsets.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if passes(middle) { upper = middle } else { lower = middle + 1 }
            }
            return lower
        }
        let start = min(offsets.count - 1, first { origin + offsets[$0] + heights[$0] > top })
        let end = first { origin + offsets[$0] >= bottom } - 1
        return start ... max(start, end)
    }
}

public struct LoomRowPinWindow: Equatable {
    public private(set) var rows: ClosedRange<Int>?
    private var count = 0

    public init() {}

    public mutating func moved(over list: LoomPinRows, at offset: CGFloat, viewport: CGFloat) -> ClosedRange<Int>? {
        let slack = viewport / 4
        guard let near = list.rows(from: offset - slack, to: offset + viewport + slack) else { return nil }
        if count == list.offsets.count, let rows, rows.lowerBound <= near.lowerBound, rows.upperBound >= near.upperBound { return nil }
        guard let wide = list.rows(from: offset - viewport, to: offset + viewport * 2) else { return nil }
        count = list.offsets.count
        rows = wide
        return wide
    }
}

public struct LoomRowPinPlan {
    public struct Item {
        public let spec: LoomRowPinSpec
        public let pin: LoomSpanPin
        public let leading: [LoomSpanPin]
        public let leaders: [Int]
    }

    public let items: [Item?]
    public let viewport: CGFloat

    public init(_ specs: [(spec: LoomRowPinSpec, height: CGFloat)], rows: LoomPinRows, viewport: CGFloat) {
        let pins = specs.map { $0.spec.pin(in: rows, height: $0.height, viewport: viewport) }
        items = specs.indices.map { index in
            guard let pin = pins[index] else { return nil }
            let level = specs[index].spec.level
            let leaders = level == 0 ? [] : specs.indices.filter { specs[$0].spec.level < level && pins[$0] != nil }
            return Item(spec: specs[index].spec, pin: pin, leading: leaders.compactMap { pins[$0] }, leaders: leaders)
        }
        self.viewport = viewport
    }

    struct Placement {
        let top: CGFloat
        let shift: CGFloat
        let leader: Int?
        let heldAway: Bool?
    }

    func placement(_ item: Item, at offset: CGFloat, scale: CGFloat, glide: [CGFloat]) -> Placement {
        let top: CGFloat
        let leader: Int?
        if item.leading.isEmpty {
            top = item.pin.top(at: offset)
            leader = nil
        } else {
            let stacked = item.pin.stacked(at: offset, below: item.leading, viewport: viewport)
            top = stacked.top
            leader = stacked.leader.map { item.leaders[$0] }
        }
        let density = max(1, scale)
        func snap(_ y: CGFloat) -> CGFloat { (y * density).rounded() / density }
        let distance = abs(top - item.pin.start)
        let shift = distance < 0.01 ? snap(top) + snap(-offset) : snap(top - offset)
        let held = isHeld(item, top: top, at: offset) || glide.contains { isHeld(item, at: offset + $0) }
        return Placement(top: top, shift: shift, leader: leader, heldAway: held ? distance >= item.pin.height / 2 : nil)
    }

    public func top(_ item: Item, at offset: CGFloat) -> CGFloat {
        item.leading.isEmpty ? item.pin.top(at: offset) : item.pin.top(at: offset, below: item.leading, viewport: viewport)
    }

    public func leader(of item: Item, at offset: CGFloat) -> Int? {
        guard !item.leading.isEmpty else { return nil }
        return item.pin.stacked(at: offset, below: item.leading, viewport: viewport).leader.map { item.leaders[$0] }
    }

    public func isAway(_ item: Item, at offset: CGFloat) -> Bool {
        abs(top(item, at: offset) - item.pin.start) >= item.pin.height / 2
    }

    public func isHeld(_ item: Item, at offset: CGFloat) -> Bool {
        isHeld(item, top: top(item, at: offset), at: offset)
    }

    private func isHeld(_ item: Item, top: CGFloat, at offset: CGFloat) -> Bool {
        abs(top - item.pin.start) > LoomSpanPin.tolerance && top + item.pin.height > offset
    }

    public func glide(_ item: Item, times: [TimeInterval], offsets: [CGFloat], from offset: CGFloat) -> (times: [TimeInterval], values: [CGFloat]) {
        let kinks = item.leading.isEmpty ? item.pin.kinks : item.pin.kinks(below: item.leading)
        return LoomGlideFollow.keyframes(times: times, offsets: offsets, origin: offset, kinks: kinks, base: top(item, at: offset) - offset) { track in
            top(item, at: track) - track
        }
    }
}

extension LoomSpanPin {
    func release(from start: LoomSpanPin, previousTop: CGFloat?, to endTop: CGFloat) -> (progress: [CGFloat], values: [CGFloat])? {
        let from = previousTop ?? start.top(at: 0)
        if abs(endTop - top(at: 0)) > 0.01 || abs(from - start.top(at: 0)) > 0.01 {
            let distance = from - endTop
            return abs(distance) > 0.25 ? ([0, 1], [distance, 0]) : nil
        }
        let motion = Self.move(from: start, to: self)
        return motion.values.contains { abs($0) > 0.25 } ? motion : nil
    }

    public func placed(at offset: CGFloat) -> LoomSpanPin {
        LoomSpanPin(start: start - offset, end: end - offset, height: height, line: line)
    }

    public static func move(from old: LoomSpanPin, to new: LoomSpanPin) -> (progress: [CGFloat], values: [CGFloat]) {
        func blend(_ from: CGFloat, _ to: CGFloat, _ progress: CGFloat) -> CGFloat { from + (to - from) * progress }
        func top(_ progress: CGFloat) -> CGFloat {
            min(blend(old.end - old.height, new.end - new.height, progress), max(blend(old.start, new.start, progress), blend(old.line, new.line, progress)))
        }
        func crossing(_ from: CGFloat, _ to: CGFloat) -> CGFloat? {
            guard abs(from - to) > 0.0001 else { return nil }
            let progress = from / (from - to)
            return progress > 0 && progress < 1 ? progress : nil
        }
        let turns = [
            crossing(old.start - old.line, new.start - new.line),
            crossing(old.end - old.height - old.line, new.end - new.height - new.line),
            crossing(old.start - old.end + old.height, new.start - new.end + new.height),
        ].compactMap { $0 }.sorted()
        let progress = [0] + turns + [1]
        let rest = top(1)
        return (progress, progress.map { top($0) - rest })
    }
}
