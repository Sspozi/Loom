@_exported import class LoomCore.LoomIconCatalog
import LoomCore

extension LoomIconRaster: LoomIconImageFactory {
    func makeIconImage(_ vector: LoomVector) -> LoomImage? {
        LoomImage(vector: vector, raster: self)
    }
}

public final class LoomIconSet: LoomIconCatalog {
    public struct FormatError: Error, CustomStringConvertible {
        public let description: String
    }

    private let images: LoomIconSetImages<LoomIconRaster>
    public var raster: LoomIconRaster { images.factory }

    public override init(table: LoomVectorTable) {
        images = LoomIconSetImages(table: table, factory: LoomIconRaster(byteLimit: 4 << 20, countLimit: 1024))
        super.init(table: table)
    }

    public convenience init(bytes: [UInt8]) throws {
        self.init(table: try Self.read(bytes, limitError: FormatError.init))
    }

    public func image(named name: String) -> LoomImage? { images.image(named: name) }
    public var cachedImages: Int { images.cachedImages }
}
