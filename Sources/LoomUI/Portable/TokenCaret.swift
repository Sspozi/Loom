import Foundation

struct LoomTokenCaret: Equatable {
    private var selectsForward = false

    mutating func moved(from previous: NSRange?, to selection: NSRange) {
        selectsForward = previous?.location == selection.location
    }

    func character(in selection: NSRange, focused: Bool, length: Int) -> NSRange {
        let caret = !focused ? 0 : selectsForward ? selection.location + selection.length : selection.location
        return NSRange(location: max(0, caret - 1), length: min(1, length))
    }

    static func lineWidth(text: CGFloat, visible width: CGFloat, padding: CGFloat) -> CGFloat {
        max(width, text.rounded(.up) + 2 * padding)
    }

    static func offset(showing character: CGRect, padding: CGFloat, from offset: CGFloat, visible width: CGFloat, line: CGFloat) -> CGFloat {
        let edge = character.insetBy(dx: -padding, dy: 0)
        return min(max(0, min(edge.minX, max(offset, edge.maxX - width))), line - width)
    }
}

enum LoomTokenInk: Equatable {
    case accent, accentSelected, failed, failedSelected

    init(selected: Bool, failed: Bool) {
        self = failed ? selected ? .failedSelected : .failed : selected ? .accentSelected : .accent
    }

    static func lighter(_ component: CGFloat) -> CGFloat { min(component + 0.1, 1) }
}
