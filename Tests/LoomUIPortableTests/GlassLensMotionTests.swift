import LoomCore
@testable import LoomUI
import XCTest

final class GlassLensMotionTests: XCTestCase {
    func testLiveMotionWaitsForItsFrameEvenWithATimerTick() {
        var grid = MetalGlassSegmentedLens.FrameGrid(origin: 0, period: 0.01)
        grid.noteFrame(target: 0.01, timestamp: 0)
        let receipt = 0.012
        let target = grid.target(after: receipt, frames: 0)
        XCTAssertNil(GlassLensMotion.startTime(receipt: receipt, replaying: false, grid: grid, timerTime: 9))
        grid.noteFrame(target: target, timestamp: target - grid.period)
        XCTAssertEqual(GlassLensMotion.startTime(receipt: receipt, replaying: false, grid: grid, timerTime: 9), target)
    }

    func testReplayUsesTheReceiptAndTimerWaitsForItsFirstTick() {
        let grid = MetalGlassSegmentedLens.FrameGrid(origin: 0, period: 0.01)
        XCTAssertEqual(GlassLensMotion.startTime(receipt: 1, replaying: true, grid: grid, timerTime: 3), 1)
        XCTAssertNil(GlassLensMotion.startTime(receipt: 1, replaying: false, grid: nil, timerTime: nil))
        XCTAssertEqual(GlassLensMotion.startTime(receipt: 1, replaying: false, grid: nil, timerTime: 3), 3)
    }

    func testMovingByMoreThanAPointOverridesLiftAndDrop() {
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: 1, from: 0, to: 1), .lift)
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: -1, from: 1, to: 0), .drop)
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: 1.01, from: 0, to: 1), .move)
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: -1.01, from: 1, to: 0), .move)
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: 0, from: 0.5, to: 0.5), .move)
    }

    private let big = CGSize(width: 94.6667, height: 70)

    private func shape(_ flex: GlassLensFlex, at time: Double) -> (width: Double, height: Double, shift: Double) {
        let frame = flex.apply(to: CGRect(x: -50, y: -50, width: 100, height: 100), at: time)
        XCTAssertEqual(Double(frame.midY), 0, accuracy: 1e-9)
        return (Double(frame.width) / 100, Double(frame.height) / 100, Double(frame.midX))
    }

    func testALensFollowsTheShapesRecordedFromApple() {
        let centers = [248.33, 237.33, 224.85, 210.64, 196.08, 182.11, 169.29], widths = [1, 1.0055, 1.0194, 1.0385, 1.0605, 1.0838, 1.1061]
        let heights = [1, 0.9926, 0.9738, 0.9479, 0.9181, 0.8867, 0.8556], shifts = [0, -0.26, -0.93, -1.89, -3.04, -4.3, -5.55]
        var flex = GlassLensFlex()
        for (index, center) in centers.enumerated() {
            let time = Double(index) / 60, now = shape(flex, at: time)
            XCTAssertEqual(now.width, widths[index], accuracy: 0.0005)
            XCTAssertEqual(now.height, heights[index], accuracy: 0.0005)
            XCTAssertEqual(now.shift, shifts[index], accuracy: 0.02)
            flex.follow(center + now.shift, from: 111.67, size: big, lifted: true, at: time, period: 1.0 / 60)
        }
    }

    func testThePushPastALimitGrowsSlowerAndStopsAThirdOfTheRangeBeyondIt() {
        let range = 0.75...1.15
        XCTAssertEqual(GlassLensFlex.soft(1.1, in: range), 1.1)
        XCTAssertEqual(GlassLensFlex.soft(100, in: range), 1.15 + 0.4 / 3, accuracy: 1e-9)
        XCTAssertEqual(GlassLensFlex.soft(-100, in: range), 0.75 - 0.4 / 3, accuracy: 1e-9)
        XCTAssertLessThan(GlassLensFlex.soft(1.2, in: range), 1.18)
    }

    func testALensMovedByCodeKeepsItsShape() {
        var flex = GlassLensFlex()
        for frame in 0..<30 { flex.follow(Double(frame * frame), from: 0, size: big, lifted: false, at: Double(frame) / 60, period: 1.0 / 60) }
        let end = shape(flex, at: 0.5)
        XCTAssertEqual([end.width, end.height, end.shift], [1, 1, 0])
        XCTAssertTrue(flex.isSettled(at: 0.5))
    }

    func testTheSquashDiesOutOnceTheLensStops() {
        var flex = GlassLensFlex()
        for frame in 0..<12 { flex.follow(Double(frame * 12), from: 140, size: big, lifted: true, at: Double(frame) / 60, period: 1.0 / 60) }
        XCTAssertFalse(flex.isSettled(at: 0.2))
        for frame in 12..<150 { flex.follow(140, from: 140, size: big, lifted: frame < 30, at: Double(frame) / 60, period: 1.0 / 60) }
        XCTAssertTrue(flex.isSettled(at: 2.5))
        let rest = CGRect(x: 10, y: 4, width: 66.4, height: 40)
        XCTAssertEqual(flex.apply(to: rest, at: 2.5), rest)
    }

    func testTheBarStretchesAQuarterAsMuchInsideAsBeyondItsEdge() {
        let size = CGSize(width: 354, height: 62), start = CGPoint(x: 317, y: 31)
        let rest = LoomGlassTouchPlan.barStretch(size: size, start: start, point: start)
        XCTAssertEqual(rest.scaleX, 1 + LoomGlassTouchPlan.barLift(height: 62) / 354, accuracy: 1e-9)
        XCTAssertEqual([rest.scaleY, rest.tx, rest.ty], [rest.scaleX, 0, 0])
        let inside = LoomGlassTouchPlan.barStretch(size: size, start: start, point: CGPoint(x: 249, y: 31))
        XCTAssertEqual(inside.scaleX - rest.scaleX, 0.0019, accuracy: 0.0001)
        XCTAssertEqual(inside.scaleY - rest.scaleY, -0.0019, accuracy: 0.0001)
        XCTAssertEqual(inside.tx, -0.68, accuracy: 0.02)
        let edge = LoomGlassTouchPlan.barStretch(size: size, start: start, point: CGPoint(x: 0, y: 31))
        let beyond = LoomGlassTouchPlan.barStretch(size: size, start: start, point: CGPoint(x: -68, y: 31))
        XCTAssertEqual(beyond.tx - edge.tx, 4 * inside.tx, accuracy: 1e-9)
    }

    private typealias Grid = MetalGlassSegmentedLens.FrameGrid

    private let rest = CGRect(x: 10, y: 4, width: 40, height: 20), lifted = CGRect(x: 2, y: -4, width: 56, height: 36)

    private func numbers(_ frame: CGRect) -> [Double] { [frame.minX, frame.minY, frame.width, frame.height].map { Double($0) } }

    private func assert(_ springs: LoomGlassLensSprings, follow expected: [MetalGlassSpringValue], from start: Double, line: UInt = #line) {
        for time in stride(from: start, to: start + 1, by: 0.013) {
            let shown = numbers(springs.frame(at: time, grid: nil)) + [springs.progress(at: time, grid: nil)]
            var values = expected.map { $0.value(at: time) }
            values[2] = max(0, values[2])
            values[3] = max(0, values[3])
            values[4] = min(1, max(0, values[4]))
            for (a, b) in zip(shown, values) { XCTAssertEqual(a, b, accuracy: 1e-9, line: line) }
            XCTAssertEqual(springs.isSettled(at: time), expected.allSatisfy { $0.isSettled(at: time) }, line: line)
        }
    }

    func testAPlacedLensRestsAtOnce() {
        var springs = LoomGlassLensSprings()
        XCTAssertFalse(springs.isPlaced)
        springs.move(to: lifted, progress: 1, receipt: 0)
        springs.place(rest, progress: 0.5)
        XCTAssertTrue(springs.isPlaced)
        XCTAssertTrue(springs.isSettled(at: 0), "a placed lens drops what was waiting")
        XCTAssertEqual(springs.frame(at: 3, grid: nil), rest)
        XCTAssertEqual(springs.progress(at: 3, grid: nil), 0.5)
        springs.remove()
        XCTAssertFalse(springs.isPlaced)
    }

    func testEveryPartFollowsTheSpringOfTheMove() {
        let moved = lifted.offsetBy(dx: 60, dy: 0)
        for (goal, progress, spring) in [(lifted, 1.0, MetalGlassSpring.lift), (moved, 1, .move)] {
            var springs = LoomGlassLensSprings()
            springs.place(rest, progress: 0)
            var expected = (numbers(rest) + [0]).map { MetalGlassSpringValue($0) }
            springs.move(to: goal, progress: progress, receipt: 5)
            springs.startQueued(replaying: true, grid: nil, timerTime: nil)
            for (i, value) in (numbers(goal) + [progress]).enumerated() { expected[i].retarget(value, spring: spring, at: 5, quantum: MetalGlassPress.clockStep) }
            assert(springs, follow: expected, from: 5)
            springs.move(to: goal.insetBy(dx: 8, dy: 8), progress: 0, receipt: 5.1)
            springs.startQueued(replaying: true, grid: nil, timerTime: nil)
            let center = expected[0].value(at: 5.1) + expected[2].value(at: 5.1) / 2
            let next = GlassLensMotion.spring(centerDelta: center - Double(goal.midX), from: 1, to: 0)
            for (i, value) in (numbers(goal.insetBy(dx: 8, dy: 8)) + [0]).enumerated() { expected[i].retarget(value, spring: next, at: 5.1, quantum: MetalGlassPress.clockStep) }
            assert(springs, follow: expected, from: 5.1)
        }
    }

    func testMovesWaitInOrderForTheirFrames() {
        var grid = Grid(origin: 0, period: 0.01)
        grid.noteFrame(target: 0.01, timestamp: 0)
        var springs = LoomGlassLensSprings()
        springs.place(rest, progress: 0)
        springs.move(to: lifted, progress: 1, receipt: 0.012)
        springs.move(to: rest, progress: 0, receipt: 0.032)
        springs.startQueued(replaying: false, grid: grid, timerTime: 9)
        XCTAssertFalse(springs.isSettled(at: 9))
        XCTAssertEqual(springs.frame(at: 9, grid: nil), rest, "nothing starts before its frame")
        let first = grid.target(after: 0.012, frames: 0)
        grid.noteFrame(target: first, timestamp: first - grid.period)
        springs.startQueued(replaying: false, grid: grid, timerTime: 9)
        XCTAssertEqual(springs.frame(at: 9, grid: nil), lifted)
        XCTAssertFalse(springs.isSettled(at: 9), "the second move is still waiting")
        let second = grid.target(after: 0.032, frames: 0)
        grid.noteFrame(target: second, timestamp: second - grid.period)
        springs.startQueued(replaying: false, grid: grid, timerTime: 9)
        XCTAssertEqual(springs.frame(at: 9, grid: nil), rest)
        XCTAssertTrue(springs.isSettled(at: 9))
    }

    func testWithoutAGridMovesWaitForTheTimer() {
        var springs = LoomGlassLensSprings()
        springs.place(rest, progress: 0)
        springs.move(to: lifted, progress: 1, receipt: 1)
        springs.startQueued(replaying: false, grid: nil, timerTime: nil)
        XCTAssertFalse(springs.isSettled(at: 20))
        springs.startQueued(replaying: false, grid: nil, timerTime: 3)
        XCTAssertEqual(springs.frame(at: 3, grid: nil).minX, rest.minX, accuracy: 0.5)
        XCTAssertTrue(springs.isSettled(at: 20))
    }

    func testATabTapStaysLiftedAndDropsTheSizeBeforeTheOptics() {
        var springs = LoomGlassLensSprings()
        springs.followsTabs = true
        let rest = CGRect(x: 0, y: 4, width: 70, height: 40), next = rest.offsetBy(dx: 140, dy: 0)
        springs.place(rest, progress: 0)
        func start() { springs.startQueued(replaying: true, grid: nil, timerTime: nil) }
        springs.move(to: next.insetBy(dx: -8, dy: -8), progress: 1, receipt: 10)
        start()
        springs.move(to: next, progress: 0, receipt: 10.06)
        start()
        XCTAssertGreaterThan(springs.progress(at: 10.21, grid: nil), 0.9)
        XCTAssertEqual(springs.optics(at: 10.4, grid: nil), 0.4, accuracy: 0.4)
        XCTAssertGreaterThan(springs.optics(at: 10.4, grid: nil), springs.progress(at: 10.4, grid: nil) + 0.05)
        XCTAssertEqual(springs.frame(at: 12, grid: nil).midX, next.midX, accuracy: 0.01)
        XCTAssertTrue(springs.isSettled(at: 13))
    }
}

final class TabGroupStretchTests: XCTestCase {
    func testABarThatCanReorderStretchesOnlyWhereAskedAndNeverWithoutTheOption() {
        for elastic in [false, true] {
            for asked in [false, true] {
                var state = LoomTabGroupState(elastic: elastic)
                state.stretchesUntilReorder = asked
                state.apply(.init(.record(["reorder": .bool(true)])), .init())
                XCTAssertEqual(state.stretches, elastic && asked)
                state.apply(.init(.record(["reorder": .bool(false)])), .init())
                XCTAssertEqual(state.stretches, elastic)
            }
        }
    }

    func testBarGlowFollowsApplesLevelsForItsHeight() {
        for (height, big, little, side) in [(62.0, 0.8448, 0.2845, 93.0), (51, 0.9397, 0.294, 76.5), (27, 1, 0.3, 40.5)] {
            let glow = LoomGlassTouchPlan.barGlow(height: height)
            XCTAssertEqual(glow.bigGlowLevel, big, accuracy: 1e-4)
            XCTAssertEqual(glow.glowLevel, little, accuracy: 1e-4)
            XCTAssertEqual(glow.glowBaseSize, side)
            XCTAssertEqual(glow.glowLimit, 1)
        }
    }
}
