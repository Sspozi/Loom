import LoomGeometry

public enum RadialProgressFlowCache {
    private static var paths: [[CGFloat]: RadialProgressFlowPath] = [:]

    public static func path(diameter: CGFloat, center: LoomPoint, radius: CGFloat) -> RadialProgressFlowPath {
        let key = [diameter, center.y, radius]
        if let hit = paths[key] { return hit }
        let made = RadialProgressFlowPath.make(diameter: diameter, ringCenter: center, ringRadius: radius)
        if paths.count >= 8 { paths.removeAll() }
        paths[key] = made
        return made
    }
}

public enum RadialGlyph: Hashable {
    case none, remote, fetching, impossible, play, success, icon(String)

    public init(_ s: String, icon: String) {
        switch s {
        case "remote", "download": self = .remote
        case "fetching", "loading", "cancel": self = .fetching
        case "impossible", "impossibleFetching": self = .impossible
        case "play": self = .play
        case "success", "done", "check": self = .success
        case "icon": self = icon.isEmpty ? .none : .icon(icon)
        default: self = .none
        }
    }

    public var isFetching: Bool { self == .fetching || self == .impossible }
}

public struct RadialState: Equatable {
    public var glyph: RadialGlyph
    public var progress: CGFloat
    public var force: Bool

    public init(glyph: RadialGlyph, progress: CGFloat, force: Bool) {
        self.glyph = glyph
        self.progress = progress
        self.force = force
    }
}

public struct RadialProgressModel {
    public var diameter: CGFloat = 40
    public var lineWidth: CGFloat = 2
    public var twist = true
    public var clockwise = true
    public var hasCancelIcon = false
    public var finishRingFadeOnUpdate = false
    public var scale: CGFloat = 2

    public var state = RadialState(glyph: .none, progress: 0, force: false)
    public var ring = RadialProgressRingMotion()
    public var morph: CGFloat = 0
    public var morphTrack: RadialProgressTrack?
    public var swapFrom: RadialGlyph?
    public var swapFromMorph: CGFloat?
    public var swapTrack: RadialProgressTrack?
    public var swapScales = true
    public var flowValue: CGFloat = 0
    public var flowTrack: RadialProgressTrack?
    public var flow: RadialProgressFlowPath?

    public var rotating = false
    public var rotationBegin: Double = 0
    public var rotationFrom: CGFloat = 0
    public var rotationPhase: CGFloat = 0
    public var rotationStart: Double?

    public init() {}

    public static let morphDuration = 0.3, swapDuration = 0.22, flowDuration = 0.4
    public static let rotationSpeed = CGFloat.pi

    public var innerRadius: CGFloat { RadialProgressGlyphGeometry.ringInnerRadius(diameter: diameter, lineWidth: lineWidth, twist: twist) }
    public var ringCenter: LoomPoint { LoomPoint(x: diameter / 2, y: (diameter / 2 * scale).rounded(.down) / scale) }
    public var ringRadius: CGFloat { RadialProgressGlyphGeometry.ringPathDiameter(diameter: diameter, lineWidth: lineWidth, twist: twist) / 2 }

    public mutating func flowPath() -> RadialProgressFlowPath {
        if let f = flow, f.diameter == diameter, f.radius == ringRadius { return f }
        let f = RadialProgressFlowCache.path(diameter: diameter, center: ringCenter, radius: ringRadius)
        flow = f
        return f
    }

    public func morphValue(_ g: RadialGlyph) -> CGFloat? {
        guard !hasCancelIcon else { return nil }
        switch g {
        case .remote: return 0
        case .fetching: return 1
        default: return nil
        }
    }

    public var canFlow: Bool { diameter >= 24 && !hasCancelIcon && clockwise }
    public var isFlowing: Bool { flowTrack != nil || flowValue > 0 }
    public var isFlowingIn: Bool { (flowTrack?.to ?? 0) >= 1 }
    public var isAnimating: Bool { ring.isAnimating || morphTrack != nil || swapTrack != nil || flowTrack != nil }

    public func sameKind(_ a: RadialGlyph, _ b: RadialGlyph) -> Bool { a == b }

    public mutating func set(_ new: RadialState, animated requested: Bool, at time: Double, reduceMotion: Bool) {
        let previous = state.glyph
        state = new
        advance(to: time)
        let kindChanged = !sameKind(previous, new.glyph)
        let animated = requested && kindChanged
        let reduce = animated && reduceMotion
        let restingArrow = previous == .remote && morphTrack == nil && swapTrack == nil && morph == 0 && ring.alpha == 0
        if animated, !reduce, canFlow, new.glyph == .fetching, isFlowing || restingArrow {
            let remaining = 1 - flowValue
            let path = flowPath()
            let endSlope = RadialProgressModel.rotationSpeed * path.radius * CGFloat(RadialProgressModel.flowDuration) / max(1, path.entryDistance)
            let curve: RadialProgressCurve = flowValue == 0 ? .hermite(1.2, min(2, endSlope)) : .easeOut
            flowTrack = RadialProgressTrack(from: flowValue, to: 1, start: time, delay: 0, duration: RadialProgressModel.flowDuration * Double(max(0.35, remaining)), curve: curve)
        } else if animated, !reduce, isFlowing, new.glyph == .remote {
            flowTrack = RadialProgressTrack(from: flowValue, to: 0, start: time, delay: 0, duration: RadialProgressModel.flowDuration * Double(max(0.35, flowValue)), curve: .easeOut)
        } else if kindChanged {
            flowTrack = nil
            flowValue = 0
        }
        if animated, !reduce, swapTrack == nil, morphValue(previous) != nil, let to = morphValue(new.glyph) {
            morphTrack = RadialProgressTrack(from: morph, to: to, start: time, delay: 0, duration: RadialProgressModel.morphDuration * Double(max(0.35, abs(to - morph))), curve: .easeOut)
        } else if animated {
            swapFromMorph = morphValue(previous) != nil && swapTrack == nil ? morph : nil
            morphTrack = nil
            morph = morphValue(new.glyph) ?? (new.glyph.isFetching ? 1 : 0)
            swapFrom = previous
            swapScales = !reduce
            swapTrack = RadialProgressTrack(from: 0, to: 1, start: time, delay: 0, duration: RadialProgressModel.swapDuration, curve: .easeOut)
        } else if kindChanged {
            morphTrack = nil
            swapFrom = nil
            swapFromMorph = nil
            swapTrack = nil
            morph = morphValue(new.glyph) ?? (new.glyph.isFetching ? 1 : 0)
        }
        if new.glyph.isFetching {
            let target = twist ? max(new.progress, 0.05) : new.progress
            if new.glyph == .fetching && isFlowingIn {
                ring.targetProgress = target
            } else {
                ring.setFetching(target, force: new.force, entering: !previous.isFetching, clockwise: clockwise, animated: animated, preserveFadeIn: !finishRingFadeOnUpdate, at: time)
                rotate(true, at: time)
            }
        } else if ring.setIdle(returningToRemote: new.glyph == .remote, animated: animated, at: time) {
            rotate(false, at: time)
        }
    }

    public mutating func rotate(_ on: Bool, at time: Double, explicit: Bool = false) {
        if on {
            if rotationStart == nil { rotationStart = time }
        } else {
            rotationStart = nil
            rotationPhase = 0
        }
        if on, twist {
            guard !rotating else { return }
            rotating = true
            rotationBegin = time
            rotationFrom = rotationPhase
        } else if !on {
            rotating = false
        }
    }

    public mutating func completeFlow(at time: Double) {
        let path = flowPath()
        flowValue = 0
        ring.completeFlow(from: path.handoffProgress, at: time)
        rotate(false, at: time)
        rotationPhase = path.entryAngle + .pi / 2
        rotate(true, at: time)
    }

    public mutating func advance(to time: Double) {
        if let a = flowTrack {
            flowValue = a.value(at: time)
            if a.isFinished(at: time) {
                flowTrack = nil
                if a.to >= 1, state.glyph == .fetching {
                    completeFlow(at: a.end)
                } else {
                    flowValue = 0
                }
            }
        }
        if let end = ring.advance(to: time) {
            rotate(false, at: end)
        }
        if let a = morphTrack {
            morph = a.value(at: time)
            if a.isFinished(at: time) { morphTrack = nil }
        }
        if let a = swapTrack, a.isFinished(at: time) {
            swapTrack = nil
            swapFrom = nil
            swapFromMorph = nil
        }
    }

    public var horizon: Double {
        [ring.progressTrack?.end, ring.alphaTrack?.end, morphTrack?.end, swapTrack?.end, flowTrack.map { $0.end + 0.3 }].compactMap { $0 }.max() ?? 0
    }

    public func frame(at time: Double) -> RadialFrame {
        var model = self
        model.advance(to: time)
        return RadialFrame(model, at: time)
    }

    public func frames(from time: Double) -> [RadialFrame] {
        let ends = [flowTrack?.end, ring.progressTrack?.end, ring.alphaTrack?.end, morphTrack?.end, swapTrack?.end, horizon].compactMap { $0 }.filter { $0 > time }
        var model = self
        return [RadialFrame(model, at: time)] + Set(ends).sorted().map { end in
            model.advance(to: end)
            return RadialFrame(model, at: end)
        }
    }
}

public struct RadialSpin: Equatable {
    public static let turn = Double(2 * CGFloat.pi / RadialProgressModel.rotationSpeed)

    public let begin: Double
    public let from: CGFloat
    public let duration: Double

    public init?(_ frames: [RadialFrame]) {
        guard let last = frames.lastIndex(where: \.rotating) else { return nil }
        begin = frames[last].rotationBegin
        from = frames[last].rotationFrom
        duration = last + 1 < frames.count ? max(0, frames[last + 1].time - begin) : .infinity
    }

    public func angle(at time: Double) -> Double {
        let elapsed = time - begin
        guard elapsed >= 0, elapsed < duration else { return 0 }
        return Double(from) + elapsed.truncatingRemainder(dividingBy: Self.turn) / Self.turn * 2 * .pi
    }
}

public struct RadialSpinState {
    public enum Change: Equatable { case keep, stop, turn(RadialSpin) }

    public private(set) var shown: RadialSpin?

    public init() {}

    public mutating func change(to next: RadialSpin?, isTurning: Bool) -> Change {
        guard next != shown || next != nil && !isTurning else { return .keep }
        shown = next
        return next.map { .turn($0) } ?? .stop
    }
}

public enum RadialRingPicture: Equatable {
    case arc(RadialRingKey, opacity: CGFloat)
    case cut(RadialRingKey)
    case uncut
    case unchanged

    public init(_ ring: RadialRingKey, cutout: Bool, masked: Bool, resting: Bool) {
        if !cutout {
            let fades = ring.alpha > 0 && ring.alpha < 1
            self = fades ? .arc(RadialRingKey(alpha: 1, progress: ring.progress), opacity: ring.alpha) : .arc(ring, opacity: 1)
        } else if ring.alpha > 0 || masked && !resting {
            self = .cut(ring)
        } else {
            self = resting ? .uncut : .unchanged
        }
    }
}

public struct RadialFrame {
    public enum Content: Hashable {
        case glyph(RadialGlyph)
        case morph(CGFloat, stem: Bool)
    }
    public var ringAlpha: CGFloat
    public var progress: CGFloat
    public var content: Content
    public var alpha: CGFloat = 1
    public var scale: CGFloat = 1
    public var old: Content?
    public var oldAlpha: CGFloat = 0
    public var oldScale: CGFloat = 1
    public var flow: CGFloat?
    public var rotating: Bool
    public var rotationBegin: Double
    public var rotationFrom: CGFloat
    public var time: Double

    public init(_ m: RadialProgressModel, at time: Double) {
        self.time = time
        ringAlpha = m.ring.alpha
        progress = m.ring.displayedProgress
        rotating = m.rotating
        rotationBegin = m.rotationBegin
        rotationFrom = m.rotationFrom
        if let from = m.swapFrom, let a = m.swapTrack {
            let t = a.value(at: time)
            old = m.swapFromMorph.map { .morph($0, stem: true) } ?? .glyph(from)
            oldAlpha = 1 - t
            oldScale = m.swapScales ? 1 - 0.4 * t : 1
            content = .glyph(m.state.glyph)
            alpha = t
            scale = m.swapScales ? 0.6 + 0.4 * t : 1
        } else if m.isFlowing {
            content = .morph(m.morph, stem: false)
            flow = m.flowValue
        } else if m.morphTrack != nil {
            content = .morph(m.morph, stem: true)
        } else {
            content = .glyph(m.state.glyph)
        }
    }

    public var body: RadialBodyKey {
        if let o = old {
            if alpha <= 0.001 { return RadialBodyKey(content: o, alpha: oldAlpha, scale: oldScale, old: nil, oldAlpha: 0, oldScale: 1, flow: nil).resting }
            if oldAlpha <= 0.001 { return RadialBodyKey(content: content, alpha: alpha, scale: scale, old: nil, oldAlpha: 0, oldScale: 1, flow: nil).resting }
        }
        return RadialBodyKey(content: content, alpha: alpha, scale: scale, old: old, oldAlpha: oldAlpha, oldScale: oldScale, flow: flow)
    }
    public var ring: RadialRingKey { RadialRingKey(alpha: ringAlpha > 0.001 ? min(1, ringAlpha) : 0, progress: ringAlpha > 0.001 ? progress : 0) }
}

public struct RadialBodyKey: Hashable {
    public var content: RadialFrame.Content
    public var alpha: CGFloat
    public var scale: CGFloat
    public var old: RadialFrame.Content?
    public var oldAlpha: CGFloat
    public var oldScale: CGFloat
    public var flow: CGFloat?

    public var resting: RadialBodyKey {
        guard alpha < 1 || scale != 1 else { return RadialBodyKey(content: content, alpha: 1, scale: 1, old: nil, oldAlpha: 0, oldScale: 1, flow: nil) }
        return RadialBodyKey(content: .glyph(.none), alpha: 0, scale: 1, old: content, oldAlpha: alpha, oldScale: scale, flow: nil)
    }
}

public struct RadialRingKey: Hashable {
    public var alpha: CGFloat
    public var progress: CGFloat

    public init(alpha: CGFloat, progress: CGFloat) {
        self.alpha = alpha
        self.progress = progress
    }
}
