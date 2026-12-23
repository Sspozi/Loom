import XCTest
@testable import LoomCore

final class KernelFieldSumTests: XCTestCase {
    func testSlotFieldSumPreservesOrderingOverflowAndFallback() throws {
        let expression = Expr(code: [.slot(0), .each(.sum, 1, 0)])
        for field in [Expr(code: [.local(0), .field("rank")]), Expr(code: [.localField(0, LoomFieldSite.make("rank"))])] {
            let program = [expression, field]
            let speculative = try XCTUnwrap(Kernel.build(0, program))
            let plain = try XCTUnwrap(Kernel.build(0, program, speculate: false))
            XCTAssertTrue(speculative.code.contains { $0.op == .sumSlotFieldS })
            XCTAssertTrue(plain.code.contains { $0.op == .sumSlotFieldV })
            let values: [[Value]] = [[], [1, 0, -2, .int(.max), 5], [.int(.min), -1, 2], [.double(2.5), .double(0.25), 4], [.bool(true), 3, .null], [.string("x"), .string("y")], [.list([1, 2]), .record(["nested": 1])]]
            for values in values {
                let rows = Value.list(values.enumerated().map { index, rank in
                    index % 2 == 0 ? .record(["rank": rank]) : .record(["rank": rank, "id": .int(index)])
                })
                let expected = VM.eval(expression, slots: [rows], locals: [], env: nil, program: program)
                var plainSteps = 0
                XCTAssertEqual(plain.run([rows], ValueBuffer([]), nil, program, &plainSteps), expected)
                XCTAssertEqual(plainSteps, plain.baseCost + 3 * values.count + values.reduce(0) { $0 + VM.cost($1) })
                var scalarSteps = 0
                if values.allSatisfy({ KS($0) != nil }) {
                    XCTAssertEqual(speculative.run([rows], ValueBuffer([]), nil, program, &scalarSteps), expected)
                    XCTAssertEqual(scalarSteps, speculative.baseCost + 3 * values.count)
                } else {
                    XCTAssertNil(speculative.run([rows], ValueBuffer([]), nil, program, &scalarSteps))
                    XCTAssertEqual(scalarSteps, 0)
                }
            }
            for kernel in [speculative, plain] {
                let rows = Value.list([.record(["rank": 1]), .record(["unused": 2]), .record(["rank": 3])])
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
                XCTAssertEqual(kernel.run([.null], ValueBuffer([]), nil, program, &nonListSteps), .int(0))
                XCTAssertNil(kernel.run([.record(["a": 1])], ValueBuffer([]), nil, program, &nonListSteps))
            }
        }
    }
}
