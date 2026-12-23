import AppKit

extension LoomTextKitEditor {
    static let serviceTypes: [NSPasteboard.PasteboardType] = [.rtf, .string]

    static func registerServiceTypes() {
        NSApp?.registerServicesMenuSendTypes(serviceTypes, returnTypes: serviceTypes)
    }

    public func acceptsService(sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Bool {
        acceptsTextServices && LoomTextService.isAccepted(sends: sendType.map(Self.serviceTypes.contains), returns: returnType.map(Self.serviceTypes.contains),
                                                          hasSelection: selection.length > 0, isEditable: isEditable)
    }

    public func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let range = selection
        guard range.length > 0 else { return false }
        let text = exportedText(in: range)
        let wanted = Self.serviceTypes.filter(types.contains)
        guard !wanted.isEmpty else { return false }
        pasteboard.declareTypes(wanted, owner: nil)
        var wrote = false
        for type in wanted {
            switch type {
            case .rtf:
                if let data = text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:]) {
                    wrote = pasteboard.setData(data, forType: .rtf) || wrote
                }
            default:
                wrote = pasteboard.setString(text.string, forType: .string) || wrote
            }
        }
        return wrote
    }

    public func readSelection(from pasteboard: NSPasteboard) -> Bool {
        guard isEditable else { return false }
        if let pasteboardHandler, pasteboardHandler(pasteboard) { return true }
        guard let text = readText(from: pasteboard, rich: allowsRichPaste) else { return false }
        unmark()
        return edit(.other, replacing: selection, with: text, checks: true)
    }
}

extension LoomTextKitEditor: NSDraggingSource {
    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        let offer = LoomTextDrop.offer(withinApplication: context == .withinApplication, isEditable: isEditable)
        var operations: NSDragOperation = []
        if offer.copy { operations.insert(.copy) }
        if offer.move { operations.insert(.move) }
        if offer.delete { operations.insert(.delete) }
        return operations
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        finishTextDrag(operation: operation)
    }

    func finishTextDrag(operation: NSDragOperation) {
        defer { draggedRange = nil }
        let movedAway = operation.contains(.move) || operation.contains(.delete)
        guard let range = LoomTextDrop.removedAtTheEnd(draggedRange, movedAway: movedAway, length: textStorage.length) else { return }
        _ = edit(.other, replacing: range, with: NSAttributedString(), checks: true)
    }
}

extension LoomTextKitEditor {
    public var draggedTypes: [NSPasteboard.PasteboardType] {
        isEditable ? [.rtf, .string] : []
    }

    func followDraggedText(editedRange: NSRange, changeInLength delta: Int) {
        func follow(_ dragged: NSRange) -> NSRange? {
            LoomTextDrop.range(dragged, afterEditing: editedRange, changeInLength: delta)
        }
        draggedRange = draggedRange.flatMap(follow)
        pendingDrag = pendingDrag.flatMap { pending in
            follow(pending.range).map { (pending.event, $0, pending.index + $0.location - pending.range.location) }
        }
    }

    func pointInSelection(_ point: CGPoint) -> Bool {
        guard selection.length > 0 else { return false }
        layoutManager.ensureLayout(for: textContainer)
        return selectionRects().contains { $0.contains(point) }
    }

    func beginTextDrag(range: NSRange, event: NSEvent) {
        guard let view else { return }
        draggedRange = range
        let text = exportedText(in: range)
        let frame = accessibilityRect(for: range)
        let item = NSDraggingItem(pasteboardWriter: text)
        let image = NSImage(size: frame.size, flipped: true) { bounds in
            text.draw(in: bounds)
            return true
        }
        item.setDraggingFrame(frame, contents: image)
        view.beginDraggingSession(with: [item], event: event, source: self)
    }

    public func dragOperation(_ info: NSDraggingInfo, at point: NSPoint) -> NSDragOperation? {
        dropOperation(pasteboard: info.draggingPasteboard, at: point, fromSelf: (info.draggingSource as AnyObject?) === self,
                      allowed: info.draggingSourceOperationMask)
    }

    public func performDrop(_ info: NSDraggingInfo, at point: NSPoint) -> Bool? {
        performDrop(pasteboard: info.draggingPasteboard, at: point, fromSelf: (info.draggingSource as AnyObject?) === self,
                    allowed: info.draggingSourceOperationMask)
    }

    public func endDrag() {
        guard dropCaretIndex != nil else { return }
        dropCaretIndex = nil
        refreshSelection()
    }

    public func dropOperation(pasteboard: NSPasteboard, at point: NSPoint, fromSelf: Bool, allowed: NSDragOperation) -> NSDragOperation? {
        guard isEditable, pasteboard.availableType(from: [.rtf, .string]) != nil else { return nil }
        let index = self.index(at: point)
        if fromSelf, LoomTextDrop.isInside(index, dragged: draggedRange) {
            endDrag()
            return []
        }
        if dropCaretIndex != index {
            dropCaretIndex = index
            refreshSelection()
        }
        let offer = LoomTextDropOffer(copy: allowed.contains(.copy), move: allowed.contains(.move), generic: allowed.contains(.generic))
        switch LoomTextDrop.action(offer: offer, fromSelf: fromSelf) {
        case .none: return []
        case .copy: return .copy
        case .move: return .move
        case .generic: return .generic
        }
    }

    public func performDrop(pasteboard: NSPasteboard, at point: NSPoint, fromSelf: Bool, allowed: NSDragOperation) -> Bool? {
        guard let operation = dropOperation(pasteboard: pasteboard, at: point, fromSelf: fromSelf, allowed: allowed) else { return nil }
        endDrag()
        guard !operation.isEmpty else { return false }
        unmark()
        var index = self.index(at: point)
        let inserted: NSAttributedString
        let succeeded: Bool
        if let dragged = LoomTextDrop.movable(draggedRange, action: operation == .move ? .move : .copy, length: textStorage.length) {
            inserted = textStorage.attributedSubstring(from: dragged)
            draggedRange = nil
            succeeded = editAsOneStep {
                guard edit(.other, replacing: dragged, with: NSAttributedString(), checks: true) else { return false }
                index = LoomTextDrop.index(index, afterRemoving: dragged)
                if edit(.other, replacing: NSRange(location: index, length: 0), with: inserted, checks: true) { return true }
                _ = edit(.other, replacing: NSRange(location: dragged.location, length: 0), with: inserted, checks: false)
                setSelection(dragged, user: false)
                return false
            }
        } else {
            guard let text = readText(from: pasteboard, rich: allowsRichPaste) else { return false }
            inserted = text
            succeeded = edit(.other, replacing: NSRange(location: index, length: 0), with: text, checks: true)
        }
        guard succeeded else { return false }
        setSelection(NSRange(location: index, length: inserted.length), user: true)
        if let view, view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) }
        return true
    }
}

public final class LoomTextInlineAttachment: NSTextAttachment {
    public let identifier: String
    public let size: CGSize
    public let baselineOffset: CGFloat
    public let text: String
    public let payload: Any?

    public init(identifier: String, size: CGSize, baselineOffset: CGFloat = 0, text: String, payload: Any? = nil) {
        self.identifier = identifier
        self.size = size
        self.baselineOffset = baselineOffset
        self.text = text
        self.payload = payload
        super.init(data: nil, ofType: nil)
        bounds = box.bounds
        attachmentCell = LoomInlineAttachmentCell(box)
    }

    var box: InlineAttachmentBox { InlineAttachmentBox(size: size, baselineOffset: baselineOffset) }

    public required init?(coder: NSCoder) {
        return nil
    }

    public override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect, glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        box.bounds
    }

    public override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> NSImage? {
        nil
    }
}

final class LoomInlineAttachmentCell: NSTextAttachmentCell {
    private let box: InlineAttachmentBox

    init(_ box: InlineAttachmentBox) {
        self.box = box
        super.init(imageCell: nil)
    }

    required init(coder: NSCoder) {
        box = InlineAttachmentBox(size: .zero, baselineOffset: 0)
        super.init(coder: coder)
    }

    override func cellSize() -> NSSize { box.size }
    override func cellBaselineOffset() -> NSPoint { box.baseline }
}

public struct LoomTextAttachmentFrame: Equatable {
    public let attachment: LoomTextInlineAttachment
    public let range: NSRange
    public let frame: CGRect

    public static func == (lhs: LoomTextAttachmentFrame, rhs: LoomTextAttachmentFrame) -> Bool {
        lhs.attachment === rhs.attachment && lhs.range == rhs.range && lhs.frame == rhs.frame
    }
}

extension LoomTextKitEditor {
    public func attachmentString(_ attachment: LoomTextInlineAttachment) -> NSAttributedString {
        var attributes = typingAttributes
        attributes[.attachment] = attachment
        return NSAttributedString(string: "\u{FFFC}", attributes: attributes)
    }

    @discardableResult
    public func insertAttachment(_ attachment: LoomTextInlineAttachment) -> Bool {
        unmark()
        return edit(.other, replacing: selection, with: attachmentString(attachment), checks: true)
    }

    public var attachmentFrames: [LoomTextAttachmentFrame] {
        let length = textStorage.length
        guard length > 0 else { return [] }
        layoutManager.ensureLayout(for: textContainer)
        var frames: [LoomTextAttachmentFrame] = []
        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: length), options: []) { value, range, _ in
            guard let attachment = value as? LoomTextInlineAttachment else { return }
            for index in range.location..<NSMaxRange(range) {
                let glyph = layoutManager.glyphIndexForCharacter(at: index)
                guard glyph < layoutManager.numberOfGlyphs else { continue }
                let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let position = layoutManager.location(forGlyphAt: glyph)
                let frame = attachment.box.frame(line: line, glyph: position, inset: textInset.width, top: textOriginY)
                frames.append(LoomTextAttachmentFrame(attachment: attachment, range: NSRange(location: index, length: 1), frame: frame))
            }
        }
        return frames
    }

    private func attachmentRuns(in range: NSRange) -> [InlineAttachmentRun] {
        var runs: [InlineAttachmentRun] = []
        textStorage.enumerateAttribute(.attachment, in: range, options: []) { value, range, _ in
            guard let attachment = value as? LoomTextInlineAttachment else { return }
            runs.append(InlineAttachmentRun(range: range, text: attachment.text))
        }
        return runs
    }

    public func plainString(in range: NSRange) -> String {
        let clamped = clamp(range)
        return InlineAttachmentRun.plain(textStorage.string, in: clamped, attachmentRuns(in: clamped))
    }

    func exportedText(in range: NSRange) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: range))
        InlineAttachmentRun.replacing(attachmentRuns(in: range), from: range.location) { range, string in
            var attributes = text.attributes(at: range.location, effectiveRange: nil)
            attributes.removeValue(forKey: .attachment)
            text.replaceCharacters(in: range, with: NSAttributedString(string: string, attributes: attributes))
        }
        return text
    }

    func reportAttachmentFrames() {
        guard let onAttachmentFrames else { return }
        let frames = attachmentFrames
        guard frames != lastAttachmentFrames else { return }
        lastAttachmentFrames = frames
        onAttachmentFrames(frames)
    }
}
