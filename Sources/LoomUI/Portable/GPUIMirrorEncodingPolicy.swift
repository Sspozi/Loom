enum GPUIColor {
    static func pack<T: BinaryFloatingPoint>(_ channels: [T]) -> UInt32 {
        guard channels.count == 4 else { return 0 }
        let packed = channels.reduce(UInt32(0)) { $0 << 8 | UInt32((max(0, min(1, $1.isFinite ? Double($1) : 0)) * 255).rounded()) }
        return packed & 0xFF == 0 ? 0 : packed
    }

    static func channels(_ color: UInt32) -> (r: Double, g: Double, b: Double, a: Double) {
        func channel(_ shift: UInt32) -> Double { Double(color >> shift & 0xFF) / 255 }
        return (channel(24), channel(16), channel(8), channel(0))
    }

    static func faded(_ color: UInt32, _ opacity: Float) -> UInt32 {
        guard opacity < 1 else { return color }
        let alpha = (Float(color & 0xFF) * max(0, opacity)).rounded()
        return color & 0xFFFF_FF00 | UInt32(alpha)
    }
}

enum GPUIDisplaySegments {
    static func segments<Part>(_ pixels: [(wordOffset: Int, data: Part)], count: Int, isEmpty: (Part) -> Bool, bytes: (Range<Int>) -> Part) -> [Part] {
        var parts: [Part] = []
        parts.reserveCapacity(pixels.count * 2 + 1)
        var start = 0
        for (offset, data) in pixels {
            parts.append(bytes(start ..< offset))
            if !isEmpty(data) { parts.append(data) }
            start = offset
        }
        parts.append(bytes(start ..< count))
        return parts
    }
}
