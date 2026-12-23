import XCTest
@testable import LoomCompiler
@testable import LoomCore

// `sortBy(list, key)` in kernels: the key lambda runs as a map loop and `sortList` orders the loaded list with the VM's own
// `sortedItems`, so the kernel must give exactly the stack VM's result (order, stability, mixed keys) or deopt.
final class KernelSortTests: XCTestCase {
    static let source = """
    state ents = map(range(24), i => ["x": i % 4 * 2.5, "y": i, "vx": i % 3 - 1, "name": ["b", "a", "B", "é", "e\\u{301}", ""][i % 6] + str(i % 5), "p": [i % 2, i]])
    state rocks = map(range(5), i => ["x": i * 3, "y": i % 2])
    state mixed = [1, 2.5, "s", nil, true, [1, 2], ["k": 1], -0.0, 0, "S", false, 2, nil, 1.0]
    state tags = ["a": 1, "b": 2]
    state out = 0
    on s1(a, b) { out = [sortBy(ents, e => e.x), sortBy(ents, e => -e.y), sortBy(ents, e => e.name), sortBy(ents, e => e.vx)] }
    on s2(a, b) { out = [sortBy(mixed, m => m), sortBy(mixed, m => -m), sortBy(ents, e => e.p), sortBy(ents, e => e.missing)] }
    on s3(a, b) { out = [sortBy(ents, e => e.x > a ? e.y : -e.y), sortBy(ents, e => e.x * a + b), sortBy(ents, e => e.vx == 0 ? a : b)] }
    on s4(a, b) { out = [slice(sortBy(filter(ents, e => e.y > a), e => -e.y), 0, 5), map(range(3), i => sortBy(rocks, r => r.y * i - r.x))] }
    on s5(a, b) { out = [sortBy(a, x => x), sortBy(b, x => -x), count(sortBy(ents, e => e.y % 3))] }
    on s6(a, b) { out = sortBy(tags, t => t.value) }
    on s7(a, b) { out = sortBy(range(6), i => -i) }
    on s8(a, b) { out = [sortBy(map(ents, e => [e.y, e.name]), p => p[1]), sortBy(ents, e => [e.vx, e.x])] }
    VStack { Text("sort") }
    """

    static let arguments: [[Value]] = [
        [.int(2), .int(3)],
        [.double(0.5), .double(-1.25)],
        [.int(Int.max), .int(2)],
        [.null, .bool(true)],
        [.string("4"), .int(0)],
        [.double(.nan), .int(1)],
        [.list([.int(3), .int(1), .int(2), .int(1)]), .list([.double(2), .int(2), .null, .int(-1)])],
        [.list([.string("b"), .string("a"), .null]), .record(["k": .int(1)])],
        [.int(-3), .double(7.5)],
    ]

    private func same(_ a: Value, _ b: Value) -> Bool {
        switch (a, b) {
        case let (.double(x), .double(y)): return x.bitPattern == y.bitPattern || (x.isNaN && y.isNaN)
        case let (.list(x), .list(y)): return x.count == y.count && zip(x, y).allSatisfy { same($0, $1) }
        case let (.record(x), .record(y)): return x.keys == y.keys && zip(x.values, y.values).allSatisfy { same($0, $1) }
        default: return a == b
        }
    }

    private func sorts(_ e: Expr) -> Bool {
        e.code.contains { if case .each(.sortBy, _, _) = $0 { return true } else { return false } }
    }

    private func compare(speculate: Bool) throws {
        let doc = try LoomCompiler.compile(KernelSortTests.source)
        let rt = LoomRuntime(document: doc, trust: .app)
        _ = rt.flush()
        var built = 0, ran = 0, rejected = 0
        for i in doc.exprs.indices where doc.exprs[i].compiles && sorts(doc.exprs[i]) {
            guard let k = Kernel.build(i, doc.exprs, speculate: speculate) else {
                rejected += 1
                continue
            }
            XCTAssertTrue(k.code.contains { $0.op == .sortList || $0.op == .sortSlotFieldV }, "expr \(i)")
            built += 1
            for args in KernelSortTests.arguments {
                let expected = VM.eval(doc.exprs[i], slots: rt.slots, locals: args, env: nil, program: doc.exprs)
                var steps = 0
                guard let got = k.run(rt.slots, ValueBuffer(args), nil, doc.exprs, &steps) else { continue }
                ran += 1
                XCTAssertTrue(same(got, expected), "expr \(i) args \(args): kernel \(got.text) vm \(expected.text)")
            }
        }
        // s7 sorts a range, which kernels leave to the other tiers; every other handler compiles.
        XCTAssertGreaterThanOrEqual(built, 7)
        XCTAssertEqual(rejected, 1)
        XCTAssertGreaterThan(ran, built * 4)
    }

    func testKernelSortByMatchesTheVM() throws {
        try compare(speculate: true)
    }

    func testPlainKernelSortByMatchesTheVM() throws {
        try compare(speculate: false)
    }

    func testARecordSourceDeoptsInsteadOfSorting() throws {
        let doc = try LoomCompiler.compile(KernelSortTests.source)
        let rt = LoomRuntime(document: doc, trust: .app)
        _ = rt.flush()
        let i = try XCTUnwrap(doc.exprs.indices.first { i in
            sorts(doc.exprs[i]) && doc.exprs[i].code.contains { if case let .slot(s) = $0 { return Int(s) == doc.slot(named: "tags") } else { return false } }
        })
        let k = try XCTUnwrap(Kernel.build(i, doc.exprs, speculate: true))
        var steps = 0
        XCTAssertNil(k.run(rt.slots, ValueBuffer([.int(0), .int(0)]), nil, doc.exprs, &steps))
        XCTAssertNotEqual(VM.eval(doc.exprs[i], slots: rt.slots, locals: [.int(0), .int(0)], env: nil, program: doc.exprs), .null)
    }

    // Random lists of mixed values sorted by themselves, by a field and by a constant: the order, including the order of
    // equal keys, must be the VM's.
    func testRandomListsSortLikeTheVM() throws {
        let doc = try LoomCompiler.compile("""
        state rows = []
        state out = 0
        on byValue() { out = sortBy(rows, r => r) }
        on byField() { out = sortBy(rows, r => r.k) }
        on byNothing() { out = sortBy(rows, r => 0) }
        on byNegated() { out = sortBy(rows, r => -r.k) }
        VStack { Text("sort") }
        """)
        let indices = doc.exprs.indices.filter { sorts(doc.exprs[$0]) }
        XCTAssertEqual(indices.count, 4)
        let kernels = try indices.map { try XCTUnwrap(Kernel.build($0, doc.exprs, speculate: true)) }
        let rowsSlot = try XCTUnwrap(doc.slot(named: "rows"))
        var slots = [Value](repeating: .null, count: doc.state.count)
        var rng = SplitMix(seed: 0x5EED)
        let atoms: [Value] = [.null, .bool(false), .bool(true), .int(0), .int(-1), .int(3), .int(Int.max), .int(Int.min), .double(-0.0), .double(0.0),
                              .double(2.5), .double(.nan), .double(.infinity), .double(-.infinity), .string(""), .string("a"), .string("A"),
                              .string("é"), .string("e\u{301}"), .string("ß"), .string("10"), .string("9"), .list([.int(1)]), .list([]),
                              .record(["k": .int(2)])]
        for round in 0..<400 {
            let count = Int(rng.next() % 40)
            let rows: [Value] = (0..<count).map { j in
                let a = atoms[Int(rng.next() % UInt64(atoms.count))]
                return rng.next() % 3 == 0 ? a : .record(["k": a, "j": .int(j)])
            }
            slots[rowsSlot] = .list(rows)
            for (n, i) in indices.enumerated() {
                let expected = VM.eval(doc.exprs[i], slots: slots, locals: [], env: nil, program: doc.exprs)
                var steps = 0
                guard let got = kernels[n].run(slots, .empty, nil, doc.exprs, &steps) else { continue }
                XCTAssertTrue(same(got, expected), "round \(round) expr \(n): kernel \(got.text) vm \(expected.text)")
            }
        }
        for k in kernels { XCTAssertGreaterThan(k.runs, 300) }
    }

    // The search scenario's expression: filter with a cached `lower` per row, sort by date, take a page. It compiles to one
    // kernel, the row `lower` keeps its cache site, and results match the VM while rows change between runs.
    func testSearchSortRunsAsOneKernelWithTheRowCache() throws {
        let doc = try LoomCompiler.compile("""
        state messages = []
        state query = "bring"
        state found = []
        on step(n) { found = slice(sortBy(filter(messages, m => contains(lower(m.text), query)), m => -m.date), 0, 50) }
        VStack { Text("\\(count(found))") }
        """)
        let index = try XCTUnwrap(doc.exprs.indices.first { sorts(doc.exprs[$0]) })
        let kernel = try XCTUnwrap(Kernel.build(index, doc.exprs, speculate: true))
        XCTAssertTrue(kernel.code.contains { $0.op == .sortList })
        XCTAssertEqual(kernel.memoCount, 1)
        let messagesSlot = try XCTUnwrap(doc.slot(named: "messages"))
        let querySlot = try XCTUnwrap(doc.slot(named: "query"))
        func message(_ i: Int, _ text: String) -> Value {
            .record(["id": .int(i), "date": .int(1_765_540_800 - (i * 7919) % 5000 * 61), "author": .string("A"), "text": .string(text)])
        }
        let texts = ["See you at 3, and Bring the slides please", "Photo", "notes", "BRING THE NOTES", "Привет, bring", "bring the slides"]
        var rows = (0..<600).map { message($0, texts[$0 % texts.count]) }
        var slots = [Value](repeating: .null, count: doc.state.count)
        for round in 0..<40 {
            slots[messagesSlot] = .list(rows)
            slots[querySlot] = .string(round % 2 == 0 ? "bring the slides" : "notes")
            let expected = VM.eval(doc.exprs[index], slots: slots, locals: [.int(round)], env: nil, program: doc.exprs)
            var steps = 0
            let got = try XCTUnwrap(kernel.run(slots, ValueBuffer([.int(round)]), nil, doc.exprs, &steps))
            XCTAssertEqual(got, expected, "round \(round)")
            rows[(round * 37) % rows.count] = message((round * 37) % rows.count, texts[(round + 1) % texts.count])
        }
        XCTAssertEqual(kernel.deopts, 0)
    }
}

private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
