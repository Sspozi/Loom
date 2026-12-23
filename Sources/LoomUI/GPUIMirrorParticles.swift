#if (DEBUG || LOOM_BENCH) && os(macOS)
import QuartzCore

struct GPUIParticle: Equatable {
    var rect: CGRect
    var tint: UInt32
    var opacity: Float
    var cell: Int
}

struct GPUIParticleRandom {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed }

    mutating func unit() -> CGFloat {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return CGFloat(z >> 11) / CGFloat(1 << 53)
    }

    mutating func spread() -> CGFloat { unit() * 2 - 1 }
}

struct GPUIParticleCurve {
    let channel: Int
    let values: [CGFloat]
    let locations: [CGFloat]
    let additive: Bool

    init?(_ behavior: NSObject) {
        guard (behavior.value(forKey: "type") as? String) == "valueOverLife",
              let keyPath = behavior.value(forKey: "keyPath") as? String,
              let channel = ["color.red", "color.green", "color.blue", "color.alpha"].firstIndex(of: keyPath),
              let raw = behavior.value(forKey: "values") as? [NSNumber], !raw.isEmpty, raw.count <= 64 else { return nil }
        self.channel = channel
        values = raw.map { CGFloat($0.doubleValue) }
        let given = (behavior.value(forKey: "locations") as? [NSNumber])?.map { CGFloat($0.doubleValue) } ?? []
        locations = given.count == raw.count ? given : raw.indices.map { raw.count == 1 ? 0 : CGFloat($0) / CGFloat(raw.count - 1) }
        additive = (behavior.value(forKey: "additive") as? Bool) ?? false
    }

    func value(at progress: CGFloat) -> CGFloat {
        guard let first = locations.first, progress > first else { return values[0] }
        for index in locations.indices.dropFirst() where progress <= locations[index] {
            let start = locations[index - 1], span = locations[index] - start
            let fraction = span > 0 ? (progress - start) / span : 1
            return values[index - 1] + (values[index] - values[index - 1]) * fraction
        }
        return values[values.count - 1]
    }
}

struct GPUIParticleCell {
    let image: CGImage?
    let pixels: CGSize
    let birthRate: CGFloat
    let lifetime: CGFloat
    let lifetimeRange: CGFloat
    let velocity: CGFloat
    let velocityRange: CGFloat
    let longitude: CGFloat
    let range: CGFloat
    let acceleration: CGPoint
    let scale: CGFloat
    let scaleRange: CGFloat
    let scaleSpeed: CGFloat
    let color: [CGFloat]
    let colorRange: [CGFloat]
    let colorSpeed: [CGFloat]
    let curves: [GPUIParticleCurve]

    init(_ cell: CAEmitterCell, emitter: CAEmitterLayer, curves shared: [GPUIParticleCurve]) {
        let image = cell.contents.flatMap { CFGetTypeID($0 as AnyObject) == CGImage.typeID ? ($0 as! CGImage) : nil }
        self.image = image
        let density = max(cell.contentsScale, 0.01)
        pixels = image.map { CGSize(width: CGFloat($0.width) / density, height: CGFloat($0.height) / density) } ?? CGSize(width: 1, height: 1)
        birthRate = max(0, CGFloat(cell.birthRate * emitter.birthRate))
        lifetime = max(0, CGFloat(cell.lifetime * emitter.lifetime))
        lifetimeRange = CGFloat(cell.lifetimeRange * emitter.lifetime)
        velocity = cell.velocity * CGFloat(emitter.velocity)
        velocityRange = cell.velocityRange * CGFloat(emitter.velocity)
        longitude = cell.emissionLongitude
        range = cell.emissionRange
        acceleration = CGPoint(x: cell.xAcceleration, y: cell.yAcceleration)
        scale = cell.scale * CGFloat(emitter.scale)
        scaleRange = cell.scaleRange * CGFloat(emitter.scale)
        scaleSpeed = cell.scaleSpeed * CGFloat(emitter.scale)
        let components = cell.color.flatMap { $0.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components } ?? [1, 1, 1, 1]
        color = components.count >= 4 ? Array(components.prefix(4)) : [1, 1, 1, 1]
        colorRange = [cell.redRange, cell.greenRange, cell.blueRange, cell.alphaRange].map { CGFloat($0) }
        colorSpeed = [cell.redSpeed, cell.greenSpeed, cell.blueSpeed, cell.alphaSpeed].map { CGFloat($0) }
        let own = (cell.value(forKey: "emitterBehaviors") as? [NSObject] ?? []).compactMap(GPUIParticleCurve.init)
        curves = shared + own
    }

    var longestLife: CGFloat { lifetime + abs(lifetimeRange) }
}

struct GPUIParticleSource {
    enum Shape { case point, line, rectangle, circle, rectangles }

    let cells: [GPUIParticleCell]
    let position: CGPoint
    let size: CGSize
    let shape: Shape
    let outline: Bool
    let rects: [CGRect]
    let seed: UInt64

    static let most = 2_000

    init(_ emitter: CAEmitterLayer) {
        let curves = (emitter.value(forKey: "emitterBehaviors") as? [NSObject] ?? []).compactMap(GPUIParticleCurve.init)
        cells = (emitter.emitterCells ?? []).filter(\.isEnabled).map { GPUIParticleCell($0, emitter: emitter, curves: curves) }
        position = emitter.emitterPosition
        size = emitter.emitterSize
        switch emitter.emitterShape.rawValue {
        case "line": shape = .line
        case "rectangle", "cuboid": shape = .rectangle
        case "circle", "sphere": shape = .circle
        case "rectangles": shape = .rectangles
        default: shape = .point
        }
        outline = emitter.emitterMode == .outline
        rects = (emitter.value(forKey: "emitterRects") as? [NSValue] ?? []).map(\.rectValue).filter { $0.width > 0 && $0.height > 0 }
        seed = UInt64(emitter.seed)
    }

    var isEmitting: Bool { cells.contains { $0.birthRate > 0 && $0.lifetime > 0 } }
    var longestLife: CGFloat { cells.map(\.longestLife).max() ?? 0 }

    func particles(from start: CGFloat, until end: CGFloat?, at now: CGFloat) -> [GPUIParticle] {
        var out: [GPUIParticle] = []
        let rates = cells.reduce(CGFloat(0)) { $0 + $1.birthRate * $1.longestLife }
        let thinning = rates > CGFloat(Self.most) ? CGFloat(Self.most) / rates : 1
        for (index, cell) in cells.enumerated() where cell.birthRate > 0 && cell.lifetime > 0 {
            let rate = cell.birthRate * thinning
            let last = min(now, end ?? now)
            let first = max(start, now - cell.longestLife)
            guard last >= first else { continue }
            let lower = Int((first * rate).rounded(.up)), upper = Int((last * rate).rounded(.down))
            guard upper >= lower else { continue }
            for k in max(lower, upper - Self.most) ... upper {
                if let particle = particle(cell, index: index, number: k, born: CGFloat(k) / rate, now: now) { out.append(particle) }
            }
        }
        return out
    }

    private func particle(_ cell: GPUIParticleCell, index: Int, number: Int, born: CGFloat, now: CGFloat) -> GPUIParticle? {
        var random = GPUIParticleRandom(seed &* 0x1000_0000_01B3 ^ UInt64(index) << 48 ^ UInt64(bitPattern: Int64(number)))
        let life = cell.lifetime + cell.lifetimeRange * random.spread()
        let age = now - born
        guard life > 0, age >= 0, age < life else { return nil }
        let origin = place(&random)
        let angle = cell.longitude + cell.range * (random.unit() - 0.5)
        let speed = cell.velocity + cell.velocityRange * random.spread()
        let center = CGPoint(x: origin.x + cos(angle) * speed * age + cell.acceleration.x * age * age / 2,
                             y: origin.y + sin(angle) * speed * age + cell.acceleration.y * age * age / 2)
        let scale = cell.scale + cell.scaleRange * random.spread() + cell.scaleSpeed * age
        guard scale > 0 else { return nil }
        var color = (0 ..< 4).map { cell.color[$0] + cell.colorRange[$0] * random.spread() + cell.colorSpeed[$0] * age }
        let progress = age / life
        for curve in cell.curves {
            let value = curve.value(at: progress)
            color[curve.channel] = curve.additive ? color[curve.channel] + value : value
        }
        color = color.map { min(max($0, 0), 1) }
        guard color[3] > 0.004 else { return nil }
        let width = cell.pixels.width * scale, height = cell.pixels.height * scale
        let tint = color.prefix(3).reduce(UInt32(0)) { $0 << 8 | UInt32(($1 * 255).rounded()) } << 8 | 0xFF
        return GPUIParticle(rect: CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height),
                            tint: tint, opacity: Float(color[3]), cell: index)
    }

    private func place(_ random: inout GPUIParticleRandom) -> CGPoint {
        switch shape {
        case .point:
            return position
        case .line:
            return CGPoint(x: position.x + size.width * (random.unit() - 0.5), y: position.y)
        case .rectangle:
            let rect = CGRect(x: position.x - size.width / 2, y: position.y - size.height / 2, width: size.width, height: size.height)
            return outline ? Self.edge(of: rect, &random) : CGPoint(x: rect.minX + rect.width * random.unit(), y: rect.minY + rect.height * random.unit())
        case .circle:
            let radius = size.width / 2 * (outline ? 1 : random.unit().squareRoot()), turn = random.unit() * 2 * .pi
            return CGPoint(x: position.x + cos(turn) * radius, y: position.y + sin(turn) * radius)
        case .rectangles:
            guard !rects.isEmpty else { return position }
            let total = rects.reduce(CGFloat(0)) { $0 + $1.width * $1.height }
            var pick = random.unit() * total
            var chosen = rects[rects.count - 1]
            for rect in rects {
                pick -= rect.width * rect.height
                if pick <= 0 { chosen = rect; break }
            }
            return CGPoint(x: position.x + chosen.minX + chosen.width * random.unit(), y: position.y + chosen.minY + chosen.height * random.unit())
        }
    }

    private static func edge(of rect: CGRect, _ random: inout GPUIParticleRandom) -> CGPoint {
        let perimeter = 2 * (rect.width + rect.height)
        var along = random.unit() * perimeter
        if along < rect.width { return CGPoint(x: rect.minX + along, y: rect.minY) }
        along -= rect.width
        if along < rect.height { return CGPoint(x: rect.maxX, y: rect.minY + along) }
        along -= rect.height
        if along < rect.width { return CGPoint(x: rect.maxX - along, y: rect.maxY) }
        return CGPoint(x: rect.minX, y: rect.maxY - (along - rect.width))
    }
}

final class GPUIParticleEmitters {
    private struct Run {
        weak var emitter: CAEmitterLayer?
        var source: GPUIParticleSource?
        var start: CGFloat
        var end: CGFloat?
    }

    private var runs: [ObjectIdentifier: Run] = [:]
    private var frames = 0
    private var tinted: [Tinted: (source: CGImage, made: CGImage)] = [:]
    private var tintOrder: [Tinted] = []

    private struct Tinted: Hashable {
        let image: ObjectIdentifier
        let tint: UInt32
    }

    func beginFrame() {
        frames &+= 1
        if frames % 120 == 0 { runs = runs.filter { $0.value.emitter != nil } }
    }

    func particles(of emitter: CAEmitterLayer, at time: Double) -> (source: GPUIParticleSource, particles: [GPUIParticle]) {
        let id = ObjectIdentifier(emitter)
        let now = CGFloat(emitter.convertTime(time, from: nil))
        let current = GPUIParticleSource(emitter.presentation() ?? emitter)
        var run = runs[id].flatMap { $0.emitter === emitter ? $0 : nil } ?? Run(emitter: emitter, start: now, end: nil)
        if now < run.start { run = Run(emitter: emitter, start: now, end: nil) }
        if current.isEmitting {
            if run.end != nil { run = Run(emitter: emitter, start: now, end: nil) }
            run.source = current
        } else if run.end == nil {
            run.end = now
        }
        runs[id] = run
        let source = run.source ?? current
        return (source, source.particles(from: run.start, until: run.end, at: now))
    }

    func image(_ image: CGImage, tinted tint: UInt32) -> CGImage? {
        guard tint != 0xFFFF_FFFF else { return image }
        let key = Tinted(image: ObjectIdentifier(image), tint: tint & 0xF8F8_F800)
        if let known = tinted[key], known.source === image { return known.made }
        let width = image.width, height = image.height
        guard width > 0, height > 0, width * height <= 262_144,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: rect)
        context.setBlendMode(.sourceIn)
        let channel = { (shift: UInt32) in CGFloat(key.tint >> shift & 0xFF) / 255 }
        context.setFillColor(CGColor(colorSpace: LoomRasterSpace.sRGB, components: [channel(24), channel(16), channel(8), 1])!)
        context.fill(rect)
        guard let made = context.makeImage() else { return nil }
        tinted[key] = (image, made)
        tintOrder.append(key)
        if tintOrder.count > 128 { tinted[tintOrder.removeFirst()] = nil }
        return made
    }
}
#endif
