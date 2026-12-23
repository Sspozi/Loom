struct ListProjection {
    enum SortDomain {
        case numbers, strings

        init?(_ value: Value) {
            switch value {
            case .int: self = .numbers
            case let .double(number) where number.isFinite: self = .numbers
            case .string: self = .strings
            default: return nil
            }
        }
    }

    let operation: EachOp
    var sourceCount: Int
    private var positions: [UInt32] = []
    private var sortKeys: [Value] = []
    private var costs: [UInt8] = []
    private var totalCost: Int
    private var domain: SortDomain?

    init?(operation: EachOp, source: [Value], overhead: Int, evaluate: (Value) -> (Value, Int)?) {
        self.operation = operation
        self.sourceCount = source.count
        self.totalCost = overhead
        guard source.count <= VM.collectionLimit else { return nil }
        costs.reserveCapacity(source.count)
        if operation == .sortBy {
            positions.reserveCapacity(source.count)
            sortKeys.reserveCapacity(source.count)
        }
        for (position, item) in source.enumerated() {
            guard let (key, cost) = evaluate(item), let storedCost = UInt8(exactly: cost) else { return nil }
            totalCost += cost
            guard totalCost <= VM.stepLimit else { return nil }
            costs.append(storedCost)
            if operation == .sortBy {
                guard accepts(key) else { return nil }
                sortKeys.append(key)
                positions.append(UInt32(position))
            } else if key.isTruthy {
                positions.append(UInt32(position))
            }
        }
        if operation == .sortBy {
            let keys = sortKeys
            positions.sort { Self.precedes(Int($0), Int($1), keys: keys) }
        }
    }

    func items(in source: [Value]) -> [Value] {
        if operation == .filter && positions.count == sourceCount && source.count == sourceCount { return source }
        return positions.map { source[Int($0)] }
    }

    private mutating func accepts(_ key: Value) -> Bool {
        guard let next = SortDomain(key), domain == nil || domain == next else { return false }
        domain = next
        return true
    }

    private static func precedes(_ a: Int, _ b: Int, keys: [Value]) -> Bool {
        VM.precedes(keys[a], keys[b], earlier: a < b)
    }

    private func insertionIndex(_ position: Int, from start: Int = 0, before limit: Int? = nil) -> Int {
        var low = start
        var high = limit ?? positions.count
        while low < high {
            let middle = (low + high) / 2
            let other = Int(positions[middle])
            if operation == .filter ? other < position : Self.precedes(other, position, keys: sortKeys) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    private func destination(of position: Int, at index: Int) -> Int {
        if index > 0 && Self.precedes(position, Int(positions[index - 1]), keys: sortKeys) {
            if index == 1 || !Self.precedes(position, Int(positions[index - 2]), keys: sortKeys) { return index - 1 }
            if Self.precedes(position, Int(positions[0]), keys: sortKeys) { return 0 }
            return insertionIndex(position, before: index - 2)
        }
        if index + 1 < positions.count && Self.precedes(Int(positions[index + 1]), position, keys: sortKeys) {
            if index + 2 == positions.count || !Self.precedes(Int(positions[index + 2]), position, keys: sortKeys) { return index + 1 }
            return insertionIndex(position, from: index + 3) - 1
        }
        return index
    }

    private static let bulkShiftsPerSwap = 8

    private mutating func relocate(_ position: Int, at index: Int, item: Value, in items: inout [Value]) -> Int {
        let target = destination(of: position, at: index)
        guard target != index else {
            items[index] = item
            return 0
        }
        let distance = abs(target - index)
        let shifts = (positions.count - 1 - index) + (positions.count - 1 - target)
        let swapCost = distance * Self.bulkShiftsPerSwap
        if distance == 1 || swapCost <= shifts {
            var row = item
            var sourceIndex = UInt32(position)
            let step = target < index ? 1 : -1
            var i = target
            while i != index {
                swap(&row, &items[i])
                swap(&sourceIndex, &positions[i])
                i += step
            }
            positions[index] = sourceIndex
            items[index] = row
            return distance == 1 ? 0 : swapCost
        }
        positions.remove(at: index)
        items.remove(at: index)
        positions.insert(UInt32(position), at: target)
        items.insert(item, at: target)
        return shifts
    }

    private mutating func take(_ position: Int, from items: inout [Value]) -> Value? {
        let index = insertionIndex(position)
        guard positions.indices.contains(index), positions[index] == UInt32(position) else { return nil }
        positions.remove(at: index)
        return items.remove(at: index)
    }

    private mutating func insert(_ position: Int, item: Value, into items: inout [Value]) {
        let index = insertionIndex(position)
        positions.insert(UInt32(position), at: index)
        items.insert(item, at: index)
    }

    private mutating func shiftFiltered(from index: Int, by delta: Int) {
        let offset = UInt32(truncatingIfNeeded: delta)
        for i in index..<positions.count {
            positions[i] &+= offset
        }
    }

    private mutating func shift(at position: Int, by delta: Int) {
        if operation == .filter {
            shiftFiltered(from: insertionIndex(position), by: delta)
            return
        }
        let threshold = UInt32(position)
        for index in positions.indices where positions[index] >= threshold {
            positions[index] = UInt32(Int(positions[index]) + delta)
        }
    }

    private mutating func shiftForMove(from: Int, to: Int) {
        guard from != to else { return }
        let range = from < to ? (from + 1)..<(to + 1) : to..<from
        let delta = from < to ? -1 : 1
        if operation == .filter {
            let affected = insertionIndex(range.lowerBound)..<insertionIndex(range.upperBound)
            for index in affected {
                positions[index] = UInt32(Int(positions[index]) + delta)
            }
        } else {
            for index in positions.indices where range.contains(Int(positions[index])) {
                positions[index] = UInt32(Int(positions[index]) + delta)
            }
        }
    }

    private enum Page {
        case insert(at: Int, reversed: Bool)
        case remove(Range<Int>)

        init?(_ ops: [ResolvedListOp]) {
            guard ops.count > 1 else { return nil }
            switch (ops[0], ops[1]) {
            case let (.insert(start, _), .insert(next, _)):
                let reversed = next == start
                for i in 1..<ops.count {
                    guard case let .insert(at, _) = ops[i], at == (reversed ? start : start + i) else { return nil }
                }
                self = .insert(at: start, reversed: reversed)
            case let (.remove(start), .remove(next)):
                let descending = next != start
                for i in 1..<ops.count {
                    guard case let .remove(at) = ops[i], at == (descending ? start - i : start) else { return nil }
                }
                let lower = descending ? start - ops.count + 1 : start
                self = .remove(lower..<(lower + ops.count))
            default: return nil
            }
        }
    }

    private mutating func applyFilterPage(_ page: Page, ops: [ResolvedListOp], items: inout [Value], evaluate: (Value) -> (Value, Int)?) -> Bool {
        switch page {
        case let .insert(start, reversed):
            var addedCosts = [UInt8]()
            var addedPositions = [UInt32]()
            var addedItems = [Value]()
            addedCosts.reserveCapacity(ops.count)
            for (i, op) in ops.enumerated() {
                guard case let .insert(_, item) = op, let (key, cost) = evaluate(item),
                      let storedCost = UInt8(exactly: cost) else { return false }
                addedCosts.append(storedCost)
                totalCost += cost
                if key.isTruthy {
                    addedPositions.append(UInt32(start + (reversed ? ops.count - 1 - i : i)))
                    addedItems.append(item)
                }
            }
            if reversed {
                addedCosts.reverse()
                addedPositions.reverse()
                addedItems.reverse()
            }
            let index = insertionIndex(start)
            shiftFiltered(from: index, by: ops.count)
            costs.insert(contentsOf: addedCosts, at: start)
            positions.insert(contentsOf: addedPositions, at: index)
            items.insert(contentsOf: addedItems, at: index)
            sourceCount += ops.count
        case let .remove(range):
            let visible = insertionIndex(range.lowerBound)..<insertionIndex(range.upperBound)
            for cost in costs[range] { totalCost -= Int(cost) }
            costs.removeSubrange(range)
            positions.removeSubrange(visible)
            items.removeSubrange(visible)
            shiftFiltered(from: visible.lowerBound, by: -range.count)
            sourceCount -= range.count
        }
        return totalCost <= VM.stepLimit
    }

    private mutating func mergeSorted(_ added: [UInt32]) {
        if added.count >= 16, let first = added.first, let last = added.last {
            let slot = insertionIndex(Int(last))
            if slot == 0 || Self.precedes(Int(positions[slot - 1]), Int(first), keys: sortKeys) {
                positions.insert(contentsOf: added, at: slot)
                return
            }
        }
        var end = positions.count
        positions.append(contentsOf: added)
        for i in added.indices.reversed() {
            let index = insertionIndex(Int(added[i]), before: end)
            while end > index {
                end -= 1
                positions[end + i + 1] = positions[end]
            }
            positions[index + i] = added[i]
        }
    }

    private mutating func applySortedPage(_ page: Page, ops: [ResolvedListOp], evaluate: (Value) -> (Value, Int)?) -> Bool {
        switch page {
        case let .insert(start, reversed):
            costs.insert(contentsOf: repeatElement(0, count: ops.count), at: start)
            sortKeys.insert(contentsOf: repeatElement(.null, count: ops.count), at: start)
            for (i, op) in ops.enumerated() {
                guard case let .insert(_, item) = op, let (key, cost) = evaluate(item),
                      let storedCost = UInt8(exactly: cost), accepts(key) else { return false }
                let index = start + (reversed ? ops.count - 1 - i : i)
                costs[index] = storedCost
                sortKeys[index] = key
                totalCost += cost
            }
            guard totalCost <= VM.stepLimit else { return false }
            if start < sourceCount { shift(at: start, by: ops.count) }
            let keys = sortKeys
            let added = (UInt32(start)..<UInt32(start + ops.count)).sorted {
                Self.precedes(Int($0), Int($1), keys: keys)
            }
            mergeSorted(added)
            sourceCount += ops.count
        case let .remove(range):
            for cost in costs[range] { totalCost -= Int(cost) }
            costs.removeSubrange(range)
            sortKeys.removeSubrange(range)
            positions.removeAll { range.contains(Int($0)) }
            if range.upperBound < sourceCount { shift(at: range.upperBound, by: -range.count) }
            sourceCount -= range.count
        }
        return true
    }

    mutating func apply(_ batch: PendingListOpBatch, to previous: [Value], source: [Value], evaluate: (Value) -> (Value, Int)?) -> [Value]? {
        guard batch.oldCount == sourceCount, previous.count == positions.count else { return nil }
        var usingSource = operation == .filter && !batch.structural && positions.count == sourceCount && source.count == sourceCount
        var items = usingSource ? source : previous
        if operation == .filter || batch.ops.count >= 16, let page = Page(batch.ops) {
            if operation == .sortBy {
                guard applySortedPage(page, ops: batch.ops, evaluate: evaluate), source.count == sourceCount else { return nil }
                return self.items(in: source)
            }
            guard applyFilterPage(page, ops: batch.ops, items: &items, evaluate: evaluate) else { return nil }
            return items
        }
        let shiftLimit = !batch.structural && batch.ops.count >= 64 ? 8 * sourceCount : Int.max
        var shiftedRows = 0
        var changedPositions = [Bool]()
        for op in batch.ops {
            switch op {
            case let .insert(position, item):
                guard let (key, cost) = evaluate(item), let storedCost = UInt8(exactly: cost) else { return nil }
                costs.insert(storedCost, at: position)
                totalCost += cost
                if position < sourceCount { shift(at: position, by: 1) }
                if operation == .sortBy {
                    guard accepts(key) else { return nil }
                    sortKeys.insert(key, at: position)
                }
                if operation == .sortBy || key.isTruthy { insert(position, item: item, into: &items) }
                sourceCount += 1
            case let .remove(position):
                _ = take(position, from: &items)
                if operation == .sortBy { sortKeys.remove(at: position) }
                totalCost -= Int(costs.remove(at: position))
                if position + 1 < sourceCount { shift(at: position + 1, by: -1) }
                sourceCount -= 1
            case let .move(from, to, _):
                let item = take(from, from: &items)
                if operation == .sortBy { sortKeys.insert(sortKeys.remove(at: from), at: to) }
                costs.insert(costs.remove(at: from), at: to)
                shiftForMove(from: from, to: to)
                if let item { insert(to, item: item, into: &items) }
            case let .update(position, item, _):
                guard let (key, cost) = evaluate(item), let storedCost = UInt8(exactly: cost) else { return nil }
                totalCost += cost - Int(costs[position])
                costs[position] = storedCost
                if usingSource {
                    if key.isTruthy { continue }
                    usingSource = false
                }
                if operation == .sortBy {
                    guard accepts(key) else { return nil }
                    if shiftedRows >= shiftLimit {
                        if changedPositions.isEmpty { changedPositions = [Bool](repeating: false, count: sourceCount) }
                        if sortKeys[position] != key {
                            changedPositions[position] = true
                            sortKeys[position] = key
                        }
                        continue
                    }
                }
                let index = insertionIndex(position)
                let visible = positions.indices.contains(index) && positions[index] == UInt32(position)
                if operation == .sortBy {
                    guard visible else { return nil }
                    if sortKeys[position] == key {
                        items[index] = item
                        continue
                    }
                    sortKeys[position] = key
                    shiftedRows += relocate(position, at: index, item: item, in: &items)
                } else if key.isTruthy && visible {
                    items[index] = item
                } else if key.isTruthy {
                    positions.insert(UInt32(position), at: index)
                    items.insert(item, at: index)
                } else if visible {
                    positions.remove(at: index)
                    items.remove(at: index)
                }
            }
        }
        guard totalCost <= VM.stepLimit else { return nil }
        if changedPositions.isEmpty { return items }
        guard source.count == sourceCount else { return nil }
        var changed = [UInt32]()
        positions.removeAll { position in
            guard changedPositions[Int(position)] else { return false }
            changed.append(position)
            return true
        }
        let keys = sortKeys
        changed.sort { Self.precedes(Int($0), Int($1), keys: keys) }
        mergeSorted(changed)
        return self.items(in: source)
    }
}
