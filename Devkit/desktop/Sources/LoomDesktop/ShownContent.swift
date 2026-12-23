import Foundation
import LoomCore

final class ShownContent {
    struct Face: Equatable {
        var name: String
        var tint: Ink?
    }

    private struct Text {
        let placed: Typesetter.Placed
        let count: String?
        let frame: CGRect
    }

    private var link: ElementLink
    private var turn = 0
    private var text: Text?
    private(set) var face: Face?
    private(set) var swap: LoomContentSwap<(placed: Typesetter.Placed, origin: CGPoint)>?
    private(set) var fade: LoomContentSwap<Face>?
    private(set) var roll: LoomCounterRoll?
    private var carried = CGPoint.zero

    init(_ e: Element) { link = e.link }

    var frame: CGRect { (text?.frame ?? .zero).offsetBy(dx: -carried.x, dy: -carried.y) }

    private func follows(_ e: Element, _ turn: Int) -> Bool {
        let follows = turn == self.turn + 1 && link === e.link
        if link !== e.link { link = e.link }
        self.turn = turn
        return follows
    }

    func show(_ next: Typesetter.Placed, _ e: Element, _ type: Typesetter, turn: Int, reducesMotion: Bool, moves: Bool, at time: Double) -> Bool {
        let s = e.style, follows = follows(e, turn), before = text
        let count = before?.placed.block === next.block ? before?.count : s.counterCount
        let shown = Text(placed: next, count: count, frame: e.frame.offsetBy(dx: s.offsetX, dy: s.offsetY))
        let old = moves ? before.map { Text(placed: $0.placed, count: $0.count, frame: shown.frame) } : before
        text = shown
        if !follows || swap?.isRunning(at: time) == false { swap = nil }
        if !follows || roll?.isRunning(at: time) == false { roll = nil }
        if swap == nil, roll == nil {
            carried = .zero
        } else if moves, let before {
            carried.x += shown.frame.minX - before.frame.minX
            carried.y += shown.frame.minY - before.frame.minY
        }
        guard follows, let old, old.placed.block !== next.block else { return false }
        if s.counter.isEmpty {
            guard let transition = LoomContentTransition.text(s.contentTransition, from: old.placed.string, to: next.string, reducesMotion: reducesMotion) else { return true }
            var swap = swap ?? LoomContentSwap()
            let origin = LoomContentTransition.origin(leaving: old.frame, for: shown.frame)
            swap.replace((old.placed, CGPoint(x: origin.x - carried.x, y: origin.y - carried.y)), with: transition, at: time)
            self.swap = swap
        } else if !next.matches(old.placed) || reducesMotion {
            roll = nil
        } else if next.string != old.placed.string {
            guard let from = line(old, type), let to = line(shown, type) else {
                roll = nil
                return true
            }
            var roll = roll ?? LoomCounterRoll(from)
            roll.change(to: to, reversed: s.counterReversed, at: time)
            self.roll = roll
        }
        return true
    }

    private func line(_ text: Text, _ type: Typesetter) -> LoomCounterRoll.Line? {
        let placed = text.placed, string = placed.string, segments = LoomCounterText.segments(string, count: text.count ?? string)
        let ends = segments.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.text.utf8.count) }
        guard let edges = type.edges(placed.block, ends), let width = edges.last else { return nil }
        let origin = Double(text.frame.minX - carried.x + placed.origin.x) + placed.block.lead(0, width: placed.width, align: placed.align)
        return LoomCounterRoll.Line(segments: segments, edges: edges, width: width, origin: origin)
    }

    func show(_ next: Face, _ e: Element, _ images: Images, turn: Int, at time: Double) -> Bool {
        let follows = follows(e, turn)
        if !follows || fade?.isRunning(at: time) == false { fade = nil }
        guard next != face else { return false }
        guard follows, let face, let transition = LoomContentTransition.image(e.style.crossfade, from: images.kind(face.name), to: images.kind(next.name), hosted: e.style.crossfadesHosted) else {
            (self.face, fade) = (next, nil)
            return false
        }
        if !next.name.isEmpty, images.loading(next.name) { return false }
        var fade = fade ?? LoomContentSwap()
        fade.replace(face.name.isEmpty ? nil : face, with: transition, at: time)
        (self.face, self.fade) = (next, fade)
        return true
    }
}

extension Typesetter.Placed {
    var string: String { text == "\u{200b}" ? "" : text }

    func matches(_ other: Self) -> Bool {
        guard content.spans.count == 1, other.content.spans.count == 1, content.marks.isEmpty, other.content.marks.isEmpty, content.quotes.isEmpty, other.content.quotes.isEmpty, content.tint == other.content.tint,
              content.backgrounds.map(\.color) == other.content.backgrounds.map(\.color) else { return false }
        var span = content.spans[0]
        span.text = other.content.spans[0].text
        return span == other.content.spans[0]
    }
}
