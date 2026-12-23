import LoomCore

enum GlassWaveStatePolicy {
    static func mode(flat: Bool, hasBackdrop: Bool) -> LoomGlassWaveMode {
        flat ? .flat : hasBackdrop ? .glass : .plain
    }

    static func usesMask(hasDisc: Bool) -> Bool { !hasDisc }

    static func wantsGlass(available: Bool, enabled: @autoclosure () -> Bool, flat: Bool) -> Bool {
        available && enabled() && !flat
    }

    static func shouldRedraw(changed: Bool, recolored: Bool) -> Bool { changed || recolored }

    static func components(_ parts: [Float]) -> [Float] {
        switch parts.count {
        case 4...: return Array(parts.prefix(4))
        case 2: return [parts[0], parts[0], parts[0], parts[1]]
        default: return [0, 0, 0, 0]
        }
    }

    static func mix(_ from: [Float], _ target: [Float], progress: Double) -> [Float] {
        guard from.count == target.count else { return target }
        let k = Float(min(1, max(0, progress)))
        return zip(from, target).map { $0 + ($1 - $0) * k }
    }
}
