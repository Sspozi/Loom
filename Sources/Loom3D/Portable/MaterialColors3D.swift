import LoomCore

struct MaterialTint3D: Equatable {
    static let overrides: UInt8 = 1
    static let dropsTexture: UInt8 = 2
    static let keepsNodeTint: UInt8 = 4
    static let none = MaterialTint3D(color: 0, flags: 0)

    var color: UInt32
    var flags: UInt8

    func packed(material: UInt32, node: UInt32?) -> UInt32 {
        let alpha = min(color >> 24, material >> 24)
        let own = (color & 0x00FF_FFFF) | alpha << 24
        guard flags & Self.keepsNodeTint != 0, let node else { return own }
        return SceneColor3D.multiplied(own, node)
    }
}

struct MaterialColors3D: Equatable {
    struct Entry: Equatable {
        var pattern: String
        var tint: MaterialTint3D
    }

    static let maxEntries = 32
    static let maxNameLength = 200
    var entries: [Entry] = []

    init?(_ value: Value?) {
        guard case let .record(r)? = value else { return nil }
        for key in r.keys.sorted().prefix(Self.maxEntries) {
            let pattern = Self.pattern(key)
            guard !pattern.isEmpty, let v = r[key] else { continue }
            var flags = MaterialTint3D.overrides
            let color: Value
            if case let .record(fields) = v {
                guard let c = fields["color"] else { continue }
                color = c
                if let texture = fields["texture"], !texture.isTruthy { flags |= MaterialTint3D.dropsTexture }
                if fields["tint"]?.isTruthy ?? false { flags |= MaterialTint3D.keepsNodeTint }
            } else {
                color = v
            }
            entries.append(Entry(pattern: pattern, tint: MaterialTint3D(color: Scene3DModel.color(color, 0xFFFF_FFFF), flags: flags)))
        }
        if entries.isEmpty { return nil }
    }

    static func pattern(_ name: String) -> String {
        let trimmed = String(name.prefix(maxNameLength))
        if trimmed == "*" { return "*" }
        if trimmed.hasSuffix(".*") { return GlyphMaterial3D.materialKey(String(trimmed.dropLast(2))) + ".*" }
        return GlyphMaterial3D.materialKey(trimmed)
    }

    func tint(for key: String) -> MaterialTint3D {
        var best = MaterialTint3D.none
        var rank = -1
        for entry in entries {
            if entry.pattern == key { return entry.tint }
            let score: Int
            if entry.pattern == "*" {
                score = 0
            } else if entry.pattern.hasSuffix(".*"), MeshFilter3D.matches(entry.pattern, key) {
                score = entry.pattern.count
            } else {
                continue
            }
            if score > rank {
                rank = score
                best = entry.tint
            }
        }
        return best
    }
}
