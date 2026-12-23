import Foundation
import LoomCore

protocol LoomIconImageFactory {
    associatedtype Image
    func makeIconImage(_ vector: LoomVector) -> Image?
}

final class LoomIconSetImages<Factory: LoomIconImageFactory> {
    let factory: Factory
    private let table: LoomVectorTable
    private let lock = NSLock()
    private var images: [String: Factory.Image] = [:]

    init(table: LoomVectorTable, factory: Factory) {
        self.table = table
        self.factory = factory
    }

    func image(named name: String) -> Factory.Image? {
        guard table.contains(name) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let hit = images[name] { return hit }
        guard let vector = table.vector(named: name), let image = factory.makeIconImage(vector) else { return nil }
        images[name] = image
        return image
    }

    var cachedImages: Int {
        lock.lock()
        defer { lock.unlock() }
        return images.count
    }
}
