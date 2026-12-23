public struct LoomTextEdit: Equatable, Sendable {
    private struct Snapshot: Equatable {
        let text: String
        let anchor: Int
        let caret: Int
    }

    public enum EditKind: Sendable { case typing, deleting, other }

    private struct Run: Equatable {
        let kind: EditKind
        let end: Int

        func continues(_ kind: EditKind, _ range: Range<Int>) -> Bool {
            self.kind == kind && (kind == .typing ? range == end..<end : range.lowerBound == end || range.upperBound == end)
        }
    }

    public static let undoLimit = 200

    public private(set) var text: String
    public private(set) var anchor: Int
    public private(set) var caret: Int
    public private(set) var marked: Range<Int>?
    public var limit: Int
    public var multiline: Bool
    public var allow = ""
    private var origin: Snapshot?
    private var compositionSource: Range<Int>?
    private var groupStart: Snapshot?
    private var run: Run?
    private var undo: [Snapshot] = []
    private var future: [Snapshot] = []

    public init(_ text: String = "", limit: Int = 0, multiline: Bool = false) {
        self.text = text
        self.limit = limit
        self.multiline = multiline
        caret = text.utf16.count
        anchor = caret
    }

    public var length: Int { text.utf16.count }
    public var selection: Range<Int> { min(anchor, caret)..<max(anchor, caret) }
    public var selected: String { self[selection] }
    public var undoDepth: Int { min(Self.undoLimit, undo.count + (pendingUndo == nil ? 0 : 1)) }

    public subscript(range: Range<Int>) -> String {
        let range = snapped(range)
        return String(text[index(range.lowerBound)..<index(range.upperBound)])
    }

    private func index(_ offset: Int) -> String.Index {
        let at = text.utf16.index(text.startIndex, offsetBy: max(0, min(length, offset)))
        return at.samePosition(in: text.unicodeScalars) ?? text.unicodeScalars.index(before: text.unicodeScalars.index(after: at))
    }

    public func snapped(_ offset: Int) -> Int { index(offset).utf16Offset(in: text) }

    public func snapped(_ range: Range<Int>) -> Range<Int> {
        let start = snapped(range.lowerBound)
        return start..<max(start, snapped(range.upperBound))
    }

    public func bytes(before offset: Int) -> Int { text[..<index(offset)].utf8.count }

    public func offset(byte: Int) -> Int {
        var units = 0, seen = 0
        for scalar in text.unicodeScalars {
            seen += UTF8.width(scalar)
            if seen > byte { break }
            units += UTF16.width(scalar)
        }
        return units
    }

    public func characters(before offset: Int) -> Int {
        let offset = snapped(offset)
        var units = 0, count = 0
        for character in text {
            units += character.utf16.count
            if units > offset { break }
            count += 1
        }
        return count
    }

    public func offset(character: Int) -> Int { text.prefix(max(0, character)).utf16.count }
    public func character(at offset: Int) -> Int { self.offset(character: characters(before: offset)) }

    public func before(_ offset: Int) -> Int {
        let offset = snapped(offset), start = character(at: offset)
        return start < offset ? start : self.offset(character: characters(before: offset) - 1)
    }

    public func after(_ offset: Int) -> Int { self.offset(character: characters(before: offset) + 1) }

    public func pasted(_ text: String) -> String { multiline ? text : LoomSingleLine.joined(text) ?? text }

    public static func isWord<Text: BidirectionalCollection<Character>>(_ characters: Text, _ at: Text.Index) -> Bool {
        let c = characters[at]
        if c.isLetter || c.isNumber || c == "_" { return true }
        let next = characters.index(after: at)
        guard "'\u{2019}.,;".contains(c), at > characters.startIndex, next < characters.endIndex else { return false }
        let before = characters[characters.index(before: at)], after = characters[next]
        return before.isNumber && after.isNumber || c != "," && c != ";" && before.isLetter && after.isLetter
    }

    public func word(from offset: Int, forward: Bool) -> Int {
        let characters = Array(text)
        var at = forward ? self.characters(before: offset) : text[..<index(offset)].count
        func skip(_ letters: Bool) {
            while forward ? at < characters.count : at > 0 {
                guard Self.isWord(characters, forward ? at : at - 1) == letters else { return }
                at += forward ? 1 : -1
            }
        }
        skip(false)
        skip(true)
        return self.offset(character: at)
    }

    public func word(at offset: Int) -> Range<Int> {
        let characters = Array(text), empty = snapped(offset)..<snapped(offset)
        func kind(_ at: Int) -> Int {
            let c = characters[at]
            return c.isNewline ? 0 : Self.isWord(characters, at) ? 1 : c.isWhitespace ? 2 : 3
        }
        var start = self.characters(before: offset)
        if start == characters.count || kind(start) == 0 { start -= 1 }
        guard start >= 0, kind(start) != 0 else { return empty }
        let found = kind(start)
        var end = start + 1
        while start > 0, kind(start - 1) == found { start -= 1 }
        while end < characters.count, kind(end) == found { end += 1 }
        return self.offset(character: start)..<self.offset(character: end)
    }

    public mutating func place(_ offset: Int, extending: Bool = false) {
        run = nil
        caret = snapped(offset)
        if !extending { anchor = caret }
    }

    public mutating func select(_ range: Range<Int>, reversed: Bool = false) {
        run = nil
        let range = snapped(range)
        anchor = reversed ? range.upperBound : range.lowerBound
        caret = reversed ? range.lowerBound : range.upperBound
    }

    public mutating func reset(_ value: String) {
        guard !value.utf16.elementsEqual(text.utf16) else { return }
        text = value
        marked = nil
        origin = nil
        compositionSource = nil
        run = nil
        undo = []
        future = []
        caret = snapped(caret)
        anchor = snapped(anchor)
        if groupStart != nil { groupStart = snapshot }
    }

    func clean(_ insert: String) -> String {
        var made = String.UnicodeScalarView()
        var returned = false
        for scalar in insert.unicodeScalars {
            let separator = scalar == "\r" || scalar.value == 0x85 || scalar.value == 0x2028 || scalar.value == 0x2029
            let line = separator || (scalar == "\n" && !returned)
            returned = scalar == "\r"
            if line {
                if multiline { made.append("\n") }
            } else if scalar == "\t" || (scalar.value >= 0x20 && scalar.value != 0x7f) {
                made.append(scalar)
            }
        }
        return String(made)
    }

    func normalizedInput(_ raw: String) -> String? {
        let insert = clean(raw)
        return raw.isEmpty || !insert.isEmpty ? insert : nil
    }

    func fitted(_ insert: String, _ range: Range<Int>) -> String {
        guard limit > 0 else { return insert }
        let head = text[..<index(range.lowerBound)], tail = text[index(range.upperBound)...]
        let kept = (String(head) + tail).count
        let available = max(0, limit - kept)
        let joinAllowance = (head.isEmpty ? 0 : 2) + (tail.isEmpty ? 0 : 2)
        var made = available >= insert.utf8.count ? insert : String(insert.prefix(available + joinAllowance))
        while !made.isEmpty, (head + made + tail).count > limit { made.removeLast() }
        return made
    }

    private mutating func splice(_ range: Range<Int>, _ insert: String) {
        text = String(text[..<index(range.lowerBound)]) + insert + text[index(range.upperBound)...]
    }

    private var snapshot: Snapshot { Snapshot(text: text, anchor: anchor, caret: caret) }

    var committedText: String { origin?.text ?? text }

    private var pendingUndo: Snapshot? {
        guard let groupStart, !groupStart.text.utf16.elementsEqual(committedText.utf16) else { return nil }
        return groupStart
    }

    mutating func beginUndoGroup() {
        groupStart = origin ?? snapshot
    }

    mutating func endUndoGroup() {
        if let pendingUndo { recordCommit(pendingUndo) }
        groupStart = nil
    }

    private mutating func record(_ old: Snapshot, as kind: EditKind = .other, over range: Range<Int> = 0..<0) {
        guard groupStart == nil, !old.text.utf16.elementsEqual(text.utf16) else { return }
        if run?.continues(kind, range) != true { recordCommit(old) }
        run = kind == .other ? nil : Run(kind: kind, end: caret)
    }

    private mutating func recordCommit(_ old: Snapshot) {
        run = nil
        future.removeAll(keepingCapacity: true)
        appendUndo(old)
    }

    private mutating func appendUndo(_ old: Snapshot) {
        undo.append(old)
        if undo.count > Self.undoLimit { undo.removeFirst() }
    }

    private mutating func finish() {
        marked = nil
        if let old = origin { record(old) }
        origin = nil
        compositionSource = nil
    }

    @discardableResult
    public mutating func replace(_ range: Range<Int>? = nil, with raw: String, as kind: EditKind = .other) -> Bool {
        guard let insert = normalizedInput(raw) else { return false }
        var target = range.map(snapped) ?? marked ?? selection
        var old = snapshot
        guard LoomTextFilter.allows(allow, insert) else {
            if let origin, range == nil || target == marked { restore(origin) }
            return false
        }
        if let range, let kept = marked, !range.isEmpty || !insert.isEmpty, target.upperBound <= kept.lowerBound || target.lowerBound >= kept.upperBound {
            let made = fitted(insert, target)
            if !target.isEmpty || !made.isEmpty { compositionSource = nil }
            splice(target, made)
            let shift = made.utf16.count - target.count
            func moved(_ offset: Int) -> Int { offset >= target.upperBound ? offset + shift : min(offset, target.lowerBound) }
            if target.upperBound <= kept.lowerBound { marked = kept.lowerBound + shift..<kept.upperBound + shift }
            anchor = snapped(moved(anchor))
            caret = snapped(moved(caret))
            return true
        }
        if let kept = marked, target != kept {
            target = snapped(unmark(moving: target))
            old = snapshot
        }
        let made = fitted(insert, target)
        guard marked != nil || !made.isEmpty || insert.isEmpty else { return true }
        let far = made.isEmpty && range != nil && !target.contains(caret)
        let shift = caret >= target.upperBound ? target.count : 0
        splice(target, made)
        caret = snapped(far ? caret - shift : target.lowerBound + made.utf16.count)
        anchor = caret
        if marked != nil { finish() } else { record(old, as: kind, over: target) }
        return true
    }

    public mutating func mark(_ range: Range<Int>? = nil, with raw: String, selected: Range<Int>? = nil) {
        guard let insert = normalizedInput(raw) else { return }
        guard marked != nil || !insert.isEmpty else { return }
        let target = range.map(snapped) ?? marked ?? selection
        if origin == nil {
            origin = snapshot
            compositionSource = target
        } else if target != marked {
            compositionSource = nil
        }
        splice(target, insert)
        let start = target.lowerBound, end = start + insert.utf16.count
        marked = start..<end
        if let selected {
            let from = snapped(min(end, start + max(0, selected.lowerBound)))
            anchor = max(start, from)
            caret = max(anchor, snapped(min(end, start + max(0, selected.upperBound))))
        } else {
            anchor = end
            caret = end
        }
        if insert.isEmpty { finish() }
    }

    public mutating func compose(_ range: Range<Int>) {
        var range = snapped(range)
        guard !range.isEmpty else { return unmark() }
        let keepsDraft = marked?.clamped(to: range) == marked
        if !keepsDraft, let draft = marked, let old = rejectedDraftOrigin {
            let restored = compositionSource.flatMap { restoredRegion(range, outside: draft, replacing: $0, in: old.text) }
            restore(old)
            guard let restored else { return }
            range = restored
        }
        let excess = keepsDraft ? nil : markedExcess
        if origin == nil {
            origin = snapshot
            compositionSource = range
        } else if keepsDraft, let draft = marked, let source = compositionSource {
            let before = draft.lowerBound - range.lowerBound
            let after = range.upperBound - draft.upperBound
            compositionSource = (source.lowerBound - before)..<(source.upperBound + after)
        } else {
            compositionSource = nil
        }
        marked = range
        if let excess { erase(excess) }
        if marked?.isEmpty == true { finish() }
    }

    private var rejectedDraftOrigin: Snapshot? {
        guard !allow.isEmpty, let draft = marked, let origin, !origin.text.utf16.elementsEqual(text.utf16),
              !LoomTextFilter.allows(allow, self[draft]) else { return nil }
        return origin
    }

    private func restoredRegion(_ range: Range<Int>, outside draft: Range<Int>, replacing source: Range<Int>, in previousText: String) -> Range<Int>? {
        guard source.lowerBound == draft.lowerBound else { return nil }
        let shift: Int
        if range.upperBound <= draft.lowerBound {
            shift = 0
        } else if range.lowerBound >= draft.upperBound {
            shift = source.upperBound - draft.upperBound
        } else {
            return nil
        }
        let previous = previousText.utf16
        let start = range.lowerBound + shift, end = range.upperBound + shift
        let lower = previous.index(previous.startIndex, offsetBy: start)
        let upper = previous.index(lower, offsetBy: end - start)
        guard lower.samePosition(in: previousText) != nil, upper.samePosition(in: previousText) != nil else { return nil }
        return start..<end
    }

    public mutating func unmark() { _ = unmark(moving: selection) }

    mutating func unmark(moving range: Range<Int>) -> Range<Int> {
        guard marked != nil else { return range }
        if let old = rejectedDraftOrigin {
            restore(old)
            return selection
        }
        let excess = markedExcess
        if let excess { erase(excess) }
        finish()
        return excess.map { Self.moved(range, erasing: $0) } ?? range
    }

    private var markedExcess: Range<Int>? {
        guard let marked else { return nil }
        let end = marked.lowerBound + fitted(self[marked], marked).utf16.count
        return end < marked.upperBound ? end..<marked.upperBound : nil
    }

    public mutating func cancel() {
        guard marked != nil else { return }
        mark(with: "")
    }

    public mutating func delete(_ ranges: [Range<Int>]) {
        let old = snapshot
        var merged: [Range<Int>] = []
        for range in ranges.map(snapped).sorted(by: { $0.lowerBound < $1.lowerBound }) where !range.isEmpty {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        if let marked, merged.contains(where: { $0.lowerBound < marked.lowerBound || $0.upperBound > marked.upperBound }) {
            compositionSource = nil
        }
        for range in merged.reversed() { erase(range) }
        if origin == nil { record(old) } else if marked?.isEmpty != false { finish() }
    }

    private mutating func erase(_ range: Range<Int>) {
        splice(range, "")
        anchor = snapped(Self.moved(anchor, erasing: range))
        caret = snapped(Self.moved(caret, erasing: range))
        marked = marked.map { Self.moved($0, erasing: range) }
    }

    private static func moved(_ offset: Int, erasing range: Range<Int>) -> Int {
        offset >= range.upperBound ? offset - range.count : min(offset, range.lowerBound)
    }

    private static func moved(_ span: Range<Int>, erasing range: Range<Int>) -> Range<Int> {
        moved(span.lowerBound, erasing: range)..<moved(span.upperBound, erasing: range)
    }

    public var revertible: Bool { origin != nil || !undo.isEmpty || pendingUndo != nil }

    public var canRedo: Bool { origin == nil && !future.isEmpty && pendingUndo == nil }

    public mutating func revert() {
        if let origin {
            restore(origin)
            return
        }
        let old: Snapshot
        if let pendingUndo {
            old = pendingUndo
            future.removeAll(keepingCapacity: true)
            if undo.count == Self.undoLimit { undo.removeFirst() }
        } else if let last = undo.popLast() {
            old = last
        } else {
            return
        }
        future.append(snapshot)
        restore(old)
        if groupStart != nil { groupStart = old }
    }

    public mutating func redo() {
        guard canRedo, let next = future.popLast() else { return }
        appendUndo(snapshot)
        restore(next)
        if groupStart != nil { groupStart = next }
    }

    private mutating func restore(_ old: Snapshot) {
        run = nil
        text = old.text
        anchor = old.anchor
        caret = old.caret
        marked = nil
        origin = nil
        compositionSource = nil
    }
}
