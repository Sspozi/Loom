import Foundation

package struct LoomGlyphGroup: Equatable {
    package let location: Int
    package let glyphs: Range<Int>

    package init(location: Int, glyphs: Range<Int>) {
        self.location = location
        self.glyphs = glyphs
    }

    package static func ranges(of groups: [LoomGlyphGroup], runEnd: Int, in text: NSString) -> [NSRange] {
        let starts = groups.map(\.location).sorted()
        return groups.map { group in
            let start = group.location
            guard start >= 0, start < text.length else { return NSRange(location: start, length: 0) }
            let next = starts.first { $0 > start } ?? runEnd
            let end = max(NSMaxRange(text.rangeOfComposedCharacterSequence(at: start)), min(next, runEnd))
            return NSRange(location: start, length: max(0, min(end, text.length) - start))
        }
    }
}

package struct LoomGlyphGroups: Sequence, IteratorProtocol {
    private let indices: [Int]
    private let text: NSString
    private var position = 0

    package init(_ indices: [Int], in text: NSString) {
        self.indices = indices
        self.text = text
    }

    package mutating func next() -> LoomGlyphGroup? {
        guard position < indices.count else { return nil }
        let first = position, index = indices[first]
        let character = index >= 0 && index < text.length ? text.rangeOfComposedCharacterSequence(at: index) : NSRange(location: index, length: 1)
        position += 1
        while position < indices.count, NSLocationInRange(indices[position], character) { position += 1 }
        return LoomGlyphGroup(location: character.location, glyphs: first ..< position)
    }
}

extension LoomLineExtent {
    package init(of glyphs: Range<Int>, positions: [CGPoint], advances: [CGSize]) {
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        for glyph in glyphs {
            minX = min(minX, positions[glyph].x)
            maxX = max(maxX, positions[glyph].x + advances[glyph].width)
        }
        self.init(minX: minX, maxX: maxX)
    }
}
