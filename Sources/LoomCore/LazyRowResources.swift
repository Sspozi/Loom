public final class LoomLazyRowLifetime: Hashable {
    public let key: Value

    init(key: Value) {
        self.key = key
    }

    public static func == (lhs: LoomLazyRowLifetime, rhs: LoomLazyRowLifetime) -> Bool {
        lhs === rhs
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

final class LazyRowResources {
    struct Binding {
        let prepare: (LoomLazyRowLifetime, Value) -> Void
        let retire: (LoomLazyRowLifetime) -> Void
    }

    struct Lease {
        let lifetime: LoomLazyRowLifetime
        let retire: (LoomLazyRowLifetime) -> Void

        func end() { retire(lifetime) }
    }

    struct Removal {
        let root: Element
        let leases: [Lease]
    }

    var bindings: [ObjectIdentifier: Binding] = [:]
    var live: [ObjectIdentifier: Lease] = [:]
    var removals: [ObjectIdentifier: Removal] = [:]
    var ending: [Lease] = []
    var recycled: [Lease] = []
    var preparing = false
    var retiringBatches = 0

    var awaitsRetirement: Bool { !removals.isEmpty || !recycled.isEmpty }

    var isActive: Bool {
        !bindings.isEmpty || !live.isEmpty || awaitsRetirement || retiringBatches > 0
    }

    func recycle(_ row: Element) {
        guard let removal = removals.removeValue(forKey: ObjectIdentifier(row)) else { return }
        recycled += removal.leases
    }

    func takeRetiring(_ removed: [Element]) -> [Lease] {
        var leases: [Lease] = []
        swap(&leases, &recycled)
        for root in removed {
            guard let removal = removals.removeValue(forKey: ObjectIdentifier(root)) else { continue }
            leases += removal.leases
        }
        return leases
    }

    func unregister(_ element: Element) {
        let id = ObjectIdentifier(element)
        if let lease = live.removeValue(forKey: id) { ending.append(lease) }
        if element.isLazy { bindings[id] = nil }
    }

    func removed(_ root: Element) {
        if ending.isEmpty {
            guard !live.isEmpty else { return }
            var ancestor = root.parent
            while let element = ancestor, live[ObjectIdentifier(element)] == nil {
                ancestor = element.parent
            }
            guard ancestor != nil else { return }
        }
        removals[ObjectIdentifier(root)] = Removal(root: root, leases: ending)
        ending = []
    }
}
