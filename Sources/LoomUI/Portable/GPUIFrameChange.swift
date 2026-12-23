#if DEBUG || LOOM_BENCH || LOOM_PORTABLE
struct GPUIListChange: Equatable {
    let head: Int
    let tail: Int

    init<Old: RandomAccessCollection, New: RandomAccessCollection>(from old: Old, to new: New)
        where Old.Element: Equatable, Old.Element == New.Element, Old.Index == Int, New.Index == Int {
        let shared = min(old.count, new.count)
        var head = 0
        while head < shared, new[new.startIndex + head] == old[old.startIndex + head] { head += 1 }
        var tail = 0
        while tail < shared - head, new[new.endIndex - 1 - tail] == old[old.endIndex - 1 - tail] { tail += 1 }
        self.head = head
        self.tail = tail
    }
}

protocol GPUIRecordWriter {
    associatedtype Record: Equatable
    func keep(_ range: Range<Int>)
    func draw(_ record: Record)
}

struct GPUIRepeats {
    private var spans: [(start: Int, range: Range<Int>)] = []

    mutating func append(_ span: (start: Int, range: Range<Int>)) { spans.append(span) }

    mutating func removeAll(keepingCapacity: Bool) { spans.removeAll(keepingCapacity: keepingCapacity) }

    mutating func forget(from first: Int) {
        while let last = spans.last, last.start >= first { spans.removeLast() }
    }

    func write<Writer: GPUIRecordWriter>(_ records: [Writer.Record], over last: [Writer.Record], to writer: Writer) {
        var next = 0, known = 0
        for span in spans {
            if next < span.start {
                Self.write(records[next ..< span.start], over: last[known ..< max(known, span.range.lowerBound)], to: writer)
            }
            writer.keep(span.range)
            next = span.start + span.range.count
            known = span.range.upperBound
        }
        if next < records.count { Self.write(records[next...], over: last[known...], to: writer) }
    }

    private static func write<Writer: GPUIRecordWriter>(_ records: ArraySlice<Writer.Record>, over last: ArraySlice<Writer.Record>, to writer: Writer) {
        if records.count == last.count {
            var start = last.startIndex
            for index in records.indices {
                let known = last.startIndex + (index - records.startIndex)
                if records[index] != last[known] {
                    if start < known { writer.keep(start ..< known) }
                    writer.draw(records[index])
                    start = known + 1
                }
            }
            if start < last.endIndex { writer.keep(start ..< last.endIndex) }
            return
        }
        let change = GPUIListChange(from: last, to: records)
        writer.keep(last.startIndex ..< last.startIndex + change.head)
        for index in records.startIndex + change.head ..< records.endIndex - change.tail {
            writer.draw(records[index])
        }
        writer.keep(last.endIndex - change.tail ..< last.endIndex)
    }
}

struct GPUIFrameRecords {
    enum Keep: Equatable {
        case starts(Range<Int>, of: UInt64)
        case extends(to: Int)
    }

    var changes = false
    private var base: UInt64 = 0
    private var count = 0
    private var lastCount = 0
    private var kept: Range<Int>?

    mutating func begin(after last: UInt64) {
        if changes { base = last }
        lastCount = count
        count = 0
        kept = nil
        changes = false
    }

    mutating func keep(_ range: Range<Int>) -> Keep? {
        guard !range.isEmpty else { return nil }
        count += range.count
        guard let last = kept, last.upperBound == range.lowerBound else {
            kept = range
            return .starts(range, of: base)
        }
        kept = last.lowerBound ..< range.upperBound
        return .extends(to: last.count + range.count)
    }

    mutating func draw() {
        count += 1
        kept = nil
        changes = true
    }

    mutating func end() {
        if (kept?.count ?? 0) != count || count != lastCount { changes = true }
    }
}

protocol GPUIRecordedLayer: AnyObject {
    var firstRecord: Int? { get }
    var hasNoRecords: Bool { get }
    func forgetRecords()
}

extension Array where Element: GPUIRecordedLayer {
    mutating func forget(from first: Int) {
        var end = count
        while end > 0, (self[end - 1].firstRecord ?? first) >= first { end -= 1 }
        for index in end ..< count {
            let layer = self[index]
            if layer.hasNoRecords {
                self[end] = layer
                end += 1
            } else {
                layer.forgetRecords()
            }
        }
        removeLast(count - end)
    }
}
#endif
