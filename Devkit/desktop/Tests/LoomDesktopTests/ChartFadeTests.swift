@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ChartFadeTests: XCTestCase {
    private let size = CGSize(width: 400, height: 250)

    private func open(_ options: String = "") throws -> Screen {
        let days = (0..<10).map { "\(1_704_067_200 + $0 * 86_400).0" }.joined(separator: ", ")
        let values = (1...10).map { "\($0).0" }.joined(separator: ", ")
        let screen = try Screen(document: LoomCompiler.compile("""
        state days = [\(days)]
        state series = [["id": "y0", "name": "Joined", "values": [\(values)]], ["id": "y1", "name": "Left", "values": [\(values)]]]
        state loading = false
        state title = ""
        on load() { loading = true }
        on ready() { loading = false }
        on rename() { title = "Views" }
        Chart(type: .percent, series: series, x: days, zoomToPie: true, loading: loading, title: title\(options)).height(250).fillWidth()
        """), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func chart(_ screen: Screen) -> ChartState { ChartState.of(screen.runtime.root) }

    private func send(_ screen: Screen, _ name: String, at time: Double) {
        _ = screen.runtime.handle(name, [])
        screen.frame(size, scale: 1, time: time)
    }

    private func tap(_ screen: Screen, _ x: CGFloat, _ y: CGFloat) {
        screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
    }

    func testAChartFadesIntoItsPieAndBack() throws {
        let screen = try open(), state = chart(screen)
        XCTAssertNil(state.fading(at: 0, still: false))
        tap(screen, 200, 100)
        XCTAssertNotNil(state.zoom)
        screen.frame(size, scale: 1, time: 1)
        let opening = try XCTUnwrap(state.fading(at: 1.1, still: false))
        XCTAssertEqual(opening.picture.shownType, .percent)
        XCTAssertEqual(state.shownType, .pie)
        XCTAssertGreaterThan(opening.progress, 0)
        XCTAssertLessThan(opening.progress, 1)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertNil(state.fading(at: 2, still: false))
        tap(screen, 24, 20)
        XCTAssertNil(state.zoom)
        screen.frame(size, scale: 1, time: 3)
        XCTAssertEqual(try XCTUnwrap(state.fading(at: 3, still: false)).picture.shownType, .pie)
    }

    func testTheChartUnderAFadeTakesTheClicks() throws {
        let screen = try open(), state = chart(screen)
        tap(screen, 200, 100)
        screen.frame(size, scale: 1, time: 1)
        screen.frame(size, scale: 1, time: 1.1)
        tap(screen, 24, 20)
        XCTAssertNil(state.zoom)
    }

    func testAChartFadesInOnceItsDataIsThere() throws {
        let screen = try open(), state = chart(screen)
        send(screen, "rename", at: 1)
        XCTAssertNil(state.fading(at: 1, still: false))
        send(screen, "load", at: 2)
        XCTAssertNil(state.fading(at: 2, still: false))
        send(screen, "ready", at: 3)
        let fading = try XCTUnwrap(state.fading(at: 3.1, still: false))
        XCTAssertTrue(fading.picture.options.loading)
        XCTAssertFalse(state.options.loading)
        XCTAssertNil(state.fading(at: 3.3, still: false))
    }

    func testStillChartsAndReducedMotionSwitchAtOnce() throws {
        let still = try open(", animated: false")
        tap(still, 200, 100)
        XCTAssertNil(chart(still).fading(at: 1, still: false))
        let known = LoomStandardLibrary.reduceMotionOverride
        defer { LoomStandardLibrary.reduceMotionOverride = known }
        LoomStandardLibrary.reduceMotionOverride = true
        let reduced = try open()
        tap(reduced, 200, 100)
        reduced.frame(size, scale: 1, time: 1)
        XCTAssertNotNil(chart(reduced).zoom)
        XCTAssertNil(chart(reduced).fading(at: 1, still: false))
    }
}
