import Foundation

struct LoomScopedImageBook<Image: AnyObject, Store: AnyObject, Extra> {
    struct Entry {
        fileprivate(set) var image: Image?
        fileprivate(set) var store: Store?
        fileprivate(set) var storeSlice = 0
        let extra: Extra
        let cost: Int
        let generation: Int
        fileprivate(set) var lastUsed: TimeInterval
        fileprivate(set) var scopes: Set<Int> = []
        fileprivate(set) var orphanedAt: TimeInterval?
        fileprivate(set) var isParkRejected = false
    }

    let policy: LoomScopedImagePolicy
    private(set) var entries: [Int: Entry] = [:]
    private(set) var residentCost = 0
    private(set) var parkedCost = 0
    private var parkedCount = 0
    private var keysByImage: [ObjectIdentifier: [Int]] = [:]
    private var keysByScope: [Int: Set<Int>] = [:]
    private var generation = 0

    init(policy: LoomScopedImagePolicy) {
        self.policy = policy
    }

    var isEmpty: Bool { entries.isEmpty }

    func contains(_ image: Image) -> Bool { keysByImage[ObjectIdentifier(image)] != nil }

    func shares(_ key: Int) -> Int {
        entries[key]?.image.flatMap { keysByImage[ObjectIdentifier($0)]?.count } ?? 1
    }

    mutating func insert(_ image: Image, extra: Extra, cost: Int, for key: Int, now: TimeInterval) -> [Entry] {
        var released = remove(key).map { [$0] } ?? []
        generation += 1
        entries[key] = Entry(image: image, extra: extra, cost: cost, generation: generation, lastUsed: now)
        keysByImage[ObjectIdentifier(image), default: []].append(key)
        residentCost += cost
        released += evict()
        return released
    }

    mutating func use(_ key: Int, now: TimeInterval) {
        entries[key]?.lastUsed = now
    }

    mutating func remove(_ key: Int) -> Entry? {
        guard let entry = entries.removeValue(forKey: key) else { return nil }
        if let image = entry.image {
            residentCost -= entry.cost
            forget(image, key: key)
        } else {
            parkedCost -= entry.cost
            parkedCount -= 1
        }
        for scope in entry.scopes {
            keysByScope[scope]?.remove(key)
            if keysByScope[scope]?.isEmpty == true { keysByScope[scope] = nil }
        }
        return entry
    }

    mutating func removeAll() -> [Int: Entry] {
        let removed = entries
        entries.removeAll()
        keysByImage.removeAll()
        keysByScope.removeAll()
        residentCost = 0
        parkedCost = 0
        parkedCount = 0
        return removed
    }

    mutating func rejectParking(_ key: Int, generation: Int) {
        if entries[key]?.generation == generation { entries[key]?.isParkRejected = true }
    }

    func mayPark(_ key: Int, generation: Int, lastUsed: TimeInterval) -> Bool {
        guard let entry = entries[key] else { return false }
        return entry.generation == generation && entry.lastUsed == lastUsed && entry.image != nil
    }

    mutating func park(_ key: Int, in store: Store, slice: Int) -> Image? {
        guard let entry = entries[key], let image = entry.image else { return nil }
        entries[key]?.image = nil
        entries[key]?.store = store
        entries[key]?.storeSlice = slice
        residentCost -= entry.cost
        parkedCost += entry.cost
        parkedCount += 1
        forget(image, key: key)
        return image
    }

    mutating func restore(_ key: Int, as image: Image, now: TimeInterval) -> [Entry] {
        guard let entry = entries[key], entry.image == nil else { return [] }
        entries[key]?.image = image
        entries[key]?.store = nil
        entries[key]?.storeSlice = 0
        entries[key]?.lastUsed = now
        parkedCost -= entry.cost
        parkedCount -= 1
        residentCost += entry.cost
        keysByImage[ObjectIdentifier(image), default: []].append(key)
        return evict()
    }

    mutating func attach(_ image: Image, to scope: Int, now: TimeInterval) {
        for key in keysByImage[ObjectIdentifier(image)] ?? [] where entries[key] != nil {
            entries[key]?.lastUsed = now
            entries[key]?.orphanedAt = nil
            if entries[key]?.scopes.insert(scope).inserted == true { keysByScope[scope, default: []].insert(key) }
        }
    }

    mutating func close(scope: Int, now: TimeInterval) -> (released: [Entry], orphaned: Bool) {
        var released: [Entry] = []
        var orphaned = false
        for key in keysByScope.removeValue(forKey: scope) ?? [] {
            guard entries[key]?.scopes.remove(scope) != nil, let remaining = entries[key]?.scopes.count else { continue }
            switch policy.exit(remainingScopes: remaining) {
            case .stays:
                break
            case .releases:
                if let entry = remove(key) { released.append(entry) }
            case .lingers:
                entries[key]?.orphanedAt = now
                orphaned = true
            }
        }
        return (released, orphaned)
    }

    mutating func removeExpired(now: TimeInterval, isPurged: (Store) -> Bool) -> [Entry] {
        let expired = entries.compactMap { key, entry -> Int? in
            policy.hasExpired(lastUsed: entry.lastUsed, orphanedAt: entry.orphanedAt, now: now) || Self.isLost(entry, isPurged) ? key : nil
        }
        return expired.compactMap { remove($0) }
    }

    func nextSweepDelay(now: TimeInterval, isPurged: (Store) -> Bool, canPark: (Entry) -> Bool) -> TimeInterval? {
        guard !entries.isEmpty else { return nil }
        let earliest = entries.values.reduce(TimeInterval.infinity) { earliest, entry in
            policy.earliestDue(earliest, lastUsed: entry.lastUsed, orphanedAt: entry.orphanedAt, isPurged: Self.isLost(entry, isPurged), parks: canPark(entry), now: now)
        }
        return earliest.isFinite ? policy.sweepDelay(earliest) : nil
    }

    private static func isLost(_ entry: Entry, _ isPurged: (Store) -> Bool) -> Bool {
        entry.image == nil && entry.store.map(isPurged) != false
    }

    private mutating func forget(_ image: Image, key: Int) {
        let id = ObjectIdentifier(image)
        guard var keys = keysByImage[id] else { return }
        keys.removeAll { $0 == key }
        keysByImage[id] = keys.isEmpty ? nil : keys
    }

    private var isOverLimit: Bool {
        policy.isOverLimit(residentCount: entries.count - parkedCount, residentCost: residentCost, volatileCost: parkedCost)
    }

    private func isEvictable(_ entry: Entry) -> Bool {
        policy.isEvictable(resident: entry.image != nil, residentCount: entries.count - parkedCount, residentCost: residentCost, volatileCost: parkedCost)
    }

    mutating func evict() -> [Entry] {
        guard isOverLimit else { return [] }
        func leavesFirst(_ lhs: (key: Int, value: Entry), _ rhs: (key: Int, value: Entry)) -> Bool {
            LoomScopedImagePolicy.evicts(orphaned: lhs.value.orphanedAt != nil, lastUsed: lhs.value.lastUsed, before: rhs.value.orphanedAt != nil, rhs.value.lastUsed)
        }
        var released: [Entry] = []
        var first: (key: Int, value: Entry)?
        for candidate in entries where isEvictable(candidate.value) && first.map({ leavesFirst(candidate, $0) }) != false { first = candidate }
        if let first, let entry = remove(first.key) { released.append(entry) }
        guard isOverLimit else { return released }
        for (key, entry) in entries.sorted(by: leavesFirst) {
            if !isOverLimit { break }
            if isEvictable(entry), let removed = remove(key) { released.append(removed) }
        }
        return released
    }
}
