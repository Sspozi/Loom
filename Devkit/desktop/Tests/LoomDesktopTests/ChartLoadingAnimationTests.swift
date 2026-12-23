@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ChartLoadingAnimationTests: XCTestCase {
    func testLoadingChartStopsRequestingFramesWhileMotionIsReduced() throws {
        let previous = LoomStandardLibrary.reduceMotionOverride
        defer { LoomStandardLibrary.reduceMotionOverride = previous }
        LoomStandardLibrary.reduceMotionOverride = false

        let size = CGSize(width: 400, height: 340)
        let document = try LoomCompiler.compile("""
        VStack { Chart(type: .line, series: [], x: [], loading: true, animated: true).fillWidth() }
        """)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        func nextFrame(at time: Double) -> Double? {
            screen.frame(size, scale: 1, time: time)
            return screen.painter.wake
        }

        XCTAssertEqual(nextFrame(at: 0), 1.0 / 60)
        LoomStandardLibrary.reduceMotionOverride = true
        XCTAssertNil(nextFrame(at: 0.1))
        XCTAssertNil(nextFrame(at: 0.2))
        LoomStandardLibrary.reduceMotionOverride = false
        XCTAssertEqual(nextFrame(at: 0.3), 1.0 / 60)
    }
}
