import Foundation
@testable import LoomUI
import XCTest

final class OverrideWatcherPolicyTests: XCTestCase {
    func testRevisionTracksReloadsAndRejectsStaleVersions() {
        var tracker = LoomOverrideRevisionTracker()
        let initial = tracker.current
        XCTAssertTrue(tracker.isLatest(initial))
        tracker.reload()
        XCTAssertFalse(tracker.isLatest(initial))
        XCTAssertTrue(tracker.isLatest(tracker.current))
    }

    func testSnapshotDiffsChangedScreensAndFiltersComponentsWarm() {
        var tracker = LoomOverrideSnapshotTracker()
        let first = ["screen.loom": Data("one".utf8)]
        XCTAssertEqual(tracker.changed(next: first), ["screen"])
        XCTAssertTrue(tracker.changed(next: first).isEmpty)
        XCTAssertEqual(tracker.changed(next: ["screen.loom": Data("two".utf8)]), ["screen"])
        XCTAssertEqual(tracker.changed(next: ["components.loom": Data("one".utf8)]), ["screen", "components"])
        XCTAssertEqual(LoomOverrideSnapshotTracker.warmIDs(["screen", "components"]), ["screen"])
    }
}
