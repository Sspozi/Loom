import Foundation
import LoomCore

struct LoomSnapshotRequest {
    let ids: [String]
    let padding: CGFloat

    init?(_ value: Value) {
        switch value {
        case let .record(r):
            switch r["ids"] {
            case let .list(items)?: ids = items.compactMap(\.asString)
            case let .string(id)?: ids = [id]
            default: return nil
            }
            padding = CGFloat(max(0, r["padding"]?.asDouble ?? 0))
        case let .list(items):
            ids = items.compactMap(\.asString)
            padding = 0
        case let .string(id):
            ids = [id]
            padding = 0
        default:
            return nil
        }
        if ids.isEmpty { return nil }
    }

    static func allows(_ element: Element, for media: Element) -> Bool {
        isCapturable(element, media: media) && isShown(element)
    }

    private static func isCapturable(_ element: Element, media: Element) -> Bool {
        if element === media || element.style.preventsCapture { return false }
        return element.children.allSatisfy { isCapturable($0, media: media) }
    }

    private static func isShown(_ element: Element) -> Bool {
        sequence(first: element, next: \.parent).allSatisfy { !$0.style.hidden && !$0.style.preventsCapture }
    }

    func area(covering frames: [CGRect]) -> CGRect {
        frames.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -padding, dy: -padding)
    }
}
