import Foundation
import LoomAudioPayload
import LoomCore
import LoomUI
import LoomSIMD

public enum LoomAudio {
    private static var installed = false

    public static var soundLoader: ((_ name: String, _ completion: @escaping (Data?) -> Void) -> Void)?
    public static var muted = false
    public static let maxVoices: [LoomTrust: Int] = limitsByTrust { $0.voices }
    public static let maxVolume: [LoomTrust: Float] = limitsByTrust { $0.volume }
    public static let maxEmitters: [LoomTrust: Int] = limitsByTrust { $0.emitters }
    public static let maxPerSound = 16

    private static func limitsByTrust<Limit>(_ limit: (LoomAudioTrustLimits) -> Limit) -> [LoomTrust: Limit] {
        Dictionary(uniqueKeysWithValues: LoomTrust.allCases.map { ($0, limit(LoomAudioTrustLimits($0))) })
    }

    public static func install() {
        guard !installed else { return }
        installed = true
        registerViews()
        for f in LoomStandardLibrary.audio.functions {
            let name = f.name
            switch f.kind {
            case .action:
                LoomStandardLibrary.pluginActions[name] = { args, call in
                    guard let p = (call.origin as? LoomAudioHost)?.audioPlugin else { return }
                    p.perform(name, args)
                }
            default:
                LoomStandardLibrary.scopedPluginQueries[name] = { args, origin in
                    (origin as? LoomAudioHost)?.audioPlugin?.query(name, args) ?? .null
                }
            }
        }
    }

    public static func register(name: String, clip: LoomAudioClip) {
        LoomAudioLibrary.register(name: name, clip: clip)
    }

    public static func registerPayload(name: String, data: Data) {
        LoomAudioLibrary.registerPayload(name: name, data: data)
    }

    public static func unregister(name: String) {
        LoomAudioLibrary.unregister(name: name)
    }
}

public protocol LoomAudioHost: LoomFrameDriver {
    var trust: LoomTrust { get }
    var runtime: LoomRuntime { get }
    var bounds: CGRect { get }
    var sounds: LoomAudioAssetSource? { get }
    var spatialAudioSources: [LoomSpatialAudioSource] { get }
    var loomIsVisible: Bool { get }
    var audioPlugin: LoomAudioPlugin? { get }
    func absoluteFrame(_ element: Element) -> CGRect
    func element(withId id: String) -> Element?
}

public final class LoomAudioPlugin {
    struct Emitter {
        weak var element: Element?
        var key: String
        var name = ""
        var loop = false
        var playing = true
        var trigger: Value = .null
        var hasTrigger = false
        var volume: Float = 1
        var pitch: Float = 1
        var fade: Double = 0.05
        var looping = false
        var seen = 0
    }

    struct Loading {
        let key: String
        let name: String
        var volume: Float
        var pitch: Float
    }

    public static func applies(to document: Document) -> Bool {
        document.functions.contains { $0.hasPrefix("audio.") } || document.nodes.contains { n in n.props.contains { $0.key == .sound || $0.key == .audio } }
    }

    weak var view: LoomAudioHost?
    public let session: LoomAudioSession
    let trust: LoomTrust
    let limits: LoomAudioTrustLimits
    let hasSoundProps: Bool
    let hasAudioProps: Bool
    var configValue: Value = .null
    var config: LoomAudioConfiguration
    var overrides = LoomAudioVolumes()
    var emitters: [ObjectIdentifier: Emitter] = [:]
    var renderPass = 0
    var spatial: [LoomSpatialAudioSource] = []
    var spatial3D: LoomSpatialAudioSource?
    weak var listenerElement: Element?
    weak var configElement: Element?
    var stopFrames: (() -> Void)?
    var watchdog: (() -> Void)?
    var missing: Set<String> = []
    var nextEmitter = 0
    var declaredMusic = ""
    var heldScope: String?
    var loading: [Int: Loading] = [:]
    var nextLoading = 0

    public init(view: LoomAudioHost, engine: LoomAudioEngine = .shared) {
        self.view = view
        trust = view.trust
        limits = LoomAudioTrustLimits(trust)
        config = LoomAudioConfiguration(.null, limits: limits)
        session = LoomAudioSession(engine: engine)
        let doc = view.runtime.document
        hasSoundProps = doc.nodes.contains { n in n.props.contains { $0.key == .sound } }
        hasAudioProps = doc.nodes.contains { n in n.props.contains { $0.key == .audio } }
        var s = session.settings
        s.maxVoices = limits.voices
        s.maxVolume = limits.volume
        s.allowsMusic = limits.allowsMusic
        session.update(settings: s)
        LoomAudio.watchMemoryPressure()
        session.position = { [weak self] object in
            guard let self, let e = object as? Element else { return nil }
            return self.position(of: e)
        }
    }

    deinit {
        stopFrames?()
        watchdog?()
        if let scope = heldScope {
            LoomAudioTimers.shared.main { LoomAudioLibrary.release(scope: scope) }
        }
    }

    public func detach() {
        stopFrames?()
        stopFrames = nil
        watchdog?()
        watchdog = nil
        loading.removeAll()
        session.close()
        releaseScope()
    }

    func holdScope(_ scope: String) {
        guard heldScope != scope else { return }
        releaseScope()
        heldScope = scope
        LoomAudioLibrary.hold(scope: scope)
    }

    func releaseScope() {
        guard let scope = heldScope else { return }
        heldScope = nil
        LoomAudioLibrary.release(scope: scope)
    }

    var allowed: Bool {
        guard !LoomAudio.muted else { return false }
        if let source = view?.sounds { return source.audioAllowed }
        return true
    }

    public func didRender() {
        guard let view else { return }
        spatial = view.spatialAudioSources
        spatial3D = spatial.first { $0.spatialIs3D }
        renderPass &+= 1
        var foundConfig: Element?
        var sounded: [Element] = []
        let root: Element = view.runtime.root
        if hasAudioProps, root.style.audio != .null { foundConfig = root }
        if hasSoundProps || (hasAudioProps && foundConfig == nil) {
            root.forEachDescendant { e in
                if self.hasAudioProps, foundConfig == nil, e.style.audio != .null { foundConfig = e }
                if self.hasSoundProps, e.style.sound != .null { sounded.append(e) }
            }
            if hasSoundProps, root.style.sound != .null { sounded.append(root) }
        }
        configElement = foundConfig
        let value = foundConfig?.style.audio ?? .null
        if value != configValue { applyConfig(value) }
        if !config.listener.isEmpty {
            if listenerElement?.style.id != config.listener { listenerElement = view.element(withId: config.listener) }
        } else {
            listenerElement = nil
        }
        if config.range == nil {
            let frame = configElement.map { view.absoluteFrame($0) } ?? view.bounds
            var s = session.settings
            s.range = spatial3D != nil ? 0 : Float(max(frame.width, frame.height))
            if s != session.settings { session.update(settings: s) }
        }
        session.setGamePaused(config.paused || spatial.contains { $0.spatialPaused })
        if hasSoundProps { syncEmitters(sounded) }
        updateListener()
        schedule()
    }

    func applyConfig(_ value: Value) {
        configValue = value
        let previous = config
        config = LoomAudioConfiguration(value, limits: limits)
        var s = session.settings
        s.apply(config.volumes.scaled(by: overrides))
        s.maxVoices = config.voices
        if let range = config.range { s.range = range }
        s.rolloff = config.rolloff
        s.hrtf = config.hrtf
        session.update(settings: s)
        if let music = config.music, music != previous.music, music != declaredMusic {
            declaredMusic = music
            if music.isEmpty {
                session.stopMusic(fade: config.crossfade)
            } else if allowed {
                let fade = config.crossfade
                resolve(music) { [weak self] clip in
                    guard let self, let clip, self.declaredMusic == music else { return }
                    self.session.playMusic(clip, fade: fade, loop: self.config.loopMusic)
                    self.schedule()
                }
            }
        } else if config.loopMusic != previous.loopMusic, config.music == declaredMusic {
            session.setMusicLoop(config.loopMusic)
            schedule()
        }
    }

    func syncEmitters(_ elements: [Element]) {
        for (id, em) in emitters where em.element == nil {
            if em.looping { stop(em.key, fade: em.fade) }
            emitters[id] = nil
        }
        let limit = limits.emitters
        var count = 0
        for e in elements {
            guard count < limit, case let .record(r) = e.style.sound else { continue }
            count += 1
            let id = ObjectIdentifier(e)
            let isNew = emitters[id] == nil
            var em = emitters[id] ?? Emitter(element: e, key: "~e\(nextEmitter)")
            if isNew { nextEmitter += 1 }
            em.seen = renderPass
            let name = r["name"]?.asString ?? ""
            let loop = r["loop"]?.isTruthy ?? false
            let playing = r["playing"].map { $0.isTruthy } ?? true
            let trigger = r["trigger"] ?? .null
            let hasTrigger = r["trigger"] != nil
            let volume = Float(r["volume"]?.asDouble ?? 1)
            let pitch = Float(r["pitch"]?.asDouble ?? 1)
            let nameChanged = name != em.name
            let wasLooping = em.looping
            let fireOnce = !loop && (hasTrigger ? (!isNew && trigger != em.trigger) : isNew) && playing && allowed && !name.isEmpty
            let wantsLoop = loop && playing && allowed && !name.isEmpty
            let changed = volume != em.volume || pitch != em.pitch
            em.name = name
            em.loop = loop
            em.playing = playing
            em.trigger = trigger
            em.hasTrigger = hasTrigger
            em.volume = volume
            em.pitch = pitch
            em.fade = fade(r)
            em.looping = wantsLoop
            emitters[id] = em
            if wantsLoop {
                if !wasLooping || nameChanged {
                    if wasLooping { stop(em.key, fade: 0) }
                    startEmitterLoop(e, r, key: em.key, name: name)
                } else if changed {
                    set(em.key, volume: volume.isFinite ? volume : 1, pitch: pitch.isFinite ? pitch : 1)
                }
            } else if wasLooping {
                stop(em.key, fade: fade(r))
            }
            if fireOnce { playEmitterOnce(e, r, name: name) }
        }
        if emitters.count > count {
            for (id, em) in emitters where em.seen != renderPass {
                if em.looping { stop(em.key, fade: em.fade) }
                emitters[id] = nil
            }
        }
    }

    func fade(_ r: LoomRecord) -> Double {
        let f = r["fade"]?.asDouble ?? 0.05
        return f.isFinite ? clamp(f, 0, 10) : 0.05
    }

    func voiceOptions(_ e: Element, _ r: LoomRecord) -> (volume: Float, pitch: Float, pan: Float, limit: Int, spatial: Bool, is3D: Bool, range: Float, pitched: Bool) {
        func num(_ k: String, _ d: Float) -> Float {
            r[k]?.asFiniteFloat ?? d
        }
        let positional = r["spatial"].map { $0.isTruthy } ?? true
        let is3D = positional && spatial3D?.spatialContains(e) == true
        let limit = Int(max(1, min(Float(LoomAudio.maxPerSound), num("voices", 4))))
        return (num("volume", 1), num("pitch", 1), num("pan", 0), limit, positional, is3D, max(0, num("range", 0)), r["pitch"] != nil)
    }

    func load(_ name: String, key: String = "", volume: Float, pitch: Float, _ play: @escaping (LoomAudioClip, Loading) -> Void) {
        nextLoading += 1
        let ticket = nextLoading
        let oneShotRequestedAt = key.isEmpty ? session.engine.now : nil
        loading[ticket] = Loading(key: key, name: name, volume: volume, pitch: pitch)
        resolve(name) { [weak self] clip in
            guard let self, let wanted = self.loading.removeValue(forKey: ticket), let clip else { return }
            if let oneShotRequestedAt, self.session.engine.now - oneShotRequestedAt >= 0.35 { return }
            play(clip, wanted)
            self.schedule()
        }
    }

    func stop(_ key: String, fade: Double) {
        loading = loading.filter { $0.value.key != key && $0.value.name != key }
        session.stop(key: key, fade: fade)
    }

    func set(_ key: String, volume: Float?, pitch: Float?) {
        for (ticket, item) in loading where item.key == key {
            loading[ticket]?.volume = volume ?? item.volume
            loading[ticket]?.pitch = pitch ?? item.pitch
        }
        session.set(key: key, volume: volume, pitch: pitch)
    }

    func startEmitterLoop(_ e: Element, _ r: LoomRecord, key: String, name: String) {
        let o = voiceOptions(e, r)
        load(name, key: key, volume: o.volume, pitch: o.pitch) { [weak self, weak e] clip, wanted in
            guard let self, let e, let em = self.emitters[ObjectIdentifier(e)], em.looping, em.name == name else { return }
            self.session.stop(key: key, fade: 0)
            self.session.play(clip, key: key, volume: wanted.volume, pan: o.pan, pitch: wanted.pitch, loop: true, limit: LoomAudio.maxPerSound,
                              element: o.spatial ? e : nil, spatial3D: o.is3D, range: o.range, pitched: o.pitched)
        }
    }

    func playEmitterOnce(_ e: Element, _ r: LoomRecord, name: String) {
        let o = voiceOptions(e, r)
        load(name, volume: o.volume, pitch: o.pitch) { [weak self, weak e] clip, _ in
            self?.session.play(clip, volume: o.volume, pan: o.pan, pitch: o.pitch, limit: o.limit,
                               element: o.spatial ? e : nil, spatial3D: o.is3D && e != nil, range: o.range, pitched: o.pitched)
        }
    }

    func position(of e: Element) -> SIMD3<Float>? {
        for s in spatial where s.spatialContains(e) { return s.spatialPosition(of: e) }
        guard let view else { return nil }
        let f = view.absoluteFrame(e)
        return SIMD3(Float(f.midX + e.style.offsetX), Float(f.midY + e.style.offsetY), 0)
    }

    func updateListener() {
        if let s3 = spatial3D {
            if var l = s3.spatialListener() {
                if let le = listenerElement, s3.spatialContains(le), let p = s3.spatialPosition(of: le) { l.position = p }
                session.setListener3D(l)
            }
        }
        if let le = listenerElement, spatial3D?.spatialContains(le) != true, let p = position(of: le) {
            session.setListener2D(p)
        } else if let view {
            let f = configElement.map { view.absoluteFrame($0) } ?? view.bounds
            session.setListener2D(SIMD3(Float(f.midX), Float(f.midY), 0))
        }
    }

    func schedule() {
        guard let view else { return }
        if session.needsUpdates, stopFrames == nil {
            stopFrames = view.loomFrames(maxFps: 60) { [weak self] _ in self?.tick() }
        }
        if watchdog == nil, session.hasActivity, !session.engine.offline {
            watchdog = LoomAudioTimers.shared.schedule(every: 0.25) { [weak self] in self?.watch() }
        }
    }

    func tick() {
        updateListener()
        session.update()
        if !session.needsUpdates {
            stopFrames?()
            stopFrames = nil
        }
    }

    func watch() {
        guard let view else { return }
        if !allowed, session.hasActivity {
            session.stopAll(fade: 0.05)
            for id in emitters.keys { emitters[id]?.looping = false }
            declaredMusic = ""
            session.stopMusic(fade: 0.05)
        }
        session.setHidden(!view.loomIsVisible)
        session.reapIdle()
        if !session.paused, session.needsUpdates, stopFrames == nil { schedule() }
        if !session.needsOutput, !session.paused {
            watchdog?()
            watchdog = nil
        }
    }

    func resolve(_ name: String, smallHostPayloadOnly: Bool = false, _ completion: @escaping (LoomAudioClip?) -> Void) {
        guard (1...200).contains(name.utf8.count), !name.contains("/"), !name.contains("\\"), !name.hasPrefix("."), !missing.contains(name) else {
            completion(nil)
            return
        }
        let done: (LoomAudioClip?) -> Void = { [weak self] clip in
            if clip == nil, let self, self.missing.count < 64 { self.missing.insert(name) }
            completion(clip)
        }
        if LoomAudioSynth.isBuiltin(name) {
            LoomAudioLibrary.build(scope: "builtin", name: name, make: { LoomAudioSynth.make(name) }, async: LoomAudioSynth.isLarge(name), completion: done)
            return
        }
        guard trust != .untrusted else { return done(nil) }
        if let source = view?.sounds {
            guard source.audioAllowed else { return completion(nil) }
            guard let data = source.audioPayloadData(named: name) else {
                return smallHostPayloadOnly ? completion(nil) : done(nil)
            }
            if smallHostPayloadOnly && data.count > LoomAudioLibrary.syncBuildBytes { return completion(nil) }
            holdScope(source.audioAssetScope)
            LoomAudioLibrary.load(scope: source.audioAssetScope, name: name, data: data, limits: LoomAudioLibrary.limits(for: trust), completion: done)
            return
        }
        guard trust == .app else { return done(nil) }
        if let clip = LoomAudioLibrary.registeredClip(name) ?? LoomAudioLibrary.cached(scope: "app", name: name) { return done(clip) }
        guard let loader = LoomAudio.soundLoader else { return done(nil) }
        loader(name) { data in
            LoomAudioTimers.shared.main {
                guard let data else { return done(nil) }
                LoomAudioLibrary.load(scope: "app", name: name, data: data, limits: .standard, completion: done)
            }
        }
    }

    public func perform(_ name: String, _ args: [Value]) {
        guard allowed || name == "audio.pause" || name == "audio.resume" || name.hasPrefix("audio.stop") || name == "audio.volume" else { return }
        let text = { (i: Int) -> String in i < args.count ? (args[i].asString ?? "") : "" }
        switch name {
        case "audio.play":
            let vol = args.finiteFloat(at: 1) ?? 1, pan = args.finiteFloat(at: 2) ?? 0, pitch = args.finiteFloat(at: 3) ?? 1
            load(text(0), volume: vol, pitch: pitch) { [weak self] clip, _ in
                self?.session.play(clip, volume: vol, pan: pan, pitch: pitch, limit: 4)
            }
        case "audio.playAt":
            guard args.count > 1, case let .list(items) = args[1], items.count >= 2 else { return }
            let c = items.prefix(3).map { Float($0.asDouble ?? 0) }
            guard c.allSatisfy({ $0.isFinite }) else { return }
            let is3D = c.count == 3 && spatial3D != nil
            let point = SIMD3(c[0], c[1], c.count == 3 ? c[2] : 0)
            let vol = args.finiteFloat(at: 2) ?? 1, pitch = args.finiteFloat(at: 3) ?? 1
            load(text(0), volume: vol, pitch: pitch) { [weak self] clip, _ in
                self?.session.play(clip, volume: vol, pitch: pitch, limit: 4, at: point, spatial3D: is3D)
            }
        case "audio.playOn":
            guard let view, let e = view.element(withId: text(0)) else { return }
            let vol = args.finiteFloat(at: 2) ?? 1, pitch = args.finiteFloat(at: 3) ?? 1
            let is3D = spatial3D?.spatialContains(e) == true
            load(text(1), volume: vol, pitch: pitch) { [weak self, weak e] clip, _ in
                guard let self, let e else { return }
                self.session.play(clip, volume: vol, pitch: pitch, limit: 4, element: e, spatial3D: is3D)
            }
        case "audio.start":
            let key = text(0)
            guard !key.isEmpty else { return }
            let vol = args.finiteFloat(at: 2) ?? 1, pitch = args.finiteFloat(at: 3) ?? 1
            let target = args.count > 4 ? view?.element(withId: text(4)) : nil
            let is3D = target.map { spatial3D?.spatialContains($0) == true } ?? false
            loading = loading.filter { $0.value.key != key }
            session.stop(key: key, fade: 0)
            load(text(1), key: key, volume: vol, pitch: pitch) { [weak self, weak target] clip, wanted in
                guard let self else { return }
                self.session.stop(key: key, fade: 0)
                self.session.play(clip, key: key, volume: wanted.volume, pitch: wanted.pitch, loop: true, limit: LoomAudio.maxPerSound, element: target, spatial3D: is3D, pitched: true)
            }
        case "audio.stop":
            stop(text(0), fade: Double(clamp(args.finiteFloat(at: 1) ?? 0.05, 0, 10)))
            schedule()
        case "audio.set":
            set(text(0), volume: args.finiteFloat(at: 1), pitch: args.finiteFloat(at: 2))
        case "audio.music":
            let musicName = text(0)
            let fade = Double(clamp(args.finiteFloat(at: 1) ?? 1, 0, 30)), vol = args.finiteFloat(at: 2) ?? 1
            let loop = args.count > 3 ? args[3].isTruthy : true
            declaredMusic = musicName
            resolve(musicName) { [weak self] clip in
                guard let self, let clip, self.declaredMusic == musicName else { return }
                self.session.playMusic(clip, fade: fade, volume: vol, loop: loop)
                self.schedule()
            }
        case "audio.stopMusic":
            declaredMusic = ""
            session.stopMusic(fade: Double(clamp(args.finiteFloat(at: 0) ?? 1, 0, 30)))
            schedule()
        case "audio.volume":
            guard let volume = args.finiteFloat(at: 1), overrides.set(text(0), to: volume) else { return }
            var s = session.settings
            s.apply(config.volumes.scaled(by: overrides))
            session.update(settings: s)
        case "audio.pause":
            session.setUserPaused(true)
        case "audio.resume":
            session.setUserPaused(false)
            schedule()
        case "audio.stopAll":
            loading.removeAll()
            session.stopAll()
            schedule()
        case "audio.preload":
            guard let first = args.first, case let .list(items) = first else { return }
            for item in items.prefix(32) {
                guard let n = item.asString else { continue }
                resolve(n) { _ in }
            }
        default:
            break
        }
    }

    public func query(_ name: String, _ args: [Value]) -> Value {
        let text = args.first?.asString ?? ""
        switch name {
        case "audio.duration":
            var found: LoomAudioClip?
            if LoomAudioSynth.isBuiltin(text) {
                if !LoomAudioSynth.isLarge(text) || LoomAudioLibrary.cached(scope: "builtin", name: text) != nil {
                    resolve(text) { found = $0 }
                }
            } else if let source = view?.sounds {
                found = LoomAudioLibrary.cached(scope: source.audioAssetScope, name: text)
                if found == nil {
                    resolve(text, smallHostPayloadOnly: true) { found = $0 }
                }
            } else if trust == .app {
                found = LoomAudioLibrary.registeredClip(text) ?? LoomAudioLibrary.cached(scope: "app", name: text)
            }
            return found.map { .double(($0.duration * 1000).rounded() / 1000) } ?? .null
        case "audio.playing":
            return .bool(session.isPlaying(text))
        case "audio.voices":
            return .int(session.activeVoices)
        default:
            return .null
        }
    }
}

extension LoomAudioSession.Settings {
    mutating func apply(_ volumes: LoomAudioVolumes) {
        master = volumes.master
        music = volumes.music
        effects = volumes.effects
    }
}
