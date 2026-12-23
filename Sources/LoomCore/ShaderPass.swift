public struct LoomShaderPass: Hashable {
    public var name: String?
    public var radius: Float
    public var radiusY: Float
    public var args: [Float]
    public var scale: Float
    public var scaleY: Float
    public var extendsEdges: Bool
    public var within: SIMD4<Float>?
    public var linearLight = false
    public var pointerSlot: Int?

    public static let maxCount = 8
    public static let maxRadius: Float = 100
    public static let minScale: Float = 0.125
    public static let fields: Set<String> = ["blur", "shader", "args", "scale", "edge", "within", "linear", "pointer"]

    public static func list(_ value: Value, trusted: Bool, pack: ([Value]) -> [Float]) -> [LoomShaderPass]? {
        guard case let .list(items) = value, items.count <= maxCount else { return nil }
        var out: [LoomShaderPass] = []
        out.reserveCapacity(items.count)
        for item in items {
            guard let pass = LoomShaderPass(item, trusted: trusted, pack: pack) else { return nil }
            out.append(pass)
        }
        return out
    }

    public init(name: String?, radius: Float, radiusY: Float? = nil, args: [Float], scale: Float, scaleY: Float? = nil, extendsEdges: Bool = false, within: SIMD4<Float>? = nil, linearLight: Bool = false) {
        self.name = name
        self.radius = radius
        self.radiusY = radiusY ?? radius
        self.args = args
        self.scale = scale
        self.scaleY = scaleY ?? scale
        self.extendsEdges = extendsEdges || within != nil
        self.within = within
        self.linearLight = linearLight
    }

    public static func rect(_ value: Value?) -> SIMD4<Float>?? {
        guard let value else { return .some(nil) }
        guard case let .list(items) = value, items.count == 4 else { return nil }
        let numbers = items.compactMap(\.asDouble)
        guard numbers.count == 4, numbers.allSatisfy(\.isFinite), numbers[2] > 0, numbers[3] > 0 else { return nil }
        return .some(SIMD4(Float(numbers[0]), Float(numbers[1]), Float(numbers[2]), Float(numbers[3])))
    }

    public static func axes(_ value: Value?, fallback: Double) -> (Double, Double)? {
        guard let value else { return (fallback, fallback) }
        if case let .list(items) = value {
            guard items.count == 2, let x = items[0].asDouble, let y = items[1].asDouble, x.isFinite, y.isFinite else { return nil }
            return (x, y)
        }
        guard let d = value.asDouble, d.isFinite else { return nil }
        return (d, d)
    }

    public init?(_ value: Value, trusted: Bool, pack: ([Value]) -> [Float]) {
        guard case let .record(fields) = value else { return nil }
        for key in fields.keys where !LoomShaderPass.fields.contains(key) { return nil }
        guard let requestedScale = LoomShaderPass.axes(fields["scale"], fallback: 1) else { return nil }
        let minScale = Double(LoomShaderPass.minScale)
        scale = Float(max(minScale, min(1, requestedScale.0)))
        scaleY = Float(max(minScale, min(1, requestedScale.1)))
        switch (fields["blur"], fields["shader"]) {
        case let (radius?, nil):
            guard fields["args"] == nil, fields["pointer"] == nil, let r = LoomShaderPass.axes(radius, fallback: 0),
                  let rect = LoomShaderPass.rect(fields["within"]) else { return nil }
            switch fields["edge"] {
            case nil, .string("clear")?: extendsEdges = rect != nil
            case .string("extend")?: extendsEdges = true
            default: return nil
            }
            switch fields["linear"] {
            case nil, .bool(false)?: linearLight = false
            case .bool(true)?: linearLight = true
            default: return nil
            }
            within = rect
            name = nil
            let maxRadius = Double(LoomShaderPass.maxRadius)
            self.radius = Float(max(0, min(maxRadius, r.0)))
            radiusY = Float(max(0, min(maxRadius, r.1)))
            args = []
        case let (nil, .string(shader)?):
            guard trusted, fields["edge"] == nil, fields["within"] == nil, fields["linear"] == nil, !shader.isEmpty, shader.utf8.count <= 200 else { return nil }
            let values = fields["args"].map { $0.asList ?? [] } ?? []
            guard values.count <= 8 else { return nil }
            name = shader
            radius = 0
            radiusY = 0
            extendsEdges = false
            args = pack(values)
            if let slot = fields["pointer"] {
                guard let index = slot.asInt, index >= 0, index < 8 else { return nil }
                pointerSlot = index
            }
        default:
            return nil
        }
    }

    public static func inject(_ value: SIMD4<Float>, into passes: inout [LoomShaderPass]) -> Bool {
        var changed = false
        for i in passes.indices {
            guard let slot = passes[i].pointerSlot, passes[i].args.count >= slot * 4 + 4 else { continue }
            let offset = slot * 4
            let values: [Float] = [value.x, value.y, value.z, value.w]
            for j in 0..<4 where passes[i].args[offset + j] != values[j] {
                passes[i].args[offset + j] = values[j]
                changed = true
            }
        }
        return changed
    }

    public func sameShape(_ other: LoomShaderPass) -> Bool {
        name == other.name && scale == other.scale && scaleY == other.scaleY && extendsEdges == other.extendsEdges && linearLight == other.linearLight
            && (within == nil) == (other.within == nil) && args.count == other.args.count
    }

    public static func mix(_ a: [LoomShaderPass], _ b: [LoomShaderPass], _ t: Float) -> [LoomShaderPass] {
        guard a.count == b.count else { return b }
        var out = b
        for i in out.indices where a[i].sameShape(b[i]) {
            out[i].radius = a[i].radius + (b[i].radius - a[i].radius) * t
            out[i].radiusY = a[i].radiusY + (b[i].radiusY - a[i].radiusY) * t
            if let from = a[i].within, let to = b[i].within { out[i].within = from + (to - from) * t }
            for j in out[i].args.indices { out[i].args[j] = a[i].args[j] + (b[i].args[j] - a[i].args[j]) * t }
        }
        return out
    }
}
