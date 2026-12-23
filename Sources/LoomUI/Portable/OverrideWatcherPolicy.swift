import Foundation

struct LoomOverrideRevisionTracker: Equatable {
    private(set) var current = 0

    mutating func reload() {
        current &+= 1
    }

    func isLatest(_ version: Int) -> Bool {
        current == version
    }
}

struct LoomOverrideSnapshotTracker {
    private var snapshot: [String: Data] = [:]

    mutating func changed(next: [String: Data]) -> Set<String> {
        var changed = Set<String>()
        for name in Set(next.keys).union(snapshot.keys) where next[name] != snapshot[name] {
            if let id = LoomOverrideFileRules.screenId(ofFile: name) { changed.insert(id) }
        }
        snapshot = next
        return changed
    }

    static func warmIDs(_ ids: Set<String>) -> Set<String> {
        ids.subtracting(["components"])
    }
}
