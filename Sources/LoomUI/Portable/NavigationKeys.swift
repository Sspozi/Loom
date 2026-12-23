import LoomCore

public enum HandlerPriority: Int, Comparable {
    case gesture = -1, low = 0, medium = 1, high = 2, modal = 3, supreme = 4

    public static func < (lhs: HandlerPriority, rhs: HandlerPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum KeyHandlerResult {
    case invoked
    case rejected
    case invokeNext
}

enum NavigationKey: UInt16 {
    case commandBack = 33, submit = 36, escape = 53, back = 123, next = 124

    static func plain(inMainStack main: Bool) -> [NavigationKey] {
        main ? [.escape, .submit, .back, .next] : [.escape]
    }

    func priority(inMainStack main: Bool, own: HandlerPriority) -> HandlerPriority {
        main && self == .escape ? .medium : own
    }
}

struct NavigationKeyRoute: Equatable {
    private let consumes: Bool
    private let forwards: Bool
    private let pops: Bool

    init(locked: Bool, covered: Bool, depth: Int) {
        let plan = ContainerLayout.evaluate("navigationKey", [.bool(locked), .bool(covered), .int(depth)])
        consumes = plan["consume"] == .bool(true)
        forwards = plan["forward"] == .bool(true)
        pops = plan["pop"] == .bool(true)
    }

    private var early: KeyHandlerResult? {
        consumes ? .invoked : forwards ? .invokeNext : nil
    }

    func back(_ action: () -> KeyHandlerResult, goBack: () -> Void) -> KeyHandlerResult {
        if let early { return early }
        let result = action()
        guard result == .rejected else { return result }
        goBack()
        return pops ? .invoked : .rejected
    }

    func next(_ action: () -> KeyHandlerResult) -> KeyHandlerResult {
        early ?? action()
    }

    static func embedded(_ result: KeyHandlerResult, depth: Int, goBack: () -> Void) -> KeyHandlerResult {
        guard result == .rejected, depth > 1 else { return result }
        goBack()
        return .invoked
    }
}
