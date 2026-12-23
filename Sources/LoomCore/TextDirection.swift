public enum LoomTextDirection {
    private static let limit = 4096

    static func isRightToLeft(_ text: String) -> Bool {
        guard text.utf16.count <= limit else { return false }
        for scalar in text.unicodeScalars {
            if let decided = strongDirection(scalar) { return decided }
        }
        return false
    }

    public static func lines(_ text: String, starts: [Int]) -> [Bool] {
        var paragraphs: [(start: Int, isRightToLeft: Bool)] = [], start = 0, isRightToLeft = false
        for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
            isRightToLeft = paragraph.unicodeScalars.lazy.compactMap(strongDirection).first ?? isRightToLeft
            paragraphs.append((start, isRightToLeft))
            start += paragraph.utf8.count + 1
        }
        return starts.map { line in paragraphs.last { $0.start <= line }?.isRightToLeft ?? false }
    }

    private static func strongDirection(_ scalar: Unicode.Scalar) -> Bool? {
        switch scalar.value {
        case 0x200E: return false
        case 0x200F, 0x061C: return true
        default: return isLetter(scalar) ? belongsToRightToLeftScript(scalar) : nil
        }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }

    private static func belongsToRightToLeftScript(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return true
        default: return false
        }
    }
}
