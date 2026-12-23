import AVFoundation
import QuartzCore
import XCTest
import LoomAudioPayload
import LoomCompiler
import LoomCore
@testable import LoomAudio
import LoomUI

private final class BigSounds: LoomAudioAssetSource {
    let audioAssetScope = UUID().uuidString
    private let big: Data
    private let small: Data
    var audioAllowed = true

    init() {
        func payload(_ frames: Int, _ frequency: Double) -> Data {
            LoomAudioPayload(sampleRate: 48000, channels: 1, frames: frames,
                             samples: (0..<frames).map { Float(sin(Double($0) * 2 * .pi * frequency / 48000)) * 0.4 }).encoded()
        }
        big = payload(144_000, 440)
        small = payload(4800, 880)
        precondition(big.count > LoomAudioLibrary.syncBuildBytes && small.count < LoomAudioLibrary.syncBuildBytes)
    }

    func audioPayloadData(named name: String) -> Data? { name.hasPrefix("big") ? big : name == "small" ? small : nil }
}

final class AudioLostSoundTests: XCTestCase {
    private var engine: LoomAudioEngine!
    private var view: LoomView!
    private var plugin: LoomAudioPlugin!

    private func open(_ source: String = "Text(\"Sound\")") throws {
        engine = LoomAudioEngine(offline: true)
        view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app)
        view.sounds = BigSounds()
        plugin = LoomAudioPlugin.attach(to: view, engine: engine)
    }

    override func tearDown() {
        if let plugin, let view { plugin.detach(view) }
        engine?.engine.stop()
        plugin = nil
        view = nil
        engine = nil
    }

    private func call(_ name: String, _ args: Value...) { plugin.perform(name, args) }

    private func settle() {
        let loaded = expectation(description: "loads finished")
        LoomAudioLibrary.buildQueue.async { DispatchQueue.main.async { loaded.fulfill() } }
        wait(for: [loaded], timeout: 5)
    }

    private var loops: [String] { plugin.session.voices.filter { $0.active && $0.loop }.compactMap { $0.clip?.name } }

    func testStoppingALoopThatIsStillLoadingKeepsItSilent() throws {
        for stop in ["audio.stop", "audio.stopAll"] {
            try open()
            call("audio.start", .string("k"), .string("big"))
            XCTAssertEqual(loops, [])
            if stop == "audio.stop" { call(stop, .string("k")) } else { call(stop) }
            settle()
            XCTAssertEqual(loops, [], stop)
            tearDown()
        }
    }

    func testRevokingAudioStopsPlayingAndLoadingMusic() throws {
        try open()
        call("audio.music", .string("small"))
        XCTAssertEqual(plugin.session.currentMusic, "small")
        call("audio.music", .string("big"))
        (view.sounds as? BigSounds)?.audioAllowed = false
        plugin.watch()
        XCTAssertEqual(plugin.session.currentMusic, "")
        settle()
        XCTAssertEqual(plugin.session.currentMusic, "")
    }

    func testADeclaredLoopPlaysAgainWhenAudioIsAllowedAgain() throws {
        try open("""
        import audio
        Text("Hum").sound("small", loop: true)
        """)
        view.updateNow()
        plugin.didRender(view)
        XCTAssertEqual(loops, ["small"])
        (view.sounds as? BigSounds)?.audioAllowed = false
        plugin.watch()
        XCTAssertEqual(loops, [])
        (view.sounds as? BigSounds)?.audioAllowed = true
        plugin.didRender(view)
        XCTAssertEqual(loops, ["small"])
    }

    func testTheNewestStartOfAKeyWins() throws {
        try open()
        call("audio.start", .string("k"), .string("big"))
        call("audio.start", .string("k"), .string("small"))
        XCTAssertEqual(loops, ["small"])
        settle()
        XCTAssertEqual(loops, ["small"])
    }

    func testOnlyLatePositionalEffectsExpireDuringASharedLoad() throws {
        try open("VStack { Text(\"Hero\").id(\"hero\") }")
        view.updateNow()
        func playEffects(volume: Double) {
            call("audio.playAt", .string("big"), .list([.int(100), .int(50)]), .double(volume))
            call("audio.playOn", .string("hero"), .string("big"), .double(volume))
        }

        playEffects(volume: 0.25)
        call("audio.start", .string("engine"), .string("big"))
        XCTAssertTrue(engine.pump(frames: 24_000))
        playEffects(volume: 0.75)
        settle()

        let effects = plugin.session.voices.filter { $0.active && !$0.loop }
        XCTAssertEqual(effects.map(\.volume), [0.75, 0.75])
        XCTAssertEqual(loops, ["big"])
    }

    func testAnEmitterThatFinishesLoadingUsesItsCurrentVolume() throws {
        try open("state v = 0.9\nText(\"Engine\").sound(\"big\", loop: true, volume: v, pitch: 2 - v, spatial: false)")
        view.updateNow()
        plugin.didRender(view)
        view.runtime.set("v", .double(0.2))
        view.updateNow()
        plugin.didRender(view)
        settle()
        let voice = try XCTUnwrap(plugin.session.voices.first { $0.active && $0.loop })
        XCTAssertEqual(voice.volume, 0.2, accuracy: 0.001)
        XCTAssertEqual(voice.pitch, 1.8, accuracy: 0.001)
    }

    func testALoopingEmitterFadesForItsConfiguredTimeWhenTheViewGoesAway() throws {
        try open("""
        state show = true
        VStack {
            if show { Text("Sound").sound("builtin:coin", loop: true, spatial: false, fade: 2) }
        }
        """)
        view.updateNow()
        plugin.didRender(view)
        let voice = try XCTUnwrap(plugin.session.voices.first { $0.active && $0.loop })
        view.runtime.set("show", .bool(false))
        view.updateNow()
        plugin.didRender(view)
        XCTAssertTrue(voice.fading)
        XCTAssertEqual(voice.ends - engine.now, 2, accuracy: 0.01)
    }

    func testASetWhileALoopLoadsIsKept() throws {
        try open()
        call("audio.start", .string("k"), .string("big"), .double(1), .double(1))
        call("audio.set", .string("k"), .double(0.3), .double(1.5))
        settle()
        let voice = try XCTUnwrap(plugin.session.voices.first { $0.active && $0.loop })
        XCTAssertEqual(voice.volume, 0.3, accuracy: 0.001)
        XCTAssertEqual(voice.pitch, 1.5, accuracy: 0.001)
    }

    func testAReleasedSessionLeavesNothingInTheEngine() {
        engine = LoomAudioEngine(offline: true)
        let before = engine.sessionCount
        for _ in 0..<20 { LoomAudioSession(engine: engine).close() }
        XCTAssertEqual(engine.sessionCount, before)
    }
}

final class AudioSharedEngineTests: XCTestCase {
    private var engine: LoomAudioEngine!
    private var first: LoomAudioSession!
    private var second: LoomAudioSession!

    override func setUpWithError() throws {
        engine = LoomAudioEngine(offline: false)
        engine.engine.mainMixerNode.outputVolume = 0
        engine.idleStopSeconds = 0.1
        first = LoomAudioSession(engine: engine)
        second = LoomAudioSession(engine: engine)
        guard first.attach(), wait(2, { self.engine.outputIsRendering() }) else { throw XCTSkip("no audio output on this machine") }
    }

    override func tearDown() {
        first?.close()
        second?.close()
        engine?.engine.stop()
    }

    private func wait(_ timeout: Double, _ condition: () -> Bool) -> Bool {
        let deadline = CACurrentMediaTime() + timeout
        while !condition() {
            if CACurrentMediaTime() > deadline { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
        }
        return true
    }

    private func level(of session: LoomAudioSession) -> Float {
        var peak: Float = 0
        let heard = DispatchSemaphore(value: 0)
        session.mixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            if let samples = buffer.floatChannelData?[0] {
                for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(samples[i])) }
            }
            heard.signal()
        }
        let arrived = heard.wait(timeout: .now() + 0.2) == .success
        session.mixer.removeTap(onBus: 0)
        return arrived ? peak : 0
    }

    private func pass(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    private func tone(_ seconds: Double) -> LoomAudioClip {
        let samples = (0..<Int(seconds * 48000)).map { index -> Float in
            let phase = Double(index) * 2 * Double.pi * 440 / 48000
            return Float(sin(phase)) * 0.2
        }
        return .mono(name: "tone\(seconds)", samples: samples)
    }

    func testAnIdleSessionDoesNotStopAnothersLoop() {
        XCTAssertTrue(first.play(tone(0.5), loop: true))
        XCTAssertTrue(second.play(tone(0.02)))
        pass(0.15)
        second.reapIdle()
        pass(0.4)
        XCTAssertTrue(engine.isRunning)
        XCTAssertTrue(first.voices.contains { $0.active && $0.player.isPlaying })
    }

    func testClosingTheLastPlayingSessionStopsTheEngine() {
        XCTAssertTrue(first.play(tone(0.5), loop: true))
        second.reapIdle()
        first.close()
        XCTAssertTrue(wait(1) { !self.engine.isRunning })
    }

    func testPausingTheLastPlayingSessionStopsTheEngineUntilItResumes() {
        XCTAssertTrue(first.play(tone(0.5), loop: true))
        XCTAssertTrue(wait(2) { self.level(of: self.first) > 0.05 })
        first.setUserPaused(true)
        XCTAssertTrue(wait(1) { !self.engine.isRunning })
        first.setUserPaused(false)
        XCTAssertTrue(wait(2) { self.level(of: self.first) > 0.05 })
    }

    func testMusicThatFadesOutKeepsTheEngine() {
        first.playMusic(tone(0.5), fade: 0)
        XCTAssertTrue(wait(2) { self.level(of: self.first) > 0.05 })
        first.stopMusic(fade: 0.6)
        first.reapIdle()
        pass(0.3)
        XCTAssertTrue(engine.isRunning)
        pass(0.4)
        first.update()
        first.reapIdle()
        XCTAssertTrue(wait(1) { !self.engine.isRunning })
    }

    func testSoundsReturnAfterAConfigurationChange() {
        XCTAssertTrue(first.play(tone(0.5), loop: true))
        second.playMusic(tone(0.4), fade: 0)
        XCTAssertTrue(wait(2) { self.level(of: self.first) > 0.05 && self.level(of: self.second) > 0.05 })
        engine.engine.stop()
        engine.reconfigure()
        XCTAssertTrue(wait(2) { self.level(of: self.first) > 0.05 && self.level(of: self.second) > 0.05 })
    }

    func testAnEngineThatIsAlreadyRestartedStillBringsOlderSoundsBack() {
        XCTAssertTrue(first.play(tone(0.5), loop: true))
        XCTAssertTrue(wait(2) { self.level(of: self.first) > 0.05 })
        engine.engine.stop()
        XCTAssertTrue(second.play(tone(1.5)))
        let newer = second.voices.first { $0.active }?.serial
        engine.reconfigure()
        XCTAssertTrue(wait(2) { self.level(of: self.first) > 0.05 && self.level(of: self.second) > 0.05 })
        XCTAssertEqual(second.voices.first { $0.active }?.serial, newer, "a sound started after the restart is left alone")
    }

    func testALoopWhoseEngineStopsBeforeTheFirstRenderStartsLater() {
        engine.driver.pause()
        XCTAssertTrue(first.play(tone(0.5), loop: true))
        engine.driver.pause()
        XCTAssertTrue(wait(3) { self.first.voices.contains { $0.active && $0.player.isPlaying } })
        XCTAssertTrue(engine.isRunning)
    }
}
