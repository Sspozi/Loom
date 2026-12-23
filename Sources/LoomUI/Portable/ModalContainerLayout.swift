import Foundation
import LoomCore
import LoomGeometry
import LoomLayoutPlans

struct ModalContainerLayout: Equatable {
    let container: CGRect
    let clip: CGRect
    let footer: CGRect

    var content: CGRect { CGRect(origin: .zero, size: clip.size) }

    init(container: CGRect, bordered: Bool, footerHeight: CGFloat) {
        self.container = container
        clip = ModalContainerLayout.clip(in: container.size, bordered: bordered)
        footer = ModalContainerLayout.footer(footerHeight, in: clip.size)
    }

    static func contentSize(_ requested: CGSize) -> CGSize {
        CGSize(width: max(requested.width, 2), height: max(requested.height, 2))
    }

    static func containerSize(_ content: CGSize, bordered: Bool) -> CGSize {
        bordered ? CGSize(width: content.width + 2, height: content.height + 2) : content
    }

    static func clip(in container: CGSize, bordered: Bool) -> CGRect {
        let bounds = CGRect(origin: .zero, size: container)
        return bordered ? bounds.insetBy(dx: 1, dy: 1) : bounds
    }

    static func footer(_ requested: CGFloat, in clip: CGSize) -> CGRect {
        let height = min(requested, clip.height)
        return CGRect(x: 0, y: clip.height - height, width: clip.width, height: height)
    }

    static func centered(_ size: CGSize, in bounds: CGSize) -> CGRect {
        size.centered(in: bounds)
    }

    static func sheet(_ size: CGSize, in bounds: CGSize, edge: String) -> CGRect {
        ModalFloatingPlan.evaluate("sheet", [.double(bounds.width), .double(bounds.height), .double(size.width), .double(size.height), .string(edge)]).frame("body")
    }
}

enum ModalFloatingPlan {
    private static let plan = LoomLayoutPlan(document: LoomPlans.floating, reusesResults: true)

    static func evaluate(_ name: String, _ arguments: [Value]) -> LoomRecord {
        plan.evaluate(name, arguments)
    }
}
