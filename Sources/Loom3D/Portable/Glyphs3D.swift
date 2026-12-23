import Foundation
import LoomCore
import LoomSIMD

struct GlyphGPU {
    var cellFillGrain = F4.zero
    var countSparseInk = F4.zero
    var codes = SIMD4<UInt32>(repeating: 0)
    var extra = F4.zero
    var live = F4.zero
}

struct GlyphMaterial3D: Hashable {
    var glyphs: [UInt8]
    var cell: SIMD2<Float>
    var fill: Float
    var grain: Float
    var sparse: Float
    var ink: Float
    var water = false
    var ripples: [String] = []
    var weight = 0
    var inkFloor: Float = 0
    var cutout: Float = 0
    var live = LiveGlyphs3D()
    var variants: [Variant] = []

    struct Variant: Hashable {
        var key: String
        var glyph: GlyphMaterial3D
    }

    static let maxVariants = 32

    static func materialKey(_ name: String) -> String { ModelMaterial3D.key(name) }

    static let weights = ["regular": 0, "bold": 1, "heavy": 2]

    struct Alphabet {
        let glyphs: String
        let scale: Float
        let fill: Float
        let sparse: Float
    }

    static let maxGlyphs = 16
    static let maxPerScene = 128
    static let baseCell = SIMD2<Float>(0.105, 0.15)
    static let alphabets: [String: Alphabet] = [
        "stone": Alphabet(glyphs: "##ooo+++::", scale: 1, fill: 0.08, sparse: 0),
        "foliage": Alphabet(glyphs: "//\\\\Y", scale: 1.35, fill: 0.045, sparse: 0.28),
        "cloth": Alphabet(glyphs: "======+++", scale: 0.62, fill: 0.08, sparse: 0),
        "metal": Alphabet(glyphs: "===##", scale: 0.62, fill: 0.08, sparse: 0),
        "soil": Alphabet(glyphs: "..,,::'`-~", scale: 1, fill: 0.07, sparse: 0.3),
        "wood": Alphabet(glyphs: "==-=-=|:", scale: 1, fill: 0.08, sparse: 0),
        "skin": Alphabet(glyphs: "::..o", scale: 0.62, fill: 0.3, sparse: 0.15),
    ]

    static func printable(_ s: String) -> [UInt8] {
        Array(s.utf8.filter { $0 >= 32 && $0 < 127 }.prefix(maxGlyphs))
    }

    init(_ record: LoomRecord?, codes: GlyphCodes3D = .ascii) {
        let name = record?["alphabet"]?.asString ?? "stone"
        let preset = Self.alphabets[name]
        var glyphs = preset.map { Self.printable($0.glyphs) } ?? codes.codes(name)
        if glyphs.isEmpty || !glyphs.contains(where: { $0 != 32 }) { glyphs = Self.printable(Self.alphabets["stone"]!.glyphs) }
        self.glyphs = glyphs
        let scale = Scene3DModel.float(record?["scale"], 1).clamped(0.05...20)
        cell = Self.baseCell * (preset?.scale ?? 1) * scale
        fill = Scene3DModel.float(record?["fill"], preset?.fill ?? 0.08).clamped(0...1)
        grain = Scene3DModel.float(record?["grain"], 0.3).clamped(0...1)
        sparse = preset?.sparse ?? 0
        ink = Scene3DModel.float(record?["ink"], 1.35).clamped(0.5...4)
        weight = Self.weights[record?["weight"]?.asString ?? "regular"] ?? 0
        inkFloor = Scene3DModel.float(record?["inkFloor"], 0).clamped(0...1)
        cutout = Scene3DModel.float(record?["cutout"], 0).clamped(0...1)
        live = LiveGlyphs3D(record?["live"])
        if let record, case let .record(map)? = record["alphabets"] {
            var base: [String: Value] = [:]
            for key in record.keys where key != "alphabets" && key != "case" { base[key] = record[key] }
            let names = map.keys.sorted()
            #if DEBUG
            if names.count > Self.maxVariants {
                print("Loom3D: .glyphs(alphabets:) uses at most \(Self.maxVariants) materials, got \(names.count); dropped: \(names.dropFirst(Self.maxVariants).joined(separator: ", "))")
            }
            #endif
            for name in names.prefix(Self.maxVariants) {
                var fields = base
                if case let .record(over)? = map[name] {
                    for key in over.keys { fields[key] = over[key] }
                } else if let alphabet = map[name]?.asString {
                    fields["alphabet"] = .string(alphabet)
                } else {
                    #if DEBUG
                    print("Loom3D: .glyphs(alphabets:) entry \"\(name)\" is neither an alphabet nor a record; it uses the base alphabet")
                    #endif
                    continue
                }
                variants.append(Variant(key: Self.materialKey(name), glyph: GlyphMaterial3D(LoomRecord(fields), codes: codes)))
            }
        }
    }

    func glyph(forMaterial key: String) -> GlyphMaterial3D? {
        variants.first { $0.key == key }?.glyph
    }

    init(water record: LoomRecord?, codes: GlyphCodes3D = .ascii) {
        self.init(record.map { r -> LoomRecord in
            var fields: [String: Value] = [:]
            for key in r.keys { fields[key] = r[key] }
            if fields["alphabet"] == nil { fields["alphabet"] = .string("-") }
            if fields["ink"] == nil { fields["ink"] = .double(1) }
            return LoomRecord(fields)
        } ?? LoomRecord(["alphabet": .string("-"), "ink": .double(1)]), codes: codes)
        water = true
        cell = SIMD2<Float>(0.18, 0.22) * Scene3DModel.float(record?["scale"], 1).clamped(0.05...20)
        sparse = 0
        ripples = (record?["ripples"]?.asList ?? []).compactMap { $0.asString }.filter { !$0.isEmpty }.prefix(Self.maxRipples).map { String($0.prefix(200)) }
    }

    static let maxRipples = 4

    var gpu: GlyphGPU {
        var codes = SIMD4<UInt32>(repeating: 0)
        for (k, g) in glyphs.prefix(Self.maxGlyphs).enumerated() {
            codes[k >> 2] |= UInt32(g) << UInt32((k & 3) * 8)
        }
        return GlyphGPU(cellFillGrain: F4(cell.x, cell.y, fill, grain), countSparseInk: F4(Float(glyphs.count), sparse, ink, Float(weight) + (water ? 4 : 0)), codes: codes, extra: F4(cutout, inkFloor, live.light, 0), live: live.gpu)
    }
}

struct LiveGlyphs3D: Hashable {
    var rate: Float = 0
    var motion: Float = 0
    var wind: Float = 0
    var light: Float = 0

    init() {}

    init(_ value: Value?) {
        guard let value, value != .null, value != .bool(false) else { return }
        rate = 0.15
        motion = 1
        wind = 1
        guard case let .record(r) = value else { return }
        rate = Scene3DModel.float(r["rate"], rate).clamped(0...20)
        motion = Scene3DModel.float(r["motion"], motion).clamped(0...20)
        wind = Scene3DModel.float(r["wind"], wind).clamped(0...20)
        light = Scene3DModel.float(r["light"], 0).clamped(0...20)
    }

    var enabled: Bool { rate > 0 || motion > 0 || wind > 0 || light > 0 }
    var gpu: F4 { F4(rate, motion, wind, enabled ? 1 : 0) }
}

final class GlyphCodes3D {
    static let ascii = GlyphCodes3D(extended: false)
    static let firstExtended = 128
    let extended: Bool
    private(set) var scalars: [UInt32] = []
    private var assigned: [UInt32: UInt8] = [:]
    private(set) var dropped = 0

    init(extended: Bool = true) {
        self.extended = extended
    }

    func codes(_ s: String, limit: Int = GlyphMaterial3D.maxGlyphs) -> [UInt8] {
        var out: [UInt8] = []
        var scanned = 0
        for scalar in s.unicodeScalars {
            scanned += 1
            if out.count >= limit || scanned > LoomGlyphScalars.maxScanned { break }
            let v = scalar.value
            if LoomGlyphScalars.isASCII(v) {
                out.append(UInt8(v))
                continue
            }
            guard extended, LoomGlyphScalars.allowed(v) else { continue }
            if let code = assigned[v] {
                out.append(code)
                continue
            }
            guard scalars.count < LoomGlyphScalars.maxPerScene else {
                dropped += 1
                #if DEBUG
                if dropped == 1 { print("Loom3D: a scene draws at most \(LoomGlyphScalars.maxPerScene) distinct non-ASCII glyphs; U+\(String(v, radix: 16, uppercase: true)) and later ones are left out") }
                #endif
                continue
            }
            let code = UInt8(Self.firstExtended + scalars.count)
            assigned[v] = code
            scalars.append(v)
            out.append(code)
        }
        return out
    }
}

struct GrassCard {
    var x: Float
    var y: Float
    var z: Float
    var height: Float
    var color: UInt32
    var glyph: UInt32
}

final class GlyphGrass3D {
    static let defaultGlyphs = "/\\|"
    static let defaultColors: [UInt32] = [0x4A8A5F, 0x5AA37A, 0x40734C]
    static let maxShapes = 64
    let spec: Value
    let cards: [GrassCard]
    let lo: F3
    let hi: F3
    let sway: Float
    let weight: Int
    let push: [String]
    let pushRadius: Float
    let live: LiveGlyphs3D
    let liveCodes: SIMD4<UInt32>
    let glyphCount: Int
    var upload: AnyObject?

    static func cardBudget(_ trust: LoomTrust) -> Int {
        switch trust {
        case .untrusted: return 20_000
        case .user: return 80_000
        case .app: return 250_000
        }
    }

    init(spec: Value, budget: Int, codes: GlyphCodes3D = .ascii) {
        self.spec = spec
        let r: LoomRecord
        if case let .record(rec) = spec { r = rec } else { r = LoomRecord([:]) }
        let area = r["area"]?.asList ?? []
        let width = Scene3DModel.float(area.first, 10).clamped(0.1...1000)
        let depth = Scene3DModel.float(area.count > 1 ? area[1] : area.first, width).clamped(0.1...1000)
        let density = Scene3DModel.float(r["density"], 8).clamped(0...400)
        let height = Scene3DModel.float(r["height"], 0.35).clamped(0.02...10)
        sway = Scene3DModel.float(r["sway"], 1).clamped(0...4)
        weight = GlyphMaterial3D.weights[r["weight"]?.asString ?? "regular"] ?? 0
        push = (r["push"]?.asList ?? []).compactMap { $0.asString }.filter { !$0.isEmpty }.prefix(4).map { String($0.prefix(200)) }
        pushRadius = Scene3DModel.float(r["pushRadius"], 1).clamped(0.1...10)
        live = LiveGlyphs3D(r["live"])
        let patches = Scene3DModel.float(r["patches"], 0.35).clamped(0...0.95)
        let seed = UInt32(truncatingIfNeeded: Int(Scene3DModel.float(r["seed"], 1)))
        var glyphs = codes.codes(r["glyphs"]?.asString ?? Self.defaultGlyphs).filter { $0 > 32 }
        if glyphs.isEmpty { glyphs = Array(Self.defaultGlyphs.utf8) }
        var packed = SIMD4<UInt32>(repeating: 0)
        for (k, g) in glyphs.prefix(16).enumerated() { packed[k >> 2] |= UInt32(g) << UInt32((k & 3) * 8) }
        liveCodes = packed
        glyphCount = min(16, glyphs.count)
        var colors = (r["colors"]?.asList ?? []).prefix(8).map { Scene3DModel.color($0, 0xFF5F_8A4A) }
        if colors.isEmpty { colors = Self.defaultColors.map { Scene3DModel.color(.int(Int($0)), 0xFF5F_8A4A) } }
        let holes: [F3] = (r["holes"]?.asList ?? []).prefix(Self.maxShapes).compactMap { v in
            guard let l = v.asList, l.count >= 3 else { return nil }
            return F3(Scene3DModel.float(l[0], 0), Scene3DModel.float(l[1], 0), max(0, Scene3DModel.float(l[2], 0)))
        }
        let paths: [(SIMD2<Float>, SIMD2<Float>, Float)] = (r["paths"]?.asList ?? []).prefix(Self.maxShapes).compactMap { v in
            guard let l = v.asList, l.count >= 5 else { return nil }
            return (SIMD2(Scene3DModel.float(l[0], 0), Scene3DModel.float(l[1], 0)), SIMD2(Scene3DModel.float(l[2], 0), Scene3DModel.float(l[3], 0)), max(0, Scene3DModel.float(l[4], 0)))
        }
        let cap = max(0, budget)
        var step = density > 0 ? 1 / density.squareRoot() : 0
        if step > 0, Double(width / step) * Double(depth / step) > Double(cap) * 4 {
            step = (width * depth / Float(cap * 4)).squareRoot()
        }
        var out: [GrassCard] = []
        if step > 0, cap > 0 {
            let nx = Int(width / step), nz = Int(depth / step)
            out.reserveCapacity(min(cap, nx * nz))
            func hash(_ x: Int, _ z: Int, _ salt: UInt32) -> UInt32 {
                var h = UInt32(truncatingIfNeeded: x) &* 0x8DA6_B343 &+ UInt32(truncatingIfNeeded: z) &* 0xD816_3841 &+ (seed ^ salt) &* 0xCB1A_B31F
                h ^= h >> 15; h = h &* 0x2C1B_3C6D; h ^= h >> 12; h = h &* 0x297A_2D39; h ^= h >> 15
                return h
            }
            func unit(_ h: UInt32) -> Float { Float(h & 0xFFFF) / 65535 }
            func noise(_ x: Float, _ z: Float) -> Float {
                let ix = Int(x.rounded(.down)), iz = Int(z.rounded(.down))
                let fx = x - Float(ix), fz = z - Float(iz)
                let sx = fx * fx * (3 - 2 * fx), sz = fz * fz * (3 - 2 * fz)
                let a = unit(hash(ix, iz, 77)), b = unit(hash(ix + 1, iz, 77)), c = unit(hash(ix, iz + 1, 77)), d = unit(hash(ix + 1, iz + 1, 77))
                return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sz
            }
            outer: for iz in 0..<nz {
                for ix in 0..<nx {
                    let h = hash(ix, iz, 1)
                    let x = -width / 2 + (Float(ix) + unit(h)) * step
                    let z = -depth / 2 + (Float(iz) + unit(h >> 16)) * step
                    let edge = 0.85 + 0.3 * unit(hash(ix, iz, 5))
                    if patches > 0, noise(x / 3, z / 3) * 0.7 + noise(x / 1.1 + 31, z / 1.1 + 17) * 0.3 < patches { continue }
                    if holes.contains(where: { simd_length(SIMD2(x - $0.x, z - $0.y)) < $0.z * edge }) { continue }
                    if paths.contains(where: { a, b, w in
                        let p = SIMD2(x, z), ab = b - a
                        let t = simd_dot(ab, ab) > 0 ? (simd_dot(p - a, ab) / simd_dot(ab, ab)).clamped(0...1) : 0
                        return simd_length(p - (a + ab * t)) < w / 2 * edge
                    }) { continue }
                    let g = hash(ix, iz, 9)
                    let tint = 0.8 + 0.35 * unit(g >> 16)
                    let base = colors[Int(g >> 8) % colors.count]
                    let shaded = UInt32(min(255, Float(base & 255) * tint)) | UInt32(min(255, Float((base >> 8) & 255) * tint)) << 8 | UInt32(min(255, Float((base >> 16) & 255) * tint)) << 16 | 0xFF00_0000
                    out.append(GrassCard(x: x, y: 0, z: z, height: height * (0.65 + 0.7 * unit(hash(ix, iz, 3))), color: shaded,
                                         glyph: UInt32(glyphs[Int(g & 0xFF) % glyphs.count]) | (g & 0xFF00_0000)))
                    if out.count >= cap { break outer }
                }
            }
        }
        cards = out
        lo = F3(-width / 2 - height, 0, -depth / 2 - height)
        hi = F3(width / 2 + height, height * 1.4, depth / 2 + height)
    }
}

final class DustPuffs3D {
    struct Particle {
        var origin: F3
        var velocity: F3
        var born: Double
        var life: Float
        var size: Float
        var glyph: UInt8
        var color: UInt32
    }

    static let capacity = 384
    static let perPuff = 6
    static let glyphs = Array(".:'o*~".utf8)
    private(set) var particles: [Particle] = []
    private var next = 0
    private var spawned: UInt32 = 0
    private(set) var lastDeath: Double = -1

    func spawn(at point: F3, color: UInt32, time: Double) {
        for k in 0..<Self.perPuff {
            spawned &+= 1
            var h = spawned &* 0x9E37_79B9
            h ^= h >> 15; h = h &* 0x2C1B_3C6D; h ^= h >> 12
            func unit(_ shift: UInt32) -> Float { Float((h >> shift) & 0xFF) / 255 }
            let angle = (Float(k) + unit(0) * 0.8) * (2 * .pi / Float(Self.perPuff))
            let speed = 0.35 + unit(8) * 0.35
            let p = Particle(origin: point + F3(cos(angle), 0, sin(angle)) * 0.06,
                             velocity: F3(cos(angle) * speed, 0.45 + unit(16) * 0.35, sin(angle) * speed),
                             born: time, life: 0.45 + unit(24) * 0.3, size: 0.13 + unit(4) * 0.08,
                             glyph: Self.glyphs[Int(h % UInt32(Self.glyphs.count))], color: color)
            if particles.count < Self.capacity {
                particles.append(p)
            } else {
                particles[next] = p
                next = (next + 1) % Self.capacity
            }
            lastDeath = max(lastDeath, time + Double(p.life))
        }
    }

    func alive(at time: Double) -> Bool { !particles.isEmpty && time < lastDeath }

    func cards(at time: Double, into out: inout [GrassCard]) {
        out.removeAll(keepingCapacity: true)
        guard alive(at: time) else { return }
        for p in particles {
            let t = Float(time - p.born)
            guard t >= 0, t < p.life else { continue }
            let k = t / p.life
            let size = p.size * (1 - k * k)
            guard size > 0.015 else { continue }
            let spread = (1 - exp(-3 * t)) / 3
            let pos = p.origin + F3(p.velocity.x * spread, p.velocity.y * t - 0.9 * t * t, p.velocity.z * spread)
            out.append(GrassCard(x: pos.x, y: max(p.origin.y, pos.y) - size * 0.3, z: pos.z, height: size, color: p.color, glyph: UInt32(p.glyph)))
        }
    }
}

struct SwaySpec3D: Equatable {
    var wind = true
    var push: [String] = []
    var radius: Float = 1.2
    var stiffness: Float = 6
    var damping: Float = 0.6
    var amount: Float = 1
    var kick: Value = .null

    static let maxPush = 8

    init?(_ value: Value?) {
        guard let value, value != .null, value != .bool(false) else { return nil }
        guard case let .record(r) = value else { return }
        if let w = r["wind"] { wind = w.isTruthy }
        push = (r["push"]?.asList ?? []).compactMap { $0.asString }.filter { !$0.isEmpty }.prefix(Self.maxPush).map { String($0.prefix(200)) }
        radius = Scene3DModel.float(r["radius"], 1.2).clamped(0.05...20)
        stiffness = Scene3DModel.float(r["stiffness"], 6).clamped(0.5...40)
        damping = Scene3DModel.float(r["damping"], 0.6).clamped(0...2)
        amount = Scene3DModel.float(r["amount"], 1).clamped(0...4)
        kick = r["kick"] ?? .null
    }
}

struct SwayState3D {
    var tilt = SIMD2<Float>.zero
    var velocity = SIMD2<Float>.zero
    var kick: Value = .null
    var kicks: UInt32 = 0
    var active = false

    static let maxTilt: Float = 1.2

    var matrix: M4 {
        let angle = simd_length(tilt)
        guard angle > 1e-5 else { return M3D.identity }
        let axis = simd_normalize(F3(tilt.y, 0, -tilt.x))
        var m = M4(simd_quatf(angle: angle, axis: axis))
        let squash = min(0.2, angle * 0.15)
        m.columns.0 *= 1 + squash * 0.5
        m.columns.1 *= 1 - squash
        m.columns.2 *= 1 + squash * 0.5
        return m
    }

    mutating func step(target: SIMD2<Float>, spec: SwaySpec3D, dt: Float) {
        let steps = min(8, max(1, Int((dt * 120).rounded(.up))))
        let h = dt / Float(steps)
        let w = spec.stiffness
        for _ in 0..<steps {
            let a = (target - tilt) * (w * w) - velocity * (2 * spec.damping * w)
            velocity += a * h
            tilt += velocity * h
        }
        let angle = simd_length(tilt)
        if angle > Self.maxTilt { tilt *= Self.maxTilt / angle }
    }
}

struct GrassLiveGPU {
    var rates = F4.zero
    var codes = SIMD4<UInt32>(repeating: 0)
}

struct MeshFilter3D: Equatable {
    var hide: [String] = []
    var show: [String] = []

    static let maxPatterns = 64

    init?(_ value: Value?) {
        guard case let .record(r)? = value else { return nil }
        func patterns(_ v: Value?) -> [String] {
            (v?.asList ?? (v.flatMap { $0.asString }.map { [Value.string($0)] } ?? [])).compactMap { $0.asString?.lowercased() }.filter { !$0.isEmpty }.prefix(Self.maxPatterns).map { String($0.prefix(200)) }
        }
        hide = patterns(r["hide"])
        show = patterns(r["show"])
        if hide.isEmpty && show.isEmpty { return nil }
    }

    static func matches(_ pattern: String, _ name: String) -> Bool {
        if pattern == "*" { return true }
        if pattern.hasSuffix(".*") { return name.hasPrefix(String(pattern.dropLast())) || name == String(pattern.dropLast(2)) }
        return name == pattern
    }

    func hides(_ name: String) -> Bool {
        let key = name.lowercased()
        guard hide.contains(where: { Self.matches($0, key) }) else { return false }
        return !show.contains(where: { Self.matches($0, key) })
    }
}
