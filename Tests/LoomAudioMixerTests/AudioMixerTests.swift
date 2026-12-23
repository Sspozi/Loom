import Foundation
import LoomAudioPayload
@testable import LoomAudio
import LoomUI
import XCTest

private final class SlowOutput: LoomAudioDevice {
    var isRendering = false
    func start() -> Bool { true }
    func pause() {}
}

final class AudioMixerTests: XCTestCase {
    private let mixer = LoomAudioMixer(offline: true)
    private lazy var engine = LoomAudioEngine(offline: true, driver: mixer)
    private lazy var session = LoomAudioSession(engine: engine)

    private func render(_ seconds: Double) -> (left: [Float], right: [Float]) {
        var left: [Float] = [], right: [Float] = []
        var remaining = Int(seconds * LoomAudioEngine.sampleRate)
        while remaining > 0 {
            let count = min(LoomAudioEngine.offlineChunk, remaining)
            XCTAssertTrue(engine.pump(frames: count))
            for index in 0..<count {
                left.append(mixer.rendered[index * 2])
                right.append(mixer.rendered[index * 2 + 1])
            }
            session.update()
            remaining -= count
        }
        return (left, right)
    }

    private func level(_ samples: [Float]) -> Float {
        (samples.reduce(0) { $0 + $1 * $1 } / Float(max(1, samples.count))).squareRoot()
    }

    private func crossings(_ samples: [Float]) -> Int { zip(samples, samples.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count }

    private func tone(_ name: String = "tone", hertz: Double = 440, seconds: Double = 1, rate: Int = 48000, amplitude: Float = 0.5) -> LoomAudioClip {
        let samples = (0..<Int(seconds * Double(rate))).map { amplitude * Float(sin(2 * .pi * hertz * Double($0) / Double(rate))) }
        return LoomAudioClip(name: name, samples: samples, channels: 1, sourceRate: rate)
    }

    func testASoundPlaysOnBothSidesAndEnds() {
        XCTAssertTrue(session.play(tone(seconds: 0.5)))
        let sound = render(0.5)
        XCTAssertEqual(level(sound.left), 0.354, accuracy: 0.01)
        XCTAssertEqual(sound.left, sound.right)
        XCTAssertEqual(level(render(0.2).left), 0, accuracy: 0.001)
        XCTAssertEqual(session.activeVoices, 0)
    }

    func testAClipAtAnotherRateKeepsItsPitchAndLength() {
        session.play(tone(hertz: 1000, rate: 22050))
        let sound = render(1.1).left
        XCTAssertEqual(crossings(sound), 1000, accuracy: 2)
        XCTAssertEqual(level(Array(sound[4800..<43200])), 0.354, accuracy: 0.01)
        XCTAssertEqual(level(Array(sound[48100...])), 0, accuracy: 0.001)
    }

    func testPitchChangesTheFrequencyAndTheLength() {
        session.play(tone(hertz: 500), pitch: 2)
        let sound = render(1).left
        XCTAssertEqual(crossings(Array(sound[..<24000])), 500, accuracy: 2)
        XCTAssertEqual(level(Array(sound[24100...])), 0, accuracy: 0.001)
    }

    func testPanMovesASoundToOneSide() {
        session.play(tone(), pan: 1)
        let sound = render(0.2)
        XCTAssertEqual(level(sound.left), 0, accuracy: 0.001)
        XCTAssertEqual(level(sound.right), 0.354, accuracy: 0.01)
    }

    func testAPositionalSoundFollowsTheListener() {
        session.setListener3D(LoomAudioListener(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0)))
        session.play(tone("near", seconds: 2), at: SIMD3(1, 0, 0), spatial3D: true)
        let right = render(0.2)
        XCTAssertGreaterThan(level(right.right), 0.3)
        XCTAssertLessThan(level(right.left), 0.01)
        session.setListener3D(LoomAudioListener(position: SIMD3(5, 0, 0), forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0)))
        _ = render(0.05)
        let left = render(0.2)
        XCTAssertLessThan(level(left.right), 0.01)
        XCTAssertEqual(level(left.left), 0.354 / 4, accuracy: 0.01)
    }

    func testALoopHasNoGapOrClick() {
        session.play(tone(hertz: 480, seconds: 0.1), key: "loop", loop: true)
        let sound = render(1).left
        let largest = zip(sound, sound.dropFirst()).map { abs($1 - $0) }.max() ?? 1
        XCTAssertLessThan(largest, 0.5 * 2 * .pi * 480 / 48000 * 1.05)
        XCTAssertEqual(level(sound), 0.354, accuracy: 0.005)
        session.stop(key: "loop", fade: 0.1)
        _ = render(0.2)
        XCTAssertEqual(level(render(0.1).left), 0)
        XCTAssertFalse(session.isPlaying("loop"))
    }

    func testMusicCrossfades() {
        session.playMusic(tone("first", hertz: 300, seconds: 4), fade: 0)
        XCTAssertEqual(level(render(0.2).left), 0.354, accuracy: 0.01)
        session.playMusic(tone("second", hertz: 900, seconds: 4), fade: 0.5)
        _ = render(0.6)
        let after = render(0.5).left
        XCTAssertEqual(crossings(after), 450, accuracy: 2)
        XCTAssertEqual(level(after), 0.354, accuracy: 0.01)
        XCTAssertEqual(session.currentMusic, "second")
    }

    func testPauseKeepsThePlaceOfASound() {
        session.play(tone(seconds: 0.4))
        _ = render(0.2)
        session.setUserPaused(true)
        XCTAssertEqual(level(render(1).left), 0)
        session.setUserPaused(false)
        XCTAssertGreaterThan(level(render(0.15).left), 0.3)
        _ = render(0.1)
        XCTAssertEqual(level(render(0.1).left), 0, accuracy: 0.001)
    }

    func testManySoundsStayInRange() {
        for index in 0..<16 { session.play(tone("t\(index)", amplitude: 0.9), limit: 16) }
        let sound = render(0.2).left
        XCTAssertLessThanOrEqual(sound.map(abs).max() ?? 2, 1)
        session.close()
        XCTAssertEqual(level(render(0.1).left), 0)
    }

    private func withSlowOutput(_ body: (SlowOutput, LoomAudioSession) -> Void) {
        let output = SlowOutput()
        LoomAudioMixer.makeDevice = { _ in output }
        defer { LoomAudioMixer.makeDevice = nil }
        let session = LoomAudioSession(engine: LoomAudioEngine(offline: false, driver: LoomAudioMixer(offline: false)))
        body(output, session)
        session.close()
    }

    private func pass(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
    }

    private func playing(_ session: LoomAudioSession) -> [String] {
        (session.voices + session.decks).filter { $0.player.isPlaying }.compactMap { $0.clip?.name }
    }

    func testSoundsThatWaitForASlowOutputPlayWhole() {
        withSlowOutput { output, session in
            XCTAssertTrue(session.play(tone("shot", seconds: 0.3)))
            session.playMusic(tone("song", seconds: 0.3), fade: 0, loop: false)
            pass(0.6)
            session.reapIdle()
            output.isRendering = true
            pass(2) { !playing(session).isEmpty }
            session.reapIdle()
            XCTAssertEqual(playing(session), ["shot", "song"])
            XCTAssertEqual(session.decks[session.deck].began, session.engine.now, accuracy: 0.25)
            pass(2) {
                session.reapIdle()
                return playing(session).isEmpty
            }
            XCTAssertEqual(playing(session), [])
            XCTAssertFalse(session.hasActivity)
        }
    }

    func testAPauseDuringTheWaitCountsOnce() {
        withSlowOutput { output, session in
            session.play(tone("shot", seconds: 2))
            pass(0.3)
            session.setUserPaused(true)
            pass(0.6)
            session.setUserPaused(false)
            pass(0.3)
            output.isRendering = true
            pass(2) { !playing(session).isEmpty }
            XCTAssertEqual(playing(session), ["shot"])
            XCTAssertEqual(session.voices[0].ends - session.engine.now, 2.05, accuracy: 0.2)
        }
    }

    func testALoopStoppedDuringTheWaitEndsWithoutTheOutput() {
        withSlowOutput { output, session in
            session.play(tone("engine"), key: "engine", loop: true)
            pass(0.05)
            session.stop(key: "engine", fade: 0.1)
            pass(0.3)
            session.reapIdle()
            XCTAssertFalse(session.hasActivity)
            output.isRendering = true
            pass(0.1)
            XCTAssertEqual(playing(session), [])
        }
    }

    func testAOneShotIsDroppedWhenTheOutputStaysSilent() {
        withSlowOutput { _, session in
            session.play(tone("shot", seconds: 0.1))
            pass(4) { session.engine.droppedStarts == 1 }
            XCTAssertEqual(session.engine.droppedStarts, 1)
            pass(2) { !session.hasActivity }
            XCTAssertFalse(session.hasActivity)
        }
    }

    private func loseOutput(_ session: LoomAudioSession) {
        (session.engine.driver as? LoomAudioMixer)?.deviceLost()
    }

    func testALostOutputKeepsAOneShotOnlyWhileItWaits() {
        withSlowOutput { output, session in
            session.play(tone("shot", seconds: 0.5))
            session.play(tone("engine"), key: "engine", loop: true)
            session.playMusic(tone("song"), fade: 0)
            pass(0.3)
            loseOutput(session)
            output.isRendering = true
            pass(2) { playing(session).count == 3 }
            XCTAssertEqual(playing(session), ["shot", "engine", "song"])
            loseOutput(session)
            pass(0.1)
            XCTAssertEqual(playing(session), ["engine", "song"])
        }
    }

    func testALostOutputDoesNotExtendTheWaitOfAOneShot() {
        withSlowOutput { _, session in
            session.play(tone("shot", seconds: 0.1))
            pass(1.2)
            loseOutput(session)
            XCTAssertEqual(session.activeVoices, 1)
            pass(1.4) { session.engine.droppedStarts == 1 }
            XCTAssertEqual(session.engine.droppedStarts, 1)
        }
    }

    func testAPausedOrClosedSessionKeepsNoOneShotWhenTheOutputIsLost() {
        for close in [false, true] {
            withSlowOutput { output, session in
                session.play(tone("shot", seconds: 0.5))
                pass(0.1)
                if close { session.close() } else { session.setUserPaused(true) }
                loseOutput(session)
                session.setUserPaused(false)
                output.isRendering = true
                pass(0.2)
                XCTAssertEqual(playing(session), [])
                XCTAssertEqual(session.activeVoices, 0)
            }
        }
    }

    func testWithoutADeviceSoundsAreSilentAndLoopsStayWanted() {
        let live = LoomAudioEngine(offline: false, driver: LoomAudioMixer(offline: false))
        let session = LoomAudioSession(engine: live)
        XCTAssertFalse(session.play(tone()))
        XCTAssertFalse(live.isRunning)
        session.close()
    }
}
