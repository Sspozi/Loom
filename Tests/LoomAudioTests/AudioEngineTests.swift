import XCTest
import AVFoundation
import simd
import LoomCompiler
import LoomCore
@testable import LoomAudio
import LoomAudioPayload
import LoomUI

final class AudioEngineTests: XCTestCase {
    var engine: LoomAudioEngine!
    var session: LoomAudioSession!

    override func setUp() {
        engine = LoomAudioEngine(offline: true)
        session = LoomAudioSession(engine: engine)
    }

    override func tearDown() {
        session.close()
        engine.engine.stop()
    }

    func tone(_ seconds: Double, freq: Double = 440, amp: Float = 0.5) -> LoomAudioClip {
        let n = Int(seconds * 48000)
        return .mono(name: "tone\(freq)", samples: (0..<n).map { Float(sin(Double($0) * 2 * .pi * freq / 48000)) * amp })
    }

    func rms(_ b: AVAudioPCMBuffer, channel: Int, from: Int = 0, to: Int? = nil) -> Float {
        let data = b.floatChannelData![channel]
        let end = min(to ?? Int(b.frameLength), Int(b.frameLength))
        guard end > from else { return 0 }
        var s: Float = 0
        for i in from..<end { s += data[i] * data[i] }
        return (s / Float(end - from)).squareRoot()
    }

    func render(_ seconds: Double) -> AVAudioPCMBuffer {
        let b = engine.render(frames: Int(seconds * 48000))!
        session.update()
        return b
    }

    func inputBus(_ node: AVAudioNode) -> AVAudioNodeBus? {
        engine.engine.outputConnectionPoints(for: node, outputBus: 0).first?.bus
    }

    func inputBus(_ player: LoomAudioPlayer) -> AVAudioNodeBus? { (player as? LoomAudioNodePlayer).flatMap { inputBus($0.node) } }

    func testAMixerInUseNeverGetsAHigherInputBus() {
        session.settings.maxVoices = 40
        let clip = tone(0.5)
        for i in 0..<40 { session.play(clip, pitch: i % 3 == 2 ? 1.3 : 1, loop: true, limit: 40) }
        session.playMusic(tone(0.5, freq: 220), fade: 0)
        let other = LoomAudioSession(engine: engine)
        defer { other.close() }
        other.playMusic(tone(0.5, freq: 330), fade: 0)
        other.play(clip, loop: true)

        XCTAssertEqual(session.voices.count, LoomAudioSession.voiceLimit)
        let flat = session.voices.filter { !$0.spatial }.compactMap { inputBus($0.player) }
        let spatial = session.voices.filter(\.spatial).compactMap { inputBus($0.player) }
        let environment = session.environment.flatMap { inputBus($0) }
        XCTAssertEqual(flat.count + spatial.count, LoomAudioSession.voiceLimit)
        XCTAssertEqual((flat + [environment].compactMap { $0 }).max(), flat.first)
        XCTAssertEqual(spatial.max(), spatial.first)
        for sounding in [session!, other] {
            let decks = sounding.decks.compactMap { inputBus($0.player) }
            XCTAssertEqual(decks.count, LoomAudioSession.deckCount)
            XCTAssertEqual(decks.max(), decks.first)
        }
        XCTAssertGreaterThan(inputBus(session.effects)!, inputBus(session.musicMixer)!)
        XCTAssertGreaterThan(inputBus(other.musicMixer)!, inputBus(other.effects)!)
        XCTAssertGreaterThan(inputBus(session.mixer)!, inputBus(other.mixer)!)
    }

    func testDurationReadsHostPayloadOnceAndReusesDecodedClip() throws {
        final class Source: LoomAudioAssetSource {
            let audioAssetScope = UUID().uuidString
            let payload = LoomAudioPayload(sampleRate: 48000, channels: 1, frames: 48000,
                                          samples: Array(repeating: 0, count: 48000)).encoded()
            var reads = 0
            var available = true

            func audioPayloadData(named name: String) -> Data? {
                reads += 1
                if name == "long" { return Data(count: LoomAudioLibrary.syncBuildBytes + 1) }
                return available ? payload : nil
            }
        }

        let source = Source()
        let document = try LoomCompiler.compile("Text(\"Sound\")")
        let view = LoomView(document: document, trust: .app)
        view.sounds = source
        let plugin = LoomAudioPlugin.attach(to: view, engine: engine)
        defer { plugin.detach(view) }

        XCTAssertEqual(plugin.query("audio.duration", [.string("chime")]), .double(1))
        XCTAssertEqual(source.reads, 1)
        XCTAssertEqual(plugin.query("audio.duration", [.string("chime")]), .double(1))
        XCTAssertEqual(source.reads, 1)

        XCTAssertEqual(plugin.query("audio.duration", [.string("long")]), .null)
        XCTAssertEqual(source.reads, 2)
        source.available = false
        XCTAssertEqual(plugin.query("audio.duration", [.string("late")]), .null)
        source.available = true
        XCTAssertEqual(plugin.query("audio.duration", [.string("late")]), .double(1))
        XCTAssertEqual(source.reads, 4)
    }

    func testAudioConfigurationFollowsViewChangesWithAndWithoutEmitters() throws {
        for withEmitter in [false, true] {
            let emitter = withEmitter ? ".sound(\"builtin:coin\", trigger: hits, spatial: false)" : ""
            let source = """
            import audio
            state settingsVisible = true
            state hits = 0
            on hideSettings() { settingsVisible = false }
            on hit() { hits += 1 }
            VStack {
                if settingsVisible {
                    Text("Audio settings").audio(volume: 0.25)
                }
                Text("Room \\(hits)")\(emitter)
            }
            """
            let document = try Document(data: LoomCompiler.compile(source).encoded())
            let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
            let plugin = LoomAudioPlugin.attach(to: view, engine: engine)
            defer { plugin.detach(view) }
            view.updateNow()
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.settings.master, 0.25)
            XCTAssertEqual(plugin.session.stats.plays, 0)

            XCTAssertTrue(view.handle("hit"))
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.settings.master, 0.25)
            XCTAssertEqual(plugin.session.stats.plays, withEmitter ? 1 : 0)

            XCTAssertTrue(view.handle("hideSettings"))
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.settings.master, 1)
            XCTAssertEqual(plugin.session.stats.plays, withEmitter ? 1 : 0)
        }
    }

    func testHugeVoiceCountsAreClampedToTheTrustLimit() throws {
        let source = """
        import audio
        state many = pow(10, 30)
        state hits = 0
        on hit() { hits += 1 }
        VStack {
            Text("Settings").audio(voices: many)
            Text("Room \\(hits)").sound("builtin:coin", trigger: hits, voices: many, spatial: false)
        }
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
        let plugin = LoomAudioPlugin.attach(to: view, engine: engine)
        defer { plugin.detach(view) }
        view.updateNow()
        plugin.didRender(view)
        XCTAssertEqual(plugin.session.settings.maxVoices, LoomAudio.maxVoices[.app])
        XCTAssertTrue(view.handle("hit"))
        plugin.didRender(view)
        XCTAssertEqual(plugin.session.stats.plays, 1)
    }

    func testPublicTrustLimitsKeepTheirValues() {
        XCTAssertEqual(LoomAudio.maxVoices, [.untrusted: 4, .user: 16, .app: 32])
        XCTAssertEqual(LoomAudio.maxVolume, [.untrusted: 0.5, .user: 1, .app: 1])
        XCTAssertEqual(LoomAudio.maxEmitters, [.untrusted: 8, .user: 64, .app: 256])
        XCTAssertEqual(LoomAudioEngine.sampleRate, 48000)
    }

    func testNaNDeclaredVolumeStaysFiniteAfterAudioVolume() throws {
        let source = """
        import audio
        state level = "nan"
        Text("Music").audio(volume: level)
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
        let plugin = LoomAudioPlugin.attach(to: view, engine: engine)
        defer { plugin.detach(view) }
        view.updateNow()
        plugin.didRender(view)
        XCTAssertEqual(plugin.session.settings.master, 1)
        plugin.perform("audio.volume", [.string("effects"), .double(0.5)])
        XCTAssertEqual(plugin.session.settings.master, 1)
        XCTAssertEqual(plugin.session.settings.effects, 0.5)
    }

    func testAudioConfigurationKeepsImperativeMusicUntilDeclaredTrackChanges() throws {
        let names = (0..<3).map { "track\($0)-\(UUID().uuidString)" }
        for name in names { LoomAudio.register(name: name, clip: .mono(name: name, samples: [Float](repeating: 0.25, count: 4800))) }
        defer { names.forEach(LoomAudio.unregister) }
        let source = """
        import audio
        state track = "\(names[0])"
        state level = 1.0
        state held = false
        on lower() { level = level / 2 }
        on hold() { held = !held }
        on next() { track = "\(names[2])" }
        Text("Music").audio(music: track, musicVolume: level, crossfade: 0, paused: held)
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        for imperative in [names[1], ""] {
            let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
            let plugin = LoomAudioPlugin.attach(to: view, engine: engine)
            defer { plugin.detach(view) }
            view.updateNow()
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.currentMusic, names[0])

            if imperative.isEmpty {
                plugin.perform("audio.stopMusic", [.double(0)])
            } else {
                plugin.perform("audio.music", [.string(imperative), .double(0)])
            }
            XCTAssertEqual(plugin.session.currentMusic, imperative)

            XCTAssertTrue(view.handle("lower"))
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.settings.music, 0.5)
            XCTAssertEqual(plugin.session.currentMusic, imperative)

            for _ in 0..<2 {
                XCTAssertTrue(view.handle("hold"))
                plugin.didRender(view)
                XCTAssertEqual(plugin.session.currentMusic, imperative)
            }

            XCTAssertTrue(view.handle("next"))
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.currentMusic, names[2])
        }
    }

    func testOfflineEngineIsAvailable() {
        XCTAssertTrue(engine.offline)
        XCTAssertFalse(engine.failed)
    }

    func testOneShotPlaysThenEnds() {
        XCTAssertTrue(session.play(tone(0.1)))
        let b = render(0.08)
        XCTAssertGreaterThan(rms(b, channel: 0), 0.05)
        XCTAssertEqual(session.activeVoices, 1)
        _ = render(0.2)
        let after = render(0.1)
        XCTAssertLessThan(rms(after, channel: 0), 0.001)
        session.reapIdle()
        XCTAssertEqual(session.activeVoices, 0)
        XCTAssertFalse(session.hasActivity)
    }

    func testPitchChangeMovesTheEndOfAOneShot() {
        session.play(tone(0.4), key: "shot", pitched: true)
        session.set(key: "shot", volume: nil, pitch: 0.5)
        XCTAssertEqual(session.voices[0].ends - engine.now, 0.85, accuracy: 0.001)
        _ = render(0.6)
        session.reapIdle()
        XCTAssertEqual(session.activeVoices, 1)
    }

    func testPolyphonyLimitStealsOldestCopy() {
        let clip = tone(1)
        for _ in 0..<10 { session.play(clip, limit: 3) }
        XCTAssertEqual(session.activeVoices, 3)
        XCTAssertEqual(session.stats.steals, 7)
        XCTAssertEqual(session.voices.count, 3)
        let other = tone(1, freq: 660)
        session.play(other, limit: 3)
        XCTAssertEqual(session.activeVoices, 4)
    }

    func testGlobalVoiceLimitDropsOrSteals() {
        var s = session.settings
        s.maxVoices = 4
        session.update(settings: s)
        for i in 0..<8 { session.play(tone(1, freq: 200 + Double(i) * 50), limit: 4) }
        XCTAssertEqual(session.voices.count, 4)
        XCTAssertEqual(session.activeVoices, 4)
        XCTAssertGreaterThanOrEqual(session.stats.steals, 4)
        for i in 0..<4 { session.play(tone(1, freq: 900 + Double(i)), key: "l\(i)", loop: true, limit: 4) }
        XCTAssertFalse(session.play(tone(1, freq: 2000), limit: 4))
        XCTAssertEqual(session.stats.drops, 1)
    }

    func testAOneShotOfTheOtherVoiceKindIsStolenAtTheVoiceLimit() {
        var s = session.settings
        s.maxVoices = 2
        session.update(settings: s)
        for i in 0..<2 { XCTAssertTrue(session.play(tone(1, freq: 200 + Double(i) * 50))) }
        XCTAssertTrue(session.play(tone(1, freq: 400), pitch: 1.5))
        XCTAssertEqual(session.activeVoices, 2)
        XCTAssertEqual(session.stats.steals, 1)
        XCTAssertEqual(session.stats.drops, 0)
    }

    func testLoweringTheVoiceLimitAppliesToReusedVoices() {
        for i in 0..<4 { session.play(tone(1, freq: 200 + Double(i) * 50), loop: true) }
        XCTAssertEqual(session.voices.count, 4)
        session.stopAll(fade: 0)
        var s = session.settings
        s.maxVoices = 2
        session.update(settings: s)
        XCTAssertTrue(session.play(tone(1, freq: 400), loop: true))
        XCTAssertTrue(session.play(tone(1, freq: 450), loop: true))
        XCTAssertFalse(session.play(tone(1, freq: 500), loop: true))
        XCTAssertEqual(session.activeVoices, 2)
    }

    func testIdleVoicesOfOneKindLeaveRoomForTheOther() {
        var s = session.settings
        s.maxVoices = 2
        session.update(settings: s)
        for i in 0..<2 { XCTAssertTrue(session.play(tone(1, freq: 200 + Double(i) * 50), loop: true)) }
        session.stopAll(fade: 0)
        XCTAssertTrue(session.play(tone(1, freq: 400), pitch: 1.5, loop: true))
        XCTAssertTrue(session.play(tone(1, freq: 450), pitch: 1.5, loop: true))
        XCTAssertFalse(session.play(tone(1, freq: 500), pitch: 1.5, loop: true))
        session.stopAll(fade: 0)
        XCTAssertTrue(session.play(tone(1, freq: 600), loop: true))
        XCTAssertEqual(session.activeVoices, 1)
        XCTAssertEqual(session.voices.count, 4)
    }

    func testPanAndVolume() {
        session.play(tone(0.5), volume: 1, pan: -1)
        let left = render(0.2)
        XCTAssertGreaterThan(rms(left, channel: 0), rms(left, channel: 1) * 8)
        session.stopAll(fade: 0)
        session.play(tone(0.5, freq: 330), volume: 1, pan: 1)
        let right = render(0.2)
        XCTAssertGreaterThan(rms(right, channel: 1, from: 4800), rms(right, channel: 0, from: 4800) * 8)
        session.stopAll(fade: 0)
        session.play(tone(0.5, freq: 550), volume: 0.25, pan: 0)
        let quiet = render(0.2)
        session.stopAll(fade: 0)
        session.play(tone(0.5, freq: 560), volume: 1, pan: 0)
        let loud = render(0.2)
        XCTAssertEqual(rms(quiet, channel: 0) / rms(loud, channel: 0), 0.25, accuracy: 0.06)
    }

    func testStereoClipsUseStereoVoicesAndPitchUsesSpatialVoices() {
        let n = 24000
        let stereo = LoomAudioClip.stereo(name: "st", left: (0..<n).map { Float(sin(Double($0) * 0.05)) * 0.5 }, right: [Float](repeating: 0, count: n))
        session.play(stereo)
        XCTAssertFalse(session.voices[0].spatial)
        let b = render(0.2)
        XCTAssertGreaterThan(rms(b, channel: 0), 0.1)
        XCTAssertLessThan(rms(b, channel: 1), 0.01)
        session.play(stereo, pitch: 2)
        XCTAssertTrue(session.voices.last!.spatial)
        XCTAssertEqual(session.voices.last!.ends - engine.now, 0.5 / 2 + 0.05, accuracy: 0.01)
    }

    func testPitchShortensOneShot() {
        let clip = tone(0.4)
        session.play(clip, pitch: 2)
        _ = render(0.15)
        XCTAssertEqual(session.activeVoices, 1)
        _ = render(0.15)
        session.reapIdle()
        XCTAssertEqual(session.activeVoices, 0)
        let quiet = render(0.1)
        XCTAssertLessThan(rms(quiet, channel: 0), 0.001)
    }

    func testLoopKeepsPlayingAndStopFades() {
        let clip = tone(0.05)
        session.play(clip, key: "engine", loop: true)
        _ = render(0.3)
        let b = render(0.1)
        XCTAssertGreaterThan(rms(b, channel: 0), 0.05)
        XCTAssertTrue(session.isPlaying("engine"))
        session.stop(key: "engine", fade: 0.1)
        XCTAssertTrue(session.needsUpdates)
        for _ in 0..<12 { _ = render(0.01) }
        XCTAssertFalse(session.isPlaying("engine"))
        let after = render(0.05)
        XCTAssertLessThan(rms(after, channel: 0), 0.001)
    }

    func testSetChangesLoopVolume() {
        session.play(tone(0.05), key: "hum", volume: 1, loop: true)
        let a = render(0.1)
        session.set(key: "hum", volume: 0.5, pitch: nil)
        _ = render(0.02)
        let b = render(0.1)
        XCTAssertEqual(rms(b, channel: 0) / rms(a, channel: 0), 0.5, accuracy: 0.08)
    }

    func testMusicCrossfade() {
        let a = LoomAudioClip.mono(name: "a", samples: [Float](repeating: 0.25, count: 48000))
        let b = LoomAudioClip.mono(name: "b", samples: [Float](repeating: 0.25, count: 48000))
        session.playMusic(a, fade: 0)
        XCTAssertEqual(session.musicVolumes, [1, 0])
        XCTAssertEqual(session.currentMusic, "a")
        session.playMusic(a, fade: 1)
        XCTAssertNil(session.musicFade)
        session.playMusic(b, fade: 1)
        XCTAssertEqual(session.currentMusic, "b")
        _ = render(0.5)
        let mid = session.musicVolumes
        XCTAssertEqual(mid[0], 0.5, accuracy: 0.06)
        XCTAssertEqual(mid[1], 0.5, accuracy: 0.06)
        _ = render(0.6)
        XCTAssertEqual(session.musicVolumes, [0, 1])
        XCTAssertFalse(session.decks[0].active)
        let out = render(0.1)
        XCTAssertGreaterThan(rms(out, channel: 0), 0.1)
        session.stopMusic(fade: 0.2)
        _ = render(0.1)
        _ = render(0.15)
        XCTAssertEqual(session.currentMusic, "")
        XCTAssertEqual(session.musicVolumes, [0, 0])
    }

    func testMusicFadingInAtZeroVolumeStaysCurrent() {
        let a = LoomAudioClip.mono(name: "a", samples: [Float](repeating: 0.25, count: 4800))
        let b = LoomAudioClip.mono(name: "b", samples: [Float](repeating: 0.25, count: 4800))
        session.playMusic(a, fade: 0)
        session.playMusic(b, fade: 0.2, volume: 0)
        _ = render(0.3)
        XCTAssertEqual(session.currentMusic, "b")
        XCTAssertTrue(session.decks[session.deck].active)
        session.playMusic(b, fade: 0, volume: 1)
        let out = render(0.1)
        XCTAssertGreaterThan(rms(out, channel: 0), 0.1)
    }

    func testPlayingTheSameTrackWithoutLoopLetsItEnd() {
        let clip = tone(0.3)
        session.playMusic(clip, fade: 0)
        _ = render(0.1)
        session.playMusic(clip, fade: 0, loop: false)
        XCTAssertGreaterThan(rms(render(0.1), channel: 0), 0.05)
        XCTAssertEqual(session.currentMusic, clip.name)
        _ = render(0.3)
        session.reapIdle()
        XCTAssertEqual(session.currentMusic, "")
        XCTAssertLessThan(rms(render(0.1), channel: 0), 0.001)
    }

    func testPlayingTheSameTrackWithLoopKeepsItGoing() {
        let clip = tone(0.3)
        session.playMusic(clip, fade: 0, loop: false)
        _ = render(0.1)
        session.playMusic(clip, fade: 0)
        _ = render(0.6)
        session.reapIdle()
        XCTAssertEqual(session.currentMusic, clip.name)
        XCTAssertGreaterThan(rms(render(0.1), channel: 0), 0.05)
    }

    func testDeclaredLoopMusicChangeReachesThePlayingTrack() throws {
        let name = "loop-\(UUID().uuidString)"
        LoomAudio.register(name: name, clip: .mono(name: name, samples: [Float](repeating: 0.25, count: 4800)))
        defer { LoomAudio.unregister(name: name) }
        let source = """
        import audio
        state looping = true
        on once() { looping = false }
        Text("Music").audio(music: "\(name)", loopMusic: looping, crossfade: 0)
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
        let plugin = LoomAudioPlugin.attach(to: view, engine: engine)
        defer { plugin.detach(view) }
        view.updateNow()
        plugin.didRender(view)
        XCTAssertEqual(plugin.session.currentMusic, name)
        XCTAssertTrue(view.handle("once"))
        plugin.didRender(view)
        _ = engine.render(frames: 24000)
        plugin.session.reapIdle()
        XCTAssertEqual(plugin.session.currentMusic, "")
    }

    func testMusicThatDoesNotLoopEndsWithoutUpdates() {
        let clip = tone(0.3)
        session.playMusic(clip, fade: 0, loop: false)
        XCTAssertFalse(session.needsUpdates)
        _ = engine.render(frames: 24000)
        session.reapIdle()
        XCTAssertEqual(session.currentMusic, "")
        XCTAssertFalse(session.isPlaying(clip.name))
        XCTAssertFalse(session.hasActivity)
    }

    func testFinishedMusicPlaysAgainWithoutUpdates() {
        let clip = tone(0.3)
        session.playMusic(clip, fade: 0, loop: false)
        _ = engine.render(frames: 24000)
        session.playMusic(clip, fade: 0, loop: false)
        let b = engine.render(frames: 4800)!
        XCTAssertGreaterThan(rms(b, channel: 0), 0.05)
        XCTAssertEqual(session.currentMusic, clip.name)
    }

    func testPausedMusicThatDoesNotLoopKeepsItsPlace() {
        let clip = tone(0.3)
        session.playMusic(clip, fade: 0, loop: false)
        _ = engine.render(frames: 4800)
        session.setUserPaused(true)
        _ = engine.render(frames: 24000)
        session.reapIdle()
        XCTAssertEqual(session.currentMusic, clip.name)
        session.setUserPaused(false)
        session.reapIdle()
        XCTAssertEqual(session.currentMusic, clip.name)
    }

    func testMusicDisallowedWhenSettingsForbid() {
        var s = session.settings
        s.allowsMusic = false
        session.update(settings: s)
        session.playMusic(tone(1), fade: 0)
        XCTAssertEqual(session.currentMusic, "")
    }

    func testPauseHoldsVoicesAndShiftsTheirEnd() {
        session.play(tone(0.3))
        _ = render(0.1)
        let ends = session.voices[0].ends
        session.setGamePaused(true)
        XCTAssertTrue(session.paused)
        let silent = render(0.5)
        XCTAssertLessThan(rms(silent, channel: 0), 0.001)
        XCTAssertEqual(session.activeVoices, 1)
        session.setGamePaused(false)
        XCTAssertEqual(session.voices[0].ends, ends + 0.5, accuracy: 0.02)
        let resumed = render(0.1)
        XCTAssertGreaterThan(rms(resumed, channel: 0), 0.05)
        session.setUserPaused(true)
        session.setHidden(true)
        session.setUserPaused(false)
        XCTAssertTrue(session.paused)
        session.setHidden(false)
        XCTAssertFalse(session.paused)
    }

    func testMusicChangedWhilePausedCrossfadesFromResume() {
        let a = LoomAudioClip.mono(name: "a", samples: [Float](repeating: 0.25, count: 48000))
        let b = LoomAudioClip.mono(name: "b", samples: [Float](repeating: 0.25, count: 48000))
        session.playMusic(a, fade: 0)
        session.setGamePaused(true)
        _ = render(2)
        session.playMusic(b, fade: 0.5)
        _ = render(1)
        XCTAssertEqual(session.musicVolumes, [1, 0])
        session.setGamePaused(false)
        _ = render(0.25)
        XCTAssertEqual(session.musicVolumes[0], 0.5, accuracy: 0.06)
        XCTAssertEqual(session.musicVolumes[1], 0.5, accuracy: 0.06)
        _ = render(0.35)
        XCTAssertEqual(session.musicVolumes, [0, 1])
        XCTAssertFalse(session.decks[0].active)
    }

    func testPlaybackStartedWhilePausedEndsOnTimeAfterResume() {
        session.setGamePaused(true)
        _ = render(1)
        session.play(tone(0.2))
        _ = render(0.5)
        XCTAssertEqual(session.activeVoices, 1)
        XCTAssertTrue(session.hasActivity)
        session.playMusic(tone(0.2, freq: 220), fade: 0, loop: false)
        session.setGamePaused(false)
        XCTAssertEqual(session.voices[0].ends - engine.now, 0.25, accuracy: 0.01)
        XCTAssertEqual(session.decks[session.deck].ends - engine.now, 0.25, accuracy: 0.01)
        _ = render(0.4)
        XCTAssertEqual(session.activeVoices, 0)
        XCTAssertEqual(session.currentMusic, "")
    }

    func testMusicRestartedWhilePausedEndsOnTimeAfterResume() {
        session.playMusic(tone(0.2), fade: 0, loop: false)
        session.setGamePaused(true)
        _ = render(1)
        session.restartSounds(startedBefore: .max)
        session.setGamePaused(false)
        XCTAssertEqual(session.decks[session.deck].ends - engine.now, 0.2, accuracy: 0.01)
    }

    func testPositional2DPansAndAttenuates() {
        var s = session.settings
        s.range = 400
        session.update(settings: s)
        session.setListener2D(SIMD3(200, 200, 0))
        session.play(tone(1), at: SIMD3(380, 200, 0))
        let v = session.voices[0]
        let right = render(0.2)
        XCTAssertGreaterThan(rms(right, channel: 1), rms(right, channel: 0) * 3)
        XCTAssertLessThan(v.player.volume, 1)
        session.stopAll(fade: 0)
        session.play(tone(1, freq: 300), at: SIMD3(200, 200, 0))
        XCTAssertEqual(session.voices.first { $0.active }!.player.volume, 1, accuracy: 0.001)
        session.stopAll(fade: 0)
        session.play(tone(1, freq: 301), at: SIMD3(900, 200, 0))
        XCTAssertEqual(session.voices.first { $0.active }!.player.volume, 0, accuracy: 0.001)
    }

    func testPositionalFollowsElementEveryUpdate() {
        final class Box {}
        let box = Box()
        var where_ = SIMD3<Float>(0, 0, 0)
        session.position = { _ in where_ }
        var s = session.settings
        s.range = 200
        session.update(settings: s)
        session.setListener2D(.zero)
        session.play(tone(1), key: "f", loop: true, element: box)
        XCTAssertTrue(session.needsUpdates)
        XCTAssertEqual(session.voices[0].player.volume, 1, accuracy: 0.001)
        where_ = SIMD3(150, 0, 0)
        session.update()
        XCTAssertLessThan(session.voices[0].player.volume, 0.3)
    }

    func testSpatial3DListener() {
        session.setListener3D(LoomAudioListener(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0)))
        session.play(tone(1), at: SIMD3(4, 0, 0), spatial3D: true)
        XCTAssertTrue(session.voices[0].is3D)
        XCTAssertNotNil(session.environment)
        let b = render(0.2)
        XCTAssertGreaterThan(rms(b, channel: 1), rms(b, channel: 0) * 2)
        session.stopAll(fade: 0)
        session.play(tone(1), at: SIMD3(0, 0, -1), spatial3D: true)
        let near = rms(render(0.2), channel: 0)
        session.stopAll(fade: 0)
        session.play(tone(1), at: SIMD3(0, 0, -20), spatial3D: true)
        let far = rms(render(0.2), channel: 0)
        XCTAssertGreaterThan(far, 0)
        XCTAssertLessThan(far, near * 0.6)
        session.stopAll(fade: 0)
        session.setListener3D(LoomAudioListener(position: .zero, forward: SIMD3(0, 0, 1), up: SIMD3(0, 1, 0)))
        session.play(tone(1), at: SIMD3(4, 0, 0), spatial3D: true)
        let turned = render(0.2)
        XCTAssertGreaterThan(rms(turned, channel: 0), rms(turned, channel: 1) * 2)
    }

    func testMoving2DEngineLoopDoesNotClick() throws {
        try checkMovingEngineLoop(spatial3D: false)
    }

    func testMoving3DEngineLoopDoesNotClick() throws {
        try checkMovingEngineLoop(spatial3D: true)
    }

    private func checkMovingEngineLoop(spatial3D: Bool) throws {
        final class Emitter {}
        let emitter = Emitter()
        let clip = try XCTUnwrap(LoomAudioSynth.make("builtin:engine"))
        var settings = session.settings
        settings.range = spatial3D ? 30 : 600
        session.update(settings: settings)
        if spatial3D {
            let eye = SIMD3<Float>(0, 6, 12)
            session.setListener3D(.init(position: eye, forward: simd_normalize(-eye), up: SIMD3(0, 1, 0)))
        }
        var source = SIMD3<Float>.zero
        session.position = { _ in source }
        func moveSource(frame: Int) {
            let time = Float(frame) / 60
            if spatial3D {
                let angle = time * 40 * .pi / 180
                source = SIMD3(5 * cos(angle), 0.4, -5 * sin(angle))
            } else {
                let angle = time * 2 * .pi / 3
                source = SIMD3(205 * cos(angle), 115 * sin(angle), 0)
            }
        }
        moveSource(frame: 0)
        XCTAssertTrue(session.play(clip, volume: spatial3D ? 0.8 : 0.6, pitch: spatial3D ? 1.1 : 1.4,
                                   loop: true, element: emitter, spatial3D: spatial3D))

        let framesPerUpdate = Int(LoomAudioEngine.sampleRate) / 60
        var previous = SIMD2<Float>.zero
        var peak: Float = 0
        var largestJump: Float = 0
        for frame in 0..<(9 * 60) {
            moveSource(frame: frame)
            session.update()
            let buffer = try XCTUnwrap(engine.render(frames: framesPerUpdate))
            XCTAssertEqual(Int(buffer.frameLength), framesPerUpdate)
            let channels = try XCTUnwrap(buffer.floatChannelData)
            for index in 0..<Int(buffer.frameLength) {
                let sample = SIMD2(channels[0][index], channels[1][index])
                if frame >= 15 {
                    let jump = sample - previous
                    largestJump = max(largestJump, abs(jump.x), abs(jump.y))
                    peak = max(peak, abs(sample.x), abs(sample.y))
                }
                previous = sample
            }
        }
        XCTAssertGreaterThan(peak, 0.01)
        XCTAssertLessThan(largestJump, 0.02)
    }

    func settledBlocks() -> Int {
        var last = Int.max
        for _ in 0..<40 {
            Thread.sleep(forTimeInterval: 0.1)
            var stats = malloc_statistics_t()
            malloc_zone_statistics(nil, &stats)
            let now = Int(stats.blocks_in_use)
            if now >= last - 2 { return min(now, last) }
            last = now
        }
        return last
    }

    func testUpdateIsAllocationFree() {
        final class Box {}
        let boxes = (0..<16).map { _ in Box() }
        var t: Float = 0
        session.position = { _ in SIMD3(t, 0, 0) }
        var s = session.settings
        s.range = 500
        session.update(settings: s)
        for (i, b) in boxes.enumerated() { session.play(tone(1, freq: 200 + Double(i) * 10), key: "k\(i)", loop: true, limit: 16, element: b) }
        session.playMusic(tone(1, freq: 100), fade: 0)
        session.playMusic(tone(1, freq: 120), fade: 100)
        for i in 0..<4000 {
            t = Float(i % 400)
            autoreleasepool {
                session.update()
                engine.pump(frames: 256)
            }
        }
        var growth = [Int]()
        var steady: Int { growth.filter { $0 <= 256 }.count }
        while steady < 2, growth.count - steady < 2 {
            let before = settledBlocks()
            for i in 0..<8000 {
                t = Float(i % 400)
                autoreleasepool {
                    session.update()
                    engine.pump(frames: 256)
                }
            }
            growth.append(settledBlocks() - before)
        }
        XCTAssertEqual(steady, 2, "\(growth)")
        XCTAssertLessThan(session.stats.lastUpdateMicros, 2000)
    }

    func testSessionsAddedWhileRunningReachTheOutput() {
        session.play(tone(1), pan: -1)
        _ = render(0.05)
        XCTAssertTrue(engine.isRunning)
        let second = LoomAudioSession(engine: engine)
        second.playMusic(tone(1, freq: 330), fade: 0)
        let third = LoomAudioSession(engine: engine)
        third.play(tone(1, freq: 550), pitch: 1.5)
        session.stopAll(fade: 0)
        let both = engine.render(frames: 9600)!
        XCTAssertGreaterThan(rms(both, channel: 1, from: 2400), 0.1)
        second.close()
        third.close()
        let quiet = engine.render(frames: 4800)!
        XCTAssertLessThan(rms(quiet, channel: 1, from: 2400), 0.001)
        let fourth = LoomAudioSession(engine: engine)
        fourth.play(tone(1, freq: 700))
        let again = engine.render(frames: 4800)!
        XCTAssertGreaterThan(rms(again, channel: 1, from: 2400), 0.1)
        XCTAssertTrue([second.mainBus, third.mainBus].contains(fourth.mainBus))
        fourth.close()
    }

    func testClipResamplesToEngineRate() throws {
        let frames = 22050
        let payload = LoomAudioPayload(sampleRate: 22050, channels: 2, frames: frames, samples: [Float](repeating: 0.1, count: frames * 2))
        let clip = try LoomAudioClip(name: "r", payload: payload)
        XCTAssertEqual(clip.channels, 2)
        XCTAssertEqual(Double(clip.frames), 48000, accuracy: 200)
        XCTAssertEqual(clip.duration, 1, accuracy: 0.01)
        XCTAssertEqual(clip.sourceRate, 22050)
        XCTAssertEqual(clip.ownedByteCost, frames * 2 * 4)
        session.play(clip, pitch: 1.5)
        XCTAssertTrue(session.voices[0].spatial)
        let out = render(0.4)
        XCTAssertEqual(rms(out, channel: 0, from: 4800, to: 14400), 0.1 * 0.7071, accuracy: 0.03)
    }
}
