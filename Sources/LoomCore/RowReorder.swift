import Foundation

public extension Element {
    var reorderableRow: (loop: Element, row: Element)? {
        var node: Element? = self
        while let row = node {
            if row.kind == .group, let loop = row.parent, loop.kind == .forEach, loop.style.onMove != nil { return (loop, row) }
            node = row.parent
        }
        return nil
    }

    var isMovableRow: Bool {
        !style.moveDisabled && !children.contains {
            switch $0.kind {
            case .conditional, .group, .bind: !$0.isMovableRow
            default: $0.style.moveDisabled
            }
        }
    }

    var rowLineIsHorizontal: Bool { kind == .hstack || kind == .hscroll || kind == .hlist }

    func reorderIndex(of row: Element) -> Int? {
        isLazy ? row.locals.last?.asInt : children.firstIndex { $0 === row }
    }

    func movableRange(around index: Int, reach: Int = .max) -> ClosedRange<Int>? {
        if let rows = lazyRows {
            guard index >= 0, index < rowCount, let row = rows[index], row.isMovableRow else { return nil }
            var start = 0, end = rowCount - 1
            if let headers = sectionRows, !headers.isEmpty {
                let next = headers.upperBound(of: index)
                if next > 0 {
                    let header = headers[next - 1]
                    guard header != index else { return nil }
                    start = header + 1
                }
                if next < headers.count { end = headers[next] - 1 }
            }
            var low = index, high = index
            while low > start, index - low < reach, let row = rows[low - 1], row.isMovableRow { low -= 1 }
            while high < end, high - index < reach, let row = rows[high + 1], row.isMovableRow { high += 1 }
            if low > start, rows[low - 1] == nil { low = start }
            if high < end, rows[high + 1] == nil { high = end }
            return low...high
        }
        let rows = children
        guard rows.indices.contains(index), rows[index].isMovableRow else { return nil }
        var low = index, high = index
        while low > 0, index - low < reach, rows[low - 1].isMovableRow { low -= 1 }
        while high < rows.count - 1, high - index < reach, rows[high + 1].isMovableRow { high += 1 }
        return low...high
    }

    func rowSlots(in container: Element) -> [CGRect] {
        let horizontal = container.rowLineIsHorizontal
        var end: CGFloat = 0
        return children.map { row in
            var slot = CGRect.null
            for view in row.layoutChildren {
                var frame = view.frame
                if view.mirroredInParent { frame.origin.x = LayoutEngine.mirrorWidth(container) - frame.maxX }
                slot = slot.union(frame)
            }
            if slot.isNull { slot = CGRect(x: horizontal ? end : 0, y: horizontal ? 0 : end, width: 0, height: 0) }
            end = horizontal ? slot.maxX : slot.maxY
            return slot
        }
    }

    func reorderTarget(at point: CGPoint, moving row: Element, from hole: Int, slots: [CGRect], in container: Element, grid: Bool) -> Int? {
        let horizontal = container.rowLineIsHorizontal
        let mirrored = row.layoutChildren.first?.mirroredInParent == true
        let p = CGPoint(x: mirrored ? LayoutEngine.mirrorWidth(container) - point.x : point.x, y: point.y)
        if isLazy {
            let inner = CGPoint(x: p.x - container.style.logicalPadding.leading, y: p.y - container.style.padding.top)
            return grid ? gridIndex(at: inner) : lazyIndex(atMain: horizontal ? inner.x : inner.y)
        }
        if grid { return slots.firstIndex { $0.contains(p) } }
        guard let first = slots.first, let last = slots.last else { return nil }
        let main = horizontal ? p.x : p.y
        func start(_ slot: CGRect) -> CGFloat { horizontal ? slot.minX : slot.minY }
        func end(_ slot: CGRect) -> CGFloat { horizontal ? slot.maxX : slot.maxY }
        if main < start(first) { return 0 }
        if main >= end(last) { return slots.count - 1 }
        var low = 0, high = slots.count
        while low < high {
            let middle = (low + high) / 2
            if end(slots[middle]) <= main { low = middle + 1 } else { high = middle }
        }
        return low < slots.count && main >= start(slots[low]) ? low : hole
    }
}
