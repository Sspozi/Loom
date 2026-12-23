import AVFoundation
import LoomSIMD
import LoomUI

struct LoomAudioInputs {
    private var free: [AVAudioNodeBus]
    private var count: Int

    init(count: Int) {
        free = Array(0..<count)
        self.count = count
    }

    var isFull: Bool { free.isEmpty }

    mutating func takeHighest() -> AVAudioNodeBus {
        if free.isEmpty {
            free = Array(count..<count * 2)
            count *= 2
        }
        return free.removeLast()
    }

    mutating func giveBack(_ bus: AVAudioNodeBus) {
        free.append(bus)
    }
}

final class LoomAudioOutputWaker {
    private static let queue = DispatchQueue(label: "org.telegram.loom.audio.output", qos: .userInitiated)
    private let engine = AVAudioEngine()

    func wake(_ awake: @escaping () -> Void) {
        Self.queue.async { [engine] in
            _ = engine.mainMixerNode
            engine.prepare()
            try? engine.start()
            DispatchQueue.main.async {
                awake()
                Self.queue.async { engine.stop() }
            }
        }
    }
}

final class LoomAudioNodeDriver: LoomAudioDriver {
    static let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: LoomAudioEngine.sampleRate, channels: 2)!
    static let monoFormat = AVAudioFormat(standardFormatWithSampleRate: LoomAudioEngine.sampleRate, channels: 1)!
    static let mainInputCount = 32
    static let renderStallSeconds = 0.25

    let engine = AVAudioEngine()
    let offline: Bool
    private(set) var failed = false
    private(set) var rendered: AVAudioPCMBuffer?
    var reconfigured: (() -> Void)?
    var resumed: (() -> Void)?
    private var observer: NSObjectProtocol?
    private var mainInputs = LoomAudioInputs(count: LoomAudioNodeDriver.mainInputCount)
    private var renderBaseline: UInt64?
    private lazy var waker = LoomAudioOutputWaker()
    private var wake = 0
    private var isWaking = false

    init(offline: Bool) {
        self.offline = offline
        if offline {
            do {
                try engine.enableManualRenderingMode(.offline, format: Self.stereoFormat, maximumFrameCount: 4096)
            } catch {
                failed = true
            }
        }
        _ = engine.mainMixerNode
        if !offline {
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                self?.reconfigured?()
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var isRunning: Bool { isWaking || engine.isRunning }

    func makeGraph() -> LoomAudioGraph { LoomAudioNodeGraph(self) }

    func start() -> Bool {
        if offline { return startEngine() }
        guard !isWaking else { return true }
        isWaking = true
        wake += 1
        waker.wake { [weak self, wake] in
            guard let self, self.isWaking, self.wake == wake else { return }
            self.isWaking = false
            _ = self.startEngine()
        }
        return true
    }

    private func startEngine() -> Bool {
        engine.prepare()
        do {
            try engine.start()
            renderBaseline = engine.outputNode.lastRenderTime.flatMap { $0.isHostTimeValid ? $0.hostTime : nil }
            return true
        } catch {
            return false
        }
    }

    func pause() {
        isWaking = false
        engine.pause()
    }

    func stop() {
        isWaking = false
        engine.stop()
    }

    func isRendering() -> Bool {
        guard engine.isRunning, let time = engine.outputNode.lastRenderTime, time.isHostTimeValid, time.hostTime != renderBaseline else {
            return false
        }
        renderBaseline = nil
        return AVAudioTime.seconds(forHostTime: mach_absolute_time()) - AVAudioTime.seconds(forHostTime: time.hostTime) < Self.renderStallSeconds
    }

    func renderOffline(_ frames: Int) -> Int? {
        let chunk = rendered ?? AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount)!
        rendered = chunk
        let count = min(Int(engine.manualRenderingMaximumFrameCount), frames)
        guard (try? engine.renderOffline(AVAudioFrameCount(count), to: chunk)) == .success else { return nil }
        return Int(chunk.frameLength)
    }

    func connectToMain(_ mixer: AVAudioMixerNode) -> AVAudioNodeBus {
        let growsWhileRendering = mainInputs.isFull && !offline && engine.isRunning
        if growsWhileRendering { engine.pause() }
        let bus = mainInputs.takeHighest()
        engine.connect(mixer, to: engine.mainMixerNode, fromBus: 0, toBus: bus, format: Self.stereoFormat)
        if growsWhileRendering { resumed?() }
        return bus
    }

    func releaseMainBus(_ bus: AVAudioNodeBus) {
        mainInputs.giveBack(bus)
    }
}

final class LoomAudioNodeGraph: LoomAudioGraph {
    let mixer = AVAudioMixerNode()
    let effects = AVAudioMixerNode()
    let musicMixer = AVAudioMixerNode()
    private(set) var environment: AVAudioEnvironmentNode?
    private let driver: LoomAudioNodeDriver
    private var players: [LoomAudioNodePlayer] = []
    private(set) var mainBus: AVAudioNodeBus = 0
    private var mixerLinked = false
    private var effectsLinked = false
    private var musicLinked = false
    private var mixerInputs = LoomAudioInputs(count: 2)
    private var effectsInputs = LoomAudioInputs(count: LoomAudioSession.voiceLimit + 1)
    private var musicInputs = LoomAudioInputs(count: LoomAudioSession.deckCount)
    private var environmentInputs = LoomAudioInputs(count: LoomAudioSession.voiceLimit)
    private var distance: (maximum: Float, rolloff: Float) = (60, 1)
    private var listener = LoomAudioListener(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0))

    init(_ driver: LoomAudioNodeDriver) {
        self.driver = driver
    }

    func attach() {
        for node in [mixer, effects, musicMixer] { driver.engine.attach(node) }
    }

    func detach() {
        for player in players { driver.engine.detach(player.node) }
        if let environment { driver.engine.detach(environment) }
        for node in [effects, musicMixer, mixer] { driver.engine.detach(node) }
        if mixerLinked { driver.releaseMainBus(mainBus) }
        players.removeAll()
    }

    func setVolumes(master: Float, effects: Float, music: Float) {
        mixer.outputVolume = master
        self.effects.outputVolume = effects
        musicMixer.outputVolume = music
    }

    func setDistance(maximum: Float, rolloff: Float) {
        distance = (maximum, rolloff)
        if let environment { applyDistance(to: environment) }
    }

    func setListener(_ listener: LoomAudioListener) {
        self.listener = listener
        if let environment { applyListener(to: environment) }
    }

    func makePlayer(_ kind: LoomAudioVoiceKind) -> LoomAudioPlayer {
        let format = kind == .spatial ? LoomAudioNodeDriver.monoFormat : LoomAudioNodeDriver.stereoFormat
        let player = LoomAudioNodePlayer(kind, format: format, offline: driver.offline)
        driver.engine.attach(player.node)
        switch kind {
        case .stereo:
            driver.engine.connect(player.node, to: effects, fromBus: 0, toBus: effectsInputs.takeHighest(), format: format)
            linkEffects()
        case .spatial:
            connectSpatial(player.node)
            player.node.renderingAlgorithm = .equalPowerPanning
        case .music:
            driver.engine.connect(player.node, to: musicMixer, fromBus: 0, toBus: musicInputs.takeHighest(), format: format)
            linkMusic()
        }
        players.append(player)
        return player
    }

    private func linkEffects() {
        guard !effectsLinked else { return }
        effectsLinked = true
        driver.engine.connect(effects, to: mixer, fromBus: 0, toBus: mixerInputs.takeHighest(), format: LoomAudioNodeDriver.stereoFormat)
        linkMixer()
    }

    private func linkMusic() {
        guard !musicLinked else { return }
        musicLinked = true
        driver.engine.connect(musicMixer, to: mixer, fromBus: 0, toBus: mixerInputs.takeHighest(), format: LoomAudioNodeDriver.stereoFormat)
        linkMixer()
    }

    private func linkMixer() {
        guard !mixerLinked else { return }
        mixerLinked = true
        mainBus = driver.connectToMain(mixer)
    }

    private func applyDistance(to environment: AVAudioEnvironmentNode) {
        let parameters = environment.distanceAttenuationParameters
        parameters.distanceAttenuationModel = .inverse
        parameters.referenceDistance = 1
        parameters.maximumDistance = distance.maximum
        parameters.rolloffFactor = distance.rolloff
        environment.reverbParameters.enable = false
    }

    private func applyListener(to environment: AVAudioEnvironmentNode) {
        let l = listener
        environment.listenerPosition = AVAudio3DPoint(x: l.position.x, y: l.position.y, z: l.position.z)
        environment.listenerVectorOrientation = AVAudio3DVectorOrientation(
            forward: AVAudio3DVector(x: l.forward.x, y: l.forward.y, z: l.forward.z),
            up: AVAudio3DVector(x: l.up.x, y: l.up.y, z: l.up.z))
    }

    private func connectSpatial(_ node: AVAudioPlayerNode) {
        let engine = driver.engine
        if let environment {
            engine.connect(node, to: environment, fromBus: 0, toBus: environmentInputs.takeHighest(), format: LoomAudioNodeDriver.monoFormat)
            return
        }
        let made = AVAudioEnvironmentNode()
        engine.attach(made)
        engine.connect(node, to: made, fromBus: 0, toBus: environmentInputs.takeHighest(), format: LoomAudioNodeDriver.monoFormat)
        engine.connect(made, to: effects, fromBus: 0, toBus: effectsInputs.takeHighest(), format: LoomAudioNodeDriver.stereoFormat)
        linkEffects()
        applyDistance(to: made)
        applyListener(to: made)
        environment = made
    }
}

final class LoomAudioNodePlayer: LoomAudioPlayer {
    let node = AVAudioPlayerNode()
    private let kind: LoomAudioVoiceKind
    private let stream: LoomAudioStream

    init(_ kind: LoomAudioVoiceKind, format: AVAudioFormat, offline: Bool) {
        self.kind = kind
        stream = LoomAudioStream(player: node, format: format, offline: offline)
    }

    var volume: Float {
        get { node.volume }
        set { node.volume = newValue }
    }

    var pan: Float {
        get { node.pan }
        set { node.pan = newValue }
    }

    var rate: Float {
        get { node.rate }
        set { node.rate = newValue }
    }

    var position = SIMD3<Float>(0, 0, 0) {
        didSet { node.position = AVAudio3DPoint(x: position.x, y: position.y, z: position.z) }
    }

    var usesHRTF = false {
        didSet {
            guard kind == .spatial, usesHRTF != oldValue else { return }
            node.renderingAlgorithm = usesHRTF ? .HRTFHQ : .equalPowerPanning
        }
    }

    var isPlaying: Bool { node.isPlaying }
    var isAttached: Bool { node.engine != nil }
    var bufferBytes: Int { stream.bufferBytes }

    func load(_ clip: LoomAudioClip, loop: Bool, from offset: Double) { stream.start(clip, loop: loop, from: offset) }
    func play() { node.play() }
    func pause() { node.pause() }
    func stop() { stream.stop() }
    func service() { stream.service() }
}

extension LoomAudioEngine {
    public convenience init(offline: Bool) {
        self.init(offline: offline, driver: LoomAudioNodeDriver(offline: offline))
    }

    var nodes: LoomAudioNodeDriver? { driver as? LoomAudioNodeDriver }

    public func render(frames: Int) -> AVAudioPCMBuffer? {
        guard let nodes, let out = AVAudioPCMBuffer(pcmFormat: nodes.engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        var done = 0
        let total = renderOffline(frames: frames) { count in
            guard let chunk = nodes.rendered else { return }
            for channel in 0..<Int(out.format.channelCount) {
                let source = chunk.floatChannelData![channel], target = out.floatChannelData![channel]
                for frame in 0..<count { target[done + frame] = source[frame] }
            }
            done += count
        }
        guard let total else { return nil }
        out.frameLength = AVAudioFrameCount(total)
        return out
    }
}

enum LoomAudioBufferWriter {
    static func store(_ samples: [Float], count: Int, into buffer: AVAudioPCMBuffer, channel: Int, offset: Int = 0) {
        guard let data = buffer.floatChannelData, channel >= 0, channel < Int(buffer.format.channelCount),
              count >= 0, offset >= 0, count <= samples.count, offset <= Int(buffer.frameCapacity) - count else { return }
        let out = data[channel]
        for index in 0..<count { out[offset + index] = samples[index] }
    }
}

final class LoomAudioStream {
    static let chunkFrames: AVAudioFrameCount = 4096
    static let slots = 3
    static let queue = DispatchQueue(label: "loom.audio.stream", qos: .userInteractive)

    let player: AVAudioPlayerNode
    let format: AVAudioFormat
    let offline: Bool
    private var ring: [AVAudioPCMBuffer] = []
    private var slotEnds: [AVAudioFramePosition] = []
    private var scheduledEnd: AVAudioFramePosition = 0
    private var generation = 0
    private var clip: LoomAudioClip?
    private var loop = false
    private var cursor = 0
    private var ended = true
    private var converter: AVAudioConverter?
    private var input: AVAudioPCMBuffer?
    private var scratch: [Float] = []

    init(player: AVAudioPlayerNode, format: AVAudioFormat, offline: Bool) {
        self.player = player
        self.format = format
        self.offline = offline
    }

    var bufferBytes: Int {
        let ringBytes = ring.reduce(0) { $0 + Int($1.frameCapacity) * Int($1.format.channelCount) * 4 }
        let inputBytes = input.map { Int($0.frameCapacity) * Int($0.format.channelCount) * 4 } ?? 0
        return ringBytes + inputBytes + scratch.count * 4
    }

    private func serial(_ work: () -> Void) {
        if offline { work() } else { Self.queue.sync(execute: work) }
    }

    func start(_ clip: LoomAudioClip, loop: Bool, from offset: Double = 0) {
        serial { generation += 1 }
        player.stop()
        serial {
            prepare(for: clip)
            self.clip = clip
            self.loop = loop
            cursor = min(clip.sourceFrames, max(0, Int(offset * Double(clip.sourceRate))))
            ended = false
            scheduledEnd = 0
            for slot in 0..<ring.count {
                slotEnds[slot] = -1
                schedule(slot)
            }
        }
    }

    func stop() {
        serial {
            generation += 1
            clip = nil
            ended = true
        }
        player.stop()
    }

    func service() {
        guard offline, !ended, player.isPlaying, let now = player.lastRenderTime, let time = player.playerTime(forNodeTime: now) else { return }
        let played = time.sampleTime
        for slot in 0..<ring.count where slotEnds[slot] >= 0 && slotEnds[slot] <= played {
            slotEnds[slot] = -1
            scheduledEnd = max(scheduledEnd, played)
            schedule(slot)
            if ended { break }
        }
    }

    private func consumed(_ slot: Int, _ ticket: Int) {
        guard ticket == generation, !ended else { return }
        schedule(slot)
    }

    private func prepare(for clip: LoomAudioClip) {
        if ring.isEmpty {
            for _ in 0..<Self.slots {
                if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.chunkFrames) { ring.append(buffer) }
            }
            slotEnds = [AVAudioFramePosition](repeating: -1, count: ring.count)
        }
        if let converter, let input, Int(converter.inputFormat.sampleRate) == clip.sourceRate, Int(input.format.channelCount) == clip.channels {
            converter.reset()
            return
        }
        guard let source = AVAudioFormat(standardFormatWithSampleRate: Double(clip.sourceRate), channels: AVAudioChannelCount(clip.channels)),
              let made = AVAudioConverter(from: source, to: format),
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: Self.chunkFrames) else {
            converter = nil
            input = nil
            return
        }
        made.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        made.downmix = clip.channels > Int(format.channelCount)
        converter = made
        input = buffer
        if scratch.count < Int(Self.chunkFrames) { scratch = [Float](repeating: 0, count: Int(Self.chunkFrames)) }
    }

    private func schedule(_ slot: Int) {
        guard slot < ring.count, !ended else { return }
        let buffer = ring[slot]
        guard fill(buffer), buffer.frameLength > 0 else {
            ended = true
            return
        }
        if offline {
            scheduledEnd += AVAudioFramePosition(buffer.frameLength)
            slotEnds[slot] = scheduledEnd
            player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            return
        }
        let ticket = generation
        player.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataConsumed) { [weak self] _ in
            Self.queue.async { self?.consumed(slot, ticket) }
        }
    }

    private func fill(_ out: AVAudioPCMBuffer) -> Bool {
        out.frameLength = 0
        guard let converter, let input else { return false }
        var error: NSError?
        var finished = false
        let status = converter.convert(to: out, error: &error) { requested, state in
            let n = self.read(into: input, max: Int(requested))
            if n == 0 {
                finished = true
                state.pointee = .endOfStream
                return nil
            }
            state.pointee = .haveData
            return input
        }
        if status == .error || status == .endOfStream || finished { ended = true }
        return status != .error && out.frameLength > 0
    }

    private func read(into buffer: AVAudioPCMBuffer, max wanted: Int) -> Int {
        guard let clip, clip.sourceFrames > 0 else { return 0 }
        let capacity = min(Int(buffer.frameCapacity), scratch.count, Swift.max(0, wanted))
        var filled = 0
        var position = cursor
        while filled < capacity {
            if position >= clip.sourceFrames {
                guard loop else { break }
                position = 0
            }
            let n = min(capacity - filled, clip.sourceFrames - position)
            for channel in 0..<clip.channels {
                clip.read(channel: channel, from: position, count: n, into: &scratch, at: 0)
                LoomAudioBufferWriter.store(scratch, count: n, into: buffer, channel: channel, offset: filled)
            }
            filled += n
            position += n
        }
        cursor = position
        buffer.frameLength = AVAudioFrameCount(filled)
        return filled
    }
}
