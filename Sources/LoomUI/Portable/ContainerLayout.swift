import Foundation
import LoomCore
import LoomLayoutPlans

public enum ContainerLayout {
    enum Curve: String {
        case easeOut, easeInOut, linear, spring
    }

    static let document: Document = LoomPlans.chrome
    private static let planner = LoomLayoutPlan(document: document)
    private static let lock = NSLock()
    private static var style = LoomLayoutPlan(document: document).evaluate("metrics", [])
    public static var onInstallTokens: (([String: Int]) -> Void)?

    static func adopt(_ tokens: [String: Int]) {
        let plan = LoomLayoutPlan(document: document, tokens: .record(tokens.mapValues(Value.int)))
        let next = plan.evaluate("metrics", [])
        lock.lock(); style = next; lock.unlock()
        onInstallTokens?(tokens)
    }

    public static func metric(_ name: String) -> CGFloat {
        lock.lock(); defer { lock.unlock() }
        return style.dimension(name)
    }

    static func motionCurve(_ field: String) -> Curve {
        lock.lock()
        let name = style.layoutName(field)
        lock.unlock()
        guard let curve = Curve(rawValue: name) else { preconditionFailure("Unknown container motion curve \(field)") }
        return curve
    }

    static func back(_ style: ViewControllerStyle, animated: Bool, empty: Bool = false, always: Bool = false, forced: Bool = false) -> ViewControllerStyle {
        let plan = evaluate("navigationBack", [.bool(animated), .bool(empty), .bool(always), .bool(forced)])
        return plan["animated"] == .bool(true) ? style : .none
    }

    public static func controller(_ frame: CGRect, bar: CGFloat, leading: CGFloat = 0) -> CGRect {
        evaluate("controller", [.double(frame.minX), .double(frame.minY), .double(frame.width), .double(frame.height),
                                .double(bar), .double(leading)]).frame("rect")
    }

    public static func evaluate(_ name: String, _ arguments: [Value]) -> LoomRecord {
        planner.evaluate(name, arguments)
    }
}
