import LoomCore

struct LoomPendingChildren<Control: AnyObject> {
    private struct Item {
        weak var element: Element?
        let control: Control
    }

    private var items: [ObjectIdentifier: Item] = [:]

    var count: Int { items.count }
    var isEmpty: Bool { items.isEmpty }

    func control(for element: Element) -> Control? {
        guard let item = items[ObjectIdentifier(element)], item.element === element else { return nil }
        return item.control
    }

    mutating func hold(_ control: Control, for element: Element) {
        items = items.filter { $0.value.element != nil }
        items[ObjectIdentifier(element)] = Item(element: element, control: control)
    }

    @discardableResult
    mutating func take(for element: Element) -> Control? {
        let held = control(for: element)
        items[ObjectIdentifier(element)] = nil
        return held
    }
}
