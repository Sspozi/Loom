import LoomCore
import LoomSIMD

struct ParticlesSpec3D: Equatable {
    var count = 0
    var followCamera = false
    var at = F3.zero
    var area = F3(10, 4, 10)
    var velocityLow = F3.zero
    var velocityHigh = F3.zero
    var gravity = F3.zero
    var wind: Float = 0
    var drag: Float = 0
    var wander: Float = 0
    var life = SIMD2<Float>(2, 2)
    var cycle = SIMD2<Float>(0, 0)
    var size = SIMD2<Float>(0.12, 0.12)
    var stretch: Float = 0
    var colorStart: UInt32 = 0xFFFF_FFFF
    var colorEnd: UInt32 = 0xFFFF_FFFF
    var glyphs: [UInt8] = Array("*".utf8)
    var spin = SIMD2<Float>(0, 0)
    var collide = false
    var bounce: Float = 0
    var splashGlyphs: [UInt8] = []
    var splashCount = 0
    var splashSize: Float = 0.12
    var splashLife: Float = 0.16
    var rings: Float = 0
    var farFade: Float = 0
    var lit = true
    var seed: UInt32 = 1

    static let maxCount = 20000
    static let maxSystems = 48
    static let maxCandidates = 256

    static func budget(_ trust: LoomTrust) -> Int {
        switch trust {
        case .untrusted: return 3000
        case .user: return 8000
        case .app: return 20000
        }
    }

    static func range(_ v: Value?, _ fallback: SIMD2<Float>, _ bounds: ClosedRange<Float>) -> SIMD2<Float> {
        if let l = v?.asList, l.count >= 2 {
            let a = Scene3DModel.float(l[0], fallback.x).clamped(bounds), b = Scene3DModel.float(l[1], fallback.y).clamped(bounds)
            return SIMD2(min(a, b), max(a, b))
        }
        if let d = v?.asDouble, d.isFinite { let f = Float(d).clamped(bounds); return SIMD2(f, f) }
        return fallback
    }

    static func vector(_ v: Value?, _ fallback: F3, limit: Float) -> F3 {
        if let d = v?.asDouble, d.isFinite { return F3(0, Float(d).clamped(-limit...limit), 0) }
        return Scene3DModel.vec(v, fallback).clamped(lowerBound: F3(repeating: -limit), upperBound: F3(repeating: limit))
    }

    init(_ value: Value?, codes: GlyphCodes3D = .ascii) {
        guard case let .record(r)? = value else { return }
        count = Int(Scene3DModel.float(r["count"], 0).clamped(0...Float(Self.maxCount)))
        followCamera = r["follow"]?.asString == "camera"
        at = Self.vector(r["at"], .zero, limit: 1000)
        if let d = r["area"]?.asDouble, d.isFinite { area = F3(repeating: Float(d).clamped(0.1...200)) } else { area = Scene3DModel.vec(r["area"], area).clamped(lowerBound: F3(repeating: 0.1), upperBound: F3(repeating: 200)) }
        if let l = r["velocity"]?.asList, l.count == 2, l[0].asList != nil {
            let a = Self.vector(l[0], .zero, limit: 200), b = Self.vector(l[1], .zero, limit: 200)
            velocityLow = simd_min(a, b); velocityHigh = simd_max(a, b)
        } else {
            velocityLow = Self.vector(r["velocity"], .zero, limit: 200); velocityHigh = velocityLow
        }
        gravity = Self.vector(r["gravity"], .zero, limit: 100)
        wind = Scene3DModel.float(r["wind"], 0).clamped(0...4)
        drag = Scene3DModel.float(r["drag"], 0).clamped(0...20)
        wander = Scene3DModel.float(r["wander"], 0).clamped(0...10)
        life = Self.range(r["life"], life, 0.02...60)
        cycle = Self.range(r["cycle"], life, 0.02...120)
        cycle = simd_max(cycle, life)
        size = Self.range(r["size"], size, 0.005...5)
        if let l = r["size"]?.asList, l.count >= 2 {
            size = SIMD2(Scene3DModel.float(l[0], 0.12).clamped(0.005...5), Scene3DModel.float(l[1], 0.12).clamped(0...5))
        }
        stretch = Scene3DModel.float(r["stretch"], 0).clamped(0...1)
        if let l = r["color"]?.asList, l.count >= 2 {
            colorStart = Scene3DModel.color(l[0], colorStart); colorEnd = Scene3DModel.color(l[1], colorStart)
        } else {
            colorStart = Scene3DModel.color(r["color"], colorStart); colorEnd = colorStart
        }
        let g = codes.codes(r["glyphs"]?.asString ?? "*").filter { $0 > 32 }
        glyphs = g.isEmpty ? Array("*".utf8) : g
        spin = Self.range(r["spin"], .zero, -40...40)
        collide = r["collide"]?.isTruthy ?? false
        bounce = Scene3DModel.float(r["bounce"], 0).clamped(0...1)
        if let s = r["splash"] {
            if case let .record(sr) = s {
                splashGlyphs = codes.codes(sr["glyphs"]?.asString ?? ".,'").filter { $0 > 32 }
                splashCount = Int(Scene3DModel.float(sr["count"], 1).clamped(1...3))
                splashSize = Scene3DModel.float(sr["size"], 0.12).clamped(0.01...2)
                splashLife = Scene3DModel.float(sr["life"], 0.16).clamped(0.02...2)
            } else if let glyphs = s.asString {
                splashGlyphs = codes.codes(glyphs).filter { $0 > 32 }
                splashCount = 1
            } else if s.isTruthy {
                splashGlyphs = Array(".,'".utf8)
                splashCount = 1
            }
            if splashGlyphs.isEmpty { splashCount = 0 }
        }
        rings = Scene3DModel.float(r["rings"], 0).clamped(0...1)
        farFade = Scene3DModel.float(r["farFade"], 0).clamped(0...1)
        lit = r["lit"]?.isTruthy ?? true
        seed = UInt32(truncatingIfNeeded: Int(Scene3DModel.float(r["seed"], 1)))
    }

    var hasSplashes: Bool { collide && splashCount > 0 }

    func bounds(centre: F3, windVelocity: F3) -> (lo: F3, hi: F3) {
        if followCamera { return (centre - F3(repeating: 1000), centre + F3(repeating: 1000)) }
        let speed = max(simd_length(velocityLow), simd_length(velocityHigh)) + simd_length(windVelocity) * wind
        let reach = min(1000, speed * life.y + 0.5 * simd_length(gravity) * life.y * life.y + wander * life.y + max(size.x, size.y))
        let half = area * 0.5 + F3(repeating: reach)
        return (centre - half, centre + half)
    }
}

struct ParticlesGPU {
    var box = F4.zero
    var boxSize = F4.zero
    var velocityLow = F4.zero
    var velocityHigh = F4.zero
    var accel = F4.zero
    var life = F4.zero
    var size = F4.zero
    var colorStart = F4.zero
    var colorEnd = F4.zero
    var spin = F4.zero
    var grid = F4.zero
    var wind = F4.zero
    var codes = SIMD4<UInt32>(repeating: 0)
    var splashCodes = SIMD4<UInt32>(repeating: 0)
    var counts = SIMD4<UInt32>(repeating: 0)

    static func pack(_ glyphs: [UInt8]) -> SIMD4<UInt32> {
        var codes = SIMD4<UInt32>(repeating: 0)
        for (k, g) in glyphs.prefix(16).enumerated() { codes[k >> 2] |= UInt32(g) << UInt32((k & 3) * 8) }
        return codes
    }

    init() {}

    init(_ p: ParticlesSpec3D, count: Int, centre: F3, windVelocity: F3, heights: ParticleHeights3D?) {
        let span = p.followCamera ? max(p.area.x, p.area.z) : 0
        box = F4(centre, p.followCamera ? 1 : 0)
        boxSize = F4(p.area, span)
        velocityLow = F4(p.velocityLow, p.drag)
        velocityHigh = F4(p.velocityHigh, 0)
        accel = F4(p.gravity, p.wander)
        life = F4(p.life.x, p.life.y, p.cycle.x, p.cycle.y)
        size = F4(p.size.x, p.size.y, p.stretch, p.farFade)
        colorStart = F4(Scene3DModel.rgb(p.colorStart), p.lit ? 1 : 0)
        colorEnd = F4(Scene3DModel.rgb(p.colorEnd), p.bounce)
        spin = F4(p.spin.x, p.spin.y, p.splashSize, p.splashLife)
        grid = F4(heights?.origin.x ?? 0, heights?.origin.y ?? 0, heights?.cell ?? 1, p.collide && heights != nil ? 1 : 0)
        wind = F4(windVelocity * p.wind, 0)
        codes = Self.pack(p.glyphs)
        splashCodes = Self.pack(p.splashGlyphs)
        counts = SIMD4(UInt32(min(16, p.glyphs.count)), UInt32(count), UInt32(p.hasSplashes ? p.splashCount : 0) | UInt32(min(16, p.splashGlyphs.count)) << 8, p.seed)
    }
}

final class ParticleHeights3D {
    static let side = 48
    private(set) var origin = SIMD2<Float>(0, 0)
    private(set) var cell: Float = 1
    private var builtAt: Double = -10
    private var builtCenter = SIMD2<Float>(.infinity, .infinity)
    private(set) var heights = [Float](repeating: 0, count: side * side)

    func update(scene: Scene3DModel, center: SIMD2<Float>, extent: Float) -> Bool {
        let size = max(0.05, extent * 2 / Float(Self.side))
        guard simd_length(center - builtCenter) > size * 2 || abs(size - cell) > 1e-4 || scene.time - builtAt > 0.25 || scene.time < builtAt else { return false }
        rebuild(scene: scene, center: center, cell: size)
        builtAt = scene.time
        builtCenter = center
        return true
    }

    func rebuild(scene: Scene3DModel, center: SIMD2<Float>, cell: Float) {
        self.cell = cell
        let span = cell * Float(Self.side)
        origin = ((center - span / 2) / cell).rounded(.down) * cell
        let terrain = scene.terrainNode(nil)
        for j in 0..<Self.side {
            for i in 0..<Self.side {
                let x = origin.x + (Float(i) + 0.5) * cell, z = origin.y + (Float(j) + 0.5) * cell
                heights[j * Self.side + i] = terrain.flatMap { scene.terrainSurface($0, x: x, z: z)?.point.y } ?? 0
            }
        }
        for n in scene.nodes where n.hasBounds && n.shown && n.castShadow && (n.kind == .mesh || n.kind == .model || n.kind == .voxels) {
            if n.parent >= 0, scene.nodes[n.parent].kind == .terrain { continue }
            guard n.hi.y - n.lo.y < 30, n.lo.y < 6, n.hi.x > origin.x, n.hi.z > origin.y, n.lo.x < origin.x + span, n.lo.z < origin.y + span else { continue }
            let i0 = max(0, Int(((n.lo.x - origin.x) / cell).rounded(.down))), i1 = min(Self.side - 1, Int(((n.hi.x - origin.x) / cell).rounded(.down)))
            let j0 = max(0, Int(((n.lo.z - origin.y) / cell).rounded(.down))), j1 = min(Self.side - 1, Int(((n.hi.z - origin.y) / cell).rounded(.down)))
            guard i0 <= i1, j0 <= j1 else { continue }
            for j in j0...j1 {
                for i in i0...i1 where heights[j * Self.side + i] < n.hi.y { heights[j * Self.side + i] = n.hi.y }
            }
        }
    }

    func height(_ x: Float, _ z: Float) -> Float {
        let i = min(Self.side - 1, max(0, Int(((x - origin.x) / cell).rounded(.down))))
        let j = min(Self.side - 1, max(0, Int(((z - origin.y) / cell).rounded(.down))))
        return heights[j * Self.side + i]
    }
}
