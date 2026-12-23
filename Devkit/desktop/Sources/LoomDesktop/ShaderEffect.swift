import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

enum ShaderEffect: String {
    case grayscale, tint, shimmer, noise, wave, ripple, pixellate, mosaic, glow, identity

    init?(_ e: Element) {
        let shader = e.style.shader, fields = shader.fields
        guard Self.covers(e), fields?["fill"]?.isTruthy != true, fields?["instances"] ?? .null == .null, let passes = Self.passes(of: shader),
              let name = shader.asString ?? fields?["value"]?.asString, name != "identity" || !passes.isEmpty else { return nil }
        self.init(rawValue: name)
    }

    fileprivate static func passes(of shader: Value) -> [LoomShaderPass]? {
        let value = shader.fields?["passes"] ?? .null
        return value == .null ? [] : LoomShaderPass.list(value, trusted: false) { _ in [] }
    }

    static func covers(_ e: Element) -> Bool {
        #if os(Android)
        return false
        #else
        switch e.kind {
        case .scroll, .hscroll, .textField, .searchField, .tokenField, .media: return false
        default: return true
        }
        #endif
    }

    fileprivate var code: UInt32 {
        switch self {
        case .grayscale: return 0
        case .tint: return 1
        case .shimmer: return 2
        case .noise: return 3
        case .wave: return 4
        case .ripple: return 5
        case .pixellate: return 6
        case .mosaic: return 7
        case .glow: return 8
        case .identity: return 10
        }
    }

    fileprivate var moves: Bool {
        switch self {
        case .shimmer, .noise, .wave, .ripple, .mosaic: return true
        case .grayscale, .tint, .pixellate, .glow, .identity: return false
        }
    }

    fileprivate func reach(_ arguments: ShaderArguments, _ size: CGSize) -> Double {
        func number(_ index: Int, _ fallback: Double) -> Double {
            let value = Double(abs(arguments.values[index].x))
            return value > 0 ? value : fallback
        }
        switch self {
        case .grayscale, .tint, .shimmer, .noise, .identity: return 0
        case .wave: return number(0, 4)
        case .ripple: return number(1, 12)
        case .pixellate: return number(0, 6)
        case .mosaic: return Double(max(size.width, size.height))
        case .glow: return 24
        }
    }
}

struct EffectShade {
    private static let silhouette: UInt32 = 9

    let visible: Area
    private let code: UInt32
    private let moves: Bool
    private let arguments: ShaderArguments
    private let animated: Bool
    private let size: CGSize
    private let area: Area
    private let reach: Double
    private let starts: [Float]
    private let columns: Int
    private let end: Double
    private let passes: [LoomShaderPass]

    static func layers(of e: Element, _ look: Look, _ c: Canvas, _ bounds: CGRect, _ visible: Area, in painter: Painter) -> [EffectShade] {
        guard look.isShaded, c.t.isStraight, bounds.width > 0, bounds.height > 0 else { return [] }
        let silhouette = EffectShade(silhouetteOf: e, c, bounds, visible, in: painter)
        let effect = look.effect.flatMap { EffectShade($0, e, c, bounds, silhouette?.visible ?? visible, in: painter) }
        return [silhouette, effect].compactMap { $0 }
    }

    private static func area(_ area: Area, _ visible: Area, _ reach: Double) -> Area {
        area.shared(Area(left: visible.left - reach, top: visible.top - reach, right: visible.right + reach, bottom: visible.bottom + reach))
    }

    private init?(silhouetteOf e: Element, _ c: Canvas, _ bounds: CGRect, _ visible: Area, in painter: Painter) {
        let value = e.style.alphaMorphology
        guard let plan = AlphaMorphologyPlan(value: value, limit: painter.silhouetteLimit) else { return nil }
        code = Self.silhouette
        moves = false
        animated = false
        size = bounds.size
        arguments = ShaderArguments(plan, painter.palette.ink(value.fields?["color"].flatMap(ColorRef.init), "white"))
        area = c.t.area(bounds)
        reach = Double(abs(plan.radius) + 3 * plan.blur) * max(c.t.a, c.t.d)
        self.visible = Self.area(area, visible, reach)
        starts = []
        columns = 0
        end = .infinity
        passes = []
    }

    private init?(_ effect: ShaderEffect, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ visible: Area, in painter: Painter) {
        let fields = e.style.shader.fields, moves = effect.moves && fields?["animated"]?.isTruthy == true
        guard !(effect == .mosaic && moves && painter.reducesMotion) else { return nil }
        code = effect.code
        self.moves = effect.moves
        size = bounds.size
        animated = moves && !painter.reducesMotion
        arguments = ShaderArguments(fields?["args"]?.asList ?? [], painter.palette, limit: painter.trusted ? 1e6 : Double(LoomShaderCode.maxUntrustedArgument))
        passes = ShaderEffect.passes(of: e.style.shader) ?? []
        if effect == .grayscale, passes.isEmpty, arguments.values[0].x <= 0 { return nil }
        area = c.t.area(bounds)
        let spread = passes.contains { $0.within != nil } ? Double(max(size.width, size.height)) : passes.reduce(0) { $0 + 3 * Double(max($1.radius, $1.radiusY)) }
        reach = (effect.reach(arguments, size) + spread) * max(c.t.a, c.t.d)
        self.visible = Self.area(area, visible, reach)
        var starts = [Float](), columns = 0
        if effect == .mosaic, painter.trusted, let input = fields?["textures"]?.asList?.first?.fields,
           let values = input["values"]?.asList, let width = input["width"]?.asDouble.flatMap(Int.init(exactly:)),
           let height = input["height"]?.asDouble.flatMap(Int.init(exactly:)),
           (1...256).contains(width), (1...256).contains(height), values.count == width * height {
            starts = values.map { $0.clampedFloat(in: -1e6...1e6) ?? 0 }
            columns = width
        }
        self.starts = starts
        self.columns = columns
        let step = Double(arguments.values[1].x)
        end = effect == .mosaic ? Double(starts.max() ?? 0) + 2 * (step == 0 ? 0.08 : step) : .infinity
    }

    func begin() {
        loom_effect_begin(Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(reach))
    }

    func finish(_ e: Element, in painter: Painter) -> Bool {
        let seconds = moves ? painter.effectSeconds(e, running: animated) : 0
        for v in arguments.values { loom_shader_argument(v.x, v.y, v.z, v.w) }
        for pass in passes {
            let band = pass.within ?? .zero
            loom_effect_pass(pass.radius, pass.radiusY, (pass.extendsEdges ? 1 : 0) | (pass.linearLight ? 2 : 0) | (pass.within == nil ? 0 : 4), band.x, band.y, band.z, band.w)
        }
        _ = loom_effect_finish(
            code, Float(min(seconds, end).truncatingRemainder(dividingBy: 3600)),
            Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(size.width), Float(size.height),
            starts, starts.count, UInt32(columns)
        )
        return animated && seconds < end
    }
}

final class EffectClock {
    fileprivate weak var owner: Element?
    fileprivate let time = ShaderTime()

    var isNeeded: Bool { owner.map { ShaderEffect($0) != nil } ?? false }

    fileprivate init(_ owner: Element) { self.owner = owner }
}

extension Painter {
    fileprivate func effectSeconds(_ e: Element, running: Bool) -> Double {
        let id = ObjectIdentifier(e), known = effectClocks[id].flatMap { $0.owner === e ? $0 : nil }
        guard running || known != nil else { return 0 }
        let clock = known ?? EffectClock(e)
        effectClocks[id] = clock
        if running { clock.time.advance(to: time) } else { clock.time.pause() }
        return clock.time.seconds
    }
}
