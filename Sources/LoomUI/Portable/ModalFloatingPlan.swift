import Foundation
import LoomCore
import LoomGeometry
import LoomLayoutPlans

extension ModalContainerLayout {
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
