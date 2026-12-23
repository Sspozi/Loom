import Foundation

public enum LoomSymbolAvailability {
    static let longestName = 128

    public static func isAvailable(_ name: String) -> Bool {
        system?.isAvailable(name) ?? false
    }

    static func isAvailable(_ name: String, host: LoomEnvironment?) -> Bool {
        guard !name.isEmpty, name.utf8.count <= longestName else { return false }
        return host?.drawsSymbol(name) ?? isAvailable(name)
    }
}

final class LoomSymbolCache {
    private let lock = NSLock()
    private var known: [String: Bool] = [:]
    private let lookup: (String) -> Bool

    init(lookup: @escaping (String) -> Bool) {
        self.lookup = lookup
    }

    func isAvailable(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= LoomSymbolAvailability.longestName else { return false }
        lock.lock()
        let cached = known[name]
        lock.unlock()
        if let cached { return cached }
        let found = lookup(name)
        lock.lock()
        if known.count >= 256 { known.removeAll() }
        known[name] = found
        lock.unlock()
        return found
    }
}
