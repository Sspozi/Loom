#if DEBUG || os(Linux) || os(Windows)
@testable import LoomUI
import XCTest

private final class Screen: GPUIRecordWriter {
    let last: [Int]
    private(set) var shown: [Int] = []
    private(set) var drawn: [Int] = []
    private(set) var kept: [Range<Int>] = []

    init(_ last: [Int]) { self.last = last }

    func keep(_ range: Range<Int>) {
        kept.append(range)
        shown += last[range]
    }

    func draw(_ record: Int) {
        shown.append(record)
        drawn.append(record)
    }
}

private final class Layer: GPUIRecordedLayer {
    private(set) var firstRecord: Int?
    let hasNoRecords: Bool

    init(_ firstRecord: Int?, isEmpty: Bool = false) {
        self.firstRecord = firstRecord
        hasNoRecords = isEmpty
    }

    func forgetRecords() { firstRecord = nil }
}

final class GPUIFrameChangeTests: XCTestCase {
    private func change(_ old: [Int], _ new: [Int]) -> [Int] {
        let change = GPUIListChange(from: old, to: new)
        return [change.head, change.tail]
    }

    private func drawn(_ new: [Int], over last: [Int], repeating spans: [(start: Int, range: Range<Int>)] = [], line: UInt = #line) -> [Int] {
        var repeats = GPUIRepeats()
        for span in spans { repeats.append(span) }
        let screen = Screen(last)
        repeats.write(new, over: last, to: screen)
        XCTAssertEqual(screen.shown, new, line: line)
        return screen.drawn
    }

    func testTheCommonEndsOfTwoListsNeverOverlap() {
        XCTAssertEqual(change([1, 2, 3, 4], [1, 2, 9, 4]), [2, 1])
        XCTAssertEqual(change([2, 3], [1, 2, 3]), [0, 2])
        XCTAssertEqual(change([1, 2, 3], [1, 2, 3]), [3, 0])
        XCTAssertEqual(change([1, 1], [1, 1, 1]), [2, 0])
        XCTAssertEqual(change([1, 2, 1], [1]), [1, 0])
        XCTAssertEqual(change([], [1]), [0, 0])
        let slices = GPUIListChange(from: [7, 1, 2, 3][1...], to: [1, 5, 3, 8, 8][..<3])
        XCTAssertEqual([slices.head, slices.tail], [1, 1])
    }

    func testOnlyChangedRecordsAreSent() {
        XCTAssertEqual(drawn([1, 2, 3], over: [1, 2, 3]), [])
        XCTAssertEqual(drawn([1, 8, 3, 9, 5], over: [1, 2, 3, 4, 5]), [8, 9])
        XCTAssertEqual(drawn([1, 8, 3, 9, 9, 5], over: [1, 2, 3, 4, 5]), [8, 3, 9, 9])
        XCTAssertEqual(drawn([1, 5], over: [1, 2, 3, 4, 5]), [])
        XCTAssertEqual(drawn([4], over: []), [4])
        XCTAssertEqual(drawn([], over: [4]), [])
    }

    func testRepeatedRunsAreKeptAndTheRestIsCompared() {
        let last = [1, 2, 3, 4, 5, 6, 7, 8]
        XCTAssertEqual(drawn([1, 9, 4, 5, 6, 9], over: last, repeating: [(2, 3 ..< 6)]), [9, 9])
        XCTAssertEqual(drawn([7, 8, 1, 2], over: last, repeating: [(0, 6 ..< 8), (2, 0 ..< 2)]), [])
        XCTAssertEqual(drawn([3, 4, 9, 7, 8], over: last, repeating: [(0, 2 ..< 4)]), [9])
        XCTAssertEqual(drawn([1, 2, 1, 2, 1], over: last, repeating: [(0, 0 ..< 2), (2, 0 ..< 2)]), [1])
    }

    func testEqualLengthGapsKeepContiguousMatchesAtTheOldOffsets() {
        let screen = Screen([0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
        var repeats = GPUIRepeats()
        repeats.append((0, 1 ..< 3))
        repeats.append((7, 8 ..< 10))
        let records = [1, 2, 30, 4, 5, 6, 70, 8, 9]
        repeats.write(records, over: screen.last, to: screen)
        XCTAssertEqual(screen.shown, records)
        XCTAssertEqual(screen.drawn, [30, 70])
        XCTAssertEqual(screen.kept, [1 ..< 3, 4 ..< 7, 8 ..< 10])
    }

    func testRecordsThatChangedAfterARepeatAreCompared() {
        let last = [1, 2, 3, 4, 5, 6]
        var repeats = GPUIRepeats()
        repeats.append((0, 0 ..< 2))
        repeats.append((2, 2 ..< 4))
        repeats.append((4, 4 ..< 6))
        repeats.forget(from: 2)
        let screen = Screen(last)
        repeats.write([1, 2, 3, 8, 5, 9], over: last, to: screen)
        XCTAssertEqual(screen.shown, [1, 2, 3, 8, 5, 9])
        XCTAssertEqual(screen.drawn, [8, 9])
        repeats.removeAll(keepingCapacity: true)
        let other = Screen(last)
        repeats.write([9], over: last, to: other)
        XCTAssertEqual(other.shown, [9])
    }

    func testTheScreenIsRebuiltFromAnyMixOfRuns() {
        var seed: UInt64 = 7
        func random(_ count: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % count
        }
        for _ in 0 ..< 2000 {
            let last = (0 ..< random(9)).map { _ in random(4) }
            var new: [Int] = [], spans: [(start: Int, range: Range<Int>)] = [], fresh = 0
            for _ in 0 ..< random(5) {
                if random(2) == 0, !last.isEmpty {
                    let from = random(last.count), to = from + 1 + random(last.count - from)
                    spans.append((new.count, from ..< to))
                    new += last[from ..< to]
                } else {
                    let count = random(4)
                    fresh += count
                    new += (0 ..< count).map { _ in random(4) }
                }
            }
            XCTAssertLessThanOrEqual(drawn(new, over: last, repeating: spans).count, fresh)
        }
    }

    func testNeighbouringRunsAreSentAsOne() {
        var records = GPUIFrameRecords()
        records.begin(after: 0)
        XCTAssertNil(records.keep(3 ..< 3))
        XCTAssertEqual(records.keep(0 ..< 2), .starts(0 ..< 2, of: 0))
        XCTAssertEqual(records.keep(2 ..< 5), .extends(to: 5))
        XCTAssertEqual(records.keep(5 ..< 6), .extends(to: 6))
        XCTAssertEqual(records.keep(8 ..< 9), .starts(8 ..< 9, of: 0))
        records.draw()
        XCTAssertEqual(records.keep(9 ..< 10), .starts(9 ..< 10, of: 0))
    }

    private func frame(_ records: inout GPUIFrameRecords, after last: UInt64, draws: Int = 0, keeps: [Range<Int>] = []) -> Bool {
        records.begin(after: last)
        for _ in 0 ..< draws { records.draw() }
        for range in keeps { _ = records.keep(range) }
        records.end()
        return records.changes
    }

    func testAFrameIsUnchangedWhenItKeepsAllOfTheLastOne() {
        var records = GPUIFrameRecords()
        XCTAssertTrue(frame(&records, after: 0, draws: 3))
        XCTAssertFalse(frame(&records, after: 1, keeps: [0 ..< 1, 1 ..< 3]))
        XCTAssertTrue(frame(&records, after: 2, keeps: [0 ..< 2]))
        XCTAssertTrue(frame(&records, after: 3, keeps: [1 ..< 2, 0 ..< 1]))
        XCTAssertTrue(frame(&records, after: 4, draws: 1, keeps: [0 ..< 1]))
        XCTAssertTrue(frame(&records, after: 5))
        XCTAssertFalse(frame(&records, after: 6))
    }

    func testRunsAreKeptFromTheLastFrameThatWasSent() {
        var records = GPUIFrameRecords()
        XCTAssertTrue(frame(&records, after: 0, draws: 2))
        XCTAssertFalse(frame(&records, after: 1, keeps: [0 ..< 2]))
        XCTAssertFalse(frame(&records, after: 2, keeps: [0 ..< 2]))
        records.begin(after: 3)
        XCTAssertEqual(records.keep(0 ..< 1), .starts(0 ..< 1, of: 1))
        records.changes = true
        records.begin(after: 4)
        XCTAssertEqual(records.keep(0 ..< 1), .starts(0 ..< 1, of: 4))
    }

    func testLayersForgetRecordsThatWereReplaced() {
        let before = Layer(2), first = Layer(3), left = Layer(5, isEmpty: true), second = Layer(5), gone = Layer(nil)
        var layers = [before, first, left, second, gone]
        layers.forget(from: 3)
        XCTAssertTrue(layers.count == 2 && layers[0] === before && layers[1] === left)
        XCTAssertEqual([before.firstRecord, left.firstRecord], [2, 5])
        XCTAssertNil(first.firstRecord)
        XCTAssertNil(second.firstRecord)
        layers.forget(from: 9)
        XCTAssertEqual(layers.count, 2)
    }
}
#endif
