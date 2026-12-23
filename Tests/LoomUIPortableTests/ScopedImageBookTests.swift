import Foundation
@testable import LoomUI
import XCTest

final class ScopedImageBookTests: XCTestCase {
    private final class Picture {}
    private final class Region { var isPurged = false }
    private typealias Book = LoomScopedImageBook<Picture, Region, String>

    private func makeBook(count: Int = 10, bytes: Int = 1000, parkedBytes: Int = 1000, grace: TimeInterval = 5) -> Book {
        Book(policy: LoomScopedImagePolicy(countLimit: count, byteLimit: bytes, volatileByteLimit: parkedBytes, idleTimeout: 60, closedScopeGrace: grace, volatileAfter: 20, sweepInterval: 1))
    }

    private func keys(_ book: Book) -> [Int] { book.entries.keys.sorted() }

    func testANewPictureReplacesTheOldOneUnderItsKey() {
        var book = makeBook()
        let first = Picture(), second = Picture()
        XCTAssertTrue(book.insert(first, extra: "a", cost: 10, for: 1, now: 0).isEmpty)
        let released = book.insert(second, extra: "b", cost: 30, for: 1, now: 1)
        XCTAssertEqual(released.map(\.extra), ["a"])
        XCTAssertFalse(book.contains(first))
        XCTAssertTrue(book.contains(second))
        XCTAssertEqual(book.residentCost, 30)
        XCTAssertEqual(book.entries[1]?.generation, 2)
    }

    func testOnePictureUnderTwoKeysIsShared() {
        var book = makeBook()
        let picture = Picture()
        _ = book.insert(picture, extra: "", cost: 10, for: 1, now: 0)
        _ = book.insert(picture, extra: "", cost: 10, for: 2, now: 0)
        XCTAssertEqual(book.shares(1), 2)
        XCTAssertNotNil(book.remove(1))
        XCTAssertEqual(book.shares(2), 1)
        XCTAssertTrue(book.contains(picture))
        XCTAssertNotNil(book.remove(2))
        XCTAssertFalse(book.contains(picture))
        XCTAssertNil(book.remove(2))
        XCTAssertEqual(book.residentCost, 0)
    }

    func testTheOldestLeaveFirstUntilTheLimitsHold() {
        var book = makeBook(count: 3, bytes: 100)
        for key in 1...3 { _ = book.insert(Picture(), extra: "\(key)", cost: 20, for: key, now: Double(key)) }
        book.use(1, now: 9)
        XCTAssertEqual(book.insert(Picture(), extra: "4", cost: 20, for: 4, now: 10).map(\.extra), ["2"])
        XCTAssertEqual(book.insert(Picture(), extra: "5", cost: 90, for: 5, now: 11).map(\.extra), ["3", "1", "4"])
        XCTAssertEqual(keys(book), [5])
    }

    func testAPictureThatNobodyShowsLeavesBeforeOlderOnes() {
        var book = makeBook(count: 2)
        let shown = Picture(), left = Picture()
        _ = book.insert(shown, extra: "shown", cost: 1, for: 1, now: 0)
        _ = book.insert(left, extra: "left", cost: 1, for: 2, now: 0)
        book.attach(shown, to: 7, now: 1)
        book.attach(left, to: 8, now: 2)
        XCTAssertTrue(book.close(scope: 8, now: 3).orphaned)
        XCTAssertEqual(book.insert(Picture(), extra: "new", cost: 1, for: 3, now: 4).map(\.extra), ["left"])
    }

    func testParkingMovesTheCostAndRestoringBringsItBack() {
        var book = makeBook()
        let picture = Picture(), region = Region()
        _ = book.insert(picture, extra: "", cost: 40, for: 1, now: 0)
        XCTAssertFalse(book.mayPark(1, generation: 1, lastUsed: 5))
        XCTAssertFalse(book.mayPark(1, generation: 2, lastUsed: 0))
        XCTAssertTrue(book.mayPark(1, generation: 1, lastUsed: 0))
        XCTAssertTrue(book.park(1, in: region, slice: 3) === picture)
        XCTAssertNil(book.park(1, in: region, slice: 4))
        XCTAssertFalse(book.mayPark(1, generation: 1, lastUsed: 0))
        XCTAssertEqual([book.residentCost, book.parkedCost], [0, 40])
        XCTAssertEqual(book.entries[1]?.storeSlice, 3)
        XCTAssertFalse(book.contains(picture))

        let restored = Picture()
        XCTAssertTrue(book.restore(1, as: restored, now: 9).isEmpty)
        XCTAssertEqual([book.residentCost, book.parkedCost], [40, 0])
        XCTAssertEqual(book.entries[1]?.lastUsed, 9)
        XCTAssertNil(book.entries[1]?.store)
        XCTAssertTrue(book.contains(restored))
        XCTAssertTrue(book.restore(1, as: Picture(), now: 10).isEmpty)
        XCTAssertTrue(book.contains(restored))
    }

    func testParkedPicturesHaveTheirOwnLimit() {
        var book = makeBook(count: 1, bytes: 100, parkedBytes: 50)
        var released: [String] = []
        for key in 1...3 {
            released += book.insert(Picture(), extra: "\(key)", cost: 30, for: key, now: Double(key)).map(\.extra)
            _ = book.park(key, in: Region(), slice: 0)
            released += book.evict().map(\.extra)
        }
        XCTAssertEqual(released, ["1", "2"])
        XCTAssertEqual(book.parkedCost, 30)
    }

    func testClosingAScopeKeepsWhatAnotherOneShows() {
        for (grace, orphaned, left) in [(5.0, true, [1, 2]), (0.0, false, [1])] {
            var book = makeBook(grace: grace)
            let both = Picture(), one = Picture()
            _ = book.insert(both, extra: "both", cost: 1, for: 1, now: 0)
            _ = book.insert(one, extra: "one", cost: 1, for: 2, now: 0)
            book.attach(both, to: 1, now: 1)
            book.attach(both, to: 2, now: 1)
            book.attach(one, to: 1, now: 1)
            let closed = book.close(scope: 1, now: 2)
            XCTAssertEqual(closed.orphaned, orphaned)
            XCTAssertEqual(closed.released.map(\.extra), orphaned ? [] : ["one"])
            XCTAssertEqual(keys(book), left)
            XCTAssertNil(book.entries[1]?.orphanedAt)
            let again = book.close(scope: 1, now: 3)
            XCTAssertTrue(again.released.isEmpty && !again.orphaned)
        }
    }

    func testShowingAPictureAgainSavesItFromTheGracePeriod() {
        var book = makeBook()
        let picture = Picture()
        _ = book.insert(picture, extra: "", cost: 1, for: 1, now: 0)
        book.attach(picture, to: 1, now: 0)
        _ = book.close(scope: 1, now: 10)
        XCTAssertEqual(book.entries[1]?.orphanedAt, 10)
        book.attach(picture, to: 2, now: 12)
        XCTAssertTrue(book.removeExpired(now: 16, isPurged: \.isPurged).isEmpty)
        _ = book.close(scope: 2, now: 16)
        XCTAssertEqual(book.removeExpired(now: 21, isPurged: \.isPurged).count, 1)
        XCTAssertTrue(book.isEmpty)
    }

    func testIdleAndPurgedPicturesExpire() {
        var book = makeBook()
        let purged = Region(), kept = Region()
        for key in 1...4 { _ = book.insert(Picture(), extra: "\(key)", cost: 1, for: key, now: key == 1 ? 0 : 50) }
        _ = book.park(2, in: purged, slice: 0)
        _ = book.park(3, in: kept, slice: 0)
        purged.isPurged = true
        XCTAssertEqual(book.removeExpired(now: 60, isPurged: \.isPurged).map(\.extra).sorted(), ["1", "2"])
        XCTAssertEqual(keys(book), [3, 4])
    }

    func testTheNextSweepComesWithTheEarliestDeadline() {
        var book = makeBook()
        func delay(_ now: TimeInterval, canPark: Bool = false) -> TimeInterval? {
            book.nextSweepDelay(now: now, isPurged: \.isPurged) { _ in canPark }
        }
        XCTAssertNil(delay(0))
        _ = book.insert(Picture(), extra: "", cost: 1, for: 1, now: 0)
        _ = book.insert(Picture(), extra: "", cost: 1, for: 2, now: 10)
        XCTAssertEqual(delay(10), 50)
        XCTAssertEqual(delay(10, canPark: true), 10)
        XCTAssertEqual(delay(200), 1)
    }

    func testOnlyTheSameGenerationIsRejected() {
        var book = makeBook()
        _ = book.insert(Picture(), extra: "", cost: 1, for: 1, now: 0)
        book.rejectParking(1, generation: 9)
        XCTAssertEqual(book.entries[1]?.isParkRejected, false)
        book.rejectParking(1, generation: 1)
        XCTAssertEqual(book.entries[1]?.isParkRejected, true)
    }

    func testRemovingAllStartsOver() {
        var book = makeBook()
        let picture = Picture()
        _ = book.insert(picture, extra: "", cost: 5, for: 1, now: 0)
        _ = book.insert(Picture(), extra: "", cost: 5, for: 2, now: 0)
        _ = book.park(2, in: Region(), slice: 0)
        XCTAssertEqual(book.removeAll().count, 2)
        XCTAssertTrue(book.isEmpty && !book.contains(picture))
        XCTAssertEqual([book.residentCost, book.parkedCost], [0, 0])
    }
}
