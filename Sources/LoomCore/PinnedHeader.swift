import Foundation

public final class LoomHeaderPins {
    private var loops: Set<Int32> = []
    private var lists: Set<Int32> = []

    public init(_ document: Document) {
        let nodes = document.nodes
        guard nodes.contains(where: { $0.prop(.sticky) != nil }) else { return }
        func sticks(_ index: Int32) -> Bool {
            let node = nodes[Int(index)]
            return node.prop(.sticky) != nil || node.kind.isTransparent && node.children.contains(where: sticks)
        }
        for index in nodes.indices where nodes[index].kind == .forEach && nodes[index].children.contains(where: sticks) { loops.insert(Int32(index)) }
        func holds(_ index: Int32) -> Bool {
            let node = nodes[Int(index)]
            return loops.contains(index) || node.kind.isTransparent && node.kind != .forEach && node.children.contains(where: holds)
        }
        for index in nodes.indices where [.list, .grid].contains(nodes[index].kind) && nodes[index].children.contains(where: holds) { lists.insert(Int32(index)) }
    }

    public func mayPin(in list: Element) -> Bool { !lists.isEmpty && lists.contains(list.node) }

    public func pinnedHeader(of loop: Element) -> (row: Element, dy: CGFloat)? {
        guard mayStick(loop) else { return nil }
        return loop.pinnedHeader
    }

    func headerIndex(of loop: Element) -> Int? {
        guard mayStick(loop) else { return nil }
        return loop.headerPin?.index
    }

    func mayStick(_ loop: Element) -> Bool { !loops.isEmpty && loops.contains(loop.node) }
}

extension Element {
    public var pinnedHeader: (row: Element, dy: CGFloat)? {
        guard let pin = headerPin, pin.dy > 0, let row = lazyRows?[pin.index] else { return nil }
        return (row, pin.dy)
    }

    var headerPin: (index: Int, dy: CGFloat)? {
        guard let headers = stickyRows, !headers.isEmpty, !isConcealed, let list = layoutParent,
              let window = RowWindow(self, in: .zero), window.scroll != nil, !window.horizontal, window.length.isFinite else { return nil }
        let loopEnd = window.start(of: rowCount), end = stickyFixed ? max(loopEnd, list.frame.height - list.style.padding.vertical) : loopEnd
        guard window.top < end, let (index, y) = stickyHeader(top: window.top + stickyTopInset) else { return nil }
        return (index, max(0, min(y, end - headerHeight(at: index)) - window.start(of: index)))
    }

    func isStickyRow(_ index: Int) -> Bool {
        guard let headers = stickyRows else { return false }
        var low = 0, high = headers.count
        while low < high {
            let middle = (low + high) / 2
            if headers[middle] < index { low = middle + 1 } else { high = middle }
        }
        return low < headers.count && headers[low] == index
    }
}
