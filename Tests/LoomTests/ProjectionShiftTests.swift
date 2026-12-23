import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ProjectionShiftTests: XCTestCase {
    func testAllVisibleFilterKeepsUpdatedRowsWhenAWriteHidesOne() throws {
        func evaluate(_ item: Value) -> (Value, Int)? { (.bool(item.isTruthy), 1) }
        let initial: [Value] = [1, 2, 3, 4]
        var projection = try XCTUnwrap(ListProjection(operation: .filter, source: initial, overhead: 0, evaluate: evaluate))
        var rows = initial
        var source = initial
        for writes in [[(0, 5), (1, 6)], [(1, 7), (0, 0), (0, 8), (0, 9), (3, 0)], [(3, 10)], [(2, 11)]] {
            let ops = writes.map { index, value in
                source[index] = .int(value)
                return ResolvedListOp.update(at: index, item: source[index], changedFields: nil)
            }
            let batch = PendingListOpBatch(oldCount: source.count, ops: ops, structural: false, rekeyedLists: [])
            var seen = [Value]()
            rows = try XCTUnwrap(projection.apply(batch, to: rows, source: source) { item in
                seen.append(item)
                return evaluate(item)
            })
            XCTAssertEqual(seen, writes.map { .int($0.1) })
            XCTAssertEqual(rows, source.filter { $0.isTruthy })
            XCTAssertEqual(projection.items(in: source), rows)
        }
    }

    func testSortedUpdatesMatchStableSortForEverySmallRankChange() throws {
        func evaluate(_ item: Value) -> (Value, Int)? { (.int(item.asInt! / 10), 1) }
        let initial: [Value] = [30, 11, 52, 33, 14, 75]
        for index in initial.indices {
            for rank in 0...8 {
                var projection = try XCTUnwrap(ListProjection(operation: .sortBy, source: initial, overhead: 0, evaluate: evaluate))
                var source = initial
                var rows = projection.items(in: source)
                for value in [Value.int(rank * 10 + index), initial[index]] {
                    source[index] = value
                    let op = ResolvedListOp.update(at: index, item: value, changedFields: nil)
                    let batch = PendingListOpBatch(oldCount: source.count, ops: [op], structural: false, rekeyedLists: [])
                    rows = try XCTUnwrap(projection.apply(batch, to: rows, source: source, evaluate: evaluate))
                    let expected = source.sorted { $0.asInt! / 10 < $1.asInt! / 10 }
                    XCTAssertEqual(rows, expected)
                    XCTAssertEqual(projection.items(in: source), expected)
                }
            }
        }
    }

    func testSortedUpdatesMixShortMovesWithDistantMovesAndRepeatedWrites() throws {
        let count = 768
        func rank(_ item: Value) -> Int { item.asInt! / count }
        func evaluate(_ item: Value) -> (Value, Int)? { (.int(rank(item)), 1) }
        var source = (0..<count).map { Value.int((count - $0) * count + $0) }
        var projection = try XCTUnwrap(ListProjection(operation: .sortBy, source: source, overhead: 0, evaluate: evaluate))
        var rows = projection.items(in: source)
        for writes in [[(731, 0), (765, 19), (760, 19), (731, 23)],
                       [(384, 400), (365, 390), (384, 390), (0, 0)],
                       [(0, 800), (1, 800), (2, 800), (767, 799)],
                       [(731, 0), (767, 1), (765, 3), (760, 8)]] {
            let ops = writes.map { index, newRank in
                source[index] = .int(newRank * count + index)
                return ResolvedListOp.update(at: index, item: source[index], changedFields: nil)
            }
            let batch = PendingListOpBatch(oldCount: count, ops: ops, structural: false, rekeyedLists: [])
            rows = try XCTUnwrap(projection.apply(batch, to: rows, source: source, evaluate: evaluate))
            let expected = source.sorted { rank($0) < rank($1) }
            XCTAssertEqual(rows, expected)
            XCTAssertEqual(projection.items(in: source), expected)
        }
    }

    func testSortedRankChangesAcrossBothNeighboursAndTies() throws {
        func evaluate(_ item: Value) -> (Value, Int)? { (.int(item.asInt! / 10), 1) }
        var source: [Value] = [400, 201, 602, 803]
        var projection = try XCTUnwrap(ListProjection(operation: .sortBy, source: source, overhead: 0, evaluate: evaluate))
        var rows = projection.items(in: source)
        for (index, value) in [(0, 500), (1, 301), (3, 903), (0, 600), (0, 300), (3, 603), (1, 701), (2, 302)] {
            source[index] = .int(value)
            let op = ResolvedListOp.update(at: index, item: source[index], changedFields: nil)
            let batch = PendingListOpBatch(oldCount: source.count, ops: [op], structural: false, rekeyedLists: [])
            rows = try XCTUnwrap(projection.apply(batch, to: rows, source: source, evaluate: evaluate))
            let expected = source.sorted { $0.asInt! / 10 < $1.asInt! / 10 }
            XCTAssertEqual(rows, expected)
            XCTAssertEqual(projection.items(in: source), expected)
        }
    }

    func testHiddenEditsShiftOnlyFollowingVisiblePositions() throws {
        func evaluate(_ item: Value) -> (Value, Int)? { (.bool(item.isTruthy), 1) }
        let source: [Value] = [1, 0, 2, 0, 3, 0]
        let visible: [Value] = [1, 2, 3]
        for start in 0...source.count {
            for count in [1, 3] {
                var projection = try XCTUnwrap(ListProjection(operation: .filter, source: source, overhead: 0, evaluate: evaluate))
                var expanded = source
                expanded.insert(contentsOf: repeatElement(.int(0), count: count), at: start)
                let inserts = (0..<count).map { ResolvedListOp.insert(at: start + $0, item: .int(0)) }
                let add = PendingListOpBatch(oldCount: source.count, ops: inserts, structural: true, rekeyedLists: [])
                XCTAssertEqual(projection.apply(add, to: visible, source: expanded, evaluate: evaluate), visible)
                XCTAssertEqual(projection.items(in: expanded), visible)
                let removals = Array(repeating: ResolvedListOp.remove(at: start), count: count)
                let remove = PendingListOpBatch(oldCount: expanded.count, ops: removals, structural: true, rekeyedLists: [])
                XCTAssertEqual(projection.apply(remove, to: visible, source: source, evaluate: evaluate), visible)
                XCTAssertEqual(projection.items(in: source), visible)
            }
        }
    }

    func testReversedFilterPageKeepsHiddenRowCostsInSourceOrder() throws {
        func evaluate(_ item: Value) -> (Value, Int)? {
            guard case let .int(cost) = item else { return nil }
            return (.bool(cost.isMultiple(of: 2)), cost)
        }
        let source: [Value] = [.int(2), .int(4)]
        var projection = try XCTUnwrap(ListProjection(operation: .filter, source: source, overhead: VM.stepLimit - 18, evaluate: evaluate))
        let inserts = [7, 2, 3].map { ResolvedListOp.insert(at: 1, item: .int($0)) }
        let page = PendingListOpBatch(oldCount: 2, ops: inserts, structural: true, rekeyedLists: [])
        var evaluated = [Value]()
        let result = try XCTUnwrap(projection.apply(page, to: source, source: [2, 3, 2, 7, 4]) { item in
            evaluated.append(item)
            return evaluate(item)
        })
        XCTAssertEqual(evaluated, [.int(7), .int(2), .int(3)])
        XCTAssertEqual(result, [.int(2), .int(2), .int(4)])
        let removal = PendingListOpBatch(oldCount: 5, ops: [.remove(at: 1), .remove(at: 1)], structural: true, rekeyedLists: [])
        XCTAssertEqual(projection.apply(removal, to: result, source: [2, 7, 4], evaluate: evaluate), source)
        let overBudget = PendingListOpBatch(oldCount: 3, ops: [.insert(at: 0, item: .int(2)), .insert(at: 1, item: .int(4))],
                                            structural: true, rekeyedLists: [])
        XCTAssertNil(projection.apply(overBudget, to: source, source: [2, 4, 2, 7, 4], evaluate: evaluate))
    }

    func testSortedPageFitsBetweenTiedRows() throws {
        let source = (0..<40).map(Value.int)
        let page = (40..<72).map(Value.int)
        func evaluate(_ item: Value) -> (Value, Int)? { (.int(1), 1) }
        for start in [0, 17, source.count] {
            var projection = try XCTUnwrap(ListProjection(operation: .sortBy, source: source, overhead: 0, evaluate: evaluate))
            var expanded = source
            expanded.insert(contentsOf: page, at: start)
            let ops = page.reversed().map { ResolvedListOp.insert(at: start, item: $0) }
            let batch = PendingListOpBatch(oldCount: source.count, ops: ops, structural: true, rekeyedLists: [])
            XCTAssertEqual(projection.apply(batch, to: source, source: expanded, evaluate: evaluate), expanded)
            XCTAssertEqual(projection.items(in: expanded), expanded)
        }
    }

    func testSortedPagesPreserveTieOrderAndChargeInInputOrder() throws {
        let source = (0..<180).map(Value.int)
        let page = (180..<221).map(Value.int)
        func rank(_ item: Value) -> Int { item.asInt! % 9 }
        func evaluate(_ item: Value) -> (Value, Int)? {
            (.int(rank(item)), rank(item) + 1)
        }
        func ordered(_ rows: [Value]) -> [Value] {
            rows.sorted { rank($0) < rank($1) }
        }
        let allowance = (source + page).reduce(0) { $0 + rank($1) + 1 }
        for start in [0, 57, source.count] {
            for reverse in [false, true] {
                var projection = try XCTUnwrap(ListProjection(operation: .sortBy, source: source, overhead: VM.stepLimit - allowance, evaluate: evaluate))
                let inputs = reverse ? Array(page.reversed()) : page
                let inserts = inputs.enumerated().map { index, value in
                    ResolvedListOp.insert(at: reverse ? start : start + index, item: value)
                }
                let batch = PendingListOpBatch(oldCount: source.count, ops: inserts, structural: true, rekeyedLists: [])
                var seen: [Value] = []
                var expanded = source
                expanded.insert(contentsOf: page, at: start)
                let rows = try XCTUnwrap(projection.apply(batch, to: ordered(source), source: expanded) { item in
                    seen.append(item)
                    return evaluate(item)
                })
                XCTAssertEqual(seen, inputs)
                XCTAssertEqual(rows, ordered(expanded))
                let removals = page.indices.map { i in
                    ResolvedListOp.remove(at: reverse ? start + page.count - 1 - i : start)
                }
                let remove = PendingListOpBatch(oldCount: expanded.count, ops: removals, structural: true, rekeyedLists: [])
                XCTAssertEqual(projection.apply(remove, to: rows, source: source, evaluate: evaluate), ordered(source))
                XCTAssertEqual(projection.apply(batch, to: ordered(source), source: expanded, evaluate: evaluate), rows)
                let over = PendingListOpBatch(oldCount: expanded.count, ops: inserts, structural: true, rekeyedLists: [])
                XCTAssertNil(projection.apply(over, to: rows, source: expanded + page, evaluate: evaluate))
            }
        }
    }

    func testMovesAcrossVisibleAndHiddenRowsPreserveProjectedPositionsAndTieOrder() throws {
        for operation in [EachOp.filter, .sortBy] {
            func evaluate(_ item: Value) -> (Value, Int)? {
                let rank = item.asInt! % 3
                return (operation == .filter ? .bool(rank != 0) : .int(rank), rank + 1)
            }
            var source = (0..<13).map(Value.int)
            var projection = try XCTUnwrap(ListProjection(operation: operation, source: source, overhead: 2, evaluate: evaluate))
            var rows = projection.items(in: source)
            for from in source.indices {
                for to in source.indices {
                    let item = source.remove(at: from)
                    source.insert(item, at: to)
                    let move = ResolvedListOp.move(from: from, to: to, key: item)
                    let batch = PendingListOpBatch(oldCount: source.count, ops: [move], structural: true, rekeyedLists: [])
                    rows = try XCTUnwrap(projection.apply(batch, to: rows, source: source) { _ in
                        XCTFail("Moving a row should reuse its key")
                        return nil
                    })
                    let expected = operation == .filter
                        ? source.filter { $0.asInt! % 3 != 0 }
                        : source.sorted { $0.asInt! % 3 < $1.asInt! % 3 }
                    XCTAssertEqual(rows, expected)
                    XCTAssertEqual(projection.items(in: source), expected)
                }
            }
        }
    }

    func testSortedUpdatesPreserveTiesAndLastWritesAcrossFlushes() throws {
        let doc = try LoomCompiler.compile("""
        state rows = []
        ScrollView { List { for row in sortBy(rows, r => r.rank) key row.id { Text(row.id) } } }
        """)
        let large = 1 << 53
        let cases: [[Value]] = [
            [.int(large + 1), .double(Double(large)), .int(large), .int(.max), .double(-0.5)],
            ["é", "b", "e\u{301}", "a", "z"]
        ]
        for ranks in cases {
            var keys = (0..<180).map { ranks[$0 % ranks.count] }
            var records = keys.indices.map { Value.record(["id": .int($0), "rank": keys[$0]]) }
            let runtime = LoomRuntime(document: doc, initialState: ["rows": .list(records)], trust: .app)
            _ = runtime.flush()
            let list = try XCTUnwrap(runtime.lazyForEaches.first)
            for count in [1, 96, 96, 1] {
                for pass in 1...2 {
                    let edits: [LoomListOp] = (0..<count).map { i in
                        let index = i * 7 % records.count
                        keys[index] = ranks[(index + pass + count) % ranks.count]
                        records[index] = .record(["id": .int(index), "rank": keys[index], "revision": .int(pass)])
                        return .update(key: .int(index), record: records[index], at: index)
                    }
                    XCTAssertTrue(runtime.applyListOps("rows", edits))
                }
                _ = runtime.flush()
                let expected = keys.indices.sorted { (VM.compare(keys[$0], keys[$1]) ?? 0) < 0 }.map { records[$0] }
                let actual = runtime.rowTextSources(list, range: 0..<list.rowCount)?.rows.map { $0[$0.count - 2] }
                XCTAssertEqual(actual, expected)
            }
        }
    }

    func testSortedUpdatesChargeEachWriteAndRejectIntermediateInvalidKeys() throws {
        func evaluate(_ item: Value) -> (Value, Int)? { (item, item == .int(-1) ? 2 : 1) }
        let source = (0..<128).map(Value.int)
        let initial = try XCTUnwrap(ListProjection(operation: .sortBy, source: source, overhead: VM.stepLimit - source.count, evaluate: evaluate))
        for transient in [Value.int(-1), .string("other"), .double(.infinity)] {
            var projection = initial
            var next = source
            var writes = [ResolvedListOp]()
            func update(_ i: Int, _ value: Value) {
                next[i] = value
                writes.append(.update(at: i, item: value, changedFields: nil))
            }
            for index in 0..<72 { update(index, .int(100 + index)) }
            update(8, transient)
            update(8, .int(0))
            let batch = PendingListOpBatch(oldCount: source.count, ops: writes, structural: false, rekeyedLists: [])
            var evaluated = [Value]()
            let result = projection.apply(batch, to: source, source: next) {
                evaluated.append($0)
                return evaluate($0)
            }
            if transient == .int(-1) {
                XCTAssertEqual(result, next.sorted { $0.asInt! < $1.asInt! })
                XCTAssertEqual(evaluated, (100..<172).map(Value.int) + [transient, .int(0)])
                update(8, .int(-1))
                let over = PendingListOpBatch(oldCount: source.count, ops: writes, structural: false, rekeyedLists: [])
                var overBudget = initial
                XCTAssertNil(overBudget.apply(over, to: source, source: next, evaluate: evaluate))
            } else {
                XCTAssertNil(result)
            }
        }
    }

    func testMixedHostEditsKeepProjectedKeysInTheirExpectedOrder() throws {
        let source = ["filter(rows, r => r.visible)", "sortBy(rows, r => r.rank)"]
        for (index, expression) in source.enumerated() {
            let document = try LoomCompiler.compile("""
                state rows = []
                ScrollView { List { for row in \(expression) key row.id { Text(row.id) } } }
                """)
            func row(_ id: Int) -> Value {
                .record(["id": .int(id), "visible": .bool(id % 3 != 0), "rank": .int(id % 11)])
            }
            var records = (0..<800).map(row)
            let runtime = LoomRuntime(document: document, initialState: ["rows": .list(records)], trust: .app)
            _ = runtime.flush()
            var loop: Element?
            runtime.root.forEachDescendant { if $0.kind == .forEach { loop = $0 } }
            let list = try XCTUnwrap(loop)
            func verify() {
                let expected = index == 0 ? records.filter { item in
                    guard case let .record(record) = item else { return false }
                    return record["visible"]?.isTruthy == true
                } : records.sorted { lhs, rhs in
                    guard case let .record(left) = lhs, case let .record(right) = rhs else { return false }
                    return (left["rank"]?.asInt ?? 0) < (right["rank"]?.asInt ?? 0)
                }
                let projected = runtime.rowTextSources(list, range: 0..<list.rowCount)?.rows.map { $0[$0.count - 2] }
                XCTAssertEqual(projected, expected)
            }
            XCTAssertTrue(runtime.applyListOps("rows", [.insert(at: 800, record: row(801))]))
            records.append(row(801))
            _ = runtime.flush()
            verify()
            for reversed in [false, true] {
                let page = (900..<921).map(row)
                let inserts = page.indices.map { i in
                    LoomListOp.insert(at: reversed ? 20 : 20 + i, record: page[reversed ? page.count - 1 - i : i])
                }
                XCTAssertTrue(runtime.applyListOps("rows", inserts))
                records.insert(contentsOf: page, at: 20)
                _ = runtime.flush()
                verify()
                let removals = page.indices.map { i -> LoomListOp in
                    let offset = reversed ? page.count - 1 - i : i
                    return .remove(key: .int(900 + offset), at: reversed ? 20 + offset : 20)
                }
                XCTAssertTrue(runtime.applyListOps("rows", removals))
                records.removeSubrange(20..<(20 + page.count))
                _ = runtime.flush()
                verify()
            }
            let mixed: [LoomListOp] = [
                .remove(key: .int(801), at: 800), .insert(at: 786, record: row(802)),
                .move(key: .int(0), to: 600, from: 0), .move(key: .int(799), to: 2),
            ]
            XCTAssertTrue(runtime.applyListOps("rows", mixed))
            records.removeLast()
            records.insert(row(802), at: 786)
            records.insert(records.removeFirst(), at: 600)
            records.insert(records.removeLast(), at: 2)
            _ = runtime.flush()
            verify()
        }
    }
}
