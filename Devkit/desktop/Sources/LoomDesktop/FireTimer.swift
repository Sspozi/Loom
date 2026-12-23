import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry

final class FireTimer {
    private struct Key: Equatable {
        let style: UInt64
        let palette: Int
    }

    private(set) var state = FireTimerState()
    private(set) var inks: [Ink] = []
    private(set) var overlay: LoomFireTimerSparksSimulation?
    private var blend = FireTimerBlend([])
    private var key: Key?
    private var held = false

    static func of(_ e: Element) -> FireTimer {
        let timer = e.renderObject as? FireTimer ?? FireTimer()
        e.renderObject = timer
        return timer
    }

    func update(_ e: Element, _ palette: Palette, _ generation: Int, wall: Double) {
        let key = Key(style: UInt64(e.styleStamp), palette: generation)
        guard key != self.key else { return }
        self.key = key
        let s = e.style, listed = (s.steps.asList ?? []).compactMap { ColorRef($0).flatMap { palette.ink($0) } }
        inks = listed.isEmpty ? [palette.ink(s.foreground ?? s.tint, "accent")] : Array(listed.prefix(16))
        blend = FireTimerBlend(inks.map { SIMD4($0.r, $0.g, $0.b, $0.a) })
        _ = state.set(deadline: s.value, timeout: s.maxValue, paused: s.hold, at: wall)
    }

    func ink(at wall: Double) -> Ink {
        guard let progress = FireTimerBlend.progress(deadline: state.deadline, timeout: state.timeout, wall: wall) else { return inks[0] }
        let (index, color) = blend.at(progress)
        return color.map { Ink($0.x, $0.y, $0.z, $0.w) } ?? inks[index]
    }

    func delay(_ geometry: FireTimerGeometry, scale: Double, wall: Double) -> Double? {
        guard state.counting, !state.paused else { return nil }
        return FireTimerPace.delay(remaining: state.remaining(at: wall), timeout: state.timeout, radius: Double(geometry.radius), scale: scale, wall: wall, colorCount: inks.count, perSecondStep: blend.perSecondStep)
    }

    func advance(_ geometry: FireTimerGeometry, share: CGFloat, at time: Double) {
        let hold = share == 0.99, angle = FireTimerTiming.angle(share), head = geometry.head(angle)
        defer { held = hold }
        guard overlay == nil || !hold || !held else { return }
        var sparks = overlay ?? LoomFireTimerSparksSimulation()
        sparks.advance(time: time, head: LoomPoint(x: Double(head.x), y: Double(head.y)), angle: Double(angle), random: { .random(in: 0..<$0) }, speedRandom: { .random(in: 0...(.max)) })
        overlay = sparks
    }

    func stopOverlay() { overlay = nil }

    func events(_ e: Element, at wall: Double) -> [FireTimerEvent] { state.events(at: wall, hasEvents: e.style.onChange != nil) }
}

extension Painter {
    func fireTimer(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let timer = FireTimer.of(e), s = e.style, now = wall()
        timer.update(e, palette, type.generation, wall: now)
        fireTimers.append(e)
        let ink = timer.ink(at: now), disc = FireTimerRingLayout.normalizeDisc(s.inset), lineWidth = FireTimerRingLayout.normalizeLineWidth(s.lineWidth)
        if disc > 0 {
            c.fill(FireTimerRingLayout.discFrame(in: bounds.size, disc: disc), Radii(disc / 2), ink)
        }
        guard let layout = FireTimerRingBox(size: bounds.size, lineWidth: lineWidth, stateTimed: timer.state.timed) else { return timer.stopOverlay() }
        let geometry = layout.geometry
        let left = timer.state.remaining(at: now), share = FireTimerTiming.share(left, timeout: timer.state.timeout)
        let ring = c.moved(Double(geometry.origin.x), Double(geometry.origin.y), opacity: 1)
        if share > 0 { ring.arc(geometry.center, Double(geometry.radius), Double(FireTimerTiming.angle(share)), 1.5 * .pi, width: Double(lineWidth), ink) }
        let diameter = FireTimerEmitter.diameter(lineWidth: lineWidth)
        func spark(_ x: Double, _ y: Double, _ opacity: Double) {
            ring.fill(CGRect(x: x - Double(diameter) / 2, y: y - Double(diameter) / 2, width: Double(diameter), height: Double(diameter)), Radii(diameter / 2), ink.faded(opacity))
        }
        if s.markers.isTruthy, trusted, timer.state.counting, left > 0 {
            timer.advance(geometry, share: share, at: time)
            for particle in timer.overlay?.particles ?? [] { spark(particle.position.x, particle.position.y, particle.opacity(at: time)) }
            again(1.0 / 60)
        } else {
            timer.stopOverlay()
            if timer.state.counting {
                let sparks = FireTimerEmitter.sparks(geometry, timeout: timer.state.timeout, remaining: left)
                for particle in sparks { spark(Double(particle.position.x), Double(particle.position.y), particle.opacity) }
                if !timer.state.paused, !sparks.isEmpty { again(1.0 / 60) }
            }
        }
        if let delay = timer.delay(geometry, scale: Double(scale) * c.t.magnitude, wall: now) { again(delay) }
        if let due = timer.state.due(at: now, hasEvents: s.onChange != nil) { again(max(0, due - now)) }
    }
}
