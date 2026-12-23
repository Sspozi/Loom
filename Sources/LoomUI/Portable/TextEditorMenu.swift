import Foundation

struct TextEditorSpellingChoice: Equatable {
    let range: NSRange
    let word: String
    let replacement: String?
}

enum TextEditorMenuItem: Equatable {
    case separator
    case share
    case note(String)
    case command(String, action: String)
    case choice(String, action: String, TextEditorSpellingChoice)
    case submenu(String, action: String, [TextEditorMenuItem])
}

struct TextEditorMenu {
    struct Misspelling {
        let range: NSRange
        let word: String
        let guesses: [String]
    }

    struct LookUp {
        let range: NSRange
        let word: String
        let title: String
    }

    var misspelling: Misspelling?
    var lookUp: LookUp?
    var sharesSelection = false
    var noGuesses = ""
    var ignoreSpelling = ""
    var learnSpelling = ""

    var items: [TextEditorMenuItem] {
        spelling + definition + Self.editing + (sharesSelection ? [.share, .separator] : []) + Self.writing
    }

    private var spelling: [TextEditorMenuItem] {
        guard let misspelling else { return [] }
        func choice(_ title: String, _ action: String, replacement: String? = nil) -> TextEditorMenuItem {
            .choice(title, action: action, TextEditorSpellingChoice(range: misspelling.range, word: misspelling.word, replacement: replacement))
        }
        let guesses = TextEditorMenuPolicy.cappedGuesses(misspelling.guesses).map { choice($0, "applySpellingGuess:", replacement: $0) }
        return (guesses.isEmpty ? [.note(noGuesses)] : guesses)
            + [.separator, choice(ignoreSpelling, "ignoreSpelling:"), choice(learnSpelling, "learnSpelling:"), .separator]
    }

    private var definition: [TextEditorMenuItem] {
        guard let lookUp else { return [] }
        return [.choice(lookUp.title, action: "lookUpInDictionary:", TextEditorSpellingChoice(range: lookUp.range, word: lookUp.word, replacement: nil)), .separator]
    }

    private static let editing: [TextEditorMenuItem] = [
        .command("Cut", action: "cut:"), .command("Copy", action: "copy:"), .command("Paste", action: "paste:"),
        .command("Paste and Match Style", action: "pasteAsPlainText:"), .separator,
    ]

    private static let writing: [TextEditorMenuItem] = [
        .submenu("Spelling and Grammar", action: "showGuessPanel:", [
            .command("Show Spelling and Grammar", action: "showGuessPanel:"), .command("Check Document Now", action: "checkSpelling:"), .separator,
            .command("Check Spelling While Typing", action: "toggleContinuousSpellChecking:"),
            .command("Check Grammar With Spelling", action: "toggleGrammarChecking:"),
            .command("Correct Spelling Automatically", action: "toggleAutomaticSpellingCorrection:"),
        ]),
        .submenu("Substitutions", action: "replaceQuotesInSelection:", [
            .command("Replace Quotes", action: "replaceQuotesInSelection:"), .command("Replace Dashes", action: "replaceDashesInSelection:"),
            .command("Replace Text", action: "replaceTextInSelection:"), .separator,
            .command("Show Substitutions", action: "orderFrontSubstitutionsPanel:"), .separator,
            .command("Smart Copy/Paste", action: "toggleSmartInsertDelete:"), .command("Smart Quotes", action: "toggleAutomaticQuoteSubstitution:"),
            .command("Smart Dashes", action: "toggleAutomaticDashSubstitution:"), .command("Smart Links", action: "toggleAutomaticLinkDetection:"),
            .command("Data Detectors", action: "toggleAutomaticDataDetection:"), .command("Text Replacement", action: "toggleAutomaticTextReplacement:"),
        ]),
        .submenu("Transformations", action: "uppercaseWord:", [
            .command("Make Upper Case", action: "uppercaseWord:"), .command("Make Lower Case", action: "lowercaseWord:"),
            .command("Capitalize", action: "capitalizeWord:"),
        ]),
        .submenu("Speech", action: "startSpeaking:", [
            .command("Start Speaking", action: "startSpeaking:"), .command("Stop Speaking", action: "stopSpeaking:"),
        ]),
    ]
}

enum TextEditorCaseChange: String {
    case upper = "uppercaseWord:"
    case lower = "lowercaseWord:"
    case capitalized = "capitalizeWord:"

    func apply(to text: String) -> String {
        switch self {
        case .upper: return text.uppercased()
        case .lower: return text.lowercased()
        case .capitalized: return text.capitalized
        }
    }

    func apply(to original: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(string: apply(to: original.string))
        var start = 0
        original.enumerateAttributes(in: NSRange(location: 0, length: original.length), options: []) { attributes, run, _ in
            let end = apply(to: (original.string as NSString).substring(to: NSMaxRange(run))).utf16.count
            result.setAttributes(attributes, range: TextEditorMenuPolicy.mappedRunRange(start: start, prefixTransformedUTF16Count: end))
            start = end
        }
        return result
    }
}
