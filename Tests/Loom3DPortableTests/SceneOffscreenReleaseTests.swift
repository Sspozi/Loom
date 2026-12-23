import XCTest
@testable import Loom3D

final class SceneOffscreenReleaseTests: XCTestCase {
    private final class Resources {
        var releases = 0
    }

    private final class Timers {
        var calls: [() -> Void] = []
        var cancelled: [Int] = []

        func schedule(_ call: @escaping () -> Void) -> () -> Void {
            let index = calls.count
            calls.append(call)
            return { self.cancelled.append(index) }
        }
    }

    private let timers = Timers()
    private let lease = SceneOffscreenRelease<Resources>()

    private func notify(_ resources: Resources?, visible: Bool = false) {
        lease.update(visible: visible, resources: resources, schedule: timers.schedule) { $0.releases += 1 }
    }

    func testRepeatedHiddenNotificationsKeepTheFirstDeadline() {
        let renderer = Resources()
        for _ in 0..<4 { notify(renderer) }
        XCTAssertEqual(timers.calls.count, 1)
        XCTAssertTrue(timers.cancelled.isEmpty)
        timers.calls.first?()
        timers.calls.first?()
        XCTAssertEqual(renderer.releases, 1)
    }

    func testShowingThenHidingRejectsTheOldDeadline() {
        let renderer = Resources()
        notify(renderer)
        notify(renderer, visible: true)
        notify(renderer)
        XCTAssertEqual(timers.cancelled, [0])
        XCTAssertEqual(timers.calls.count, 2)
        timers.calls.first?()
        XCTAssertEqual(renderer.releases, 0)
        timers.calls.last?()
        XCTAssertEqual(renderer.releases, 1)
    }

    func testReplacingTheHiddenRendererGivesItItsOwnDeadline() {
        let first = Resources(), next = Resources()
        notify(first)
        notify(next)
        XCTAssertEqual(timers.cancelled, [0])
        XCTAssertEqual(timers.calls.count, 2)
        timers.calls.first?()
        XCTAssertEqual(first.releases, 0)
        XCTAssertEqual(next.releases, 0)
        timers.calls.last?()
        XCTAssertEqual(next.releases, 1)
    }

    func testNoResourcesAndDetachmentCancelPendingRelease() {
        let renderer = Resources()
        notify(nil)
        notify(renderer, visible: true)
        XCTAssertTrue(timers.calls.isEmpty)
        notify(renderer)
        notify(nil)
        notify(renderer)
        lease.cancel()
        XCTAssertEqual(timers.cancelled, [0, 1])
        for call in timers.calls { call() }
        XCTAssertEqual(renderer.releases, 0)
    }

    func testAWaitingDeadlineDoesNotRetainTheRenderer() {
        var renderer: Resources? = Resources()
        let observed = { [weak renderer] in renderer }
        notify(renderer)
        renderer = nil
        XCTAssertNil(observed())
        timers.calls.first?()
        notify(nil)
        XCTAssertEqual(timers.calls.count, 1)
    }
}
