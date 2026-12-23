import Foundation
import LoomCore

enum NavigationBarPlan {
    static func content(back: Bool, kind: String, label: String, hostsCenter: Bool, title: String?, status: String?, actions: [Value]?) -> Value {
        .record(ContainerLayout.evaluate("navigationBar", [.bool(back), .string(kind), .string(label), .bool(hostsCenter),
            .string(title ?? ""), .string(status ?? ""), actions.map(Value.list) ?? .null]))
    }

    static func revisions(center: Value?, trailing: Value?, hasCenter: Bool, hasTrailing: Bool) -> (center: Int, trailing: Int) {
        let next = max(center?.asInt ?? 0, trailing?.asInt ?? 0) + 1
        return (hasCenter ? next : 0, hasTrailing ? next : 0)
    }

    static func actionsLeadingEdge(_ bar: Value?, frame: (String) -> CGRect?) -> CGFloat? {
        guard case let .record(content)? = bar, let actions = content["actions"]?.asList else { return nil }
        return actions.compactMap { action -> CGFloat? in
            guard case let .record(fields) = action, fields["hidden"]?.isTruthy != true, let id = fields["id"]?.asString,
                  let rect = frame("navigation.action." + id), rect.width > 0 else { return nil }
            return rect.minX
        }.min()
    }

    static func backTitle(_ title: String, identity: String) -> String? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == identity || name.contains(".") ? nil : name
    }
}
