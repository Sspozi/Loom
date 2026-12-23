import Foundation

protocol GlassTemplateSource {
    static var available: Bool { get }
    static var cache: [LoomGlassKey: Data] { get set }
    static func capture(_ key: LoomGlassKey) -> Data?
}

extension GlassTemplateSource {
    static func data(_ key: LoomGlassKey) -> Data? {
        if let data = cache[key] { return data }
        guard available, let data = capture(key) else { return nil }
        if LoomGlassTemplatePlan.shouldEvictCache(count: cache.count) { cache.removeAll() }
        cache[key] = data
        return data
    }
}
