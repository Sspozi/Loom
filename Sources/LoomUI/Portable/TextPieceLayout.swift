import Foundation
import LoomCore

struct TextPieceSlab: Equatable {
    static let edge: CGFloat = 100_000
    static let whole = TextPieceSlab(minX: -edge, maxX: edge)

    let minX: CGFloat
    let maxX: CGFloat
}

struct TextPieceRange: Equatable {
    static let limit = 1 << 20

    let from: Int
    let to: Int

    init(from: Int, to: Int) {
        self.from = from
        self.to = to
    }

    init?(_ value: Value) {
        guard case let .list(bounds) = value, bounds.count == 2, let from = bounds[0].asInt, let to = bounds[1].asInt,
              (-Self.limit ... Self.limit).contains(from), (-Self.limit ... Self.limit).contains(to) else { return nil }
        self.init(from: from, to: to)
    }

    var holdsToken: Bool { contains(-1) }

    func contains(_ index: Int) -> Bool { index >= from && index < to }

    func parts(of run: some LoomGlyphRun) -> [Range<Int>] {
        let glyphs = run.glyphs
        guard !glyphs.isEmpty else { return [] }
        if run.isToken { return holdsToken ? [glyphs.indices] : [] }
        var parts: [Range<Int>] = []
        for (g, glyph) in glyphs.enumerated() where contains(glyph.index) {
            if let last = parts.last, last.upperBound == g {
                parts[parts.count - 1] = last.lowerBound ..< g + 1
            } else {
                parts.append(g ..< g + 1)
            }
        }
        return parts
    }

    func slabs(of run: some LoomGlyphRun) -> [TextPieceSlab] {
        let owners = run.glyphs.filter { $0.advance > 0 }.sorted { $0.x < $1.x }
        var slabs: [TextPieceSlab] = []
        for (k, glyph) in owners.enumerated() where contains(glyph.index) {
            let minX = k == 0 ? -TextPieceSlab.edge : glyph.x
            let maxX = k + 1 == owners.count ? TextPieceSlab.edge : owners[k + 1].x
            if let last = slabs.last, last.maxX == minX {
                slabs[slabs.count - 1] = TextPieceSlab(minX: last.minX, maxX: maxX)
            } else {
                slabs.append(TextPieceSlab(minX: minX, maxX: maxX))
            }
        }
        return slabs
    }
}
