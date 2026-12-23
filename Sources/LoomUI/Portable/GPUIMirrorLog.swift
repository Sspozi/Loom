struct GPUILayerParts: OptionSet {
    let rawValue: UInt8
    static let place = GPUILayerParts(rawValue: 1)
    static let look = GPUILayerParts(rawValue: 2)
    static let contents = GPUILayerParts(rawValue: 4)
    static let tree = GPUILayerParts(rawValue: 8)
    static let motion = GPUILayerParts(rawValue: 16)
    static let whole = GPUILayerParts(rawValue: 63)
}

struct GPUIMirrorLog {
    typealias Change = (id: ObjectIdentifier, parts: GPUILayerParts)

    static let capacity = 65_536
    private(set) var touched: [Change] = []
    private var last: ObjectIdentifier?
    private var start = 0
    private var readers: [ObjectIdentifier: Int] = [:]

    mutating func touch(_ id: ObjectIdentifier, _ parts: GPUILayerParts) {
        guard !readers.isEmpty else { return }
        if last == id, !touched.isEmpty { return touched[touched.count - 1].parts.formUnion(parts) }
        if touched.count >= Self.capacity {
            start += Self.capacity / 2
            touched.removeFirst(Self.capacity / 2)
        }
        last = id
        touched.append((id, parts))
    }

    mutating func add(_ reader: ObjectIdentifier) {
        readers[reader] = start + touched.count
        last = nil
    }

    mutating func remove(_ reader: ObjectIdentifier) {
        readers[reader] = nil
        if readers.isEmpty { trim() }
    }

    mutating func take(_ reader: ObjectIdentifier) -> [Change]? {
        guard let seen = readers[reader] else { return nil }
        let end = start + touched.count
        readers[reader] = end
        last = nil
        guard seen >= start else {
            trim()
            return nil
        }
        let changes = seen == start && readers.count == 1 ? touched : Array(touched[(seen - start)...])
        trim()
        return changes
    }

    private mutating func trim() {
        let end = start + touched.count
        guard !readers.values.contains(where: { $0 < end }) else { return }
        start = end
        touched.removeAll(keepingCapacity: true)
        last = nil
    }
}
