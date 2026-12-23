import AppKit
import LoomCore

public final class LoomTextKitEditor: NSObject, LoomDocumentTextInput {
    enum EditKind {
        case typing
        case deleting
        case other
    }

    enum Granularity {
        case character
        case word
        case paragraph
    }

    struct Composition {
        var text: NSAttributedString
        var selection: NSRange
        let attributes: [NSAttributedString.Key: Any]
        var singleRange = true
    }

    public let textStorage = NSTextStorage()
    public let layoutManager = NSLayoutManager()
    public let textContainer: NSTextContainer
    public private(set) weak var view: LoomView?

    public var typingAttributes: [NSAttributedString.Key: Any]
    public var defaultAttributes: [NSAttributedString.Key: Any]
    public var textInset = CGSize.zero { didSet { layout() } }
    public var isEditable = true { didSet { refresh() } }
    public var allowsRichPaste = false
    public var caretColor = NSColor.textColor { didSet { refresh() } }
    public var caretWidth: CGFloat = 1 { didSet { refresh() } }
    public var selectionColor = NSColor.selectedTextBackgroundColor { didSet { refresh() } }
    public var caretBlinkInterval: TimeInterval = 0.5 { didSet { restartBlink() } }
    public var pasteboard = NSPasteboard.general

    public var shouldChangeText: ((NSRange, NSAttributedString) -> Bool)?
    public var commandHandler: ((Selector, Any?) -> Bool)?
    public var commandValidator: ((Selector) -> Bool?)?
    public var keyHandler: ((NSEvent) -> Bool)?
    public var menuProvider: ((NSEvent) -> NSMenu?)?
    public var onTextChange: (() -> Void)?
    public var onTextCheckingSettingsChange: (() -> Void)?
    public var onAttachmentFrames: (([LoomTextAttachmentFrame]) -> Void)?
    var lastAttachmentFrames: [LoomTextAttachmentFrame] = []
    public var isContinuousSpellCheckingEnabled = false { didSet { textCheckingSettingsChanged() } }
    public var isGrammarCheckingEnabled = false { didSet { textCheckingSettingsChanged() } }
    public var isAutomaticSpellingCorrectionEnabled = NSSpellChecker.isAutomaticSpellingCorrectionEnabled { didSet { textCheckingSettingsChanged() } }
    public var isAutomaticQuoteSubstitutionEnabled = NSSpellChecker.isAutomaticQuoteSubstitutionEnabled { didSet { textCheckingSettingsChanged() } }
    public var isAutomaticDashSubstitutionEnabled = NSSpellChecker.isAutomaticDashSubstitutionEnabled { didSet { textCheckingSettingsChanged() } }
    public var isAutomaticTextReplacementEnabled = NSSpellChecker.isAutomaticTextReplacementEnabled { didSet { textCheckingSettingsChanged() } }
    public var showsStandardMenu = true
    public var usesCalibratedTextDrawing = false { didSet { refresh() } }
    public var backgroundColor: NSColor? { didSet { applyBackground() } }
    public var menuConfigurator: ((NSMenu) -> NSMenu?)?
    public var acceptsTextServices = true
    public var smartInsertDeleteEnabled = true { didSet { onTextCheckingSettingsChange?() } }
    public var isAutomaticLinkDetectionEnabled = false { didSet { onTextCheckingSettingsChange?() } }
    public var isAutomaticDataDetectionEnabled = false { didSet { onTextCheckingSettingsChange?() } }
    public var spellingMarkColor = NSColor.systemRed { didSet { refresh() } }
    public var grammarMarkColor = NSColor.systemGreen { didSet { refresh() } }
    public var textCheckingMenuTitles = TextCheckingMenuTitles()
    public var textChecker: (String, NSRange, NSTextCheckingTypes, Int) -> [NSTextCheckingResult] = { text, range, types, tag in
        NSSpellChecker.shared.check(text, range: range, types: types, options: nil, inSpellDocumentWithTag: tag, orthography: nil, wordCount: nil)
    }
    public var spellingGuesses: (String, NSRange, Int) -> [String] = { text, range, tag in
        NSSpellChecker.shared.guesses(forWordRange: range, in: text, language: nil, inSpellDocumentWithTag: tag) ?? []
    }
    public var onSelectionChange: (() -> Void)?
    public var onProcessEditing: ((NSTextStorageEditActions, NSRange, Int) -> Void)?
    public var selectionFilter: ((_ proposed: NSRange, _ current: NSRange) -> NSRange)?
    public var insertionHandler: ((String, () -> Void) -> Void)?
    public var allowsInputChanges: (() -> Bool)?
    public var pressHandler: ((NSEvent, CGPoint, () -> Bool) -> Bool)?
    public var pasteboardHandler: ((NSPasteboard) -> Bool)?
    public var onFocusChange: ((Bool) -> Void)?
    public var firstMouseHandler: ((NSEvent, CGPoint) -> Bool)?
    public var revealHandler: ((CGRect) -> Bool)?
    public var onContentSizeChange: ((CGSize) -> Void)?
    public var textContainerTracksViewWidth = true { didSet { layout() } }
    public var scrollsWithinBounds = false { didSet { scrollOffset = 0; refresh() } }
    public internal(set) var scrollOffset: CGFloat = 0
    public var scrollBounceDuration: TimeInterval = 0.3
    public var onScrollOffsetChange: ((CGFloat) -> Void)?
    public var alignsParagraphsByWritingDirection = false { didSet { applyInterfaceAlignment() } }
    public var interfaceRightToLeft = false { didSet { if interfaceRightToLeft != oldValue { applyInterfaceAlignment() } } }
    public var allowsHistoryChanges: (() -> Bool)? {
        get { history.allowsChanges }
        set { history.allowsChanges = newValue }
    }
    public var onHistoryApplied: (() -> Void)? {
        get { history.didApply }
        set { history.didApply = newValue }
    }

    public internal(set) var markedRange = NSRange(location: NSNotFound, length: 0)
    public var markedAttributes: [NSAttributedString.Key] { [.underlineStyle, .markedClauseSegment] }
    public var undoManager: UndoManager? { history }

    let history = EditorUndoManager()
    var anchor = 0
    var head = 0
    var goalX: CGFloat?
    var openGroup: EditKind?
    var lastEditLocation: Int?
    var composition: Composition?
    var focused = false
    var caretVisible = true
    var blinkTimer: Timer?
    var dragOrigin: NSRange?
    var dragGranularity = Granularity.character
    var label: String?
    var upstreamIndex: Int?
    var groupsEdits = false
    var cachedBasePaint: [LoomContextPaint]?
    var needsFullRedraw = true
    var paintedArea = CGRect.null
    var invalidatedArea: CGRect?
    var dropCaretIndex: Int?
    var pendingDrag: (event: NSEvent, range: NSRange, index: Int)?
    var draggedRange: NSRange?
    var autoscrollTimer: Timer?
    var autoscrollEvent: NSEvent?
    var pendingUpstream = false
    var spellDocumentTag: Int?
    var textChecking = LoomTextCheckingSession()
    var ownedStorageEdits = 0
    var characterRevision = 0
    var externalRefreshPending = false
    var compositionWasReplaced = false
    var reportedContentSize: CGSize?
    var wheelGesture: WheelGesture?
    var bounceTimer: Timer?

    public init(attributes: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: LoomFont.systemFontSize), .foregroundColor: NSColor.textColor], textContainer: NSTextContainer? = nil) {
        self.textContainer = textContainer ?? NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        defaultAttributes = attributes
        typingAttributes = attributes
        super.init()
        history.groupsByEvent = false
        history.levelsOfUndo = 100
        history.closesPendingGroup = { [weak self] in self?.closeUndoGroup() }
        history.hasPendingGroup = { [weak self] in self?.openGroup != nil }
        if textContainer == nil {
            self.textContainer.lineFragmentPadding = 0
            self.textContainer.widthTracksTextView = false
        }
        layoutManager.addTextContainer(self.textContainer)
        textStorage.addLayoutManager(layoutManager)
        textStorage.delegate = self
    }

    deinit {
        blinkTimer?.invalidate()
        autoscrollTimer?.invalidate()
        bounceTimer?.invalidate()
        if let spellDocumentTag { NSSpellChecker.shared.closeSpellDocument(withTag: spellDocumentTag) }
    }

    public func attach(to view: LoomView) {
        self.view = view
        view.documentTextInput = self
        view.onHostPrimaryPointer = { [weak self] event, point in self?.routePointer(event, at: point) ?? false }
        view.onKeyboardFocus = { [weak self] focused in self?.setFocused(focused) }
        view.onHostLayout = { [weak self] in self?.layout() }
        view.onHostScrollWheel = { [weak self] event in self?.handleScrollWheel(event) ?? false }
        focused = view.window?.firstResponder === view
        Self.registerServiceTypes()
        applyBackground()
        layout()
    }

    func applyBackground() {
        guard let view else { return }
        if backgroundColor != nil { view.wantsLayer = true }
        view.layer?.backgroundColor = backgroundColor?.cgColor
    }

    public func detach() {
        guard let view else { return }
        unmark()
        if view.documentTextInput === self { view.documentTextInput = nil }
        view.onHostPrimaryPointer = nil
        view.onKeyboardFocus = nil
        view.onHostLayout = nil
        view.onHostScrollWheel = nil
        view.setContextualPaint(nil)
        if backgroundColor != nil { view.layer?.backgroundColor = nil }
        setFocused(false)
        self.view = nil
    }

    public var attributedText: NSAttributedString {
        NSAttributedString(attributedString: textStorage)
    }

    public var string: String { textStorage.string }

    public var selection: NSRange {
        NSRange(location: min(anchor, head), length: abs(head - anchor))
    }

    public var contentSize: CGSize {
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let height = max(used.maxY, lineHeight(for: typingAttributes))
        return CGSize(width: used.maxX + textInset.width * 2, height: ceil(height + textInset.height * 2))
    }

    public func setAttributedText(_ text: NSAttributedString, undoable: Bool = false) {
        unmark()
        if undoable {
            _ = edit(.other, replacing: NSRange(location: 0, length: textStorage.length), with: text, checks: false)
            return
        }
        closeUndoGroup()
        history.removeAllActions()
        mutateStorage { textStorage.setAttributedString(text) }
        setSelection(NSRange(location: textStorage.length, length: 0), user: false)
        updateTypingAttributes()
        textDidChange()
    }

    @discardableResult
    public func replace(_ range: NSRange, with text: NSAttributedString) -> Bool {
        unmark()
        return edit(.other, replacing: clamp(range), with: text, checks: true)
    }

    public func select(_ range: NSRange) {
        unmark()
        setSelection(clamp(range), user: true)
    }

    public func caretRect(at index: Int) -> CGRect {
        caretRectInContainer(at: index, upstream: isUpstream(at: index)).offsetBy(dx: textInset.width, dy: textOriginY)
    }

    public var caretIsUpstream: Bool { isUpstream(at: head) }

    func isUpstream(at index: Int) -> Bool {
        upstreamIndex == index && head == index && anchor == index
    }

    public func layout() {
        guard let view else { return }
        let width = max(0, view.bounds.width - textInset.width * 2)
        if textContainerTracksViewWidth, textContainer.size.width != width {
            textContainer.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        }
        clampScrollOffset()
        reportAttachmentFrames()
        reportContentSize()
        refresh()
    }

    public func insert(_ text: String, replacing replacementRange: NSRange) {
        guard isEditable, allowsInputChanges?() != false else { return }
        guard let insertionHandler else { return performInsert(text, replacing: replacementRange) }
        insertionHandler(text) { self.performInsert(text, replacing: replacementRange) }
    }

    func performInsert(_ text: String, replacing replacementRange: NSRange) {
        let typed = NSAttributedString(string: text, attributes: composition?.attributes ?? typingAttributes)
        if composition != nil {
            let range = replacementRange.location == NSNotFound ? markedRange : clamp(replacementRange)
            mutateStorage { textStorage.replaceCharacters(in: range, with: typed) }
            setSelection(NSRange(location: range.location + typed.length, length: 0), user: false)
            _ = finishComposition(committed: range == markedRange ? NSRange(location: range.location, length: typed.length) : nil)
            return
        }
        let range = replacementRange.location == NSNotFound ? selection : clamp(replacementRange)
        guard typed.length > 0 || range.length > 0 else { return }
        if edit(.typing, replacing: range, with: typed, checks: true) { substituteAfterTyping(typed.string) }
    }

    public func mark(_ text: String, selecting selectedRange: NSRange, replacing replacementRange: NSRange) {
        guard isEditable, allowsInputChanges?() != false else { return }
        let range: NSRange
        if replacementRange.location != NSNotFound {
            range = clamp(replacementRange)
        } else {
            range = markedRange.location != NSNotFound ? markedRange : selection
        }
        if text.isEmpty {
            if composition != nil {
                cancelComposition()
            } else if range.length > 0 {
                _ = edit(.other, replacing: range, with: NSAttributedString(), checks: true)
            }
            return
        }
        if composition == nil {
            closeUndoGroup()
            composition = Composition(text: attributedText, selection: selection, attributes: typingAttributes)
        } else if range != markedRange {
            composition?.singleRange = false
        }
        let marked = NSAttributedString(string: text, attributes: composition?.attributes ?? typingAttributes)
        mutateStorage { textStorage.replaceCharacters(in: range, with: marked) }
        markedRange = NSRange(location: range.location, length: marked.length)
        let location = selectedRange.location == NSNotFound ? marked.length : min(max(0, selectedRange.location), marked.length)
        let length = min(max(0, selectedRange.length), marked.length - location)
        anchor = markedRange.location + location
        head = anchor + length
        applyMarkedPresentation(clause: NSRange(location: anchor, length: length))
        textDidChange()
        selectionDidChange()
    }

    public func unmark() {
        _ = commitMarkedText(forDeletion: false)
    }

    func commitMarkedText(forDeletion: Bool) -> Bool {
        guard composition != nil else { return true }
        let before = editState
        guard allowsInputChanges?() != false else { return false }
        if forDeletion, !isEditable || editState != before { return false }
        let accepted = finishComposition(committed: markedRange, forDeletion: forDeletion)
        guard composition == nil else { return false }
        view?.inputContext?.discardMarkedText()
        return accepted && (!forDeletion || isEditable)
    }

    func discardReplacedComposition() {
        guard compositionWasReplaced else { return }
        compositionWasReplaced = false
        guard composition == nil else { return }
        clearMarkedPresentation()
        view?.inputContext?.discardMarkedText()
    }

    public func substring(in proposedRange: NSRange) -> (text: NSAttributedString, range: NSRange)? {
        guard proposedRange.location != NSNotFound, proposedRange.location <= textStorage.length else { return nil }
        let range = clamp(proposedRange)
        return (textStorage.attributedSubstring(from: range), range)
    }

    public func rect(for proposedRange: NSRange) -> (rect: NSRect, range: NSRange)? {
        guard proposedRange.location != NSNotFound else { return nil }
        let range = clamp(proposedRange)
        layoutManager.ensureLayout(for: textContainer)
        if range.length == 0 {
            return (caretRect(at: range.location), range)
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0, let first = lineFragments(in: glyphs).first else {
            return (caretRect(at: range.location), NSRange(location: range.location, length: 0))
        }
        let pieceGlyphs = NSIntersectionRange(first.glyphs, glyphs)
        let piece = layoutManager.characterRange(forGlyphRange: pieceGlyphs, actualGlyphRange: nil)
        let bounds = layoutManager.boundingRect(forGlyphRange: pieceGlyphs, in: textContainer)
        let rect = CGRect(x: bounds.minX, y: first.rect.minY, width: bounds.width, height: first.rect.height)
        return (rect.offsetBy(dx: textInset.width, dy: textOriginY), NSIntersectionRange(piece, range))
    }

    public func index(at point: NSPoint) -> Int {
        indexInContainer(at: CGPoint(x: point.x - textInset.width, y: point.y - textOriginY))
    }

    public var accessibility: LoomEditorAccessibility {
        let range = selection
        let text = textStorage.string as NSString
        return LoomEditorAccessibility(label: label, placeholder: nil, value: textStorage.string, selection: range,
                                       selectedText: text.substring(with: range), lines: accessibilityLines())
    }

    public func setAccessibilityLabel(_ label: String?) {
        self.label = label
    }

    public func accessibilitySelect(_ range: NSRange) {
        select(range)
    }

    public func accessibilityRange(at point: NSPoint) -> NSRange {
        let text = textStorage.string as NSString
        guard text.length > 0 else { return NSRange(location: 0, length: 0) }
        let index = min(self.index(at: point), text.length - 1)
        return text.rangeOfComposedCharacterSequence(at: index)
    }

    public func accessibilityRect(for range: NSRange) -> NSRect {
        let clamped = clamp(range)
        if clamped.length == 0 { return caretRect(at: clamped.location) }
        layoutManager.ensureLayout(for: textContainer)
        let glyphs = layoutManager.glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
        var union = CGRect.null
        for line in lineFragments(in: glyphs) {
            let bounds = layoutManager.boundingRect(forGlyphRange: NSIntersectionRange(line.glyphs, glyphs), in: textContainer)
            union = union.union(CGRect(x: bounds.minX, y: line.rect.minY, width: bounds.width, height: line.rect.height))
        }
        return union.isNull ? caretRect(at: clamped.location) : union.offsetBy(dx: textInset.width, dy: textOriginY)
    }

    public func handleKey(_ event: NSEvent) -> Bool {
        keyHandler?(event) ?? false
    }

    public func menu(for event: NSEvent) -> NSMenu? {
        if let menuProvider { return menuProvider(event) }
        guard showsStandardMenu else { return nil }
        let menu = standardMenu(for: event)
        guard let menuConfigurator else { return menu }
        return menuConfigurator(menu)
    }

    public func validateItem(_ item: NSValidatedUserInterfaceItem) -> Bool? {
        guard let action = item.action else { return nil }
        if let verdict = commandValidator?(action) { return verdict }
        if let verdict = validateTextChecking(item) { return verdict }
        return allowsCommand(action)
    }

    public func allowsCommand(_ action: Selector) -> Bool? {
        if let verdict = commandValidator?(action) { return verdict }
        switch NSStringFromSelector(action) {
        case "copy:": return selection.length > 0
        case "cut:", "delete:": return isEditable && selection.length > 0
        case "paste:", "pasteAsPlainText:":
            return isEditable && (pasteboard.availableType(from: [.string, .rtf]) != nil || pasteboardHandler != nil && pasteboard.types?.isEmpty == false)
        case "undo:": return isEditable && history.canUndo
        case "redo:": return isEditable && history.canRedo
        case "selectAll:": return textStorage.length > 0
        case "toggleBoldface:", "toggleItalics:", "toggleUnderline:": return false
        default: return allowsTextCheckingCommand(action)
        }
    }

    public func performCommand(_ action: Selector, sender: Any?) -> Bool {
        if let commandHandler, commandHandler(action, sender) { return true }
        let name = NSStringFromSelector(action)
        if let movement = movement(for: name) {
            unmark()
            move(movement.target(self), extending: name.hasSuffix("AndModifySelection:"), vertical: movement.vertical)
            return true
        }
        switch name {
        case "selectAll:":
            select(NSRange(location: 0, length: textStorage.length))
        case "copy:":
            return copySelection()
        case "cut:", "delete:":
            guard isEditable else { return false }
            let wasMarked = composition != nil
            guard commitMarkedText(forDeletion: true) else { return true }
            guard selection.length > 0 else { return wasMarked }
            return deleteText(in: selection, kind: .other, copying: name == "cut:")
        case "paste:":
            return paste(rich: allowsRichPaste)
        case "pasteAsPlainText:":
            return paste(rich: false)
        case "undo:":
            guard isEditable else { return false }
            unmark()
            closeUndoGroup()
            guard history.canUndo else { return false }
            history.undo()
        case "redo:":
            guard isEditable else { return false }
            unmark()
            closeUndoGroup()
            guard history.canRedo else { return false }
            history.redo()
        case "insertNewline:", "insertLineBreak:", "insertParagraphSeparator:", "insertNewlineIgnoringFieldEditor:":
            insert("\n", replacing: NSRange(location: NSNotFound, length: 0))
        case "insertTab:", "insertTabIgnoringFieldEditor:":
            insert("\t", replacing: NSRange(location: NSNotFound, length: 0))
        case "deleteBackward:", "deleteBackwardByDecomposingPreviousCharacter:":
            delete(forward: false) { index in
                index == 0 ? nil : (self.textStorage.string as NSString).rangeOfComposedCharacterSequence(at: index - 1).location
            }
        case "deleteForward:":
            delete(forward: true) { index in
                index >= self.textStorage.length ? nil : NSMaxRange((self.textStorage.string as NSString).rangeOfComposedCharacterSequence(at: index))
            }
        case "deleteWordBackward:":
            delete(forward: false) { index in index == 0 ? nil : self.textStorage.nextWord(from: index, forward: false) }
        case "deleteWordForward:":
            delete(forward: true) { index in index >= self.textStorage.length ? nil : self.textStorage.nextWord(from: index, forward: true) }
        case "deleteToBeginningOfLine:":
            delete(forward: false) { index in self.lineRange(at: index, upstream: self.isUpstream(at: index)).location }
        case "deleteToEndOfLine:":
            delete(forward: true) { index in self.lineEnd(at: index) }
        case "deleteToBeginningOfParagraph:":
            delete(forward: false) { index in self.paragraphRange(at: index).location }
        case "deleteToEndOfParagraph:":
            delete(forward: true) { index in self.paragraphEnd(at: index) }
        default:
            return performTextCheckingCommand(name, sender: sender)
        }
        return true
    }

    public func acceptsFirstMouse(_ event: NSEvent?) -> Bool? {
        guard let event, let view else { return false }
        let point = view.convert(event.locationInWindow, from: nil)
        if firstMouseHandler?(event, point) == true { return true }
        return pointInSelection(point)
    }

    func routePointer(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard event.type == .leftMouseDown, let pressHandler else { return handlePointer(event, at: point) }
        return pressHandler(event, point) { self.handlePointer(event, at: point) }
    }

    public func handlePointer(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard let view else { return false }
        switch event.type {
        case .leftMouseDown:
            if view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) }
            if composition != nil, view.inputContext?.handleEvent(event) == true { return true }
            unmark()
            let index = self.index(at: point)
            switch event.clickCount {
            case 2:
                dragGranularity = .word
                let word = wordRange(at: characterIndex(at: point))
                dragOrigin = word
                setSelection(word, user: true)
            case 3...:
                dragGranularity = .paragraph
                let paragraph = paragraphRange(at: index)
                dragOrigin = paragraph
                setSelection(paragraph, user: true)
            default:
                dragGranularity = .character
                if selection.length > 0, !event.modifierFlags.contains(.shift), pointInSelection(point) {
                    pendingDrag = (event, selection, index)
                    dragOrigin = nil
                    return true
                }
                if event.modifierFlags.contains(.shift) {
                    dragOrigin = NSRange(location: anchor, length: 0)
                    moveHead(to: index, extending: true)
                } else {
                    dragOrigin = NSRange(location: index, length: 0)
                    pendingUpstream = hitIsUpstream(point, index)
                    moveHead(to: index, extending: false)
                }
            }
            return true
        case .leftMouseDragged:
            if let pending = pendingDrag {
                let start = view.convert(pending.event.locationInWindow, from: nil)
                if hypot(point.x - start.x, point.y - start.y) >= 3 {
                    pendingDrag = nil
                    beginTextDrag(range: pending.range, event: pending.event)
                }
                return true
            }
            guard let origin = dragOrigin else { return true }
            _ = view.autoscroll(with: event)
            autoscrollWithinBounds(toward: point)
            keepAutoscrolling(event, outside: !view.visibleRect.contains(point))
            let index = self.index(at: point)
            let target: NSRange
            switch dragGranularity {
            case .character: target = NSRange(location: index, length: 0)
            case .word: target = wordRange(at: characterIndex(at: point))
            case .paragraph: target = paragraphRange(at: index)
            }
            let start = min(origin.location, target.location)
            let end = max(NSMaxRange(origin), NSMaxRange(target))
            if target.location < origin.location {
                anchor = end
                head = start
            } else {
                anchor = start
                head = end
            }
            applySelectionFilter(from: origin)
            goalX = nil
            closeUndoGroup()
            updateTypingAttributes()
            selectionDidChange()
            return true
        case .leftMouseUp:
            if composition != nil { _ = view.inputContext?.handleEvent(event) }
            if let pending = pendingDrag {
                pendingDrag = nil
                pendingUpstream = hitIsUpstream(view.convert(pending.event.locationInWindow, from: nil), pending.index)
                moveHead(to: pending.index, extending: false)
            }
            stopAutoscrolling()
            dragOrigin = nil
            return true
        default:
            return false
        }
    }

    struct Movement {
        let vertical: Bool
        let target: (LoomTextKitEditor) -> Int
    }

    func movement(for name: String) -> Movement? {
        let base = name.replacingOccurrences(of: "AndModifySelection:", with: ":")
        switch base {
        case "moveLeft:":
            return Movement(vertical: false) { editor in editor.visualTarget(right: false, extending: name != base) }
        case "moveRight:":
            return Movement(vertical: false) { editor in editor.visualTarget(right: true, extending: name != base) }
        case "moveBackward:":
            return Movement(vertical: false) { editor in editor.horizontalTarget(forward: false, extending: name != base) }
        case "moveForward:":
            return Movement(vertical: false) { editor in editor.horizontalTarget(forward: true, extending: name != base) }
        case "moveUp:":
            return Movement(vertical: true) { editor in editor.verticalTarget(down: false, extending: name != base) }
        case "moveDown:":
            return Movement(vertical: true) { editor in editor.verticalTarget(down: true, extending: name != base) }
        case "moveWordLeft:", "moveWordRight:":
            let right = base == "moveWordRight:"
            return Movement(vertical: false) { editor in editor.wordTarget(forward: right != editor.isRightToLeftParagraph(at: editor.head)) }
        case "moveWordBackward:", "moveWordForward:":
            let forward = base == "moveWordForward:"
            return Movement(vertical: false) { editor in editor.wordTarget(forward: forward) }
        case "moveToBeginningOfLine:":
            return Movement(vertical: false) { editor in editor.lineRange(at: editor.head, upstream: editor.isUpstream(at: editor.head)).location }
        case "moveToEndOfLine:":
            return Movement(vertical: false) { editor in editor.lineEnd(at: editor.head) }
        case "moveToLeftEndOfLine:", "moveToRightEndOfLine:":
            let right = base == "moveToRightEndOfLine:"
            return Movement(vertical: false) { editor in
                if right != editor.isRightToLeftParagraph(at: editor.head) { return editor.lineEnd(at: editor.head) }
                return editor.lineRange(at: editor.head, upstream: editor.isUpstream(at: editor.head)).location
            }
        case "moveToBeginningOfParagraph:":
            return Movement(vertical: false) { editor in editor.paragraphRange(at: editor.head).location }
        case "moveToEndOfParagraph:":
            return Movement(vertical: false) { editor in editor.paragraphEnd(at: editor.head) }
        case "moveParagraphBackward:":
            return Movement(vertical: false) { editor in
                editor.paragraphRange(at: editor.horizontalTarget(forward: false, extending: true)).location
            }
        case "moveParagraphForward:":
            return Movement(vertical: false) { editor in
                let end = editor.paragraphEnd(at: editor.head)
                return end > editor.head ? end : editor.paragraphEnd(at: NSMaxRange(editor.paragraphRange(at: end)))
            }
        case "moveToBeginningOfDocument:", "pageUp:":
            return Movement(vertical: false) { _ in 0 }
        case "moveToEndOfDocument:", "pageDown:":
            return Movement(vertical: false) { editor in editor.textStorage.length }
        default:
            return nil
        }
    }

    func horizontalTarget(forward: Bool, extending: Bool) -> Int {
        let range = selection
        if !extending, range.length > 0 { return forward ? NSMaxRange(range) : range.location }
        let text = textStorage.string as NSString
        if forward {
            return head >= text.length ? text.length : NSMaxRange(text.rangeOfComposedCharacterSequence(at: head))
        }
        return head == 0 ? 0 : text.rangeOfComposedCharacterSequence(at: head - 1).location
    }

    func wordTarget(forward: Bool) -> Int {
        if forward { return head >= textStorage.length ? textStorage.length : textStorage.nextWord(from: head, forward: true) }
        return head == 0 ? 0 : textStorage.nextWord(from: head, forward: false)
    }

    func verticalTarget(down: Bool, extending: Bool) -> Int {
        let range = selection
        let origin = extending || range.length == 0 ? head : (down ? NSMaxRange(range) : range.location)
        let caret = caretRectInContainer(at: origin, upstream: isUpstream(at: origin))
        let x = goalX ?? caret.minX
        goalX = x
        let used = layoutManager.usedRect(for: textContainer)
        let y = down ? caret.maxY + 1 : caret.minY - 1
        if y < 0 { return 0 }
        if y > used.maxY { return textStorage.length }
        let index = indexInContainer(at: CGPoint(x: x, y: y))
        pendingUpstream = isSoftLineStart(index) && y < caretRectInContainer(at: index).minY
        return index
    }

    func hitIsUpstream(_ point: CGPoint, _ index: Int) -> Bool {
        isSoftLineStart(index) && point.y - textOriginY < caretRectInContainer(at: index).minY
    }

    func isSoftLineStart(_ index: Int) -> Bool {
        let length = textStorage.length
        guard index > 0, index < length, (textStorage.string as NSString).character(at: index - 1) != 10 else { return false }
        return lineRange(at: index).location == index
    }

    func move(_ target: Int, extending: Bool, vertical: Bool) {
        let goal = goalX
        moveHead(to: target, extending: extending)
        if vertical { goalX = goal }
    }

    func moveHead(to index: Int, extending: Bool) {
        let clamped = min(max(0, index), textStorage.length)
        upstreamIndex = pendingUpstream && !extending ? clamped : nil
        pendingUpstream = false
        let current = selection
        if extending {
            head = clamped
        } else {
            anchor = clamped
            head = clamped
        }
        applySelectionFilter(from: current)
        goalX = nil
        closeUndoGroup()
        updateTypingAttributes()
        selectionDidChange()
    }

    func setSelection(_ range: NSRange, user: Bool) {
        upstreamIndex = nil
        pendingUpstream = false
        let current = selection
        anchor = range.location
        head = NSMaxRange(range)
        if user { applySelectionFilter(from: current) }
        goalX = nil
        if user {
            closeUndoGroup()
            updateTypingAttributes()
        }
        selectionDidChange()
    }

    func applySelectionFilter(from current: NSRange) {
        guard let selectionFilter, composition == nil else { return }
        let proposed = selection
        let filtered = clamp(selectionFilter(proposed, current))
        guard filtered != proposed else { return }
        if head >= anchor {
            anchor = filtered.location
            head = NSMaxRange(filtered)
        } else {
            anchor = NSMaxRange(filtered)
            head = filtered.location
        }
    }

    func updateTypingAttributes() {
        let length = textStorage.length
        guard length > 0 else {
            typingAttributes = defaultAttributes
            return
        }
        var attributes = textStorage.attributes(at: min(max(0, selection.location - 1), length - 1), effectiveRange: nil)
        attributes.removeValue(forKey: .attachment)
        typingAttributes = attributes
    }

    func delete(forward: Bool, to boundary: (Int) -> Int?) {
        guard isEditable, commitMarkedText(forDeletion: true) else { return }
        var range = selection
        if range.length == 0 {
            let caret = range.location
            guard let edge = boundary(caret), forward ? edge > caret : edge < caret else { return }
            range = NSRange(location: min(edge, caret), length: abs(edge - caret))
        }
        _ = deleteText(in: range, kind: .deleting)
    }

    func edit(_ kind: EditKind, replacing range: NSRange, with text: NSAttributedString, checks: Bool) -> Bool {
        guard isEditable else { return false }
        if checks, let shouldChangeText, !shouldChangeText(range, text) { return false }
        let continues: Bool
        switch kind {
        case .typing: continues = openGroup == .typing && range.length == 0 && lastEditLocation == range.location
        case .deleting: continues = openGroup == .deleting && text.length == 0 && (lastEditLocation == range.location || lastEditLocation == NSMaxRange(range))
        case .other: continues = false
        }
        if !continues, !groupsEdits {
            closeUndoGroup()
            history.beginUndoGrouping()
            openGroup = kind
        }
        let replaced = textStorage.attributedSubstring(from: range)
        let before = selection
        mutateStorage { textStorage.replaceCharacters(in: range, with: text) }
        registerUndo(range: NSRange(location: range.location, length: text.length), text: replaced, selection: before)
        lastEditLocation = range.location + text.length
        upstreamIndex = nil
        pendingUpstream = false
        if kind == .other, !groupsEdits { closeUndoGroup() }
        anchor = range.location + text.length
        head = anchor
        goalX = nil
        if kind == .other { updateTypingAttributes() }
        textDidChange()
        selectionDidChange()
        return true
    }

    func registerUndo(range: NSRange, text: NSAttributedString, selection: NSRange) {
        history.registerUndo(withTarget: self) { editor in
            editor.applyHistory(range: range, text: text, selection: selection)
        }
    }

    func applyHistory(range: NSRange, text: NSAttributedString, selection: NSRange) {
        let replaced = textStorage.attributedSubstring(from: range)
        let before = self.selection
        mutateStorage { textStorage.replaceCharacters(in: range, with: text) }
        registerUndo(range: NSRange(location: range.location, length: text.length), text: replaced, selection: before)
        openGroup = nil
        lastEditLocation = nil
        anchor = selection.location
        head = NSMaxRange(selection)
        goalX = nil
        updateTypingAttributes()
        textDidChange()
        selectionDidChange()
    }

    func closeUndoGroup() {
        let wasOpen = openGroup != nil
        openGroup = nil
        lastEditLocation = nil
        if wasOpen, history.groupingLevel > 0 { history.endUndoGrouping() }
    }

    func finishComposition(committed: NSRange?, forDeletion: Bool = false) -> Bool {
        guard let original = composition else { return false }
        composition = nil
        markedRange = NSRange(location: NSNotFound, length: 0)
        clearMarkedPresentation()
        let final = textStorage.string as NSString
        let initial = original.text.string as NSString
        var prefix = 0
        let shortest = min(final.length, initial.length)
        let mark = original.singleRange ? committed : nil
        let prefixLimit = min(shortest, mark?.location ?? shortest)
        while prefix < prefixLimit, final.character(at: prefix) == initial.character(at: prefix) { prefix += 1 }
        var suffix = 0
        let suffixLimit = min(shortest - prefix, mark.map { final.length - NSMaxRange($0) } ?? shortest)
        while suffix < suffixLimit, final.character(at: final.length - 1 - suffix) == initial.character(at: initial.length - 1 - suffix) { suffix += 1 }
        let changed = NSRange(location: prefix, length: final.length - prefix - suffix)
        let replaced = original.text.attributedSubstring(from: NSRange(location: prefix, length: initial.length - prefix - suffix))
        let replacement = textStorage.attributedSubstring(from: changed)
        let hasChanges = !replaced.isEqual(to: replacement)
        if hasChanges, let shouldChangeText {
            let removed = NSRange(location: prefix, length: replaced.length)
            let composed = (anchor, head)
            mutateStorage { textStorage.replaceCharacters(in: changed, with: replaced) }
            anchor = original.selection.location
            head = NSMaxRange(original.selection)
            let before = editState
            let accepted = shouldChangeText(removed, replacement)
            if forDeletion, composition != nil { return false }
            let hostEdited = forDeletion && characterRevision != before.revision
            guard accepted, !hostEdited, !forDeletion || selection == before.selection else {
                if mark == nil && !hostEdited { mutateStorage { textStorage.setAttributedString(original.text) } }
                textDidChange()
                selectionDidChange()
                return false
            }
            mutateStorage { textStorage.replaceCharacters(in: removed, with: replacement) }
            (anchor, head) = composed
        }
        let committedState = editState
        if hasChanges {
            closeUndoGroup()
            history.beginUndoGrouping()
            registerUndo(range: changed, text: replaced, selection: original.selection)
            history.endUndoGrouping()
        }
        textDidChange()
        selectionDidChange()
        return editState == committedState
    }

    func cancelComposition() {
        guard let original = composition else { return }
        composition = nil
        markedRange = NSRange(location: NSNotFound, length: 0)
        clearMarkedPresentation()
        mutateStorage { textStorage.setAttributedString(original.text) }
        anchor = original.selection.location
        head = NSMaxRange(original.selection)
        textDidChange()
        selectionDidChange()
    }

    func applyMarkedPresentation(clause: NSRange) {
        clearMarkedPresentation()
        guard markedRange.location != NSNotFound, markedRange.length > 0 else { return }
        layoutManager.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: markedRange)
        if clause.length > 0 {
            layoutManager.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, forCharacterRange: clause)
        }
    }

    func clearMarkedPresentation() {
        layoutManager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: NSRange(location: 0, length: textStorage.length))
    }

    func copySelection() -> Bool {
        let range = selection
        guard range.length > 0 else { return false }
        let text = exportedText(in: range)
        pasteboard.clearContents()
        return pasteboard.writeObjects([text])
    }

    func paste(rich: Bool) -> Bool {
        guard isEditable else { return false }
        unmark()
        if let pasteboardHandler, pasteboardHandler(pasteboard) { return true }
        guard let text = readText(from: pasteboard, rich: rich) else { return false }
        return edit(.other, replacing: selection, with: text, checks: true)
    }

    func readText(from pasteboard: NSPasteboard, rich: Bool) -> NSAttributedString? {
        if rich, let attributed = pasteboard.readObjects(forClasses: [NSAttributedString.self], options: nil)?.first as? NSAttributedString {
            return attributed
        }
        return pasteboard.string(forType: .string).map { NSAttributedString(string: $0, attributes: typingAttributes) }
    }

    func editAsOneStep(_ body: () -> Bool) -> Bool {
        closeUndoGroup()
        history.beginUndoGrouping()
        groupsEdits = true
        let result = body()
        groupsEdits = false
        history.endUndoGrouping()
        return result
    }

    func clamp(_ range: NSRange) -> NSRange {
        LoomTextCheckingSession.clamp(range, length: textStorage.length)
    }

    func lineHeight(for attributes: [NSAttributedString.Key: Any]) -> CGFloat {
        let font = LoomFont.attribute(attributes[.font]) ?? LoomFont.systemFont(ofSize: LoomFont.systemFontSize)
        return layoutManager.defaultLineHeight(for: font)
    }

    struct LineFragment {
        let rect: CGRect
        let glyphs: NSRange
    }

    func lineFragments(in glyphs: NSRange) -> [LineFragment] {
        var lines: [LineFragment] = []
        var glyph = glyphs.location
        let end = min(NSMaxRange(glyphs), layoutManager.numberOfGlyphs)
        while glyph < end {
            var lineGlyphs = NSRange(location: 0, length: 0)
            let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
            guard lineGlyphs.length > 0 else { break }
            lines.append(LineFragment(rect: rect, glyphs: lineGlyphs))
            glyph = NSMaxRange(lineGlyphs)
        }
        return lines
    }

    func accessibilityLines() -> [NSRange] {
        layoutManager.ensureLayout(for: textContainer)
        var lines = lineFragments(in: NSRange(location: 0, length: layoutManager.numberOfGlyphs)).map {
            layoutManager.characterRange(forGlyphRange: $0.glyphs, actualGlyphRange: nil)
        }
        let length = textStorage.length
        if lines.isEmpty || (textStorage.string as NSString).character(at: length - 1) == 10 {
            lines.append(NSRange(location: length, length: 0))
        }
        return lines
    }

    func endsWithNewline() -> Bool {
        let length = textStorage.length
        return length > 0 && (textStorage.string as NSString).character(at: length - 1) == 10
    }

    func caretRectInContainer(at proposed: Int, upstream: Bool = false) -> CGRect {
        layoutManager.ensureLayout(for: textContainer)
        let length = textStorage.length
        let index = min(max(0, proposed), length)
        if upstream, isSoftLineStart(index) {
            let glyph = layoutManager.glyphIndexForCharacter(at: index - 1)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let x = min(layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).maxX, line.maxX - caretWidth)
            return CGRect(x: x, y: line.minY, width: caretWidth, height: line.height)
        }
        if index == length, length == 0 || endsWithNewline() {
            let extra = layoutManager.extraLineFragmentRect
            let x = emptyLineCaretX(typingAttributes)
            let y = length == 0 ? 0 : extra.minY
            return CGRect(x: x, y: y, width: caretWidth, height: lineHeight(for: typingAttributes))
        }
        let character = index < length ? index : index - 1
        let glyph = layoutManager.glyphIndexForCharacter(at: character)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let x: CGFloat
        if let bidi = bidiCaretX(at: index) {
            x = bidi
        } else if index < length {
            x = line.minX + layoutManager.location(forGlyphAt: glyph).x
        } else {
            x = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).maxX
        }
        return CGRect(x: x, y: line.minY, width: caretWidth, height: line.height)
    }

    func indexInContainer(at point: CGPoint) -> Int {
        let length = textStorage.length
        guard length > 0 else { return 0 }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        if point.y < 0 { return 0 }
        if point.y >= used.maxY { return length }
        let extra = layoutManager.extraLineFragmentRect
        if !extra.isEmpty, point.y >= extra.minY { return length }
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        let character = layoutManager.characterIndexForGlyph(at: glyph)
        guard character < length else { return length }
        let text = textStorage.string as NSString
        if text.character(at: character) == 10 { return character }
        if let bidi = bidiIndex(at: point, character: character) { return bidi }
        let composed = text.rangeOfComposedCharacterSequence(at: character)
        return fraction > 0.5 ? NSMaxRange(composed) : composed.location
    }

    func characterIndex(at point: CGPoint) -> Int {
        let index = self.index(at: point)
        guard index > 0, index < textStorage.length else { return index }
        let glyph = layoutManager.glyphIndex(for: CGPoint(x: point.x - textInset.width, y: point.y - textOriginY), in: textContainer)
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    func lineRange(at index: Int, upstream: Bool = false) -> NSRange {
        let length = textStorage.length
        if length == 0 || (index >= length && endsWithNewline()) { return NSRange(location: length, length: 0) }
        layoutManager.ensureLayout(for: textContainer)
        let character = upstream && isSoftLineStart(index) ? index - 1 : min(index, length - 1)
        let glyph = layoutManager.glyphIndexForCharacter(at: character)
        var lineGlyphs = NSRange(location: 0, length: 0)
        _ = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
        return layoutManager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
    }

    func lineEnd(at index: Int) -> Int {
        let line = lineRange(at: index, upstream: isUpstream(at: index))
        let text = textStorage.string as NSString
        var end = NSMaxRange(line)
        if end > line.location, end <= text.length, text.character(at: end - 1) == 10 {
            end -= 1
        } else if end < text.length {
            pendingUpstream = true
        }
        return end
    }

    func paragraphRange(at index: Int) -> NSRange {
        let text = textStorage.string as NSString
        guard text.length > 0 else { return NSRange(location: 0, length: 0) }
        return text.paragraphRange(for: NSRange(location: min(index, text.length), length: 0))
    }

    func paragraphEnd(at index: Int) -> Int {
        let text = textStorage.string as NSString
        let location = min(index, text.length)
        var end = 0
        text.getParagraphStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: location, length: 0))
        return max(end, location)
    }

    func wordRange(at index: Int) -> NSRange {
        let length = textStorage.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        return textStorage.doubleClick(at: min(index, length - 1))
    }

    func stopAutoscrolling() {
        autoscrollEvent = nil
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
    }

    func keepAutoscrolling(_ event: NSEvent, outside: Bool) {
        guard outside else { return stopAutoscrolling() }
        autoscrollEvent = event
        guard autoscrollTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self, let view = self.view, let event = self.autoscrollEvent, self.dragOrigin != nil else {
                self?.stopAutoscrolling()
                return
            }
            _ = self.handlePointer(event, at: view.convert(event.locationInWindow, from: nil))
        }
        RunLoop.main.add(timer, forMode: .common)
        autoscrollTimer = timer
    }

    func setFocused(_ value: Bool) {
        let changed = focused != value
        focused = value
        if changed { onFocusChange?(value) }
        restartBlink()
        refreshSelection()
    }

    func restartBlink() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        caretVisible = true
        guard focused, caretBlinkInterval > 0, view != nil else { return }
        let timer = Timer(timeInterval: caretBlinkInterval, repeats: true) { [weak self] _ in
            self?.blinkCaret()
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }

    func textDidChange() {
        needsFullRedraw = true
        cachedBasePaint = nil
        checkPendingText()
        clampScrollOffset()
        reportAttachmentFrames()
        reportContentSize()
        onTextChange?()
        if let view { NSAccessibility.post(element: view, notification: .valueChanged) }
    }

    func selectionDidChange() {
        if recheckSkippedWord() { needsFullRedraw = true }
        if blinkTimer != nil { restartBlink() }
        refreshSelection()
        onSelectionChange?()
        guard let view else { return }
        NSAccessibility.post(element: view, notification: .selectedTextChanged)
        if focused { revealCaret() }
    }

    public var paint: LoomContextPaint {
        layoutManager.ensureLayout(for: textContainer)
        return .group(basePaint(selectionRects()) + caretPaint())
    }

    func basePaint(_ rects: [CGRect]) -> [LoomContextPaint] {
        var items: [LoomContextPaint] = []
        if !rects.isEmpty {
            let color = focused ? selectionColor : inactiveSelectionColor
            for rect in rects {
                items.append(.fill(.rect(rect), .appKit(color)))
            }
        }
        items.append(.text(LoomContextText(layoutManager, container: textContainer, at: CGPoint(x: textInset.width, y: textOriginY)).calibrated(usesCalibratedTextDrawing)))
        items.append(contentsOf: spellingMarkPaint())
        if let dropCaretIndex {
            items.append(.fill(.rect(caretRect(at: dropCaretIndex)), .appKit(caretColor)))
        }
        return items
    }

    func caretPaint() -> [LoomContextPaint] {
        guard focused, caretVisible, isEditable, selection.length == 0 else { return [] }
        return [.fill(.rect(caretRect(at: selection.location)), .appKit(caretColor))]
    }

    var inactiveSelectionColor: NSColor {
        if #available(macOS 10.14, *) { return .unemphasizedSelectedTextBackgroundColor }
        return .secondarySelectedControlColor
    }

    func selectionRects() -> [CGRect] {
        let range = selection
        guard range.length > 0 else { return [] }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let text = textStorage.string as NSString
        var paragraphEnd = 0
        var rightToLeft = false
        var rects: [CGRect] = []
        for line in lineFragments(in: glyphs) {
            let piece = NSIntersectionRange(line.glyphs, glyphs)
            let bounds = layoutManager.boundingRect(forGlyphRange: piece, in: textContainer)
            let continues = NSMaxRange(glyphs) > NSMaxRange(line.glyphs)
            if continues {
                let character = layoutManager.characterIndexForGlyph(at: piece.location)
                if character >= paragraphEnd {
                    paragraphEnd = NSMaxRange(text.paragraphRange(for: NSRange(location: character, length: 0)))
                    rightToLeft = isRightToLeftParagraph(at: character)
                }
            }
            let minX = continues && rightToLeft ? min(bounds.minX, line.rect.minX) : bounds.minX
            let maxX = continues && !rightToLeft ? line.rect.maxX : bounds.maxX
            rects.append(CGRect(x: minX + textInset.width, y: line.rect.minY + textOriginY, width: max(0, maxX - minX), height: line.rect.height))
        }
        if endsWithNewline(), NSMaxRange(range) == textStorage.length {
            let extra = layoutManager.extraLineFragmentRect
            if !extra.isEmpty { rects.append(CGRect(x: extra.minX + textInset.width, y: extra.minY + textOriginY, width: caretWidth, height: extra.height)) }
        }
        return rects
    }

    func refresh() {
        cachedBasePaint = nil
        needsFullRedraw = true
        publishPaint()
    }

    func refreshSelection() {
        cachedBasePaint = nil
        publishPaint()
    }

    func blinkCaret() {
        caretVisible.toggle()
        publishPaint()
    }

    func publishPaint() {
        guard let view else { return }
        if cachedBasePaint == nil { layoutManager.ensureLayout(for: textContainer) }
        let rects = selectionRects()
        let base = cachedBasePaint ?? basePaint(rects)
        cachedBasePaint = base
        let paint = LoomContextPaint.group(base + caretPaint())
        var area = selection.length == 0 ? caretRect(at: selection.location) : CGRect.null
        for rect in rects { area = area.union(rect) }
        if let dropCaretIndex { area = area.union(caretRect(at: dropCaretIndex)) }
        if needsFullRedraw {
            needsFullRedraw = false
            invalidatedArea = nil
            view.setContextualPaint(paint)
        } else {
            let dirty = area.union(paintedArea).insetBy(dx: -2, dy: -2)
            invalidatedArea = dirty
            view.setContextualPaint(paint, invalidating: dirty)
        }
        paintedArea = area
    }
}

final class EditorUndoManager: UndoManager {
    var closesPendingGroup: (() -> Void)?
    var hasPendingGroup: (() -> Bool)?
    var allowsChanges: (() -> Bool)?
    var didApply: (() -> Void)?

    override var canUndo: Bool {
        allowsChanges?() != false && (hasPendingGroup?() == true || super.canUndo)
    }

    override var canRedo: Bool {
        allowsChanges?() != false && super.canRedo
    }

    private var applying = false

    private func apply(_ action: () -> Void) {
        guard allowsChanges?() != false else { return }
        closesPendingGroup?()
        let outermost = !applying
        applying = true
        action()
        if outermost {
            applying = false
            didApply?()
        }
    }

    override func undo() {
        apply { super.undo() }
    }

    override func redo() {
        apply { super.redo() }
    }

    override func undoNestedGroup() {
        apply { super.undoNestedGroup() }
    }
}
