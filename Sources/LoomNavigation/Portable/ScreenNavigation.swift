struct ScreenNavigation<Screen: AnyObject> {
    struct Turn {
        fileprivate let number: Int
        let screen: Screen
        let previous: Screen
    }

    var stack: ScreenStack<Screen>
    private(set) var displayed: Screen
    var isLocked = false
    private var number = 0

    init(root: Screen) {
        stack = ScreenStack(root: root)
        displayed = root
    }

    var previous: Screen? { stack.screens.dropLast().last }

    mutating func begin(_ screen: Screen) -> Turn {
        number &+= 1
        isLocked = true
        return Turn(number: number, screen: screen, previous: displayed)
    }

    mutating func show(_ turn: Turn) { displayed = turn.screen }

    func hasLeft(_ turn: Turn) -> Bool { displayed !== turn.previous }

    func isCurrent(_ turn: Turn) -> Bool { number == turn.number && displayed === turn.screen }

    mutating func unlock(after turn: Turn) {
        if number == turn.number { isLocked = false }
    }
}

struct ScreenFocus<View: AnyObject> {
    private final class Memory {
        weak var view: View?

        init(_ view: View) {
            self.view = view
        }
    }

    private var memories: [ObjectIdentifier: Memory] = [:]

    var count: Int { memories.count }

    mutating func remember(_ view: View?, for screen: AnyObject, page: View, isInside: (View) -> Bool) {
        guard let view, view !== page, isInside(view) else { return }
        memories[ObjectIdentifier(screen)] = Memory(view)
    }

    mutating func forget(_ screen: AnyObject) { memories.removeValue(forKey: ObjectIdentifier(screen)) }

    mutating func take(for screen: AnyObject, where canFocus: (View) -> Bool) -> View? {
        guard let view = memories.removeValue(forKey: ObjectIdentifier(screen))?.view, canFocus(view) else { return nil }
        return view
    }
}
