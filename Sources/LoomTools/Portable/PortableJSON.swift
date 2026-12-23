#if canImport(Darwin)
import Darwin
#endif
import Foundation
import LoomCore

enum LoomPortableJSON {
    static let maxMetadataBytes = 2 << 20
    static let maxMetadataNodes = 65_536
    static let maxMetadataDepth = 24

    static func readBytes(_ url: URL, limit: Int) throws -> Data {
        #if canImport(Darwin)
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { file.closeFile() }
        var details = stat()
        guard fstat(fd, &details) == 0, details.st_mode & S_IFMT == S_IFREG,
              details.st_size > 0, details.st_size <= limit else {
            throw LoomToolError("Invalid file size or type")
        }
        let bytes = file.readData(ofLength: limit + 1)
        guard bytes.count <= limit else { throw LoomToolError("File exceeds its size limit") }
        return bytes
        #else
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let info = try resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size > 0, size <= limit else {
            throw LoomToolError("Invalid file size or type")
        }
        let file = try FileHandle(forReadingFrom: resolved)
        defer { file.closeFile() }
        let bytes = file.readData(ofLength: limit + 1)
        guard bytes.count <= limit else { throw LoomToolError("File exceeds its size limit") }
        return bytes
        #endif
    }

    static func read(_ url: URL) throws -> Value {
        let bytes = try readBytes(url, limit: maxMetadataBytes)
        guard let value = LoomJSON.decodeUTF8(bytes, maxBytes: maxMetadataBytes, maxNodes: maxMetadataNodes, maxDepth: maxMetadataDepth) else {
            throw LoomToolError("Invalid JSON")
        }
        return value
    }

    static func decode<T: Decodable>(_ type: T.Type, file: URL) throws -> T {
        let bytes = try readBytes(file, limit: maxMetadataBytes)
        guard LoomJSON.decodeUTF8(bytes, maxBytes: maxMetadataBytes, maxNodes: maxMetadataNodes, maxDepth: maxMetadataDepth, uniqueKeys: true) != nil else {
            throw LoomToolError("Invalid JSON")
        }
        return try JSONDecoder().decode(type, from: bytes)
    }
}
