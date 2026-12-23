import Foundation

package enum LoomGlyphCaretRules {
    static func isPlain(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x20...0x7E, 0xA0...0xAC, 0xAE...0x2FF, 0x400...0x481, 0x2010...0x2027: return true
        default: return false
        }
    }

    package static func keepsGlyphs(recoloredAt borders: [Int], in text: String) -> Bool {
        let units = Array(text.utf16)
        guard borders.allSatisfy({ $0 > 0 && $0 < units.count && isPlain(units[$0 - 1]) && isPlain(units[$0]) }) else { return false }
        var startsLeftToRight = false
        for (index, unit) in units.enumerated() {
            switch unit {
            case 0x0A: startsLeftToRight = false
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x24F, 0x400...0x481: startsLeftToRight = true
            case 0x200D where index > 0 && index + 1 < units.count && min(units[index - 1], units[index + 1]) >= 0x2600: continue
            case 0...0x1F, 0x7F...0x9F, 0xAD, 0x300...0x36F, 0x483...0x489, 0x61C, 0x180E, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x206F, 0x20D0...0x20FF, 0xFEFF, 0xFFF9...0xFFFC: return false
            case 0x590...0x8FF, 0xD802, 0xD803, 0xD83A, 0xD83B, 0xFB1D...0xFDFF, 0xFE70...0xFEFE: if !startsLeftToRight { return false }
            default: continue
            }
        }
        return true
    }

    static func startsVisibleCharacter(in text: NSString, at index: Int) -> Bool {
        let unit = text.character(at: index)
        guard Unicode.Scalar(unit).map({ !CharacterSet.controlCharacters.contains($0) }) ?? (0xD83C...0xD83E).contains(unit) else { return false }
        return text.rangeOfComposedCharacterSequence(at: index).location == index
    }

    static func isPlainEdge(in text: NSString, at index: Int, start: Int, end: Int) -> Bool {
        isPlain(text.character(at: index))
            && (index == start || isPlain(text.character(at: index - 1)))
            && (index + 1 == end || isPlain(text.character(at: index + 1)) || startsVisibleCharacter(in: text, at: index + 1))
    }

    static func isCharacter(in text: NSString, from start: Int, to end: Int, startsRun: Bool) -> Bool {
        if end == start + 1, !startsRun || (isPlain(text.character(at: start)) && (start == 0 || isPlain(text.character(at: start - 1)))) { return true }
        let character = text.rangeOfComposedCharacterSequence(at: start)
        return character.location == start && (end == start + 1 || end == NSMaxRange(character))
    }

    static func endsWithSpaceAfterWord(in text: NSString, start: Int, end: Int) -> Bool {
        end - start > 1 && text.character(at: end - 1) == 0x20 && text.character(at: end - 2) != 0x20 && isPlain(text.character(at: end - 2))
            && (end == text.length || isPlain(text.character(at: end)) || startsVisibleCharacter(in: text, at: end))
    }

    static func kernedCaretOffset(
        previousPen: CGFloat,
        previousAdvance: CGFloat,
        beforeAdvance: CGFloat,
        beforeKern: CGFloat,
        glyphPen: CGFloat,
        glyphAdvance: CGFloat,
        afterAdvance: CGFloat?,
        afterKern: CGFloat?,
        centersInKerning: Bool
    ) -> CGFloat? {
        if beforeKern == 0 {
            return beforeAdvance == previousAdvance ? glyphPen : nil
        }
        guard beforeAdvance + beforeKern == previousAdvance,
              previousAdvance - beforeKern == beforeAdvance,
              glyphAdvance > 0,
              let afterAdvance,
              let afterKern,
              afterAdvance > 0,
              afterAdvance + afterKern == glyphAdvance,
              centersInKerning else { return nil }
        return (previousPen + beforeAdvance + glyphPen) / 2
    }
}
