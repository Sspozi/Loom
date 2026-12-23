import XCTest
@testable import LoomCore

final class KernelDistanceFilterTests: XCTestCase {
    func testDistanceFilterPreservesWorkLimitsAndScalarFallback() throws {
        let expression = Expr(code: [.slot(0), .each(.filter, 1, 0)])
        let fields: [[Instr]] = [[.local(0), .field("rank")], [.localField(0, LoomFieldSite.make("rank"))]]
        let values: [Value] = [.int(.min), .int(.max), .int(-1), .int(0), .int(1), .double(-0.5), .double(5.99), .double(6.0), .bool(true), .null]
        for field in fields {
            for bound in [Value.int(6), .int(0), .double(2.5), .int(.max), .null, .bool(true)] {
                let body = Expr(code: field + [.slot(1), .binary(.sub), .call(.abs, 1), .push(bound), .binary(.lt)])
                let program = [expression, body]
                let fast = try XCTUnwrap(Kernel.build(0, program))
                let plain = try XCTUnwrap(Kernel.build(0, program, speculate: false))
                XCTAssertTrue(fast.code.contains { $0.op == .filterSlotFieldDistanceS })
                XCTAssertFalse(plain.code.contains { $0.op == .filterSlotFieldDistanceS })
                let rows = Value.list(values.enumerated().map { i, value in
                    i % 2 == 0 ? .record(["rank": value, "id": .int(i)]) : .record(["rank": value, "id": .int(i), "extra": .bool(true)])
                } + [.record(["unrelated": 1])])
                for center in [Value.int(0), .int(.min), .int(.max), .double(0.5), .bool(false), .null] {
                    let slots = [rows, center]
                    var fastSteps = 0, plainSteps = 0
                    let got = fast.run(slots, ValueBuffer([]), nil, program, &fastSteps)
                    let expected = plain.run(slots, ValueBuffer([]), nil, program, &plainSteps)
                    XCTAssertEqual(got, expected)
                    XCTAssertEqual(fastSteps, plainSteps)
                    XCTAssertEqual(fastSteps, fast.baseCost + 8 * (values.count + 1))
                    var limit = VM.stepLimit - fastSteps
                    XCTAssertEqual(fast.run(slots, ValueBuffer([]), nil, program, &limit), expected)
                    XCTAssertEqual(limit, VM.stepLimit)
                    limit = VM.stepLimit - fastSteps + 1
                    XCTAssertNil(fast.run(slots, ValueBuffer([]), nil, program, &limit))
                }
                var steps = 0
                XCTAssertNil(fast.run([.list([.record(["rank": .string("4")])]), .int(0)], ValueBuffer([]), nil, program, &steps))
                XCTAssertNil(fast.run([rows, .string("4")], ValueBuffer([]), nil, program, &steps))
                XCTAssertEqual(fast.run([.null, .int(0)], ValueBuffer([]), nil, program, &steps), .list([]))
                XCTAssertNil(fast.run([.record(["a": 1]), .int(0)], ValueBuffer([]), nil, program, &steps))
            }
        }
    }
}
