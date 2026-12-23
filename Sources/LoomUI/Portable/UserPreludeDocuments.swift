import Foundation
import LoomCore

extension LoomUserPrelude {
    struct Verdict {
        weak var bundled: AnyObject?
        let trust: LoomTrust
        let states: Int
        let refusesSensitive: Bool
        let checksSkin: Bool
        let problem: String?

        func matches(_ bundled: Document, trust: LoomTrust, refusesSensitive: Bool, checksSkin: Bool) -> Bool {
            self.bundled === bundled.identityToken && states == bundled.state.count && self.trust == trust &&
                self.refusesSensitive == refusesSensitive && self.checksSkin == checksSkin
        }
    }

    final class Resolved {
        let key: String
        let document: Document
        let cost: Int
        var verdict: Verdict?

        init(key: String, document: Document, cost: Int) {
            self.key = key
            self.document = document
            self.cost = cost
        }
    }

    struct RetainedDocuments {
        private struct SettledScan {
            weak var document: AnyObject?
            let epoch: Int
        }

        static let prewarmedChildren = 4

        var maxCount = 16
        var maxCost = 3 << 20
        var epoch = 0
        private(set) var cost = 0
        private var documents: [String: Resolved] = [:]
        private var order: [String] = []
        private var prewarming: Set<String> = []
        private var settledScans: [String: SettledScan] = [:]

        var count: Int { documents.count }

        subscript(id: String) -> Resolved? { documents[id] }

        mutating func find(_ id: String, key: String, use: Use) -> Resolved? {
            guard let memo = documents[id], memo.key == key else { return nil }
            if !use.isPrewarm, let index = order.lastIndex(of: id), index != order.count - 1 {
                order.remove(at: index)
                order.append(id)
            }
            return memo
        }

        mutating func keep(_ memo: Resolved, id: String, use: Use) -> Resolved {
            if let existing = documents[id], existing.key == memo.key { return existing }
            if case .prewarm(evicting: false) = use, order.count >= maxCount || cost + memo.cost > maxCost { return memo }
            drop(id)
            guard memo.cost <= maxCost, maxCount > 0 else { return memo }
            documents[id] = memo
            order.append(id)
            cost += memo.cost
            while order.count > maxCount || cost > maxCost, let oldest = order.first, oldest != id { drop(oldest) }
            return memo
        }

        mutating func drop(_ id: String) {
            guard let memo = documents.removeValue(forKey: id) else { return }
            cost -= memo.cost
            order.removeAll { $0 == id }
            epoch &+= 1
        }

        mutating func dropAll() {
            documents = [:]
            order = []
            cost = 0
            settledScans = [:]
            epoch &+= 1
        }

        func isSettled(_ id: String, document token: AnyObject) -> Bool {
            guard let scan = settledScans[id] else { return false }
            return scan.epoch == epoch && scan.document === token
        }

        mutating func startPrewarming(_ children: [String], of id: String, document token: AnyObject, entries: [String: Entry]) -> [String] {
            var picked: [String] = []
            for child in children where child != id && !prewarming.contains(child) && picked.count < Self.prewarmedChildren {
                guard let entry = entries[child], entry.compiled == .file || entry.compiled.isMemory, documents[child]?.key != entry.key else { continue }
                picked.append(child)
            }
            guard !picked.isEmpty, order.count + picked.count <= maxCount else {
                settledScans[id] = SettledScan(document: token, epoch: epoch)
                return []
            }
            prewarming.formUnion(picked)
            return picked
        }

        mutating func finishPrewarming(_ id: String) { prewarming.remove(id) }
    }
}
