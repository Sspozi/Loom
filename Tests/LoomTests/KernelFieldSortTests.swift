import XCTest
@testable import LoomCore

final class KernelFieldSortTests: XCTestCase {
    func testDirectSlotFieldSortPreservesStableKeysAndCosts() throws {
        let expression = Expr(code: [.slot(0), .each(.sortBy, 1, 0)])
        for field in [Expr(code: [.local(0), .field("rank")]), Expr(code: [.localField(0, LoomFieldSite.make("rank"))])] {
            let program = [expression, field]
            for speculate in [true, false] {
                let kernel = try XCTUnwrap(Kernel.build(0, program, speculate: speculate))
                XCTAssertTrue(kernel.code.contains { $0.op == .sortSlotFieldV })
                let samples: [[Value]] = [[], [3, 2, 1, 2, -1, .int(.max), .int(.min)], [.double(2.5), .int(2), .double(-0.5), .null], [.string("z"), .string("a"), .string("a"), .null], [.list([1, 2]), .record(["nested": 1]), 2, .null], [.bool(true), .bool(false), 0]]
                for values in samples {
                    let rows = Value.list(values.enumerated().map { index, rank in
                        index % 2 == 0 ? .record(["rank": rank, "id": .int(index)]) : .record(["rank": rank, "id": .int(index), "extra": .bool(true)])
                    })
                    let expected = VM.eval(expression, slots: [rows], locals: [], env: nil, program: program)
                    var steps = 0
                    XCTAssertEqual(kernel.run([rows], ValueBuffer([]), nil, program, &steps), expected)
                    XCTAssertEqual(steps, kernel.baseCost + 3 * values.count + values.reduce(0) { $0 + VM.cost($1) })
                }
                let rows = Value.list([.record(["rank": 1, "id": 1]), .record(["unused": 2]), .record(["rank": 1, "id": 2])])
                var steps = 0
                XCTAssertEqual(kernel.run([rows], ValueBuffer([]), nil, program, &steps), VM.eval(expression, slots: [rows], locals: [], env: nil, program: program))
                let exact = VM.stepLimit - steps
                var limit = exact
                XCTAssertNotNil(kernel.run([rows], ValueBuffer([]), nil, program, &limit))
                XCTAssertEqual(limit, VM.stepLimit)
                limit = exact + 1
                XCTAssertNil(kernel.run([rows], ValueBuffer([]), nil, program, &limit))
                XCTAssertEqual(limit, exact + 1)
                var nonListSteps = 0
                XCTAssertEqual(kernel.run([.null], ValueBuffer([]), nil, program, &nonListSteps), .list([]))
                XCTAssertNil(kernel.run([.record(["a": 1])], ValueBuffer([]), nil, program, &nonListSteps))
            }
        }
    }
}
