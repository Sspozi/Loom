@testable import LoomAudio
import XCTest

final class AudioStreamPlanTests: XCTestCase {
    func testInputsHandOutTheHighestBusOfEachBlockFirst() {
        var inputs = LoomAudioInputs(count: 2)
        XCTAssertEqual([inputs.takeHighest(), inputs.takeHighest()], [1, 0])
        XCTAssertTrue(inputs.isFull)
        XCTAssertEqual([inputs.takeHighest(), inputs.takeHighest()], [3, 2])
        inputs.giveBack(1)
        XCTAssertFalse(inputs.isFull)
        XCTAssertEqual(inputs.takeHighest(), 1)
    }

    private func read(_ head: inout LoomAudioReadHead, _ room: Int, times: Int) -> [Range<Int>?] {
        (0..<times).map { _ in head.take(room) }
    }

    func testASoundIsReadToItsEndOnce() {
        var head = LoomAudioReadHead(frames: 10, rate: 10, loop: false, from: 0.2)
        XCTAssertNil(head.take(0))
        XCTAssertEqual(read(&head, 5, times: 3), [2..<7, 7..<10, nil])
    }

    func testALoopGoesBackToTheStart() {
        var head = LoomAudioReadHead(frames: 10, rate: 10, loop: true, from: 0.8)
        XCTAssertEqual(read(&head, 6, times: 4), [8..<10, 0..<6, 6..<10, 0..<6])
        var late = LoomAudioReadHead(frames: 10, rate: 10, loop: true, from: 5)
        XCTAssertEqual(late.take(4), 0..<4)
        var early = LoomAudioReadHead(frames: 10, rate: 10, loop: false, from: -1)
        XCTAssertEqual(early.take(4), 0..<4)
        var empty = LoomAudioReadHead(frames: 0, rate: 10, loop: true, from: 0)
        XCTAssertNil(empty.take(4))
    }
}
