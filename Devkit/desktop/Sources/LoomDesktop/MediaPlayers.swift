import CLoomHost
import LoomCore

final class MediaPlayers {
    private struct Player {
        weak var element: Element?
        let revision: Int?
        var clock = LoomMediaClock()
    }

    private var sources: [String: LoomMediaSource?] = [:]
    private var timelines: [UInt32: (revision: Int?, value: LoomMediaTimeline)] = [:]
    private var players: [ObjectIdentifier: Player] = [:]
    private static let loop = LoomMediaSource("media:loop")
    var inActiveWindow = true
    private var events: [(element: Element, event: Value)] = []

    func source(_ name: String) -> LoomMediaSource? {
        if let known = sources[name] { return known }
        let made = LoomMediaSource(name)
        if sources.count > 512 { sources.removeAll() }
        sources[name] = .some(made)
        return made
    }

    private func timeline(_ id: UInt32, revision: Int?) -> LoomMediaTimeline {
        if let known = timelines[id], known.revision == revision { return known.value }
        let made = LoomMediaTimeline(starts: (0..<loom_image_frame_count(id)).map { loom_image_frame_start(id, $0) }, duration: loom_image_duration(id))
        timelines[id] = (revision, made)
        return made
    }

    func show(_ e: Element, _ name: String, _ id: UInt32, revision: Int? = nil, at now: Double) -> (time: Double, moves: Bool)? {
        guard loom_image_state(id) == 1 else { return nil }
        let own = source(name).flatMap { $0.controlsPlayback ? $0 : nil }
        guard let source = own ?? (loom_image_frame_count(id) > 1 ? Self.loop : nil) else { return nil }
        let key = ObjectIdentifier(e), timeline = timeline(id, revision: revision)
        if players[key] == nil { players = players.filter { $0.value.element != nil } }
        var player = players[key].flatMap { $0.element === e && $0.revision == revision ? $0 : nil } ?? Player(element: e, revision: revision)
        let shown = player.clock.show(source, timeline, at: now, inActiveWindow: inActiveWindow)
        players[key] = player
        if own != nil, e.style.onChange != nil { events += shown.events.map { (e, $0) } }
        return (timeline.time(showing: shown.frame), shown.moves)
    }

    func takeEvents() -> [(element: Element, event: Value)] {
        guard !events.isEmpty else { return [] }
        defer { events = [] }
        return events
    }
}
