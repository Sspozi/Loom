import Foundation
import LoomCore
import LoomGame
import LoomSIMD

enum P2Spec {
    static func float(_ v: Value?, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
        guard let d = v?.asDouble, d.isFinite else { return fallback }
        return min(max(Float(d), range.lowerBound), range.upperBound)
    }

    static func vec(_ v: Value?) -> V2? {
        guard let l = v?.asList, l.count == 2, let x = l[0].asDouble, let y = l[1].asDouble, x.isFinite, y.isFinite else { return nil }
        return V2(Float(max(-20_000, min(20_000, x))), Float(max(-20_000, min(20_000, y))))
    }

    static func worldSize(_ v: Value?) -> CGSize? {
        guard let w = v?.asList, w.count == 2, let x = w[0].asDouble, let y = w[1].asDouble, x.isFinite, y.isFinite, x > 0, y > 0 else { return nil }
        return CGSize(width: min(x, 1_000_000), height: min(y, 1_000_000))
    }
}

struct P2Camera: Equatable {
    var target = ""
    var fixed: V2?
    var zoom: Float = 1
    var boundsRect: SIMD4<Float>?

    init(_ v: Value, worldSize: CGSize?, rig: inout LoomCameraRig) {
        rig.smoothing = 0.15
        rig.deadZone = .zero
        rig.lookAhead = .zero
        rig.lookAheadSmoothing = 0.3
        rig.shakeAmplitude = SIMD3(10, 10, 0)
        rig.shakeDecay = 1.6
        var kind = v.asString ?? "follow"
        if case let .record(cr) = v {
            kind = cr["case"]?.asString ?? kind
            target = cr["_0"]?.asString ?? ""
            rig.smoothing = P2Spec.float(cr["smoothing"], 0.15, 0...5)
            if let d = P2Spec.vec(cr["deadZone"]) { rig.deadZone = SIMD3(abs(d.x), abs(d.y), 0) }
            if let d = P2Spec.vec(cr["lookAhead"]) { rig.lookAhead = SIMD3(d.x, d.y, 0) } else if let n = cr["lookAhead"]?.asDouble, n.isFinite { rig.lookAhead = SIMD3(Float(n), 0, 0) }
            rig.lookAheadSmoothing = P2Spec.float(cr["lookAheadSmoothing"], 0.3, 0...5)
            zoom = P2Spec.float(cr["zoom"], 1, 0.1...8)
            if let s = cr["shake"]?.asDouble, s.isFinite { rig.shakeAmplitude = SIMD3(repeating: Float(max(0, min(s, 400)))) * SIMD3(1, 1, 0) }
            rig.shakeDecay = P2Spec.float(cr["shakeDecay"], 1.6, 0.01...20)
            if let b = cr["bounds"]?.asList, b.count == 4 {
                let n = b.map { Float($0.asDouble ?? 0) }
                if n.allSatisfy({ $0.isFinite }), n[2] > 0, n[3] > 0 { boundsRect = SIMD4(n[0], n[1], n[2], n[3]) }
            }
            if kind == "fixed" { fixed = P2Spec.vec(cr["at"]) ?? P2Spec.vec(cr["_0"]) }
        }
        if kind == "fixed" && fixed == nil { fixed = .zero }
        if boundsRect == nil, let w = worldSize { boundsRect = SIMD4(0, 0, Float(w.width), Float(w.height)) }
        rig.boundsMin = boundsRect.map { SIMD3($0.x, $0.y, 0) }
        rig.boundsMax = boundsRect.map { SIMD3($0.x + $0.z, $0.y + $0.w, 0) }
    }

    func viewHalf(_ size: CGSize) -> SIMD3<Float> {
        SIMD3(Float(size.width) / (2 * zoom), Float(size.height) / (2 * zoom), 0)
    }

    func snapped(_ center: CGPoint, scale: CGFloat) -> CGPoint {
        let step = CGFloat(zoom) * scale
        return CGPoint(x: (center.x * CGFloat(zoom) * scale).rounded() / step, y: (center.y * CGFloat(zoom) * scale).rounded() / step)
    }
}

struct P2CameraView: Equatable {
    var center: CGPoint
    var size: CGSize
    var zoom: Float

    var offset: CGPoint {
        let z = CGFloat(zoom)
        return CGPoint(x: -z * (center.x - size.width / 2), y: -z * (center.y - size.height / 2))
    }

    var contentOrigin: CGPoint {
        let z = CGFloat(zoom)
        return CGPoint(x: center.x - size.width / 2 / z, y: center.y - size.height / 2 / z)
    }

    var visible: CGRect {
        let w = size.width / CGFloat(zoom), h = size.height / CGFloat(zoom)
        return CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
    }

    func content(_ q: CGPoint) -> CGPoint {
        let z = CGFloat(zoom)
        return CGPoint(x: center.x + (q.x - size.width / 2) / z, y: center.y + (q.y - size.height / 2) / z)
    }

    func shown(_ p: V2) -> V2 {
        let half = V2(Float(size.width), Float(size.height)) / 2
        return (p - V2(Float(center.x), Float(center.y))) * zoom + half
    }
}
