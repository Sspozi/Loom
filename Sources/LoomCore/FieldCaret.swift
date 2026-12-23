import Foundation

public enum LoomFieldCaret {
    public static func location(after text: String, replacing previous: String, caret: Range<Int>) -> Int {
        let end = text.utf16.count
        guard caret.isEmpty, caret.lowerBound < previous.utf16.count, content(of: previous) == content(of: text) else { return end }
        let typed = content(of: String(previous.utf16.prefix(caret.lowerBound)) ?? "").count
        guard typed > 0 else { return 0 }
        var seen = 0
        var offset = 0
        for character in text {
            offset += character.utf16.count
            if isContent(character) { seen += 1 }
            if seen == typed { return offset }
        }
        return end
    }

    private static func isContent(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    private static func content(of text: String) -> [String] {
        text.filter(isContent).map { character in character.wholeNumberValue.map(String.init) ?? character.uppercased().lowercased() }
    }
}
