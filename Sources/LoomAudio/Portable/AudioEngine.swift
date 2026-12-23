import Foundation
import LoomCore

public final class LoomAudioEngine {
    public static let sampleRate = LoomAudioClip.outputRate

    public static var shared = LoomAudioEngine(offline: false)

    let driver: LoomAudioDriver
    public let offline: Bool
    public private(set) var renderedFrames: Int = 0
    public private(set) var starts = 0
    public var idleStopSeconds = 4.0
    private struct Member { weak var session: LoomAudioSession? }
    private var members: [ObjectIdentifier: Member] = [:]
    var sessionCount: Int { members.count }
    private var idleTimer: (() -> Void)?
    var failed: Bool { driver.failed }
    private var serviced: [ObjectIdentifier: () -> Void] = [:]
    private struct PendingStart {
        let player: LoomAudioPlayer
        let persists: Bool
        let began: Double
        let wanted: () -> Bool
    }
    private var pendingStarts: [PendingStart] = []
    private var startPoll: (() -> Void)?
    private var pollsSlowly = false
    private var restarted = 0.0
    public private(set) var droppedStarts = 0
    static let offlineChunk = 1024
    static let startWaitSeconds = 2.0
    static let startRetrySeconds = 1.0

    func join(_ session: LoomAudioSession) {
        members[ObjectIdentifier(session)] = Member(session: session)
    }

    func leave(_ session: LoomAudioSession) {
        members[ObjectIdentifier(session)] = nil
        noteIdle()
    }

    private var isNeeded: Bool { members.values.contains { $0.session?.needsOutput == true } }

    func addService(_ owner: AnyObject, _ service: @escaping () -> Void) {
        guard offline else { return }
        serviced[ObjectIdentifier(owner)] = service
    }

    func removeService(_ owner: AnyObject) {
        serviced[ObjectIdentifier(owner)] = nil
    }

    private func serviceStreams() {
        for service in serviced.values { service() }
    }

    init(offline: Bool, driver: LoomAudioDriver) {
        self.offline = offline
        self.driver = driver
        driver.reconfigured = { [weak self] in self?.reconfigure() }
        driver.resumed = { [weak self] in self?.ensureRunning() }
    }

    deinit {
        idleTimer?()
        startPoll?()
        driver.stop()
    }

    public var now: Double {
        offline ? Double(renderedFrames) / Self.sampleRate : LoomTraceClock.uptime()
    }

    public var isRunning: Bool { driver.isRunning }

    @discardableResult
    func ensureRunning() -> Bool {
        noteBusy()
        if driver.isRunning { return true }
        guard !failed, driver.start() else { return false }
        starts += 1
        return true
    }

    func outputIsRendering() -> Bool {
        driver.isRendering()
    }

    func start(_ player: LoomAudioPlayer, persists: Bool, wanted: @escaping () -> Bool) {
        if offline || (pendingStarts.isEmpty && outputIsRendering()) {
            player.play()
            return
        }
        pendingStarts.append(PendingStart(player: player, persists: persists, began: LoomTraceClock.uptime(), wanted: wanted))
        pollStarts(slowly: false)
    }

    func isWaiting(_ player: LoomAudioPlayer) -> Bool {
        pendingStarts.contains { $0.player === player && $0.wanted() }
    }

    private func pollStarts(slowly: Bool) {
        guard startPoll == nil || pollsSlowly != slowly else { return }
        startPoll?()
        pollsSlowly = slowly
        startPoll = LoomAudioTimers.shared.schedule(every: slowly ? Self.startRetrySeconds : 0.004) { [weak self] in self?.servicePendingStarts() }
    }

    private func servicePendingStarts() {
        pendingStarts.removeAll { !$0.player.isAttached || !$0.wanted() }
        if outputIsRendering() {
            let ready = pendingStarts
            pendingStarts.removeAll()
            for start in ready where start.wanted() { start.player.play() }
        }
        let now = LoomTraceClock.uptime(), stopped = !driver.isRunning
        let waiting = pendingStarts.count
        pendingStarts.removeAll { !$0.persists && (stopped || now - $0.began > Self.startWaitSeconds) }
        droppedStarts += waiting - pendingStarts.count
        guard !pendingStarts.isEmpty else {
            startPoll?()
            startPoll = nil
            return
        }
        if stopped, ensureRunning() { restarted = now }
        let latest = pendingStarts.reduce(restarted) { max($0, $1.began) }
        pollStarts(slowly: !driver.isRunning || now - latest > Self.startWaitSeconds)
    }

    func noteIdle() {
        guard !offline, driver.isRunning, idleTimer == nil, !isNeeded else { return }
        idleTimer = LoomAudioTimers.shared.schedule(after: idleStopSeconds) { [weak self] in
            guard let self else { return }
            self.idleTimer = nil
            if !self.isNeeded { self.driver.pause() }
        }
    }

    func noteBusy() {
        idleTimer?()
        idleTimer = nil
    }

    func reconfigure() {
        let current = driver.isRunning ? starts : .max
        if isNeeded { ensureRunning() }
        for member in members.values { member.session?.restartSounds(startedBefore: current) }
    }

    @discardableResult
    public func pump(frames: Int) -> Bool {
        renderOffline(frames: frames) { _ in } == frames
    }

    func renderOffline(frames: Int, _ rendered: (Int) -> Void) -> Int? {
        guard offline, !failed, driver.isRunning || driver.start() else { return nil }
        var done = 0
        while done < frames {
            guard let count = driver.renderOffline(min(Self.offlineChunk, frames - done)) else { return nil }
            if count == 0 { break }
            rendered(count)
            done += count
            renderedFrames += count
            serviceStreams()
        }
        return done
    }
}
