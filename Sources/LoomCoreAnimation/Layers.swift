import LoomGeometry

public struct LoomLinearGradient<Palette> {
    public let start, end: LoomPoint
    public let colors: Palette

    public init(start: LoomPoint, end: LoomPoint, colors: Palette) {
        self.start = start
        self.end = end
        self.colors = colors
    }
}

public struct LoomEllipseStroke: Equatable, Sendable {
    public let rect: LoomRect
    public let width: Double

    public init(rect: LoomRect, width: Double) {
        self.rect = rect
        self.width = width
    }
}

public struct LoomReplication: Equatable, Sendable {
    public let count: Int
    public let rotation, step, delay: Double

    public init(count: Int, rotation: Double, step: Double, delay: Double) {
        self.count = count
        self.rotation = rotation
        self.step = step
        self.delay = delay
    }
}

public struct LoomScalarTrack: Equatable, Sendable {
    public enum Property: Sendable { case opacity, rotation, strokeStart, strokeEnd }
    public enum Curve: Sendable { case linear, easeOut, easeInOut }
    public enum Values: Equatable, Sendable {
        case tween(Double, Double)
        case keyframes([Key])
    }

    public struct Key: Equatable, Sendable {
        public let at, value: Double

        public init(_ at: Double, _ value: Double) {
            self.at = at
            self.value = value
        }
    }

    public let property: Property
    public let values: Values
    public let duration: Double
    public let curve: Curve
    public let repeats: Bool

    public init(_ property: Property, _ values: Values, duration: Double, curve: Curve = .linear, repeats: Bool = false) {
        self.property = property
        self.values = values
        self.duration = duration
        self.curve = curve
        self.repeats = repeats
    }
}

public struct LoomStrokeLayer: Equatable, Sendable {
    public let bounds: LoomRect
    public let stroke: LoomEllipseStroke
    public let end: Double
    public let replicas: LoomReplication?

    public init(bounds: LoomRect, stroke: LoomEllipseStroke, end: Double, replicas: LoomReplication? = nil) {
        self.bounds = bounds
        self.stroke = stroke
        self.end = end
        self.replicas = replicas
    }
}

public struct LoomAnimationTransaction: Sendable {
    public let targetTime: Double?

    public init(targetTime: Double? = nil) {
        self.targetTime = targetTime
    }

    public func elapsed(since start: Double, replica: Int = 0, delay: Double = 0) -> Double? {
        targetTime.map { $0 - start - Double(replica) * delay }
    }
}

public extension LoomLinearGradient {
    @_disfavoredOverload
    init(start: CGPoint, end: CGPoint, colors: Palette) {
        self.init(start: LoomPoint(start), end: LoomPoint(end), colors: colors)
    }
}

public extension LoomEllipseStroke {
    @_disfavoredOverload
    init(rect: CGRect, width: Double) {
        self.init(rect: LoomRect(rect), width: width)
    }
}

public extension LoomStrokeLayer {
    @_disfavoredOverload
    init(bounds: CGRect, stroke: LoomEllipseStroke, end: Double, replicas: LoomReplication? = nil) {
        self.init(bounds: LoomRect(bounds), stroke: stroke, end: end, replicas: replicas)
    }
}
