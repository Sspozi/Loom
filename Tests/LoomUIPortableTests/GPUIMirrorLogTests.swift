import XCTest
@testable import LoomUI

final class GPUIMirrorLogTests: XCTestCase {
    private final class Item {}

    private let layers = (0 ..< 3).map { _ in Item() }
    private let first = Item(), second = Item()
    private var log = GPUIMirrorLog()

    private func touch(_ layer: Int, _ parts: GPUILayerParts) { log.touch(ObjectIdentifier(layers[layer]), parts) }

    private func take(_ reader: Item) -> [String]? {
        log.take(ObjectIdentifier(reader))?.map { change in "\(layers.firstIndex { ObjectIdentifier($0) == change.id }!):\(change.parts.rawValue)" }
    }

    func testNothingIsKeptUntilSomebodyReads() {
        touch(0, .place)
        XCTAssertTrue(log.touched.isEmpty)
        XCTAssertNil(take(first))
        log.add(ObjectIdentifier(first))
        XCTAssertEqual(take(first), [])
    }

    func testChangesOfOneLayerInARowAreOneChange() {
        log.add(ObjectIdentifier(first))
        touch(0, .place)
        touch(0, .look)
        touch(1, .tree)
        touch(0, .place)
        XCTAssertEqual(take(first), ["0:3", "1:8", "0:1"])
    }

    func testAChangeAfterAReadIsNotAddedToWhatWasRead() {
        log.add(ObjectIdentifier(first))
        log.add(ObjectIdentifier(second))
        touch(0, .place)
        XCTAssertEqual(take(first), ["0:1"])
        touch(0, .look)
        XCTAssertEqual(take(first), ["0:2"])
        XCTAssertEqual(take(second), ["0:1", "0:2"])
    }

    func testAReaderThatJoinsLaterGetsOnlyLaterChanges() {
        log.add(ObjectIdentifier(first))
        touch(0, .place)
        log.add(ObjectIdentifier(second))
        touch(1, .contents)
        XCTAssertEqual(take(second), ["1:4"])
        XCTAssertEqual(take(first), ["0:1", "1:4"])
    }

    func testJoiningBetweenChangesToOneLayerSplitsTheUpdates() {
        log.add(ObjectIdentifier(first))
        touch(0, .place)
        log.add(ObjectIdentifier(second))
        touch(0, .look)
        touch(0, .contents)
        XCTAssertEqual(take(second), ["0:6"])
        XCTAssertEqual(take(first), ["0:1", "0:6"])
    }

    func testTheLogIsEmptyOnceEverybodyHasRead() {
        log.add(ObjectIdentifier(first))
        log.add(ObjectIdentifier(second))
        touch(0, .motion)
        _ = take(first)
        XCTAssertEqual(log.touched.count, 1)
        _ = take(second)
        XCTAssertTrue(log.touched.isEmpty)
        touch(1, .look)
        XCTAssertEqual(take(first), ["1:2"])
        XCTAssertEqual(take(second), ["1:2"])
    }

    func testTheLastReaderTakesTheLogWithIt() {
        log.add(ObjectIdentifier(first))
        touch(0, .place)
        log.remove(ObjectIdentifier(first))
        XCTAssertTrue(log.touched.isEmpty)
        XCTAssertNil(take(first))
        log.add(ObjectIdentifier(second))
        touch(0, .look)
        XCTAssertEqual(take(second), ["0:2"])
    }

    func testAReaderThatFallsTooFarBehindIsToldSoOnce() {
        log.add(ObjectIdentifier(first))
        log.add(ObjectIdentifier(second))
        for step in 0 ..< GPUIMirrorLog.capacity { touch(step % 2, .place) }
        XCTAssertEqual(take(second)?.count, GPUIMirrorLog.capacity)
        XCTAssertEqual(log.touched.count, GPUIMirrorLog.capacity)
        touch(2, .look)
        XCTAssertEqual(log.touched.count, GPUIMirrorLog.capacity / 2 + 1)
        XCTAssertNil(take(first))
        XCTAssertEqual(take(second), ["2:2"])
        touch(1, .tree)
        XCTAssertEqual(take(first), ["1:8"])
        XCTAssertEqual(take(second), ["1:8"])
    }

    func testWholeCoversEveryPart() {
        XCTAssertTrue(GPUILayerParts.whole.isSuperset(of: [.place, .look, .contents, .tree, .motion]))
    }
}
