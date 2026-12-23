import XCTest
import LoomCore

final class MediaDustPlaybackTests: XCTestCase {
    private struct Steps: RandomNumberGenerator {
        var value: UInt64 = 0
        mutating func next() -> UInt64 {
            value = value &+ 0x9E37_79B9_7F4A_7C15
            return value
        }
    }

    func testDustStopsOnlyAfterItsFadeOutEnded() {
        var playback = MediaDustPlayback()
        XCTAssertFalse(playback.frozen)
        XCTAssertEqual(playback.setRevealed(true, animated: true), .fadeOut(duration: 0.3, stopsAfter: 0.35))
        XCTAssertTrue(playback.revealed)
        XCTAssertFalse(playback.frozen)
        XCTAssertTrue(playback.fadeEnded(playback.generation))
        XCTAssertTrue(playback.frozen)
        XCTAssertEqual(playback.setRevealed(false, animated: true), .fadeIn(duration: 0.4))
        XCTAssertFalse(playback.revealed)
        XCTAssertFalse(playback.frozen)
    }

    func testATimerOfAnOlderFadeDoesNotStopTheDust() {
        var playback = MediaDustPlayback()
        _ = playback.setRevealed(true, animated: true)
        let first = playback.generation
        _ = playback.setRevealed(false, animated: true)
        XCTAssertFalse(playback.fadeEnded(playback.generation))
        _ = playback.setRevealed(true, animated: true)
        XCTAssertFalse(playback.fadeEnded(first))
        XCTAssertFalse(playback.frozen)
        XCTAssertTrue(playback.fadeEnded(playback.generation))
        XCTAssertTrue(playback.frozen)
    }

    func testARepeatedRevealKeepsItsTimer() {
        var playback = MediaDustPlayback()
        XCTAssertEqual(playback.setRevealed(false, animated: true), .none)
        _ = playback.setRevealed(true, animated: true)
        let fade = playback.generation
        XCTAssertEqual(playback.setRevealed(true, animated: false), .none)
        XCTAssertEqual(playback.generation, fade)
        XCTAssertTrue(playback.fadeEnded(fade))
    }

    func testAChangeWithoutAnimationStopsOrStartsTheDustAtOnce() {
        var playback = MediaDustPlayback()
        XCTAssertEqual(playback.setRevealed(true, animated: false), .cut(opacity: 0))
        XCTAssertTrue(playback.frozen)
        XCTAssertEqual(playback.setRevealed(false, animated: false), .cut(opacity: 1))
        XCTAssertFalse(playback.frozen)
    }

    func testAHiddenWindowStopsTheDustUntilItReturns() {
        var playback = MediaDustPlayback()
        XCTAssertFalse(playback.freezeWindow(false))
        XCTAssertTrue(playback.freezeWindow(true))
        XCTAssertFalse(playback.freezeWindow(true))
        XCTAssertTrue(playback.windowFrozen)
        XCTAssertTrue(playback.frozen)
        XCTAssertTrue(playback.freezeWindow(false))
        XCTAssertFalse(playback.frozen)
        _ = playback.setRevealed(true, animated: false)
        XCTAssertTrue(playback.freezeWindow(true))
        XCTAssertTrue(playback.freezeWindow(false))
        XCTAssertTrue(playback.frozen)
    }

    func testTheDustWandersInsideItsMargins() {
        var random = Steps()
        let positions = MediaDustWander.positions(in: CGSize(width: 200, height: 100), share: 0.2, using: &random)
        XCTAssertEqual(positions.count, 35)
        XCTAssertTrue(positions.allSatisfy { (40 ..< 160).contains($0.x) && (20 ..< 80).contains($0.y) })
        XCTAssertLessThan(positions.map(\.x).min() ?? 200, 50)
        XCTAssertGreaterThan(positions.map(\.x).max() ?? 0, 150)
        XCTAssertLessThan(positions.map(\.y).min() ?? 100, 25)
        XCTAssertGreaterThan(positions.map(\.y).max() ?? 0, 75)
    }

    func testDustWithoutRoomToWanderStaysInTheMiddle() {
        var random = Steps()
        for position in MediaDustWander.positions(in: CGSize(width: 200, height: 100), share: 0.5, using: &random) {
            XCTAssertEqual(position, CGPoint(x: 100, y: 50))
        }
        XCTAssertEqual(random.value, 0)
        XCTAssertEqual(MediaDustWander.positions(in: CGSize(width: 0, height: 40), share: 0.1, using: &random).map(\.x), Array(repeating: 0, count: 35))
    }
}
