@testable import LoomUI
import XCTest

final class AllocatorReliefTests: XCTestCase {
    func testOnlyTheLastRequestReleasesMemory() {
        var pending: [(delay: Double, run: () -> Void)] = []
        var released = 0
        let relief = LoomAllocatorRelief(schedule: { pending.append(($0, $1)) }, release: { released += 1 })
        relief.request(after: 2)
        relief.request(after: 1)
        XCTAssertEqual(pending.map(\.delay), [2, 1])
        XCTAssertEqual(released, 0)
        pending[1].run()
        XCTAssertEqual(released, 1)
        pending[0].run()
        XCTAssertEqual(released, 1)
        relief.request(after: 0)
        pending[2].run()
        XCTAssertEqual(released, 2)
    }
}
