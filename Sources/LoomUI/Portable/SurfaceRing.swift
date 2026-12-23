struct LoomSurfaceRing<Surface> {
    static var count: Int { 3 }

    private var surfaces: [Surface] = []
    private var space: String?
    var next = 0

    mutating func current(space: String? = nil, restarts: Bool = true, fits: (Surface) -> Bool, make: () -> Surface?) -> Surface? {
        if surfaces.count < Self.count || !fits(surfaces[0]) || space != self.space {
            surfaces = (0 ..< Self.count).compactMap { _ in make() }
            self.space = space
            if restarts { next = 0 }
        }
        return surfaces.count == Self.count ? surfaces[next] : nil
    }

    @discardableResult
    mutating func advance() -> Surface {
        let surface = surfaces[next]
        next = (next + 1) % surfaces.count
        return surface
    }

    mutating func clear() {
        surfaces = []
    }
}
