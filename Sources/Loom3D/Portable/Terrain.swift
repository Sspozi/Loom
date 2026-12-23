import Loom3DPhysics
import LoomCore
import LoomSIMD

struct TerrainNoise {
    let seed: UInt32
    let amplitude: Float
    let scale: Float
    let octaves: Int

    private func lattice(_ x: Int, _ z: Int) -> Float {
        var bits = seed ^ (UInt32(truncatingIfNeeded: x) &* 0x9E3779B1) ^ (UInt32(truncatingIfNeeded: z) &* 0x85EBCA77)
        bits ^= bits >> 16
        bits &*= 0x7FEB352D
        bits ^= bits >> 15
        bits &*= 0x846CA68B
        bits ^= bits >> 16
        return Float(bits >> 8) * (1 / 16777216)
    }

    func height(_ x: Float, _ z: Float) -> Float {
        var u = x / scale, v = z / scale
        var sum: Float = 0, total: Float = 0, weight: Float = 1
        for _ in 0..<octaves {
            let i = Int(u.rounded(.down)), j = Int(v.rounded(.down))
            let a = TerrainGrid.ease(u - Float(i)), b = TerrainGrid.ease(v - Float(j))
            let p = lattice(i, j), q = lattice(i, j + 1)
            let near = p + (lattice(i + 1, j) - p) * a
            let far = q + (lattice(i + 1, j + 1) - q) * a
            sum += (near + (far - near) * b) * weight
            total += weight
            weight *= 0.5
            u *= 2
            v *= 2
        }
        return (sum / total) * amplitude
    }

    func heights(width: Int, depth: Int, cell: Float) -> [Float] {
        let columns = width + 1
        let coordinates = (0...width).map { Float($0) * cell / scale }
        var heights = Array(repeating: Float(0), count: columns * (depth + 1))
        var near = Array(repeating: Float(0), count: columns), far = near
        var cells = Array(repeating: 0, count: columns)
        var fractions = Array(repeating: Float(0), count: columns)
        var total: Float = 0, weight: Float = 1, frequency: Float = 1
        for _ in 0..<octaves {
            for x in 0...width {
                let u = coordinates[x] * frequency, i = Int(u.rounded(.down))
                cells[x] = i
                fractions[x] = TerrainGrid.ease(u - Float(i))
            }
            func interpolate(_ j: Int, into row: inout [Float]) {
                var last = -1, p: Float = 0, delta: Float = 0
                for x in 0...width {
                    let i = cells[x]
                    if i != last {
                        p = lattice(i, j)
                        delta = lattice(i + 1, j) - p
                        last = i
                    }
                    row[x] = p + delta * fractions[x]
                }
            }
            var previous = -2
            for z in 0...depth {
                let v = (Float(z) * cell / scale) * frequency, j = Int(v.rounded(.down))
                if j != previous {
                    if j == previous + 1 { swap(&near, &far) }
                    else { interpolate(j, into: &near) }
                    interpolate(j + 1, into: &far)
                    previous = j
                }
                let b = TerrainGrid.ease(v - Float(j)), start = z * columns
                for x in 0...width {
                    heights[start + x] += (near[x] + (far[x] - near[x]) * b) * weight
                }
            }
            total += weight
            weight *= 0.5
            frequency *= 2
        }
        for i in heights.indices { heights[i] = (heights[i] / total) * amplitude }
        return heights
    }
}

struct TerrainGrid {
    enum Source {
        case flat(Float)
        case grid([Value])
        case noise(TerrainNoise)
    }

    static let chunkSide = P3HeightSamples.patchSide
    let width: Int
    let depth: Int
    let cell: Float
    let step: Float
    let blocks: Bool
    let source: Source
    let stops: [(height: Float, rgb: F3)]
    let steep: F3?
    var samples: P3HeightSamples?

    static func bounded(_ value: Value?, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
        guard let d = value?.asDouble, d.isFinite else { return fallback }
        return max(range.lowerBound, min(range.upperBound, d))
    }

    init(_ record: LoomRecord, trust: LoomTrust, prepare: Bool = true) {
        let limit = Double(LoomTerrainLimits.cells(trust))
        let height = record["height"]?.asRecord
        let rows = height?["_0"]?.asList
        let dims = record["size"]?.asList
        func dimension(_ index: Int, _ samples: Int?) -> Int {
            let fallback = min(limit, Double(max(1, (samples ?? 33) - 1)))
            return Int(Self.bounded(dims.flatMap { index < $0.count ? $0[index] : nil }, fallback, 1...limit))
        }
        width = dimension(0, rows?.first?.asList?.count)
        depth = dimension(1, rows?.count)
        cell = Float(Self.bounded(record["cell"], 1, LoomTerrainLimits.spacing))
        step = Float(Self.bounded(record["step"], 0.5, LoomTerrainLimits.spacing))
        blocks = record["style"]?.asString == "blocks"
        switch height?["case"]?.asString {
        case "grid": source = .grid(rows ?? [])
        case "noise":
            let seed = Int32(Self.bounded(height?["seed"], 0, Double(Int32.min)...Double(Int32.max)))
            source = .noise(TerrainNoise(seed: UInt32(bitPattern: seed),
                amplitude: Float(Self.bounded(height?["amplitude"], 1, LoomTerrainLimits.amplitude)),
                scale: Float(Self.bounded(height?["scale"], 16, LoomTerrainLimits.wavelength)),
                octaves: Int(Self.bounded(height?["octaves"], 4, 1...8))))
        default: source = .flat(Float(Self.bounded(height?["_0"], 0, LoomTerrainLimits.elevation)))
        }
        var colors: [Float: F3] = [:]
        for stop in (record["colors"]?.asList ?? []).prefix(LoomTerrainLimits.stops) {
            guard let pair = stop.asList, pair.count == 2, let h = pair[0].asDouble, h.isFinite else { continue }
            colors[Float(Self.bounded(pair[0], 0, LoomTerrainLimits.elevation))] = Scene3DModel.rgb(Scene3DModel.color(pair[1], 0xFFFF_FFFF))
        }
        stops = colors.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        steep = record["steep"].map { Scene3DModel.rgb(Scene3DModel.color($0, 0xFFFF_FFFF)) }
        if prepare { useHeights(makeHeights()) }
    }

    var chunksX: Int { (width + Self.chunkSide - 1) / Self.chunkSide }
    var chunksZ: Int { (depth + Self.chunkSide - 1) / Self.chunkSide }
    var originX: Float { -Float(width) * cell * 0.5 }
    var originZ: Float { -Float(depth) * cell * 0.5 }

    static func ease(_ t: Float) -> Float { t * t * (3 - 2 * t) }

    var preparesInBackground: Bool {
        if case .flat = source { return false }
        return width * depth > 4096
    }

    func makeHeights() -> [Float] {
        let columns = width + 1
        let count = columns * (depth + 1)
        switch source {
        case let .flat(h): return Array(repeating: h, count: count)
        case let .noise(noise):
            return noise.heights(width: width, depth: depth, cell: cell)
        case let .grid(rows):
            var heights = [Float](repeating: 0, count: count)
            for (z, value) in rows.prefix(depth + 1).enumerated() {
                guard let row = value.asList else { continue }
                for (x, h) in row.prefix(columns).enumerated() {
                    heights[z * columns + x] = Float(Self.bounded(h, 0, LoomTerrainLimits.elevation))
                }
            }
            return heights
        }
    }

    mutating func useHeights(_ heights: [Float]) {
        guard heights.count == (width + 1) * (depth + 1) else { return }
        samples = P3HeightSamples(heights, columns: width + 1, rows: depth + 1, step: blocks ? step : 0)
    }

    func raw(_ x: Int, _ z: Int) -> Float {
        samples!.heights[z * (width + 1) + x]
    }

    func sample(_ x: Int, _ z: Int) -> Float {
        let h = raw(x, z)
        return blocks ? (h / step).rounded() * step : h
    }

    func point(_ x: Int, _ h: Float, _ z: Int) -> F3 {
        F3(originX + Float(x) * cell, h, originZ + Float(z) * cell)
    }

    func color(_ h: Float, up: Float) -> UInt32 {
        var rgb = stops.first?.rgb ?? F3(repeating: 1)
        if let first = stops.first, h > first.height {
            var prev = first
            for stop in stops.dropFirst() {
                if h <= stop.height {
                    rgb = prev.rgb + (stop.rgb - prev.rgb) * ((h - prev.height) / (stop.height - prev.height))
                    break
                }
                prev = stop
                rgb = stop.rgb
            }
        }
        if let steep { rgb += (steep - rgb) * Self.ease(max(0, min(1, (1 - up) * 2))) }
        let bytes = simd_clamp(rgb, .zero, F3(repeating: 1)) * Float(255) + F3(repeating: 0.5)
        return UInt32(bytes.x) | UInt32(bytes.y) << 8 | UInt32(bytes.z) << 16 | 0xFF00_0000
    }

    func coordinates(_ x: Float, _ z: Float) -> (Int, Int, Float, Float)? {
        let u = (x - originX) / cell, v = (z - originZ) / cell
        guard u >= 0, v >= 0, u <= Float(width), v <= Float(depth) else { return nil }
        let i = min(Int(u), width - 1), j = min(Int(v), depth - 1)
        return (i, j, u - Float(i), v - Float(j))
    }

    func surface(_ x: Float, _ z: Float) -> (height: Float, normal: F3)? {
        guard let (i, j, u, v) = coordinates(x, z) else { return nil }
        let a = sample(i, j)
        if blocks { return (a, F3(0, 1, 0)) }
        let b = sample(i + 1, j), c = sample(i, j + 1)
        if u + v <= 1 {
            return (a + (b - a) * u + (c - a) * v, simd_normalize(F3(a - b, cell, a - c)))
        }
        let d = sample(i + 1, j + 1)
        return (d + (c - d) * (1 - u) + (b - d) * (1 - v), simd_normalize(F3(c - d, cell, b - d)))
    }

    mutating func sculpt(x: Float, z: Float, radius: Float, amount: Float, transform: M4) -> Set<Int> {
        guard x.isFinite, z.isFinite, radius.isFinite, radius > 0, amount.isFinite, amount != 0 else { return [] }
        let up = transform.columns.1
        let scaleY = simd_length(F3(up.x, up.y, up.z))
        guard scaleY.isFinite, scaleY > 0 else { return [] }
        let bounds = M3D.transformBounds(transform, F3(originX, -1100, originZ), F3(-originX, 1100, -originZ))
        let local = M3D.transformBounds(transform.inverse, F3(x - radius, bounds.0.y, z - radius), F3(x + radius, bounds.1.y, z + radius))
        func range(_ low: Float, _ high: Float, origin: Float, limit: Int) -> ClosedRange<Int>? {
            guard low.isFinite, high.isFinite else { return nil }
            let a = max(0, ((low - origin) / cell).rounded(.up))
            let b = min(Float(limit), ((high - origin) / cell).rounded(.down))
            return a <= b ? Int(a)...Int(b) : nil
        }
        guard let xs = range(local.0.x, local.1.x, origin: originX, limit: width),
              let zs = range(local.0.z, local.1.z, origin: originZ, limit: depth) else { return [] }
        var dirty = Set<Int>()
        let side = Self.chunkSide
        let chunkColumns = chunksX
        func mark(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int) {
            for cz in max(0, z0) / side...min(depth - 1, z1) / side {
                for cx in max(0, x0) / side...min(width - 1, x1) / side {
                    dirty.insert(cz * chunkColumns + cx)
                }
            }
        }
        func markRun(_ start: Int, _ end: Int, _ j: Int) {
            if blocks {
                mark(start - 1, end + 1, j - 1, j + 1)
            } else {
                mark(start - 2, end + 1, j - 1, j)
                mark(start - 1, end, j - 2, j + 1)
            }
        }
        guard let samples else { return [] }
        func apply() {
            for j in zs {
                var first = 0, last = -2
                for i in xs {
                    let index = j * (width + 1) + i
                    let old = samples.heights[index]
                    let world = transform * F4(point(i, blocks ? (old / step).rounded() * step : old, j), 1)
                    let distance = simd_length(SIMD2(world.x - x, world.z - z)) / radius
                    guard distance < 1 else { continue }
                    let h = max(-1024, min(1024, old + (amount / scaleY) * Self.ease(1 - distance)))
                    guard old != h else { continue }
                    samples.setHeight(h, at: index)
                    if blocks && (old / step).rounded() == (h / step).rounded() { continue }
                    if i != last + 1 {
                        if last >= 0 { markRun(first, last, j) }
                        first = i
                    }
                    last = i
                }
                if last >= 0 { markRun(first, last, j) }
            }
        }
        apply()
        return dirty
    }
}
