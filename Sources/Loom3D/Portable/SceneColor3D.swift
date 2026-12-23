import LoomCore

enum SceneColor3D {
    static func packed(_ v: Value?, _ fallback: UInt32) -> UInt32 {
        guard let v else { return fallback }
        var rgb: Int?
        if let i = v.asInt, i >= 0, i <= 0xFFFFFF { rgb = i }
        if case var .string(s) = v {
            if s.hasPrefix("#") { s.removeFirst() }
            if s.count == 3, s.allSatisfy({ $0.isASCII && $0.isHexDigit }) { s = s.map { "\($0)\($0)" }.joined() }
            if s.count == 6 || s.count == 8, let n = UInt32(s, radix: 16) {
                if s.count == 8 {
                    let r = (n >> 24) & 255, g = (n >> 16) & 255, b = (n >> 8) & 255, a = n & 255
                    return r | g << 8 | b << 16 | a << 24
                }
                rgb = Int(n)
            } else {
                rgb = named[s]
            }
        }
        guard let c = rgb else { return fallback }
        return UInt32((c >> 16) & 255) | UInt32((c >> 8) & 255) << 8 | UInt32(c & 255) << 16 | 0xFF00_0000
    }

    static let named: [String: Int] = ["white": 0xFFFFFF, "black": 0x000000, "red": 0xE5484D, "green": 0x30A46C, "blue": 0x0091FF, "yellow": 0xF5D90A, "orange": 0xF76808, "gray": 0x8B8D98, "grey": 0x8B8D98]

    static func multiplied(_ a: UInt32, _ b: UInt32) -> UInt32 {
        if a == 0xFFFF_FFFF { return b }
        if b == 0xFFFF_FFFF { return a }
        let r = ((a & 255) * (b & 255)) / 255
        let g = (((a >> 8) & 255) * ((b >> 8) & 255)) / 255
        let bl = (((a >> 16) & 255) * ((b >> 16) & 255)) / 255
        let al = (((a >> 24) & 255) * ((b >> 24) & 255)) / 255
        return r | (g << 8) | (bl << 16) | (al << 24)
    }
}
