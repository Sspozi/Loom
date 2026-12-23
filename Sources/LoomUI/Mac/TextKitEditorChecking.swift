import AppKit
import LoomCore

extension LoomTextKitEditor {
    public struct TextCheckingMenuTitles {
        public var noGuesses = "No Guesses Found"
        public var ignoreSpelling = "Ignore Spelling"
        public var learnSpelling = "Learn Spelling"

        public init() {}
    }

    public enum SpellingMark: Int {
        case spelling = 1
        case grammar = 2
    }

    var documentTag: Int {
        if let spellDocumentTag { return spellDocumentTag }
        let tag = NSSpellChecker.uniqueSpellDocumentTag()
        spellDocumentTag = tag
        return tag
    }

    public func checkTextNow() {
        pendingCheckRange = nil
        skippedCheckRange = nil
        checkText(in: NSRange(location: 0, length: textStorage.length), skippingCaretWord: false)
        refresh()
    }

    public func spellingMark(at index: Int) -> SpellingMark? {
        guard index >= 0, index < textStorage.length,
              let value = layoutManager.temporaryAttribute(.spellingState, atCharacterIndex: index, effectiveRange: nil) as? Int else { return nil }
        if value & SpellingMark.spelling.rawValue != 0 { return .spelling }
        return value & SpellingMark.grammar.rawValue != 0 ? .grammar : nil
    }

    func textCheckingSettingsChanged() {
        onTextCheckingSettingsChange?()
        checkTextNow()
    }

    func checkPendingText() {
        guard composition == nil, let range = pendingCheckRange else { return }
        pendingCheckRange = nil
        checkText(in: range, skippingCaretWord: openGroup == .typing)
    }

    func recheckSkippedWord() -> Bool {
        guard let skipped = skippedCheckRange else { return false }
        let caret = selection.location
        if selection.length == 0, caret >= skipped.location, caret <= NSMaxRange(skipped) { return false }
        skippedCheckRange = nil
        checkText(in: skipped, skippingCaretWord: false)
        return true
    }

    func checkText(in proposed: NSRange, skippingCaretWord: Bool) {
        let text = textStorage.string as NSString
        let range = clamp(proposed)
        let paragraphs = text.paragraphRange(for: range)
        if paragraphs.length > 0 {
            layoutManager.removeTemporaryAttribute(.spellingState, forCharacterRange: paragraphs)
        }
        guard isContinuousSpellCheckingEnabled || isGrammarCheckingEnabled, paragraphs.length > 0 else { return }
        var types: NSTextCheckingTypes = 0
        if isContinuousSpellCheckingEnabled { types |= NSTextCheckingResult.CheckingType.spelling.rawValue }
        if isGrammarCheckingEnabled { types |= NSTextCheckingResult.CheckingType.grammar.rawValue }
        let caret = skippingCaretWord && selection.length == 0 ? selection.location : nil
        for result in textChecker(textStorage.string, paragraphs, types, documentTag) {
            if result.resultType == .spelling {
                if let caret, result.range.location <= caret, NSMaxRange(result.range) >= caret {
                    skippedCheckRange = result.range
                    continue
                }
                flag(result.range, .spelling)
            } else if result.resultType == .grammar {
                for detail in result.grammarDetails ?? [] {
                    guard let value = detail["NSGrammarRange"] as? NSValue else { continue }
                    let local = value.rangeValue
                    flag(NSRange(location: result.range.location + local.location, length: local.length), .grammar)
                }
            }
        }
    }

    private func flag(_ range: NSRange, _ mark: SpellingMark) {
        let clamped = clamp(range)
        guard clamped.length > 0 else { return }
        layoutManager.addTemporaryAttribute(.spellingState, value: mark.rawValue, forCharacterRange: clamped)
    }

    func spellingMarkPaint() -> [LoomContextPaint] {
        let length = textStorage.length
        guard length > 0 else { return [] }
        let spelling = CGMutablePath()
        let grammar = CGMutablePath()
        var index = 0
        while index < length {
            var run = NSRange(location: 0, length: 0)
            let value = layoutManager.temporaryAttribute(.spellingState, atCharacterIndex: index, longestEffectiveRange: &run,
                                                         in: NSRange(location: index, length: length - index)) as? Int
            if let value, value != 0, run.length > 0 {
                addDots(for: run, to: value & SpellingMark.spelling.rawValue != 0 ? spelling : grammar)
            }
            index = max(index + 1, NSMaxRange(run))
        }
        var paints: [LoomContextPaint] = []
        if !spelling.isEmpty { paints.append(.fill(.path(spelling), .appKit(spellingMarkColor))) }
        if !grammar.isEmpty { paints.append(.fill(.path(grammar), .appKit(grammarMarkColor))) }
        return paints
    }

    private func addDots(for range: NSRange, to path: CGMutablePath) {
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        for line in lineFragments(in: glyphs) {
            let piece = NSIntersectionRange(line.glyphs, glyphs)
            guard piece.length > 0 else { continue }
            let bounds = layoutManager.boundingRect(forGlyphRange: piece, in: textContainer)
            let baseline = line.rect.minY + layoutManager.location(forGlyphAt: piece.location).y
            let y = min(baseline + 2, line.rect.maxY - 2.5) + textOriginY
            var x = bounds.minX + textInset.width
            while x + 2.5 <= bounds.maxX + textInset.width {
                path.addEllipse(in: CGRect(x: x, y: y, width: 2.5, height: 2.5))
                x += 4
            }
        }
    }

    func substituteAfterTyping(_ typed: String) {
        guard composition == nil, selection.length == 0, let last = typed.unicodeScalars.last else { return }
        let boundary = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).contains(last) && typed != "'" && typed != "\""
        var types: NSTextCheckingTypes = 0
        if isAutomaticQuoteSubstitutionEnabled, typed == "\"" || typed == "'" { types |= NSTextCheckingResult.CheckingType.quote.rawValue }
        if isAutomaticDashSubstitutionEnabled { types |= NSTextCheckingResult.CheckingType.dash.rawValue }
        if boundary, isAutomaticSpellingCorrectionEnabled { types |= NSTextCheckingResult.CheckingType.correction.rawValue }
        if boundary, isAutomaticTextReplacementEnabled { types |= NSTextCheckingResult.CheckingType.replacement.rawValue }
        guard types != 0 else { return }
        let caret = selection.location
        let typedLength = (typed as NSString).length
        let text = textStorage.string as NSString
        let paragraph = text.paragraphRange(for: NSRange(location: max(0, caret - 1), length: 0))
        let checked = NSRange(location: paragraph.location, length: caret - paragraph.location)
        guard checked.length > 0 else { return }
        var accepted: [(NSRange, String)] = []
        for result in textChecker(textStorage.string, checked, types, documentTag) {
            guard let replacement = result.replacementString else { continue }
            let range = result.range
            switch result.resultType {
            case .quote:
                guard range.location <= caret - 1, NSMaxRange(range) >= caret else { continue }
            case .dash:
                guard NSMaxRange(range) >= caret - typedLength else { continue }
            case .correction, .replacement:
                guard NSMaxRange(range) == caret - typedLength else { continue }
            default:
                continue
            }
            if accepted.contains(where: { NSIntersectionRange($0.0, range).length > 0 }) { continue }
            accepted.append((range, replacement))
        }
        var position = caret
        for (range, replacement) in accepted.sorted(by: { $0.0.location > $1.0.location }) {
            let attributes = textStorage.attributes(at: min(range.location, textStorage.length - 1), effectiveRange: nil)
            let text = NSAttributedString(string: replacement, attributes: attributes)
            guard edit(.other, replacing: range, with: text, checks: true) else { continue }
            if NSMaxRange(range) <= position { position += text.length - range.length }
        }
        if !accepted.isEmpty { setSelection(NSRange(location: min(position, textStorage.length), length: 0), user: false) }
    }

    func misspelledRange(at index: Int) -> NSRange? {
        let length = textStorage.length
        for candidate in [index, index - 1] where candidate >= 0 && candidate < length {
            var range = NSRange(location: 0, length: 0)
            let value = layoutManager.temporaryAttribute(.spellingState, atCharacterIndex: candidate, effectiveRange: &range) as? Int
            if let value, value & SpellingMark.spelling.rawValue != 0 { return range }
        }
        return nil
    }

    func toggleState(_ action: Selector) -> Bool? {
        switch NSStringFromSelector(action) {
        case "toggleContinuousSpellChecking:": return isContinuousSpellCheckingEnabled
        case "toggleGrammarChecking:": return isGrammarCheckingEnabled
        case "toggleAutomaticSpellingCorrection:": return isAutomaticSpellingCorrectionEnabled
        case "toggleAutomaticQuoteSubstitution:": return isAutomaticQuoteSubstitutionEnabled
        case "toggleAutomaticDashSubstitution:": return isAutomaticDashSubstitutionEnabled
        case "toggleAutomaticTextReplacement:": return isAutomaticTextReplacementEnabled
        case "toggleSmartInsertDelete:": return smartInsertDeleteEnabled
        case "toggleAutomaticLinkDetection:": return isAutomaticLinkDetectionEnabled
        case "toggleAutomaticDataDetection:": return isAutomaticDataDetectionEnabled
        default: return nil
        }
    }

    func validateTextChecking(_ item: NSValidatedUserInterfaceItem) -> Bool? {
        guard let action = item.action, let state = toggleState(action) else { return nil }
        (item as? NSMenuItem)?.state = state ? .on : .off
        return true
    }

    func allowsTextCheckingCommand(_ action: Selector) -> Bool? {
        if toggleState(action) != nil { return true }
        switch NSStringFromSelector(action) {
        case "checkSpelling:", "showGuessPanel:": return textStorage.length > 0
        case "ignoreSpelling:", "changeSpelling:", "learnSpelling:": return isEditable
        default: return allowsStandardMenuCommand(action)
        }
    }

    func performTextCheckingCommand(_ name: String, sender: Any?) -> Bool {
        switch name {
        case "toggleContinuousSpellChecking:": isContinuousSpellCheckingEnabled.toggle()
        case "toggleGrammarChecking:": isGrammarCheckingEnabled.toggle()
        case "toggleAutomaticSpellingCorrection:": isAutomaticSpellingCorrectionEnabled.toggle()
        case "toggleAutomaticQuoteSubstitution:": isAutomaticQuoteSubstitutionEnabled.toggle()
        case "toggleAutomaticDashSubstitution:": isAutomaticDashSubstitutionEnabled.toggle()
        case "toggleAutomaticTextReplacement:": isAutomaticTextReplacementEnabled.toggle()
        case "toggleSmartInsertDelete:": smartInsertDeleteEnabled.toggle()
        case "toggleAutomaticLinkDetection:": isAutomaticLinkDetectionEnabled.toggle()
        case "toggleAutomaticDataDetection:": isAutomaticDataDetectionEnabled.toggle()
        case "checkSpelling:": return selectNextMisspelling()
        case "showGuessPanel:":
            NSSpellChecker.shared.spellingPanel.orderFront(sender)
            _ = selectNextMisspelling()
        case "ignoreSpelling:": ignoreSpelling(sender)
        case "learnSpelling:": learnSpelling(sender)
        case "changeSpelling:": changeSpelling(sender)
        default: return performStandardMenuCommand(name, sender: sender)
        }
        return true
    }

    @objc func toggleContinuousSpellChecking(_ sender: Any?) { _ = performTextCheckingCommand("toggleContinuousSpellChecking:", sender: sender) }
    @objc func toggleGrammarChecking(_ sender: Any?) { _ = performTextCheckingCommand("toggleGrammarChecking:", sender: sender) }
    @objc func toggleAutomaticSpellingCorrection(_ sender: Any?) { _ = performTextCheckingCommand("toggleAutomaticSpellingCorrection:", sender: sender) }
    @objc func toggleAutomaticQuoteSubstitution(_ sender: Any?) { _ = performTextCheckingCommand("toggleAutomaticQuoteSubstitution:", sender: sender) }
    @objc func toggleAutomaticDashSubstitution(_ sender: Any?) { _ = performTextCheckingCommand("toggleAutomaticDashSubstitution:", sender: sender) }
    @objc func toggleAutomaticTextReplacement(_ sender: Any?) { _ = performTextCheckingCommand("toggleAutomaticTextReplacement:", sender: sender) }

    @objc func applySpellingGuess(_ sender: Any?) {
        guard let choice = (sender as? NSMenuItem)?.representedObject as? TextEditorSpellingChoice, let replacement = choice.replacement,
              NSMaxRange(choice.range) <= textStorage.length,
              (textStorage.string as NSString).substring(with: choice.range) == choice.word else { return }
        let attributes = textStorage.attributes(at: choice.range.location, effectiveRange: nil)
        _ = edit(.other, replacing: choice.range, with: NSAttributedString(string: replacement, attributes: attributes), checks: true)
    }

    @objc func ignoreSpelling(_ sender: Any?) {
        guard let word = chosenWord(sender) else { return }
        NSSpellChecker.shared.ignoreWord(word, inSpellDocumentWithTag: documentTag)
        checkTextNow()
    }

    @objc func learnSpelling(_ sender: Any?) {
        guard let word = chosenWord(sender) else { return }
        NSSpellChecker.shared.learnWord(word)
        checkTextNow()
    }

    @objc func changeSpelling(_ sender: Any?) {
        guard isEditable, selection.length > 0, let source = sender as? NSObject, source.responds(to: NSSelectorFromString("selectedCell")),
              let replacement = source.value(forKeyPath: "selectedCell.stringValue") as? String, !replacement.isEmpty else { return }
        let attributes = textStorage.attributes(at: selection.location, effectiveRange: nil)
        _ = edit(.other, replacing: selection, with: NSAttributedString(string: replacement, attributes: attributes), checks: true)
    }

    private func chosenWord(_ sender: Any?) -> String? {
        if let choice = (sender as? NSMenuItem)?.representedObject as? TextEditorSpellingChoice { return choice.word }
        guard selection.length > 0 else { return nil }
        return (textStorage.string as NSString).substring(with: selection)
    }

    func selectNextMisspelling() -> Bool {
        let length = textStorage.length
        guard length > 0 else { return false }
        let start = NSMaxRange(selection)
        let results = textChecker(textStorage.string, NSRange(location: 0, length: length), NSTextCheckingResult.CheckingType.spelling.rawValue, documentTag)
            .filter { $0.resultType == .spelling }
        guard let next = results.first(where: { $0.range.location >= start }) ?? results.first else {
            NSSpellChecker.shared.updateSpellingPanel(withMisspelledWord: "")
            return false
        }
        select(next.range)
        NSSpellChecker.shared.updateSpellingPanel(withMisspelledWord: (textStorage.string as NSString).substring(with: next.range))
        return true
    }
}

extension LoomTextKitEditor: NSTextStorageDelegate {
    public func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        let charactersChanged = editedMask.contains(.editedCharacters)
        if charactersChanged {
            characterRevision += 1
            followDraggedText(editedRange: editedRange, changeInLength: delta)
        }
        if ownedStorageEdits == 0 { followExternalEdit(in: textStorage, range: editedRange, delta: delta, charactersChanged: charactersChanged) }
        if alignsParagraphsByWritingDirection, charactersChanged || editedMask.contains(.editedAttributes) { alignParagraphs(around: editedRange) }
        onProcessEditing?(editedMask, editedRange, delta)
        guard charactersChanged else { return }
        var range = editedRange
        if let pending = pendingCheckRange {
            let shifted = pending.location >= editedRange.location ? NSRange(location: max(0, pending.location + delta), length: pending.length) : pending
            range = NSUnionRange(shifted, editedRange)
        }
        let length = textStorage.length
        let location = min(range.location, length)
        pendingCheckRange = NSRange(location: location, length: min(range.length, length - location))
    }
}

extension LoomWritingDirection {
    public static func resolvesRightToLeft(_ paragraph: String) -> Bool {
        resolvesRightToLeft(paragraph, trailingSpaceIsRightToLeft: trailingSpaceIsRightToLeft)
    }

    private static func trailingSpaceIsRightToLeft(_ text: String) -> Bool {
        let probe = text + " "
        let trailingSpaceIndex = (probe as NSString).length - 1
        return LoomTypesetter.line(probe).directionRuns.first { NSLocationInRange(trailingSpaceIndex, $0.range) }?.isRightToLeft ?? false
    }

    public static func paragraphIsRightToLeft(_ textStorage: NSTextStorage, at index: Int) -> Bool? {
        LoomWritingDirection.paragraphContents(textStorage.string as NSString, at: index).map {
            paragraphIsRightToLeft(textStorage, contents: $0, styleLocation: $0.location)
        }
    }

    private static func paragraphIsRightToLeft(_ textStorage: NSTextStorage, contents: NSRange, styleLocation: Int) -> Bool {
        let style = styleLocation < textStorage.length ? textStorage.attribute(.paragraphStyle, at: styleLocation, effectiveRange: nil) as? NSParagraphStyle : nil
        switch style?.baseWritingDirection {
        case .rightToLeft?: return true
        case .leftToRight?: return false
        default: return LoomWritingDirection.resolvesRightToLeft((textStorage.string as NSString).substring(with: contents))
        }
    }

    public static func alignParagraphs(_ textStorage: NSTextStorage, around editedRange: NSRange, interfaceRightToLeft: Bool = false) {
        let string = textStorage.string as NSString
        guard string.length > 0 else { return }
        let location = min(editedRange.location, string.length)
        let paragraphs = string.paragraphRange(for: NSRange(location: location, length: min(editedRange.length, string.length - location)))
        string.enumerateSubstrings(in: paragraphs, options: [.byParagraphs, .substringNotRequired]) { _, contents, enclosing, _ in
            guard enclosing.length > 0 else { return }
            let rightToLeft = paragraphIsRightToLeft(textStorage, contents: contents, styleLocation: enclosing.location)
            let target: NSTextAlignment = rightToLeft || interfaceRightToLeft ? .right : .natural
            textStorage.enumerateAttribute(.paragraphStyle, in: enclosing, options: []) { value, range, _ in
                let style = value as? NSParagraphStyle ?? NSParagraphStyle.default
                guard style.alignment != target else { return }
                let updated = (style.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                updated.alignment = target
                textStorage.addAttribute(.paragraphStyle, value: updated, range: range)
            }
        }
    }
}

extension LoomTextKitEditor {
    func alignParagraphs(around editedRange: NSRange) {
        guard alignsParagraphsByWritingDirection else { return }
        mutateStorage {
            LoomWritingDirection.alignParagraphs(textStorage, around: editedRange, interfaceRightToLeft: interfaceRightToLeft)
        }
    }

    func applyInterfaceAlignment() {
        guard alignsParagraphsByWritingDirection else { return }
        let target: NSTextAlignment = interfaceRightToLeft ? .right : .natural
        typingAttributes = Self.aligned(typingAttributes, target)
        defaultAttributes = Self.aligned(defaultAttributes, target)
        alignParagraphs(around: NSRange(location: 0, length: textStorage.length))
        refresh()
    }

    static func aligned(_ attributes: [NSAttributedString.Key: Any], _ alignment: NSTextAlignment) -> [NSAttributedString.Key: Any] {
        var result = attributes
        let style = ((attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        style.alignment = alignment
        result[.paragraphStyle] = style
        return result
    }

    func emptyLineCaretX(_ attributes: [NSAttributedString.Key: Any]) -> CGFloat {
        let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle
        let edge: LoomEmptyLine.Edge
        switch paragraph?.alignment ?? .natural {
        case .right: edge = .right
        case .center: edge = .center
        case .natural, .justified: edge = paragraph?.baseWritingDirection == .rightToLeft ? .right : .left
        default: edge = .left
        }
        return LoomEmptyLine(edge: edge, indent: paragraph?.firstLineHeadIndent ?? 0, padding: textContainer.lineFragmentPadding, width: textContainer.size.width)
            .caretX(caretWidth: caretWidth)
    }
}

extension LoomTextKitEditor {
    func isRightToLeftParagraph(at index: Int) -> Bool {
        LoomWritingDirection.paragraphIsRightToLeft(textStorage, at: min(index, textStorage.length)) ?? false
    }

    func bidiIndex(at point: CGPoint, character: Int) -> Int? {
        guard let line = bidiLine(at: character, upstream: false) else { return nil }
        let used = layoutManager.lineFragmentUsedRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: line.range.location), effectiveRange: nil)
        return line.index(at: point.x, from: used.minX, to: used.maxX, text: textStorage.string as NSString) { characters in
            let glyphs = layoutManager.glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
            return glyphs.length > 0 ? layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer) : nil
        }
    }

    func bidiLine(at index: Int, upstream: Bool) -> LoomBidiLine? {
        let text = textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let full = lineRange(at: index, upstream: upstream)
        var range = full
        if range.length > 0, text.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        return Self.bidiLine(textStorage, range: range, full: full) {
            let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
            return layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).minX
        }
    }

    static func bidiLine(_ textStorage: NSTextStorage, range: NSRange, full: NSRange, origin: () -> CGFloat = { 0 }) -> LoomBidiLine? {
        guard range.length > 0, (textStorage.string as NSString).substring(with: range).unicodeScalars.contains(where: LoomBidiLine.isRightToLeft) else { return nil }
        let rightToLeft = LoomWritingDirection.paragraphIsRightToLeft(textStorage, at: range.location) ?? false
        let content = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: range))
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
        content.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: content.length))
        let line = LoomTypesetter.line(content), start = origin()
        let runs = line.directionRuns.filter(\.isRightToLeft).map { NSRange(location: range.location + $0.range.location, length: $0.range.length) }
        return LoomBidiLine(range: range, full: full, rightToLeftBase: rightToLeft, rightToLeftRuns: runs) { start + line.caret(at: $0 - range.location).primary }
    }

    func bidiCaretX(at index: Int) -> CGFloat? {
        guard let line = bidiLine(at: index, upstream: false), line.holdsCaret(at: index) else { return nil }
        return line.caret(index)
    }

    func visualTarget(right: Bool, extending: Bool) -> Int {
        let range = selection
        let rightToLeft = isRightToLeftParagraph(at: head)
        if !extending, range.length > 0 { return LoomWritingDirection.edge(of: range, right: right, rightToLeft: rightToLeft) }
        guard let line = bidiLine(at: head, upstream: isUpstream(at: head)), line.holdsCaret(at: head) else {
            return horizontalTarget(forward: right != rightToLeft, extending: true)
        }
        let target = line.target(from: head, right: right, text: textStorage.string as NSString)
        if target.upstream { pendingUpstream = true }
        return target.index
    }
}

extension LoomTextKitEditor {
    static let stockMenuTitles: [String: String] = {
        var titles: [String: String] = [:]
        func collect(_ menu: NSMenu) {
            for item in menu.items {
                if let submenu = item.submenu {
                    if let first = submenu.items.first(where: { $0.action != nil }), let action = first.action {
                        titles["menu:" + NSStringFromSelector(action)] = item.title
                    }
                    collect(submenu)
                } else if let action = item.action {
                    titles[NSStringFromSelector(action)] = titles[NSStringFromSelector(action)] ?? item.title
                }
            }
        }
        if let menu = NSTextView.defaultMenu { collect(menu) }
        return titles
    }()

    static let appKitBundle = Bundle(identifier: "com.apple.AppKit")
    static var speech: NSSpeechSynthesizer?

    @objc func lookUpInDictionary(_ sender: Any?) {
        _ = lookUp(sender)
    }

    static func stockTitle(_ key: String, _ fallback: String) -> String {
        stockMenuTitles[key] ?? fallback
    }

    static func lookUpTitle(_ word: String) -> String {
        let format = appKitBundle?.localizedString(forKey: "Look Up \u{201C}%@\u{201D}", value: "Look Up \u{201C}%@\u{201D}", table: "MenuCommands") ?? "Look Up \u{201C}%@\u{201D}"
        return String(format: format, word)
    }

    public func standardMenu(for event: NSEvent?) -> NSMenu {
        let point = event.flatMap { event in view.map { $0.convert(event.locationInWindow, from: nil) } }
        let text = textStorage.string as NSString
        var menu = TextEditorMenu()
        menu.noGuesses = textCheckingMenuTitles.noGuesses
        menu.ignoreSpelling = textCheckingMenuTitles.ignoreSpelling
        menu.learnSpelling = textCheckingMenuTitles.learnSpelling
        menu.misspelling = point.flatMap { misspelledRange(at: index(at: $0)) }.map {
            .init(range: $0, word: text.substring(with: $0), guesses: spellingGuesses(textStorage.string, $0, documentTag))
        }
        menu.lookUp = lookUpRange(at: point).map {
            let word = text.substring(with: $0)
            return .init(range: $0, word: word, title: Self.lookUpTitle(word))
        }
        if #available(macOS 13.0, *) { menu.sharesSelection = selection.length > 0 }
        return nativeMenu(menu.items)
    }

    private func nativeMenu(_ items: [TextEditorMenuItem], title: String = "") -> NSMenu {
        let menu = NSMenu(title: title)
        for item in items { menu.addItem(nativeItem(item)) }
        return menu
    }

    private func nativeItem(_ item: TextEditorMenuItem) -> NSMenuItem {
        switch item {
        case .separator:
            return .separator()
        case .share:
            guard #available(macOS 13.0, *) else { return .separator() }
            return NSSharingServicePicker(items: [plainString(in: selection)]).standardShareMenuItem
        case let .note(title):
            let note = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            note.isEnabled = false
            return note
        case let .command(fallback, action):
            return commandItem(Self.stockTitle(action, fallback), action)
        case let .choice(title, action, choice):
            let command = commandItem(title, action)
            command.target = self
            command.representedObject = choice
            return command
        case let .submenu(fallback, action, items):
            let title = Self.stockTitle("menu:" + action, fallback)
            let submenu = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            submenu.submenu = nativeMenu(items, title: title)
            return submenu
        }
    }

    private func commandItem(_ title: String, _ action: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: NSSelectorFromString(action), keyEquivalent: "")
        if let state = toggleState(NSSelectorFromString(action)) { item.state = state ? .on : .off }
        return item
    }

    func lookUpRange(at point: CGPoint?) -> NSRange? {
        if selection.length > 0 { return selection }
        guard let point, textStorage.length > 0 else { return nil }
        let word = wordRange(at: characterIndex(at: point))
        guard word.length > 0 else { return nil }
        let text = (textStorage.string as NSString).substring(with: word)
        return TextEditorMenuPolicy.isValidLookUpWord(text) ? word : nil
    }

    func allowsStandardMenuCommand(_ action: Selector) -> Bool? {
        TextEditorMenuPolicy.allowsCommand(
            NSStringFromSelector(action),
            isEditable: isEditable,
            textLength: textStorage.length,
            isSpeaking: LoomTextKitEditor.speech?.isSpeaking == true
        )
    }

    func performStandardMenuCommand(_ name: String, sender: Any?) -> Bool {
        if let change = TextEditorCaseChange(rawValue: name) { return changeCase(change) }
        switch name {
        case "replaceQuotesInSelection:": return replaceInSelection(NSTextCheckingResult.CheckingType.quote.rawValue)
        case "replaceDashesInSelection:": return replaceInSelection(NSTextCheckingResult.CheckingType.dash.rawValue)
        case "replaceTextInSelection:": return replaceInSelection(NSTextCheckingResult.CheckingType.replacement.rawValue)
        case "orderFrontSubstitutionsPanel:": NSSpellChecker.shared.substitutionsPanel.orderFront(sender)
        case "startSpeaking:":
            guard textStorage.length > 0 else { return false }
            let text = selection.length > 0 ? plainString(in: selection) : textStorage.string
            let speech = LoomTextKitEditor.speech ?? NSSpeechSynthesizer()
            LoomTextKitEditor.speech = speech
            return speech.startSpeaking(text)
        case "stopSpeaking:": LoomTextKitEditor.speech?.stopSpeaking()
        case "lookUpInDictionary:": return lookUp(sender)
        default: return false
        }
        return true
    }

    private func changeCase(_ change: TextEditorCaseChange) -> Bool {
        guard isEditable else { return false }
        unmark()
        let range = selection.length > 0 ? selection : wordRange(at: head)
        guard range.length > 0 else { return false }
        let original = textStorage.attributedSubstring(from: range)
        let result = change.apply(to: original)
        guard result.string != original.string else { return true }
        guard edit(.other, replacing: range, with: result, checks: true) else { return false }
        setSelection(NSRange(location: range.location, length: result.length), user: false)
        return true
    }

    func replaceInSelection(_ types: NSTextCheckingTypes) -> Bool {
        guard isEditable, textStorage.length > 0 else { return false }
        unmark()
        let initialSelection = selection
        let range = initialSelection.length > 0 ? initialSelection : NSRange(location: 0, length: textStorage.length)
        let matches = textChecker(textStorage.string, range, types, documentTag)
        let order = TextEditorMenuPolicy.sortedReplacementIndices(ranges: matches.map(\.range), inside: range)
        let results = order.compactMap { index -> (NSRange, String)? in
            let result = matches[index]
            guard let replacement = result.replacementString else { return nil }
            return (result.range, replacement)
        }
        guard !results.isEmpty else { return true }
        var appliedEdits: [TextEditorMenuPolicy.ReplacementEdit] = []
        let applied = editAsOneStep {
            var changed = false
            for (target, replacement) in results {
                let attributes = textStorage.attributes(at: target.location, effectiveRange: nil)
                if edit(.other, replacing: target, with: NSAttributedString(string: replacement, attributes: attributes), checks: true) {
                    appliedEdits.append(.init(range: target, replacementLength: (replacement as NSString).length))
                    changed = true
                }
            }
            return changed
        }
        if applied {
            let next = TextEditorMenuPolicy.adjustedSelection(initial: initialSelection, scope: range, applied: appliedEdits)
            setSelection(next.range, user: false)
            if next.updatesTypingAttributes { updateTypingAttributes() }
        }
        return true
    }

    func lookUp(_ sender: Any?) -> Bool {
        guard let view else { return false }
        let range = ((sender as? NSMenuItem)?.representedObject as? TextEditorSpellingChoice)?.range ?? (selection.length > 0 ? selection : wordRange(at: head))
        guard range.length > 0, NSMaxRange(range) <= textStorage.length else { return false }
        layoutManager.ensureLayout(for: textContainer)
        let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let location = layoutManager.location(forGlyphAt: glyph)
        let baseline = CGPoint(x: line.minX + location.x + textInset.width, y: line.minY + location.y + textOriginY)
        view.showDefinition(for: textStorage.attributedSubstring(from: range), at: baseline)
        return true
    }
}
