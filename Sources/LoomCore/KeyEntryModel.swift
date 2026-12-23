import Foundation

public struct LoomKeyEntry: Equatable {
    public enum Action: Equatable {
        case submit
        case moveFocus(forward: Bool)
        case selectAll
        case pass
        case command(String, shift: Bool)
        case ignore
    }

    public let text: String
    public let selection: Range<Int>

    public init(text: String = "", selection: Range<Int> = 0..<0) {
        let count = text.count
        self.text = text
        self.selection = min(max(0, selection.lowerBound), count)..<min(max(0, selection.upperBound), count)
    }

    public init(text: String, markers: Value) {
        self.init(text: text, selection: Self.selection(markers))
    }

    public static func selection(_ markers: Value) -> Range<Int> {
        guard let ends = markers.asList, let first = ends.first?.asInt else { return 0..<0 }
        let last = ends.count > 1 ? ends[1].asInt ?? first : first
        return min(first, last)..<max(first, last)
    }

    public var selected: String { String(text.dropFirst(selection.lowerBound).prefix(selection.count)) }

    public func utf16Range(_ range: Range<Int>) -> NSRange {
        let before = text.prefix(range.lowerBound)
        return NSRange(location: before.utf16.count, length: text.dropFirst(range.lowerBound).prefix(range.count).utf16.count)
    }

    public func characterRange(_ range: NSRange) -> Range<Int> {
        let utf16 = text.utf16
        let lower = min(max(0, range.location), utf16.count)
        let sum = range.location.addingReportingOverflow(range.length)
        let last = sum.overflow ? (range.length > 0 ? Int.max : Int.min) : sum.partialValue
        let upper = min(max(lower, last), utf16.count)
        let start = utf16.index(utf16.startIndex, offsetBy: lower), end = utf16.index(utf16.startIndex, offsetBy: upper)
        let from = text.distance(from: text.startIndex, to: start.samePosition(in: text) ?? text.startIndex)
        let to = text.distance(from: text.startIndex, to: end.samePosition(in: text) ?? text.endIndex)
        return from..<max(from, to)
    }

    public static func action(for binding: String) -> Action {
        switch binding {
        case "insertNewline:", "insertLineBreak:", "insertNewlineIgnoringFieldEditor:": return .submit
        case "insertTab:", "insertTabIgnoringFieldEditor:": return .moveFocus(forward: true)
        case "insertBacktab:": return .moveFocus(forward: false)
        case "selectAll:": return .selectAll
        case "cancelOperation:": return .pass
        default: return commands[binding].map { .command($0.name, shift: $0.shift) } ?? .ignore
        }
    }

    public static func command(_ name: String, shift: Bool = false) -> Value { ["kind": "command", "name": .string(name), "shift": .bool(shift)] }

    public static func text(_ kind: String, _ text: String) -> Value { ["kind": .string(kind), "text": .string(text)] }

    public static func focus(_ focused: Bool) -> Value { ["kind": "focus", "focused": .bool(focused)] }

    public static func select(_ range: Range<Int>) -> Value { ["kind": "select", "start": .int(range.lowerBound), "end": .int(range.upperBound)] }

    public static func pointer(_ kind: String, at point: CGPoint, clicks: Int, shift: Bool, wasFocused: Bool) -> Value {
        ["kind": .string(kind), "x": .double(Double(point.x)), "y": .double(Double(point.y)), "clicks": .int(clicks), "shift": .bool(shift), "wasFocused": .bool(wasFocused)]
    }

    private static let commands: [String: (name: String, shift: Bool)] = [
        "deleteBackward:": ("deleteBackward", false),
        "deleteBackwardByDecomposingPreviousCharacter:": ("deleteBackward", false),
        "deleteForward:": ("deleteForward", false),
        "deleteWordBackward:": ("deleteToStart", false),
        "deleteToBeginningOfLine:": ("deleteToStart", false),
        "deleteToBeginningOfParagraph:": ("deleteToStart", false),
        "deleteWordForward:": ("deleteToEnd", false),
        "deleteToEndOfLine:": ("deleteToEnd", false),
        "deleteToEndOfParagraph:": ("deleteToEnd", false),
        "moveLeft:": ("left", false),
        "moveBackward:": ("left", false),
        "moveRight:": ("right", false),
        "moveForward:": ("right", false),
        "moveLeftAndModifySelection:": ("left", true),
        "moveBackwardAndModifySelection:": ("left", true),
        "moveRightAndModifySelection:": ("right", true),
        "moveForwardAndModifySelection:": ("right", true),
        "moveUp:": ("home", false),
        "moveWordLeft:": ("home", false),
        "moveWordBackward:": ("home", false),
        "moveToBeginningOfLine:": ("home", false),
        "moveToLeftEndOfLine:": ("home", false),
        "moveToBeginningOfParagraph:": ("home", false),
        "moveToBeginningOfDocument:": ("home", false),
        "scrollToBeginningOfDocument:": ("home", false),
        "moveUpAndModifySelection:": ("home", true),
        "moveWordLeftAndModifySelection:": ("home", true),
        "moveWordBackwardAndModifySelection:": ("home", true),
        "moveToBeginningOfLineAndModifySelection:": ("home", true),
        "moveToLeftEndOfLineAndModifySelection:": ("home", true),
        "moveParagraphBackwardAndModifySelection:": ("home", true),
        "moveToBeginningOfDocumentAndModifySelection:": ("home", true),
        "moveDown:": ("end", false),
        "moveWordRight:": ("end", false),
        "moveWordForward:": ("end", false),
        "moveToEndOfLine:": ("end", false),
        "moveToRightEndOfLine:": ("end", false),
        "moveToEndOfParagraph:": ("end", false),
        "moveToEndOfDocument:": ("end", false),
        "scrollToEndOfDocument:": ("end", false),
        "moveDownAndModifySelection:": ("end", true),
        "moveWordRightAndModifySelection:": ("end", true),
        "moveWordForwardAndModifySelection:": ("end", true),
        "moveToEndOfLineAndModifySelection:": ("end", true),
        "moveToRightEndOfLineAndModifySelection:": ("end", true),
        "moveParagraphForwardAndModifySelection:": ("end", true),
        "moveToEndOfDocumentAndModifySelection:": ("end", true),
    ]
}
