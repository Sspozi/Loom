import Foundation

open class LoomIconCatalog {
    public struct FormatError: Error, CustomStringConvertible {
        public let description: String
    }

    private static let counterLock = NSLock()
    private static var counter = 0

    public let identity: Int
    public let table: LoomVectorTable

    public init(table: LoomVectorTable) {
        LoomIconCatalog.counterLock.lock()
        LoomIconCatalog.counter += 1
        identity = LoomIconCatalog.counter
        LoomIconCatalog.counterLock.unlock()
        self.table = table
    }

    public convenience init(bytes: [UInt8]) throws {
        self.init(table: try Self.read(bytes, limitError: FormatError.init))
    }

    public convenience init(file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { handle.closeFile() }
        try self.init(bytes: Array(handle.readData(ofLength: LoomVectorTable.maxIconSetBytes + 1)))
    }

    package static func read(_ bytes: [UInt8], limitError: (String) -> Error) throws -> LoomVectorTable {
        guard bytes.count <= LoomVectorTable.maxIconSetBytes else { throw limitError("icon set is larger than \(LoomVectorTable.maxIconSetBytes) bytes") }
        let table = try LoomVectorTable(bytes: bytes, limits: .skinIcon)
        guard table.count <= LoomVectorTable.maxIconSetEntries else { throw limitError("more than \(LoomVectorTable.maxIconSetEntries) icons") }
        return table
    }

    public final var names: [String] { table.names }

    public final func contains(_ name: String) -> Bool {
        table.contains(name)
    }

    public final func vector(named name: String) -> LoomVector? {
        table.vector(named: name)
    }
}
