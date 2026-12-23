import Foundation
import LoomCore

final class FieldTexts {
    private var kept: [String: String] = [:]

    static func key(_ e: Element) -> String? {
        let s = e.style
        if !s.secretField.isEmpty { return s.secretField }
        return s.binding == nil && s.onChange == nil && !s.id.isEmpty ? s.id : nil
    }

    subscript(key: String) -> String {
        get { kept[key] ?? "" }
        set { kept[key] = newValue }
    }

    func text(_ e: Element) -> String { Self.key(e).flatMap { kept[$0] } ?? e.style.text }
}

final class Field {
    weak var element: Element?
    private let texts: FieldTexts
    var editor: LoomFieldEditor {
        didSet {
            let old = oldValue.edit, new = editor.edit
            if spot != nil || token != nil, old.anchor != new.anchor || old.caret != new.caret || !old.text.utf16.elementsEqual(new.text.utf16) { (spot, token) = (nil, nil) }
        }
    }
    private(set) var spot: FieldSpot?
    var token: UInt32?
    private(set) var synced: String
    var shift = 0.0
    var scroll = 0.0
    var revealed: [CGSize] = []
    var since: Double

    init(_ element: Element, texts: FieldTexts = FieldTexts(), session: UInt32, since: Double) {
        self.element = element
        self.texts = texts
        self.since = since
        synced = KeyEntry.holds(element) ? "" : texts.text(element)
        editor = LoomFieldEditor(text: synced, multiline: Self.multiline(element), limit: Self.limit(element), sessionID: UInt64(session))
        editor.edit.allow = element.style.allow
    }

    static let kinds: Set<NodeKind> = [.textField, .searchField, .tokenField, .codeField, .keyEntry]
    static func takes(_ e: Element) -> Bool { kinds.contains(e.kind) }
    static func opens(_ e: Element) -> Bool { !e.style.disabled || KeyEntry.holds(e) }
    static func secret(_ e: Element) -> Bool { e.style.secure || !e.style.secretField.isEmpty }
    static func limit(_ e: Element) -> Int { e.kind == .codeField ? max(1, e.style.columns) : max(0, e.style.limit) }
    static func multiline(_ e: Element) -> Bool { e.kind == .textField && e.style.lineLimit > 1 }
    static func wraps(_ e: Element, empty: Bool) -> Bool { multiline(e) || empty && wrapsPlaceholder(e) }
    static func wrapsPlaceholder(_ e: Element) -> Bool { e.kind == .textField && e.style.placeholderLines != 1 && !e.style.placeholder.isEmpty }
    static let margin = 5.0
    static func bare(_ e: Element) -> Bool { e.kind == .textField && [nil, .token("clear"), .rgba(0)].contains(e.style.background) }
    static func edge(_ e: Element) -> CGFloat { 10 }
    static func inset(_ e: Element) -> CGFloat { max(edge(e), e.style.logicalPadding.leading) }

    static func block(_ e: Element, _ type: Typesetter, width: CGFloat, text: String? = nil) -> TextBlock {
        let s = e.style
        var shown = text ?? s.text
        if s.secure { shown = String(repeating: "•", count: shown.count) }
        let ink = shown.isEmpty ? type.palette.ink(s.tint, "secondary") : type.palette.ink(e.effectiveForeground, "text")
        let label = shown.isEmpty ? TokenList.hint(e) : shown
        let wraps = wraps(e, empty: shown.isEmpty)
        let limit = !wraps ? 1 : !shown.isEmpty ? 0 : wrapsPlaceholder(e) ? s.placeholderLines : s.lineLimit
        return type.block(Typesetter.Key(spans: [Span(text: label.isEmpty ? "\u{200b}" : label, face: TokenList.face(e, type.palette), ink: ink)],
                                         width: wraps ? Double(max(1, width)) : .infinity, limit: limit, truncation: wraps ? .end : .clip, editing: multiline(e) && !shown.isEmpty))
    }

    var edit: LoomTextEdit {
        get { editor.edit }
        set { editor.edit = newValue }
    }

    private var hidesWords: Bool { element?.style.secure == true }

    func word(at offset: Int) -> Range<Int> { hidesWords ? 0..<edit.length : edit.word(at: offset) }

    func unit(_ clicks: Int, at offset: Int) -> Range<Int> {
        guard clicks > 2 else { return word(at: offset) }
        guard edit.multiline, !hidesWords else { return 0..<edit.length }
        let range = (edit.text as NSString).paragraphRange(for: NSRange(location: min(offset, edit.length), length: 0))
        return range.location..<NSMaxRange(range)
    }

    func word(from offset: Int, forward: Bool) -> Int {
        if hidesWords { return forward ? edit.length : 0 }
        return edit.word(from: offset, forward: forward)
    }

    func place(_ spot: FieldSpot, extending: Bool = false) {
        edit.place(spot.offset, extending: extending)
        self.spot = edit.caret == spot.offset ? spot : nil
        token = nil
    }

    var session: UInt32 { UInt32(truncatingIfNeeded: editor.sessionID) }

    func sync() -> Bool {
        guard let element, !KeyEntry.holds(element) else { return false }
        edit.limit = Self.limit(element)
        edit.multiline = Self.multiline(element)
        edit.allow = element.style.allow
        guard FieldTexts.key(element) != nil || element.style.binding != nil && edit.marked == nil else { return false }
        return sync(text: texts.text(element))
    }

    private func matchesSyncedText(_ text: String) -> Bool {
        if let element, FieldTexts.key(element) != nil {
            return text.utf16.elementsEqual(synced.utf16)
        }
        return text == synced
    }

    func sync(text: String) -> Bool {
        guard !matchesSyncedText(text) else { return false }
        synced = text
        let caret = LoomFieldCaret.location(after: text, replacing: edit.text, caret: edit.selection)
        let changed = editor.reset(text: synced).anyChange
        if changed { edit.place(caret) }
        return changed
    }

    func unsaved() -> String? {
        guard edit.marked == nil || edit.allow.isEmpty else { return nil }
        let text = element?.kind == .searchField ? LoomSearchFieldText.query(edit.text) : edit.text
        guard !matchesSyncedText(text) else { return nil }
        synced = text
        return synced
    }
}

struct FieldSpot {
    var offset: Int
    var line: Int
    var column: Double?
}

struct FieldLayout {
    let block: TextBlock
    let area: CGRect
    let textWidth: Double
    let left: Double
    let top: Double
    let align: Align
    let overflow: Double
    let search: SearchLayout?
    private let spot: FieldSpot?
    private let edit: LoomTextEdit
    private let secure: Bool
    private let wraps: Bool
    private let mirrored: Bool
    private(set) var cells: [CGRect] = []

    init(_ e: Element, _ type: Typesetter, field: Field?, texts: FieldTexts) {
        let inset = Field.inset(e), edge = Field.edge(e), multiline = Field.multiline(e)
        edit = field?.edit ?? LoomTextEdit(texts.text(e))
        let wrapped = Field.wraps(e, empty: edit.text.isEmpty)
        let plain = CGRect(x: e.rightToLeft ? edge : inset, y: 0, width: max(0, e.frame.width - edge - inset), height: e.frame.height)
        mirrored = e.rightToLeft && !multiline && (e.kind == .searchField || e.kind == .tokenField || e.style.textAlign == .end)
        block = Field.block(e, type, width: plain.width, text: edit.text)
        search = e.kind == .searchField ? SearchLayout(e, block: block, focused: field != nil, hasText: !edit.text.isEmpty) : nil
        area = search?.area ?? (e.kind == .tokenField ? type.tokens(e).area(e) : plain)
        overflow = multiline ? max(0, Double(block.size.height - area.height) + Field.margin * 2) : 0
        top = multiline ? Field.margin - min(overflow, field?.scroll ?? 0) : Double(area.minY) + Double(area.height - block.size.height) / 2
        spot = field?.spot
        textWidth = max(Double(block.size.width), multiline ? 0 : block.x(0, block.end(0)))
        left = Double(area.minX) + (mirrored ? max(0, Double(area.width) - textWidth - 1) : 0) - (field?.shift ?? 0)
        align = multiline ? e.style.textAlign : .start
        secure = e.style.secure
        wraps = wrapped
        guard e.kind == .codeField else { return }
        let row = LoomCodeCells(count: max(1, e.style.columns), in: e.frame.size)
        cells = (0..<row.count).map(row.frame)
    }

    var sizes: [CGSize] { [area.size, CGSize(width: textWidth, height: Double(block.size.height))] }

    private func byte(_ offset: Int) -> Int { secure ? edit.characters(before: offset) * 3 : edit.bytes(before: offset) }

    private func lead(_ line: Int) -> Double { left + block.lead(line, width: Double(area.width), align: align) }

    private func line(_ offset: Int, _ byte: Int) -> Int {
        if let spot, spot.offset == offset, spot.line < block.lines, block.start(spot.line) <= byte, byte <= block.end(spot.line) { return spot.line }
        return (0..<block.lines).last { block.start($0) <= byte } ?? 0
    }

    func caret(_ offset: Int) -> CGRect {
        if !cells.isEmpty { return cells[max(0, min(cells.count - 1, offset))] }
        let byte = edit.text.isEmpty ? 0 : byte(offset)
        let line = line(offset, byte)
        let baseline = block.baselines.indices.contains(line) ? block.baselines[line] : 0
        let x = edit.text.isEmpty && (mirrored || align == .end) ? Double(area.maxX) - 1 : lead(line) + block.x(line, byte)
        return CGRect(x: !wraps ? x : min(x, max(left, Double(area.maxX) - 1)), y: top + baseline - block.ascent, width: 1, height: block.ascent + block.descent)
    }

    func rects(_ range: Range<Int>) -> [CGRect] {
        guard cells.isEmpty, !range.isEmpty, !edit.text.isEmpty else { return [] }
        return block.rects(byte(range.lowerBound), byte(range.upperBound)) { CGPoint(x: lead($0), y: top) }
    }

    func spot(_ p: CGPoint) -> FieldSpot {
        guard cells.isEmpty else { return FieldSpot(offset: min(edit.length, cells.lastIndex { $0.minX <= p.x } ?? 0), line: 0) }
        return spot(max(0, min(block.lines - 1, Int((Double(p.y) - top) / max(1, block.height)))), x: Double(p.x))
    }

    private func spot(_ line: Int, x: Double) -> FieldSpot {
        guard !edit.text.isEmpty else { return FieldSpot(offset: 0, line: 0) }
        let byte = block.byte(line, x - lead(line))
        return FieldSpot(offset: secure ? edit.offset(character: byte / 3) : edit.character(at: edit.offset(byte: byte)), line: line)
    }

    func character(under p: CGPoint) -> Int {
        let found = spot(p), offset = found.offset, line = found.line
        guard offset > 0 else { return 0 }
        let before = edit.before(offset), start = byte(before), end = byte(offset)
        guard start >= block.start(line) else { return offset }
        if line + 1 < block.lines, end >= block.start(line + 1) { return before }
        let from = block.x(line, start), to = block.x(line, end), x = Double(p.x) - lead(line)
        return x >= min(from, to) && x < max(from, to) ? before : offset
    }

    func isRightToLeft(at offset: Int) -> Bool { !edit.text.isEmpty && !secure && block.isRightToLeft(line(offset, byte(offset))) }

    func edge(_ offset: Int, end: Bool) -> FieldSpot {
        guard block.lines > 1 else { return FieldSpot(offset: end ? edit.length : 0, line: 0) }
        let line = line(offset, byte(offset))
        let boundary = end ? block.end(line) : block.start(line)
        let position = secure ? edit.offset(character: boundary / 3) : edit.offset(byte: boundary)
        return FieldSpot(offset: position, line: line)
    }

    func step(_ offset: Int, lines: Int) -> FieldSpot {
        let last = max(0, block.lines - 1), line = edit.text.isEmpty ? 0 : line(offset, byte(offset))
        let target = max(0, min(last, line + lines))
        guard target != line else { return FieldSpot(offset: lines < 0 ? 0 : edit.length, line: line) }
        let column = spot.flatMap { $0.offset == offset ? $0.column : nil } ?? Double(caret(offset).minX)
        var found = spot(target, x: column)
        found.column = column
        return found
    }

    var page: Int { max(1, Int((Double(area.height) - Field.margin * 2) / max(1, block.height)) - 1) }
}
