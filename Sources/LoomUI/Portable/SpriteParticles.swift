import Foundation
import LoomCore

struct SpriteParticles {
    let image: String
    let foreground: ColorRef?
    let options: Value
    private let fields: LoomRecord?

    init(_ options: Value, image: String, foreground: ColorRef?) {
        if case let .record(record) = options { fields = record } else { fields = nil }
        self.options = options
        self.image = image
        self.foreground = foreground
    }

    static func isFile(_ name: String) -> Bool { name.hasSuffix(".sks") }

    var isFile: Bool { Self.isFile(image) }
    var texture: String { fields?["image"]?.text ?? image }
    var textureSize: CGFloat { number("size", 8) }
    var isAdditive: Bool { fields?["renderMode"]?.text == "additive" }
    var tint: ColorRef? { fields?["color"].flatMap { ColorRef($0) } ?? foreground }
    var ramp: [ColorRef?] { (fields?["colors"]?.asList ?? []).map { ColorRef($0) } }
    var shownColors: [ColorRef?] {
        guard !isFile else { return [] }
        let ramp = ramp
        return ramp.isEmpty ? [tint] : ramp
    }

    var place: SpritePlace { SpritePlace(x: number("x", 0.5), y: number("y", 0.5)) }
    var emission: SpriteEmission { SpriteEmission(read: number) }
    var scales: SpriteTrack? { track("scales") }
    var alphas: SpriteTrack? { track("alphas") }

    func times(_ count: Int) -> [Double] { SpriteTrack.times(list("times"), count: count) }

    private func track(_ key: String) -> SpriteTrack? {
        let values = list(key)
        return values.isEmpty ? nil : SpriteTrack(values: values, times: times(values.count))
    }

    private func number(_ key: String, _ fallback: CGFloat) -> CGFloat { fields?[key]?.asDouble.map { CGFloat($0) } ?? fallback }

    private func list(_ key: String) -> [Double] {
        guard case let .list(items)? = fields?[key] else { return [] }
        return items.map { $0.asDouble ?? 0 }
    }
}

struct SpriteTrack: Equatable {
    let values: [Double]
    let times: [Double]

    static func times(_ given: [Double], count: Int) -> [Double] {
        if given.count == count { return given }
        return (0 ..< count).map { count == 1 ? 0 : Double($0) / Double(count - 1) }
    }
}

struct SpritePlace: Equatable {
    var x: CGFloat = 0.5
    var y: CGFloat = 0.5

    func position(in size: CGSize) -> CGPoint { CGPoint(x: size.width * x, y: size.height * (1 - y)) }
}

struct SpriteEmission: Equatable {
    var birthRate: CGFloat
    var lifetime: CGFloat
    var lifetimeRange: CGFloat
    var speed: CGFloat
    var speedRange: CGFloat
    var angle: CGFloat
    var angleRange: CGFloat
    var spin: CGFloat
    var spinRange: CGFloat
    var scale: CGFloat
    var scaleRange: CGFloat
    var scaleSpeed: CGFloat
    var alphaSpeed: CGFloat
    var alphaRange: CGFloat
    var acceleration: CGPoint
    var spread: CGSize
    var count: Int

    init(read number: (String, CGFloat) -> CGFloat) {
        func radians(_ key: String, _ fallback: CGFloat = 0) -> CGFloat { number(key, fallback) * .pi / 180 }
        birthRate = number("birthRate", 10)
        lifetime = number("lifetime", 2)
        lifetimeRange = number("lifetimeRange", 0)
        speed = number("velocity", 40)
        speedRange = number("velocityRange", 0)
        angle = -radians("direction", -90)
        angleRange = radians("emissionRange")
        spin = radians("spin")
        spinRange = radians("spinRange")
        scale = number("scale", 1)
        scaleRange = number("scaleRange", 0)
        scaleSpeed = number("scaleSpeed", 0)
        alphaSpeed = number("alphaSpeed", 0)
        alphaRange = number("alphaRange", 0)
        acceleration = CGPoint(x: number("xAcceleration", 0), y: -number("yAcceleration", 0))
        spread = CGSize(width: number("rangeX", 0), height: number("rangeY", 0))
        count = Int(max(0, min(number("count", 0), 1_000_000)))
    }
}

struct SpriteLimit {
    static let restricted: Float = 1000

    let particles: Float

    func birthRate(_ rate: CGFloat, lifetime: CGFloat) -> CGFloat {
        let live = rate * max(lifetime, 0.01), most = CGFloat(particles)
        return live > most ? rate * (most / live) : rate
    }

    func count(_ count: Int) -> Int {
        guard particles < Self.restricted else { return count }
        let most = Int(particles) * 100
        return count == 0 || count > most ? most : count
    }
}

struct SpriteLook: Equatable {
    let options: Value
    let image: String
    let isDark: Bool
    let colors: [[CGFloat]]
}
