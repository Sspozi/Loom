import Foundation
import LoomCore
import LoomCoreAnimation

enum GPUIRoundedOutline {
    static func radius(in box: CGRect, end: CGPoint, corner: @autoclosure () -> CGPoint?) -> CGFloat? {
        guard end == CGPoint(x: box.maxX, y: box.midY), let corner = corner() else { return nil }
        let radius = box.maxX - corner.x
        return radius > 0 ? radius : nil
    }
}

struct GPUIShapeClip {
    var hasContents: Bool
    var opacity: Float
    var shadowOpacity: Float
    var borderWidth: CGFloat
    var background: UInt32
    var lineWidth: CGFloat
    var masksToBounds: Bool
    var cornerRadius: CGFloat
    var bounds: CGRect

    func paintsOnlyFill(fill: @autoclosure () -> UInt32, stroke: @autoclosure () -> UInt32) -> Bool {
        !hasContents && opacity == 1 && shadowOpacity == 0 && borderWidth == 0 && background == 0
            && fill() & 0xFF == 0xFF && (lineWidth == 0 || stroke() == 0)
    }

    func keepsWhole(_ outline: CGRect) -> Bool {
        !masksToBounds || (cornerRadius == 0 && bounds.contains(outline))
    }

    static func keepsRound(horizontal: CGFloat, vertical: CGFloat) -> Bool { abs(horizontal - vertical) < 1e-6 }
}

struct GPUIShapeStroke: Equatable {
    var start: Float
    var end: Float
    var isShown: Bool
    var reach: CGFloat

    init(color: UInt32, width: CGFloat, from first: CGFloat, to last: CGFloat, miterLimit: CGFloat?) {
        start = Float(max(0, min(1, first)))
        end = Float(max(0, min(1, last)))
        isShown = color != 0 && width > 0 && start < end
        reach = isShown ? width * (miterLimit.map { max(1, $0) } ?? 1) : 0
    }

    static func dashes(_ pattern: [Float]) -> [Float] {
        let isValid = pattern.count <= 4096 && pattern.contains { $0 > 0 } && pattern.allSatisfy { $0.isFinite && $0 >= 0 }
        return isValid ? pattern : []
    }
}

struct GPUIStop: Equatable {
    var location: Float
    var color: UInt32
}

enum GPUIGradientStops {
    static func canPaint(_ count: Int) -> Bool { (2...4096).contains(count) }

    static func make(_ count: Int, locations: Int, turnsBack: Bool, location: (Int) -> Float, color: (Int) -> UInt32) -> [GPUIStop] {
        var stops: [GPUIStop] = []
        stops.reserveCapacity(count)
        for index in 0 ..< count {
            let place = locations == count ? location(index) : Float(index) / Float(count - 1)
            stops.append(GPUIStop(location: max(stops.last?.location ?? 0, min(1, place)), color: color(index)))
        }
        return turnsBack ? stops.reversed().map { GPUIStop(location: 1 - $0.location, color: $0.color) } : stops
    }

    static func color(_ packed: UInt32, alpha: CGFloat, opaque: @autoclosure () -> UInt32) -> UInt32 {
        packed == 0 && alpha == 0 ? opaque() & 0xFFFF_FF00 : packed
    }

    static func point(_ point: CGPoint, flipped: Bool) -> CGPoint {
        flipped ? point : CGPoint(x: point.x, y: 1 - point.y)
    }
}

struct GPUIReplicas {
    static let limit = 1000
    var count: Int
    var color: UInt32
    var alpha: Float
    var colorOffsets: SIMD3<Float>
    var alphaOffset: Float
    var delay: Double

    var indices: Range<Int> { 0 ..< max(0, min(count, Self.limit)) }

    func tint(_ index: Int) -> SIMD3<Float>? {
        let first = SIMD3(Float(color >> 24), Float(color >> 16 & 255), Float(color >> 8 & 255)) / 255
        let rgb = first + colorOffsets * Float(index)
        let tint = SIMD3(max(0, min(1, rgb.x)), max(0, min(1, rgb.y)), max(0, min(1, rgb.z)))
        return tint == SIMD3(repeating: 1) ? nil : tint
    }

    func opacity(_ index: Int) -> Float { max(0, min(1, alpha + Float(index) * alphaOffset)) }

    func delay(_ index: Int) -> Double { Double(index) * delay }

    static func tinted(_ color: UInt32, by tint: SIMD3<Float>) -> UInt32 {
        func channel(_ shift: Int, _ factor: Float) -> UInt32 {
            UInt32((Float((color >> shift) & 255) * factor).rounded()) << shift
        }
        return channel(24, tint.x) | channel(16, tint.y) | channel(8, tint.z) | (color & 255)
    }
}

enum GPUIReplicaProperty: String {
    case opacity, strokeStart, strokeEnd, lineWidth, lineDashPhase, transform
    case rotation = "transform.rotation", rotationZ = "transform.rotation.z", scale = "transform.scale"

    var redrawsShape: Bool {
        switch self {
        case .strokeStart, .strokeEnd, .lineWidth, .lineDashPhase: return true
        case .opacity, .transform, .rotation, .rotationZ, .scale: return false
        }
    }
}

struct GPUIReplicaTiming {
    var begin: Double
    var duration: Double
    var speed: Double
    var offset: Double
    var autoreverses: Bool
    var repeatDuration: Double
    var repeatCount: Double
    var fillsBackwards: Bool
    var fillsForwards: Bool

    func position(at time: Double) -> Double? {
        guard duration > 0, begin != 0 else { return nil }
        let t = (time - begin) * speed + offset
        let cycle = autoreverses ? 2 * duration : duration
        let total = repeatDuration > 0 ? repeatDuration : cycle * max(1, repeatCount)
        if t < 0, !fillsBackwards { return nil }
        let run = max(0, t)
        guard run < total else {
            guard fillsForwards else { return nil }
            return autoreverses ? 0 : duration
        }
        let phase = run.truncatingRemainder(dividingBy: cycle)
        return phase > duration ? cycle - phase : phase
    }

    static func eased(_ value: Double, _ first: (x: Float, y: Float), _ second: (x: Float, y: Float)) -> Double {
        LoomResidualCurve.bezier(value, Double(first.x), Double(first.y), Double(second.x), Double(second.y))
    }

    static func between(_ start: Double, _ end: Double, _ fraction: Double) -> Double { start + fraction * (end - start) }
}

enum GPUIReplicaFrame: Equatable {
    case still(Int)
    case moving(from: Int, fraction: Double)

    init(at fraction: Double, count: Int, discrete: Bool, time: (Int) -> Double?) {
        func location(_ index: Int) -> Double { time(index) ?? Double(index) / Double(max(1, count - (discrete ? 0 : 1))) }
        var index = 0
        while index + 1 < count && location(index + 1) <= fraction { index += 1 }
        if discrete || index + 1 == count {
            self = .still(index)
            return
        }
        let span = location(index + 1) - location(index)
        self = .moving(from: index, fraction: span > 0 ? max(0, (fraction - location(index)) / span) : 1)
    }
}

struct GPUIMaterialBackdrop<Color> {
    private(set) var color: Color?

    mutating func isSettled(theme: Color?, opaque: @autoclosure () -> Color?) -> Bool {
        if let theme {
            color = theme
            return true
        }
        if color == nil { color = opaque() }
        return false
    }

    static func mix(_ tint: [CGFloat], over base: [CGFloat]) -> [CGFloat]? {
        guard tint.count == 4, base.count == 4 else { return nil }
        return (0..<3).map { base[$0] + (tint[$0] - base[$0]) * tint[3] } + [1]
    }
}

enum GPUIMaterialLook: Equatable {
    case lightGlass, darkGlass, lightVisual, darkVisual

    init(dark: Bool, blursOnly: Bool, hasSystemGlass: Bool) {
        self = blursOnly || !hasSystemGlass ? (dark ? .darkVisual : .lightVisual) : (dark ? .darkGlass : .lightGlass)
    }

    init?(_ material: LoomNativeMaterial, dark: Bool) {
        switch material {
        case .blur(withinWindow: false): return nil
        case .blur: self = dark ? .darkVisual : .lightVisual
        case .glass: self = dark ? .darkGlass : .lightGlass
        }
    }
}
