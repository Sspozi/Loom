import Foundation

enum GPUIMirrorStatePolicy {
    struct ClockSample: Equatable {
        let value: Double
        let rate: Double
    }

    static func clockValue(local: Double, host: Double, rate: Double, now: Double) -> Double {
        local + (now - host) * rate
    }

    static func sampleClock(now: Double, convert: (Double) -> Double) -> ClockSample {
        let local = convert(now)
        return ClockSample(value: local, rate: convert(now + 1) - local)
    }

    static func blend<Value>(for filter: String?, softLight: Value, imageSoftLight: Value) -> Value? {
        guard let filter else { return nil }
        return filter == "softLightBlendMode" ? softLight : filter == "CISoftLightBlendMode" ? imageSoftLight : nil
    }

    static func kind(_ kind: GPUIMirrorKind, parent: GPUIMirrorKind?, isSystemMaterial: @autoclosure () -> Bool) -> GPUIMirrorKind {
        kind == .plain && parent == .material && isSystemMaterial() ? .backdrop : kind
    }

    static func isHidden(layerHidden: Bool, isRoot: Bool) -> Bool { layerHidden && !isRoot }

    static func canRetrack(kind: GPUIMirrorKind) -> Bool {
        kind == .plain || kind == .shape || kind == .gradient
    }

    static func animationChanges(boundsChanged: Bool, cornerRadiusChanged: Bool, movesTransform: Bool, animatesTransform: Bool)
        -> (redrawn: Bool, clearSpill: Bool) {
        let redrawn = boundsChanged || cornerRadiusChanged
        return (redrawn, redrawn || movesTransform || animatesTransform)
    }

    static func shouldTrimColors(count: Int) -> Bool { count > 4096 }
}
