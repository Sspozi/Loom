import Foundation
import LoomCore

public enum ViewControllerStyle {
    case push, pop, none
}

struct NavigationPush: Equatable {
    let replacesStack: Bool
    let style: ViewControllerStyle

    init(requested: ViewControllerStyle?, animated: Bool, depth: Int, clearsStack: Bool, showsDefault: Bool, immediate: Bool,
         always: Bool, opensPrimary: Bool, isMain: Bool) {
        let plan = ContainerLayout.evaluate("navigationPush", [.bool(animated), .int(depth), .bool(clearsStack), .bool(showsDefault),
            .bool(immediate), .bool(always), .bool(opensPrimary), .bool(isMain)])
        replacesStack = plan["replace"] == .bool(true)
        style = requested ?? (plan["animated"] == .bool(true) ? .push : .none)
    }
}

struct NavigationTransition: Equatable {
    let style: ViewControllerStyle
    let abortsSwipe: Bool
    let removesPrevious: Bool

    var animated: Bool { style != .none }

    init(_ requested: ViewControllerStyle, attached: Bool, swiping: Bool, leavesStack: Bool, keepLeft: CGFloat) {
        let plan = ContainerLayout.evaluate("navigationTransition", [.bool(attached), .bool(requested != .none), .bool(requested == .push),
            .bool(swiping), .bool(leavesStack), .double(keepLeft)])
        style = plan["animate"] == .bool(true) ? requested : .none
        abortsSwipe = plan["abort"] == .bool(true)
        removesPrevious = plan["remove"] == .bool(true)
    }
}

enum NavigationDeparture: Equatable {
    case release, detach, stay

    init(isInStack: Bool, animated: Bool, keepLeft: CGFloat, previousKeepLeft: @autoclosure () -> CGFloat) {
        if !isInStack {
            self = .release
        } else if !animated || keepLeft == 0 || previousKeepLeft() > 0 {
            self = .detach
        } else {
            self = .stay
        }
    }
}

enum NavigationRelease: Equatable {
    case now, afterCommit, afterTransition

    init(isShown: Bool, replacedWith style: ViewControllerStyle?) {
        guard isShown, let style else {
            self = .now
            return
        }
        self = style == .none ? .afterCommit : .afterTransition
    }
}

enum NavigationTarget: Equatable {
    enum Action: String {
        case index, empty, close
    }

    case root, stay
    case screen(Int)

    init(_ action: Action, index: Int? = nil, depth: Int, locked: Bool, showsRoot: Bool) {
        let plan = ContainerLayout.evaluate("navigationTarget", [.int(depth), index.map(Value.int) ?? .null, .bool(locked), .bool(showsRoot), .string(action.rawValue)])
        if plan["root"] == .bool(true) {
            self = .root
        } else if let index = plan["target"]?.asInt {
            self = .screen(index)
        } else {
            self = .stay
        }
    }
}

enum NavigationRemoval: Equatable {
    case ignore, returnToRoot
    case remove(showsPrevious: Bool)

    init(index: Int?, depth: Int, isRoot: Bool, opensNext: Bool) {
        guard !isRoot, let index else {
            self = .ignore
            return
        }
        let leavesTop = opensNext && index == depth - 1
        self = leavesTop && depth < 2 ? .returnToRoot : .remove(showsPrevious: leavesTop)
    }

    static func kept(through match: Int?) -> Int {
        match.map { $0 + 1 } ?? 1
    }
}
