import CLoomHost
import Foundation
import LoomCore

final class SegmentStrip {
    weak var element: Element?
    var slides = true
    private var state = LoomSegmentsState()
    private var place: Track<Double>?
    private var options: Value?
    var icons: [LoomSegmentIconStrip] = []

    init(_ element: Element) { self.element = element }

    var offset: CGFloat { state.scrollOffset }
    var isHeld: Bool { state.isTracking }

    func update(_ e: Element, _ layout: SegmentsLayout, at time: Double) {
        let changed = options != nil && options != e.style.steps
        options = e.style.steps
        state.layout = layout.shape
        let shows = state.selectedIndex != nil && slides
        if icons.count > layout.icons.count { icons.removeLast(icons.count - layout.icons.count) }
        while icons.count < layout.icons.count { icons.append(LoomSegmentIconStrip()) }
        for (index, names) in layout.icons.enumerated() { icons[index].update(names, animated: shows, at: time) }
        if changed { state.dropTracking() }
        perform(state.apply(index: layout.selected, position: e.style.position, count: layout.slots.count, resets: changed && e.style.overlapping, clears: true), at: time)
        _ = state.fitViewport()
    }

    func scroll(to offset: CGFloat) { _ = state.scroll(to: offset) }

    func press(at p: CGPoint, time: Double) {
        if state.press(at: p) { perform(state.lift(permitted: false), at: time) }
    }

    func drag(to p: CGPoint, time: Double) { perform(state.drag(to: p), at: time) }

    func release(at p: CGPoint, time: Double) -> Int? {
        let (pick, change) = state.release(at: p)
        perform(change, at: time)
        return pick?.index
    }

    func cancel(at time: Double) { perform(state.cancel(), at: time) }

    func pill(at time: Double) -> (place: CGFloat, moves: Bool)? {
        guard var shown = place else { return nil }
        let value = shown.aim(shown.target, nil, at: time)
        place = shown
        return (CGFloat(value), shown.running)
    }

    private func perform(_ change: LoomSegmentsState.Change, at time: Double) {
        guard case let .selection(target, animated) = change else {
            if state.position == nil { place = nil }
            return
        }
        let movement = state.select(target, animated: animated && slides, now: time, reduceMotion: !slides)
        if case let .spring(duration) = movement.transition, place != nil {
            _ = place?.aim(Double(target), LoomSlideMotion.curve(over: duration), at: time)
        } else {
            place = Track(Double(target))
        }
    }
}

struct SegmentsLayout {
    let rect: CGRect
    let labels: [TextBlock]
    let icons: [[String]]
    let shape: LoomSegmentsLayout
    let slots: [CGRect]
    let selected: Int?

    var limit: CGFloat { shape.maximumScrollOffset }

    init(_ e: Element, _ type: Typesetter, scrolledBy offset: CGFloat = 0) {
        let s = e.style, padding = s.padding, options = LoomSegmentOption.read(s.steps), face = Self.face(e, type)
        let rect = CGRect(x: padding.leading, y: padding.top, width: max(0, e.frame.width - padding.horizontal), height: max(0, e.frame.height - padding.top - padding.bottom))
        self.rect = rect
        labels = options.map { type.line($0.title, face, Ink(0, 0, 0)) }
        icons = options.map(\.icons)
        var shape = LoomSegmentsLayout()
        shape.bounds = CGRect(origin: .zero, size: rect.size)
        shape.labelSizes = Self.sizes(labels, options)
        shape.compact = s.compact
        shape.overlapping = s.overlapping
        shape.elementRightToLeft = e.rightToLeft
        shape.fillsHeight = true
        self.shape = shape
        slots = shape.slots(scrollOffset: offset).map { $0.offsetBy(dx: rect.minX, dy: rect.minY) }
        selected = LoomSegmentSelection.exactIndex(of: s.value, count: labels.count)
    }

    private static func face(_ e: Element, _ type: Typesetter) -> Face {
        var font = e.effectiveFont
        font.style = nil
        font.monospaced = nil
        font.digits = nil
        font.size = e.style.compact ? 13 : 14
        font.weight = "medium"
        return type.palette.face(font)
    }

    private static func sizes(_ labels: [TextBlock], _ options: [LoomSegmentOption]) -> [CGSize] {
        zip(labels, options).map { LoomSegmentsGeometry.itemSize(text: $0.size, iconCount: $1.icons.count) }
    }

    static func measure(_ e: Element, _ type: Typesetter, maxWidth: CGFloat) -> CGSize? {
        let s = e.style, options = LoomSegmentOption.read(s.steps), face = face(e, type)
        let widths = sizes(options.map { type.line($0.title, face, Ink(0, 0, 0)) }, options).map(\.width)
        if s.overlapping {
            let height = s.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
            return CGSize(width: LoomSegmentsGeometry.overlappingFrames(labelWidths: widths, height: height).last?.maxX ?? 0, height: height)
        }
        guard s.width == nil, s.maxWidth != .infinity, s.widthPercent == nil else { return nil }
        return LoomSegmentsGeometry.contentSize(labelWidths: widths, fits: s.fit || options.contains { !$0.icons.isEmpty }, compact: s.compact, maxWidth: maxWidth)
    }

    func pill(at place: CGFloat) -> CGRect { shape.pillFrame(at: place, slots: slots) }

    func inner(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - rect.minX, y: p.y - rect.minY) }

    func index(at p: CGPoint) -> Int? {
        guard rect.contains(p), let last = slots.last else { return nil }
        guard shape.overlapping || (shape.rightToLeft ? p.x >= last.minX : p.x < last.maxX) else { return nil }
        return shape.pressedSlot(at: p, slots: slots)
    }
}

extension Element {
    var glassBackdrop: Value { kind == .segments && style.backdrop != .null ? LoomSegmentsGeometry.glass(style.backdrop) : style.backdrop }
}

extension Painter {
    func strip(_ e: Element) -> SegmentStrip {
        let id = ObjectIdentifier(e)
        if let known = segmentStrips[id], known.element === e { return known }
        let made = SegmentStrip(e)
        segmentStrips[id] = made
        return made
    }

    func segmentsLayout(_ e: Element) -> SegmentsLayout {
        let strip = strip(e)
        strip.slides = !reducesMotion
        if strip.isHeld, pressed !== e || e.style.disabled { strip.cancel(at: clock.now) }
        let layout = SegmentsLayout(e, type, scrolledBy: strip.offset), offset = strip.offset
        strip.update(e, layout, at: clock.now)
        return strip.offset == offset ? layout : SegmentsLayout(e, type, scrolledBy: strip.offset)
    }

    func scrollsTitles(_ e: Element) -> Bool { e.kind == .segments && glassControl(e) == nil && segmentsLayout(e).limit > 0 }

    func holdTitles(_ e: Element, at p: CGPoint) {
        let layout = segmentsLayout(e)
        guard layout.index(at: p) != nil else { return }
        strip(e).press(at: layout.inner(p), time: clock.now)
        loom_host_redraw()
    }

    func dragTitles(_ e: Element, to p: CGPoint) {
        let strip = strip(e)
        guard strip.isHeld else { return }
        strip.drag(to: segmentsLayout(e).inner(p), time: clock.now)
        loom_host_redraw()
    }

    func releaseTitles(_ e: Element, at p: CGPoint?) -> Int? {
        let strip = strip(e)
        guard strip.isHeld else { return nil }
        defer { loom_host_redraw() }
        guard let p, !e.style.disabled else {
            strip.cancel(at: clock.now)
            return nil
        }
        let padding = e.style.padding
        return strip.release(at: CGPoint(x: p.x - padding.leading, y: p.y - padding.top), time: clock.now)
    }

    func scrollTitles(_ e: Element, to offset: CGFloat) {
        _ = segmentsLayout(e)
        strip(e).scroll(to: offset)
        loom_host_redraw()
    }

    func segments(_ e: Element, _ c: Canvas) {
        let s = e.style, layout = segmentsLayout(e)
        if s.background != nil || s.backdrop == .null { c.fill(layout.rect, Radii(Double(layout.rect.height) / 2), palette.ink(s.background, "surface")) }
        guard layout.limit > 0 else { return titles(e, layout, c) }
        c.clipping(layout.rect, Radii(Double(layout.rect.height) / 2)) { titles(e, layout, $0) }
    }

    private func titles(_ e: Element, _ layout: SegmentsLayout, _ c: Canvas) {
        let s = e.style, scale = CGFloat(tilts.scale), strip = strip(e), shown = layout.slots.isEmpty ? nil : strip.pill(at: clock.now)
        if shown?.moves == true { again(1.0 / 60) }
        let inks = LoomSegmentsInks(backdrop: s.backdrop, darkTheme: palette.isDark)
        let ink = inks.isWhite ? Ink(1, 1, 1) : palette.ink(.token("text"), "text")
        if let pill = shown.map({ layout.pill(at: $0.place) }) { c.fill(pill, Radii(Double(pill.height) / 2), ink.opaque(Double(inks.pillAlpha))) }
        for (index, (label, slot)) in zip(layout.labels, layout.slots).enumerated() {
            let shape = layout.shape, size = shape.labelSizes[index]
            let frame = shape.labelFrame(size: size, slot: slot, scale: scale), text = shape.textFrame(size: label.size, label: size, scale: scale)
            let top = layout.rect.minY + frame.minY
            c.text(label, x: Double(frame.minX + text.minX), y: Double(top + text.minY), width: Double(text.width), align: .start, tint: ink)
            let (poses, moves) = strip.icons[index].poses(at: clock.now, isReady: { !images.loading($0) }) {
                shape.iconFrame(at: $0, textWidth: label.size.width, label: size, scale: scale)
            }
            if moves { again(1.0 / 60) }
            for pose in poses where pose.opacity > 0 {
                var c = c
                c.alpha *= pose.opacity
                draw(pose.name, c, pose.frame.offsetBy(dx: frame.minX, dy: top), Radii(), mode: "fit", current: ink, tint: nil)
            }
        }
    }

    func segment(of e: Element, at p: CGPoint) -> Int? {
        if let control = glassControl(e) { return control.index(at: p) }
        return segmentsLayout(e).index(at: p)
    }
}
