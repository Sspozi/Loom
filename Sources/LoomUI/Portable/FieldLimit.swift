import Foundation
import LoomCore

enum LoomFieldLimit: Equatable {
    case keep
    case wait
    case cut(String, caret: Int)

    static func isExceeded(by text: String, in field: Element) -> Bool {
        let limit = field.style.limit
        return limit > 0 && text.count > limit
    }

    init(_ text: String, in field: Element, composing: @autoclosure () -> Bool, caret: @autoclosure () -> Int) {
        guard !composing() else {
            self = .wait
            return
        }
        let own = field.style.secretField.isEmpty ? field.style.text.count : 0
        let excess = text.count - max(field.style.limit, own)
        guard excess > 0 else {
            self = .keep
            return
        }
        let caret = caret()
        let head = String((text as NSString).substring(to: caret).dropLast(excess))
        self = .cut(head + (text as NSString).substring(from: caret), caret: head.utf16.count)
    }
}
