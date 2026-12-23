import Foundation
@testable import LoomUI
import XCTest

final class TextEditorMenuTests: XCTestCase {
    private let range = NSRange(location: 4, length: 3)

    private func titles(_ items: [TextEditorMenuItem]) -> [String] {
        items.map {
            switch $0 {
            case .separator: return "-"
            case .share: return "share"
            case let .note(title): return "(\(title))"
            case let .command(title, _), let .choice(title, _, _): return title
            case let .submenu(title, _, _): return title + ">"
            }
        }
    }

    private func spelling(_ guesses: [String]) -> [TextEditorMenuItem] {
        var menu = TextEditorMenu()
        menu.noGuesses = "No Guesses"
        menu.ignoreSpelling = "Ignore"
        menu.learnSpelling = "Learn"
        menu.misspelling = .init(range: range, word: "teh", guesses: guesses)
        return menu.items
    }

    private let plain = ["Cut", "Copy", "Paste", "Paste and Match Style", "-", "Spelling and Grammar>", "Substitutions>", "Transformations>", "Speech>"]

    func testAPlainMenuEditsAndWrites() {
        XCTAssertEqual(titles(TextEditorMenu().items), plain)
    }

    func testASelectionCanBeSharedAndLookedUp() {
        var menu = TextEditorMenu()
        menu.sharesSelection = true
        menu.lookUp = .init(range: range, word: "cat", title: "Look Up cat")
        XCTAssertEqual(titles(menu.items), ["Look Up cat", "-", "Cut", "Copy", "Paste", "Paste and Match Style", "-", "share", "-"] + plain.suffix(4))
        XCTAssertEqual(menu.items.first, .choice("Look Up cat", action: "lookUpInDictionary:", .init(range: range, word: "cat", replacement: nil)))
    }

    func testAMisspelledWordOffersItsGuessesFirst() {
        let items = spelling(["the", "ten"])
        XCTAssertEqual(titles(items), ["the", "ten", "-", "Ignore", "Learn", "-"] + plain)
        XCTAssertEqual(items[1], .choice("ten", action: "applySpellingGuess:", .init(range: range, word: "teh", replacement: "ten")))
        XCTAssertEqual(items[3], .choice("Ignore", action: "ignoreSpelling:", .init(range: range, word: "teh", replacement: nil)))
        XCTAssertEqual(titles(spelling([])).prefix(4), ["(No Guesses)", "-", "Ignore", "Learn"])
        XCTAssertEqual(spelling((0..<20).map(String.init)).firstIndex(of: .separator), TextEditorMenuPolicy.maxSpellingGuesses)
    }

    func testEverySubmenuIsNamedByItsFirstCommand() {
        for case let .submenu(title, action, items) in TextEditorMenu().items {
            guard case let .command(_, first)? = items.first else { return XCTFail(title) }
            XCTAssertEqual(first, action, title)
            XCTAssertNotEqual(items.last, .separator, title)
        }
    }

    func testChangingCaseKeepsTheAttributesOfEachPart() {
        let key = NSAttributedString.Key("part")
        let text = NSMutableAttributedString(string: "stra\u{df}e", attributes: [key: 1])
        text.append(NSAttributedString(string: " weg", attributes: [key: 2]))
        func parts(_ text: NSAttributedString) -> [String] {
            var parts: [String] = []
            text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
                parts.append("\((text.string as NSString).substring(with: range))=\(value as? Int ?? 0)")
            }
            return parts
        }
        XCTAssertEqual(parts(TextEditorCaseChange.upper.apply(to: text)), ["STRASSE=1", " WEG=2"])
        XCTAssertEqual(parts(TextEditorCaseChange.capitalized.apply(to: text)), ["Stra\u{df}e=1", " Weg=2"])
        XCTAssertEqual(TextEditorCaseChange(rawValue: "lowercaseWord:")?.apply(to: "ABC"), "abc")
        XCTAssertNil(TextEditorCaseChange(rawValue: "cut:"))
    }
}
