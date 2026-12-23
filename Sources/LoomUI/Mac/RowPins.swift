import Foundation
import LoomCore

final class LoomRowPins: LoomViewPlugin {
    private struct Placed {
        weak var element: Element?
        let id: String
        let shift: CGFloat
        let resting: LoomSpanPin
        let top: CGFloat
        let leader: String?
    }

    private static let parked: CGFloat = -100_000
    private static let rest: TimeInterval = 0.2

    private weak var view: LoomView?
    private var elements: [(element: Element, spec: LoomRowPinSpec, top: CGFloat)] = []
    private var placed: [ObjectIdentifier: Placed] = [:]
    private var keys: (list: ObjectIdentifier, generation: Int, indices: [Value: Int])?
    private var keysGeneration = 0
    private var held = false
    private var before: (pins: [ObjectIdentifier: Placed], rows: LoomPinRows?, offset: CGFloat, viewport: CGFloat)?
    private var motionSerial = 0
    private var window = LoomRowPinWindow()
    private var announcing = false
    private var floating: [String: Bool] = [:]
    private var distance: CGFloat?
    private var movedAt: TimeInterval = 0
    private var moving = false
    private let motion = LoomRowPinMotion()

    init(view: LoomView) { self.view = view }

    var needs: LoomPluginNeeds { [.transforms, .hitMapping] }
    var blocksScrollFastPath: Bool { false }

    func detach(_ view: LoomView) { motion.stopAll() }

    func shift(for element: Element) -> CGFloat? {
        guard element.style.rowPin != .null, view?.rowPinSource != nil else { return nil }
        return placed[ObjectIdentifier(element)]?.shift ?? LoomRowPins.parked
    }

    func nextMotionKey() -> String {
        motionSerial &+= 1
        return "loom.rowPin.move.\(motionSerial)"
    }

    func didRender(_ view: LoomView) {
        elements.removeAll(keepingCapacity: true)
        func note(_ element: Element) {
            guard let spec = LoomRowPinSpec(element.style.rowPin) else { return }
            elements.append((element, spec, LoomRowPins.top(of: element)))
        }
        note(view.runtime.root)
        view.runtime.root.forEachDescendant(note)
        let live = Set(elements.map { ObjectIdentifier($0.element) })
        placed = placed.filter { live.contains($0.key) && $0.value.element != nil }
        place()
    }

    func sourceChanged() {
        placed = [:]
        for (element, _, _) in elements { view?.refreshTransform(element) }
        rowsChanged()
    }

    func rowsChanged() {
        keysGeneration &+= 1
        place()
    }

    func hold() {
        guard before == nil else { return }
        let source = view?.rowPinSource, scroll = source?.firstScroll()
        before = (placed, source.flatMap { source in scroll.flatMap { rows(of: $0, in: source) } }, scroll?.scrollOffset.y ?? 0, scroll?.frame.height ?? 0)
        held = true
    }

    func release(duration: Double, animate: (Element, [CGFloat], [CGFloat]) -> Void) {
        let old = before
        held = false
        place()
        before = nil
        guard let old, duration > 0, view?.window != nil else { return }
        for (element, spec, _) in elements {
            let id = ObjectIdentifier(element), known = old.pins[id]
            guard let end = placed[id],
                  let start = known?.resting ?? old.rows.flatMap({ spec.pin(in: $0, height: end.resting.height, viewport: old.viewport) })?.placed(at: old.offset) else { continue }
            guard let motion = end.resting.release(from: start, previousTop: known?.top, to: end.top) else { continue }
            animate(element, motion.values, motion.progress)
        }
    }

    func place() {
        guard !held, let view, let source = view.rowPinSource, let scroll = source.firstScroll(), let rows = rows(of: scroll, in: source) else { return }
        let offset = scroll.scrollOffset.y
        if !announcing, view.runtime.hasHandler("rowPinRows"), let near = window.moved(over: rows, at: offset, viewport: scroll.frame.height) {
            announcing = true
            view.runtime.handle("rowPinRows", [.int(near.lowerBound), .int(near.upperBound)])
            view.updateNow()
            announcing = false
        }
        let origin = LoomRowPins.top(of: scroll) + scroll.frame.minY
        let plan = LoomRowPinPlan(elements.map { ($0.spec, $0.element.frame.height) }, rows: rows, viewport: scroll.frame.height)
        var now: [String: Bool] = [:]
        motion.place(in: view, source: source, scroll: scroll) { scale, glide in
            for (index, item) in plan.items.enumerated() {
                guard let item else { continue }
                let (element, spec, own) = elements[index]
                let id = ObjectIdentifier(element)
                let placement = plan.placement(item, at: offset, scale: scale, glide: glide?.offsets ?? [])
                let top = placement.top
                let shift = placement.shift + origin - own - element.frame.minY
                if let away = placement.heldAway { now[spec.id] = away }
                let previous = placed[id]
                let leader = placement.leader.map { elements[$0].spec.id }
                placed[id] = Placed(element: element, id: spec.id, shift: shift, resting: item.pin.placed(at: offset), top: top - offset, leader: leader)
                if previous?.shift != shift { view.refreshTransform(element) }
                var hop: CGFloat?
                if before == nil, let previous, let old = previous.leader, let leader, old != leader, view.window != nil {
                    let distance = previous.top - top + offset
                    if abs(distance) > 0.25 { hop = distance }
                }
                motion.apply(to: element, shift: shift, hop: hop, key: nextMotionKey(), glide: glide) { path in
                    plan.glide(item, times: path.times, offsets: path.offsets, from: offset)
                }
            }
        }
        report(now, to: view)
    }

    private func report(_ now: [String: Bool], to view: LoomView) {
        let old = floating
        guard old != now else { return }
        floating = now
        guard view.runtime.hasHandler("rowPinHeld") else { return }
        for id in old.keys.sorted() where now[id] == nil { view.runtime.handle("rowPinHeld", [.string(id), .bool(false), .bool(false)]) }
        for (id, away) in now.sorted(by: { $0.key < $1.key }) where old[id] != away { view.runtime.handle("rowPinHeld", [.string(id), .bool(true), .bool(away)]) }
        view.updateIfPending()
    }

    func scrolled() {
        place()
        guard let view, view.runtime.hasHandler("rowPinScroll"), let scroll = view.rowPinSource?.firstScroll() else { return }
        let now = scroll.maxScrollOffset - scroll.scrollOffset.y
        defer { distance = now }
        guard let distance, abs(distance - now) > 0.01 else { return }
        movedAt = LoomHostClock.now
        guard !moving else { return }
        moving = true
        tell(view, moving: true)
        settle(after: LoomRowPins.rest)
    }

    private func settle(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let view = self.view else { return }
            let left = self.movedAt + LoomRowPins.rest - LoomHostClock.now
            if left > 0.001 { return self.settle(after: left) }
            self.moving = false
            self.tell(view, moving: false)
        }
    }

    private func tell(_ view: LoomView, moving: Bool) {
        view.runtime.handle("rowPinScroll", [.bool(moving)])
        view.updateIfPending()
    }

    private func rows(of scroll: Element, in source: LoomView) -> LoomPinRows? {
        for list in source.runtime.lazyForEaches {
            guard let (owner, origin) = source.verticalListTop(list), owner === scroll, list.offsetsLaidOut else { continue }
            let offsets = list.rowOffsets, heights = list.rowHeightList
            guard offsets.count == list.rowCount, heights.count == list.rowCount else { return nil }
            let id = ObjectIdentifier(list)
            if keys?.list != id || keys?.generation != keysGeneration || keys?.indices.count != list.rowCount {
                let indices = Dictionary(source.runtime.rowKeys(list).enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
                keys = (id, keysGeneration, indices)
            }
            return LoomPinRows(offsets: offsets, heights: heights, origin: origin, indices: keys?.indices ?? [:])
        }
        return nil
    }

    private static func top(of element: Element) -> CGFloat {
        var y: CGFloat = 0
        var parent = element.parent
        while let next = parent {
            if !next.kind.isTransparent { y += next.frame.minY }
            parent = next.parent
        }
        return y
    }
}

struct LoomRowPinFollower {
    weak var view: LoomView?
}

extension LoomView {
    private var rowPins: LoomRowPins? { plugin(LoomRowPins.self) }

    public func pinRows(to source: LoomView?) {
        guard rowPinSource !== source else { return }
        if let old = rowPinSource {
            if let observer = rowPinObserver { old.removeScrollObserver(observer) }
            old.rowPinFollowers.removeAll { $0.view == nil || $0.view === self }
        }
        rowPinSource = source
        rowPinObserver = source?.addScrollObserver { [weak self] _ in self?.rowPins?.scrolled() }
        source?.rowPinFollowers.append(LoomRowPinFollower(view: self))
        rowPins?.sourceChanged()
    }

    public func holdRowPins() { rowPins?.hold() }

    func notePinnedRowsRendered() {
        for follower in rowPinFollowers { follower.view?.rowPins?.rowsChanged() }
    }

    func notePinnedRowsGlide() {
        for follower in rowPinFollowers { follower.view?.rowPins?.place() }
    }
}
