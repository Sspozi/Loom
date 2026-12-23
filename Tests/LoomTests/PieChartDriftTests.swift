import LoomCore
import XCTest

final class PieChartDriftTests: XCTestCase {
    func testAStoppedDriftGoesOnWhereItStopped() {
        var drift = PieChartDrift()
        XCTAssertEqual(drift.time(at: 100, runs: true), 100)
        XCTAssertEqual(drift.time(at: 101, runs: true), 101)
        XCTAssertEqual(drift.time(at: 160, runs: false), 101)
        XCTAssertEqual(drift.time(at: 161, runs: true), 101)
        XCTAssertEqual(drift.time(at: 150, runs: true), 101)
        XCTAssertEqual(drift.time(at: 152, runs: true), 103)
    }

    func testAChartThatOpensInAnInactiveWindowStandsStill() {
        var drift = PieChartDrift()
        XCTAssertEqual(drift.time(at: 5, runs: false), 5)
        XCTAssertEqual(drift.time(at: 9, runs: false), 5)
    }
}
