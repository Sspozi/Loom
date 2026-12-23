public protocol LoomColorLookup {
    associatedtype Shade
    var isDark: Bool { get }
    func named(_ token: String) -> Shade?
    func literal(_ rgba: UInt32) -> Shade
    func faded(_ color: Shade, by opacity: Double) -> Shade
    func opaque(_ color: Shade, alpha: Double) -> Shade
    func shaded(_ color: Shade, by factor: Double) -> Shade?
    func mixed(_ from: Shade, _ to: Shade, at fraction: Double) -> Shade?
    func blended(_ from: Shade, _ to: Shade, at fraction: Double) -> Shade?
    func blendedHSB(_ from: Shade, _ to: Shade, at fraction: Double) -> Shade?
    func missing(_ token: String)
}

extension LoomColorLookup {
    public func missing(_ token: String) {}

    @inlinable
    public func resolve(_ ref: ColorRef) -> Shade? {
        switch ref {
        case let .token(token):
            if let color = named(token) { return color }
            guard let shade = ColorRef.shadedToken(token) else {
                missing(token)
                return nil
            }
            return named(shade.base).flatMap { shaded($0, by: shade.factor) }
        case let .rgba(value): return literal(value)
        case let .themed(light, dark): return resolve(isDark ? dark : light)
        case let .alpha(base, opacity): return resolve(base).map { faded($0, by: opacity) }
        case let .fixed(base, alpha): return resolve(base).map { opaque($0, alpha: alpha) }
        case let .shade(base, factor): return resolve(base).flatMap { shaded($0, by: factor) }
        case let .mix(from, to, fraction):
            guard let from = resolve(from), let to = resolve(to) else { return nil }
            return mixed(from, to, at: fraction)
        case let .mixColors(from, to, fraction):
            guard let from = resolve(from), let to = resolve(to) else { return nil }
            return blended(from, to, at: fraction)
        case let .mixHSB(from, to, fraction):
            guard let from = resolve(from), let to = resolve(to) else { return nil }
            return blendedHSB(from, to, at: fraction)
        }
    }
}
