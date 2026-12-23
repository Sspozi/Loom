import Foundation
import LoomCore

enum LoomAttributedTextDocument {
    enum Slot {
        static let content = "content"
        static let smooth = "smooth"
        static let role = "role"
    }

    static let linkEvent = "attributedTextLink"
    static let inkInset = CGSize(width: 2, height: 3)

    static let document = Document(
        state: [StateSlot(name: Slot.content, initial: .list([])), StateSlot(name: Slot.smooth, initial: .bool(false)), StateSlot(name: Slot.role, initial: .string("none"))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)]), Expr(code: [.local(0)]), Expr(code: [.slot(2)])],
        actions: [Action(ops: [.emit(name: linkEvent, args: [2])])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)),
            Prop(.smoothFonts, .expr(1)),
            Prop(.paddingH, .constant(.double(Double(inkInset.width)))),
            Prop(.paddingV, .constant(.double(Double(inkInset.height)))),
            Prop(.accessibilityRole, .expr(3))
        ])],
        handlers: [Handler(name: "link", parameters: 1, action: 0)]
    )

    static func frame(in bounds: CGRect) -> CGRect {
        bounds.insetBy(dx: -inkInset.width, dy: -inkInset.height)
    }

    static func link(event: String, arguments: [Value], count: Int) -> Int? {
        guard event == linkEvent, case let .string(target)? = arguments.first, let index = Int(target), (0 ..< count).contains(index) else { return nil }
        return index
    }

    static func hasLinks(isHandled: Bool, count: Int) -> Bool { isHandled && count > 0 }

    static func role(hasLinks: Bool) -> Value { .string(hasLinks ? "" : "none") }

    static func smoothing(scale: CGFloat) -> Value { .bool(scale == 1) }
}
