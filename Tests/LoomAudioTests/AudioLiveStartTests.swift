import XCTest
import AVFoundation
import QuartzCore
@testable import LoomAudio

final class AudioLiveStartTests: XCTestCase {
    var engine: LoomAudioEngine!
    var session: LoomAudioSession!

    override func setUpWithError() throws {
        engine = LoomAudioEngine(offline: false)
        engine.engine.mainMixerNode.outputVolume = 0
        session = LoomAudioSession(engine: engine)
        guard session.attach(), wait(timeout: 2, until: { self.engine.outputIsRendering() }) else {
            throw XCTSkip("no audio output on this machine")
        }
        engine.engine.pause()
    }

    override func tearDown() {
        session?.close()
        engine?.engine.stop()
    }

    func tone() -> LoomAudioClip {
        let samples = (0..<24000).map { index -> Float in
            let phase = Double(index) * 2 * Double.pi * 440 / 48000
            return Float(sin(phase)) * 0.2
        }
        return .mono(name: "tone", samples: samples)
    }

    func wait(timeout: Double, until condition: () -> Bool) -> Bool {
        let deadline = CACurrentMediaTime() + timeout
        while !condition() {
            if CACurrentMediaTime() > deadline { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
        }
        return true
    }

    func testPlayAfterRestartDoesNotWaitForTheOutputOnTheMainThread() {
        let clip = tone()
        XCTAssertTrue(session.play(clip, key: "warm"))
        session.stop(key: "warm", fade: 0)
        engine.engine.pause()
        let began = CACurrentMediaTime()
        XCTAssertTrue(session.play(clip))
        let blocked = CACurrentMediaTime() - began
        XCTAssertLessThan(blocked, 0.025, "play() waited \(Int(blocked * 1000)) ms for the output's first cycle")
        XCTAssertTrue(wait(timeout: 2) { self.session.voices.contains { $0.active && $0.player.isPlaying } })
    }

    func testTheMainThreadStaysFreeUntilTheFirstSoundAfterARestartPlays() {
        var longest = 0.0
        func timed<T>(_ work: () -> T) -> T {
            let began = CACurrentMediaTime()
            defer { longest = max(longest, CACurrentMediaTime() - began) }
            return work()
        }
        XCTAssertTrue(timed { session.play(tone(), loop: true) })
        let deadline = CACurrentMediaTime() + 3
        while !timed({ session.voices.contains { $0.player.isPlaying } }), CACurrentMediaTime() < deadline {
            timed { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002)) }
        }
        XCTAssertTrue(session.voices.contains { $0.player.isPlaying })
        XCTAssertLessThan(longest, 0.1, "the main thread waited \(Int(longest * 1000)) ms")
    }

    func testStartWithdrawnBeforeTheOutputRendersNeverPlays() {
        XCTAssertTrue(session.play(tone(), key: "a"))
        session.stop(key: "a", fade: 0)
        XCTAssertTrue(wait(timeout: 2) { self.engine.outputIsRendering() })
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertFalse(session.voices.contains { $0.player.isPlaying })
    }

    func testPendingStartIsDroppedWhenTheEngineStops() {
        XCTAssertTrue(session.play(tone()))
        engine.driver.pause()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(engine.droppedStarts, 1)
        XCTAssertFalse(session.voices.contains { $0.player.isPlaying })
    }
}
