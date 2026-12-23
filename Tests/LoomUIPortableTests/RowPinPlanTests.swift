import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class RowPinPlanTests: XCTestCase {
    private func rows(_ heights: [CGFloat], origin: CGFloat = 0) -> LoomPinRows {
        var offsets: [CGFloat] = [], y: CGFloat = 0
        for height in heights { offsets.append(y); y += height }
        let indices = Dictionary(uniqueKeysWithValues: heights.indices.map { (Value.int($0), $0) })
        return LoomPinRows(offsets: offsets, heights: heights, origin: origin, indices: indices)
    }

    private func spec(_ fields: [String: Value]) throws -> LoomRowPinSpec {
        try XCTUnwrap(LoomRowPinSpec(.record(LoomRecord(fields))))
    }

    func testPlacementSnapsTheRestingRowAndScrollSeparatelyUntilPinned() throws {
        let pin = try spec(["from": .int(1), "to": .int(2), "line": .double(0.3)])
        let plan = LoomRowPinPlan([(pin, 10)], rows: rows([20.3, 20, 100]), viewport: 80)
        let item = try XCTUnwrap(plan.items[0])
        let resting = plan.placement(item, at: 0.1, scale: 2, glide: [])
        XCTAssertEqual(resting.shift, 20.5)
        XCTAssertNil(resting.heldAway)
        let future = plan.placement(item, at: 0.1, scale: 2, glide: [0, 30])
        XCTAssertEqual(future.heldAway, false)
        let pinned = plan.placement(item, at: 30.3, scale: 2, glide: [])
        XCTAssertEqual(pinned.shift, 0.5)
        XCTAssertEqual(pinned.heldAway, true)
        XCTAssertNil(plan.placement(item, at: 150, scale: 2, glide: []).heldAway)
    }

    func testStackedPlacementAndReleaseFollowTheActualLeader() throws {
        let first = try spec(["from": .int(0), "to": .int(2)])
        let next = try spec(["from": .int(1), "to": .int(2), "level": .int(1)])
        let plan = LoomRowPinPlan([(first, 30), (next, 24)], rows: rows([30, 24, 500]), viewport: 400)
        let item = try XCTUnwrap(plan.items[1])
        let place = plan.placement(item, at: 100, scale: 1, glide: [])
        XCTAssertEqual(place.leader, 0)
        XCTAssertEqual(place.top, 130)
        XCTAssertEqual(place.shift, 30)
        let rest = item.pin.placed(at: 100)
        let leaving = try XCTUnwrap(rest.release(from: rest, previousTop: place.shift, to: 0))
        XCTAssertEqual(leaving.progress, [0, 1])
        XCTAssertEqual(leaving.values, [30, 0])
        let entering = try XCTUnwrap(rest.release(from: rest, previousTop: nil, to: 30))
        XCTAssertEqual(entering.values, [-30, 0])
        XCTAssertNil(rest.release(from: rest, previousTop: 0.25, to: 0))
    }

    func testUnstackedReleaseKeepsIntermediateCrossings() throws {
        let start = LoomSpanPin(start: 20, end: 100, height: 10, line: 0)
        let end = start.placed(at: 40)
        let move = try XCTUnwrap(end.release(from: start, previousTop: nil, to: 0))
        XCTAssertEqual(move.progress, [0, 0.5, 1])
        XCTAssertEqual(move.values, [20, 0, 0])
    }

    func testASpecNeedsAFirstRowAndSpansOneRowWithoutALastOne() throws {
        XCTAssertNil(LoomRowPinSpec(.null))
        XCTAssertNil(LoomRowPinSpec(.record(["to": .int(3)])))
        let one = try spec(["from": .int(2)])
        XCTAssertEqual(one.reach, .row(.int(2)))
        XCTAssertEqual(one.edge, .top)
        let pin = try XCTUnwrap(one.pin(in: rows([10, 20, 30, 40], origin: 5), height: 8, viewport: 100))
        XCTAssertEqual(pin, LoomSpanPin(start: 35, end: 65, height: 8, line: 0))
        XCTAssertNil(try spec(["from": .int(9)]).pin(in: rows([10]), height: 8, viewport: 100))
    }

    func testASectionEndsWhereTheNextOneBeginsOrWithTheList() throws {
        let list = rows([10, 20, 30, 40], origin: 5)
        XCTAssertEqual(try spec(["from": .int(0), "until": .int(2)]).pin(in: list, height: 8, viewport: 100)?.end, 35)
        XCTAssertEqual(try spec(["from": .int(2), "until": .null]).pin(in: list, height: 8, viewport: 100)?.end, 105)
        XCTAssertNil(try spec(["from": .int(2), "until": .int(1)]).pin(in: list, height: 8, viewport: 100))
        XCTAssertNil(try spec(["from": .int(2), "until": .int(7)]).pin(in: list, height: 8, viewport: 100))
        XCTAssertNil(try spec(["from": .int(2), "to": .int(1)]).pin(in: list, height: 8, viewport: 100))
    }

    func testABottomPinHoldsAboveTheViewportBottomInsideItsInsets() throws {
        let photo = try spec(["from": .int(1), "to": .int(3), "edge": .string("bottom"), "line": .double(12), "top": .double(3), "bottom": .double(7)])
        let pin = try XCTUnwrap(photo.pin(in: rows([100, 50, 50, 50, 100]), height: 36, viewport: 200))
        XCTAssertEqual(pin, LoomSpanPin(start: 103, end: 243, height: 36, line: 152))
        XCTAssertEqual(pin.top(at: 0), 152)
        XCTAssertEqual(pin.top(at: 100), 207)
        XCTAssertEqual(pin.top(at: -100), 103)
    }

    func testALowerLevelLeadsAndIsHeldOnlyWhileItIsAwayFromItsRow() throws {
        let list = rows([30, 24, 500])
        let date = try spec(["from": .int(0), "to": .int(2)])
        let topic = try spec(["from": .int(1), "to": .int(2), "level": .int(1)])
        let plan = LoomRowPinPlan([(date, 30), (topic, 24)], rows: list, viewport: 400)
        let items = try plan.items.map { try XCTUnwrap($0) }
        XCTAssertEqual(items.map { plan.isHeld($0, at: 0) }, [false, false])
        XCTAssertEqual(items.map { plan.top($0, at: 100) - 100 }, [0, 30])
        XCTAssertEqual(items.map { plan.isHeld($0, at: 100) }, [true, true])
    }

    func testAGlideFollowsTheHeldTopAtEverySample() throws {
        let list = rows([30, 400, 30, 400, 30, 400])
        let specs = try [0, 2, 4].map { (try spec(["from": .int($0), "to": .int($0 + 1), "line": .double(10)]), CGFloat(30)) }
        let plan = LoomRowPinPlan(specs, rows: list, viewport: 300)
        let times = (0 ... 20).map { Double($0) / 20 }, offsets = (0 ... 20).map { CGFloat($0) * 40 }
        let items = plan.items.compactMap { $0 }
        XCTAssertEqual(items.map { plan.glide($0, times: times, offsets: offsets, from: 0).times.count - times.count }, [1, 1, 0])
        for item in items {
            let glide = plan.glide(item, times: times, offsets: offsets, from: 0)
            let base = plan.top(item, at: 0)
            for (time, value) in zip(glide.times, glide.values) {
                let offset = CGFloat(time) * 800
                XCTAssertEqual(base + value, plan.top(item, at: offset) - offset, accuracy: 0.001)
            }
        }
    }

    func testTheWindowCoversTheViewportAndMovesOncePerScreenful() throws {
        let list = rows([CGFloat](repeating: 50, count: 200))
        XCTAssertEqual(list.rows(from: 100, to: 200), 2 ... 3)
        XCTAssertEqual(list.rows(from: 90, to: 201), 1 ... 4)
        XCTAssertEqual(list.rows(from: -500, to: -100), 0 ... 0)
        XCTAssertEqual(list.rows(from: 99_000, to: 99_300), 199 ... 199)
        XCTAssertNil(rows([]).rows(from: 0, to: 100))
        var window = LoomRowPinWindow()
        var moves = 0
        for offset in stride(from: CGFloat(0), through: 6000, by: 10) {
            if window.moved(over: list, at: offset, viewport: 300) != nil { moves += 1 }
            let shown = try XCTUnwrap(list.rows(from: offset, to: offset + 300)), near = try XCTUnwrap(window.rows)
            XCTAssertTrue(near.lowerBound <= shown.lowerBound && near.upperBound >= shown.upperBound)
        }
        XCTAssertLessThanOrEqual(moves, 28)
        XCTAssertNotNil(window.moved(over: rows([CGFloat](repeating: 50, count: 201)), at: 6000, viewport: 300))
    }

    func testAMoveTurnsWhereTheChatPhotoTurnedAndEndsAtRest() {
        func today(_ from: [CGFloat], _ to: [CGFloat], _ size: CGFloat, _ progress: CGFloat) -> CGFloat {
            let span = zip(from, to).map { $1 + ($0 - $1) * (1 - progress) }
            func bottom(_ span: [CGFloat]) -> CGFloat { min(span[1], max(span[0] + size, span[2])) }
            return bottom(span) - bottom(to)
        }
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 200 {
            func span() -> [CGFloat] {
                let top = CGFloat.random(in: -200 ... 400, using: &generator)
                return [top, top + CGFloat.random(in: 36 ... 500, using: &generator), CGFloat.random(in: 200 ... 400, using: &generator)]
            }
            let from = span(), to = span(), size: CGFloat = 36
            func pin(_ span: [CGFloat]) -> LoomSpanPin { LoomSpanPin(start: span[0], end: span[1], height: size, line: span[2] - size) }
            let move = LoomSpanPin.move(from: pin(from), to: pin(to))
            XCTAssertEqual(move.progress, move.progress.sorted())
            XCTAssertEqual(move.values.last ?? .nan, 0, accuracy: 0.001)
            for (progress, value) in zip(move.progress, move.values) { XCTAssertEqual(value, today(from, to, size, progress), accuracy: 0.001) }
            for (left, right) in zip(zip(move.progress, move.values), zip(move.progress, move.values).dropFirst()) {
                let middle = (left.0 + right.0) / 2
                XCTAssertEqual((left.1 + right.1) / 2, today(from, to, size, middle), accuracy: 0.01)
            }
        }
    }
}
