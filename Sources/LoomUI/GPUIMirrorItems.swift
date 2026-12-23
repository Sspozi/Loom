#if (DEBUG || LOOM_BENCH) && os(macOS)
import Foundation
import LoomGeometry
import LoomWireBytes

struct GPUIResource: Hashable {
    var handle: UInt64
    var generation: UInt64 = 1
}

struct GPUIShadow: Equatable {
    var x: Float = 0
    var y: Float = 0
    var blur: Float = 0
    var spread: Float = 0
    var color: UInt32 = 0
}

struct GPUIQuad: Equatable {
    var rect: CGRect
    var radii = GPUIRadii.zero
    var fill: UInt32 = 0
    var borderWidth: Float = 0
    var border: UInt32 = 0
    var shadow = GPUIShadow()
}

struct GPUIGradient: Equatable {
    enum Kind: Equatable { case linear, radial, sweep }
    var kind = Kind.linear
    var rect: CGRect
    var radii = GPUIRadii.zero
    var start: CGPoint
    var end: CGPoint
    var stops: [GPUIStop]
}

struct GPUIImage: Equatable {
    var resource: GPUIResource
    var rect: CGRect
    var radii = GPUIRadii.zero
    var source = CGRect(x: 0, y: 0, width: 1, height: 1)
    var opacity: Float = 1
}

struct GPUITextRun: Equatable {
    var resource: GPUIResource
    var rect: CGRect
    var size: CGSize
    var layered = false
    var opacity: Float = 1
}

struct GPUIPathCommand: Equatable {
    enum Verb: UInt32 { case move, line, quadratic, cubic, close }
    var verb: Verb
    var first = CGPoint.zero
    var second = CGPoint.zero
    var third = CGPoint.zero
}

struct GPUIPath: Equatable {
    enum Paint: UInt32 { case fill, stroke }
    enum Cap: UInt32 { case butt, round, square }
    enum Join: UInt32 { case miter, round, bevel }
    var resource: GPUIResource
    var paint = Paint.fill
    var color: UInt32
    var width: Float = 0
    var cap = Cap.butt
    var join = Join.miter
    var evenOdd = false
    var miterLimit: Float = 10
    var trimStart: Float = 0
    var trimEnd: Float = 1
    var dashPhase: Float = 0
    var dashes: [Float] = []
}

struct GPUIRing: Equatable {
    struct Arc: Equatable {
        var start: Float
        var length: Float
    }
    var rect: CGRect
    var radius: Float
    var width: Float
    var top: UInt32
    var bottom: UInt32
    var arcs: [Arc]
}

struct GPUIGlassLook: Equatable {
    var blur: Float = 0
    var chroma: Float = 1
    var level: Float = 0
    var slope: Float = 1
    var bend: Float = 0
    var rim: Float = 0
    var tintLift: Float = 0

    static let lightGlass = GPUIGlassLook(blur: 5.5, chroma: 1.19, level: 0.4, slope: 0.635, bend: -0.043, rim: 0.3, tintLift: 0.08)
    static let darkGlass = GPUIGlassLook(blur: 5.5, chroma: 1.12, level: 0.1255, slope: 1, bend: -0.4, rim: 0.21)
    static let lightVisual = GPUIGlassLook(blur: 30, chroma: 0.19, level: 0.78, slope: 0.205, bend: -0.012)
    static let darkVisual = GPUIGlassLook(blur: 30, chroma: 0.87, level: 0.106, slope: 0.54, bend: 0.014)

    mutating func lift(for tint: UInt32) {
        let alpha = Float(tint & 0xFF) / 255
        guard tintLift > 0, alpha > 0, alpha < 0.9 else { return }
        let light = Float(tint >> 24) * 0.2126 + Float(tint >> 16 & 0xFF) * 0.7152 + Float(tint >> 8 & 0xFF) * 0.0722
        level += tintLift * light / 255 * alpha / (1 - alpha)
        tintLift = 0
    }
}

struct GPUIBackdrop: Equatable {
    var rect: CGRect
    var radii = GPUIRadii.zero
    var look = GPUIGlassLook()
    var tint: UInt32 = 0
    var fallback: UInt32
    var isLinear = false
}

struct GPUICastShadow: Equatable {
    var x: Float
    var y: Float
    var blur: Float
    var color: UInt32
    var hidesContent = false
}

enum GPUIBlend: UInt32 { case softLight, imageSoftLight }

enum GPUIItem: Equatable {
    case quad(GPUIQuad)
    case gradient(GPUIGradient)
    case image(GPUIImage)
    case path(GPUIPath)
    case ring(GPUIRing)
    case text(GPUITextRun)
    case pushClip(CGRect, GPUIRadii)
    case popClip
    case pushOpacity(Float)
    case popOpacity
    case pushTransform(CGAffineTransform)
    case popTransform
    case beginMask
    case maskContent
    case endMask
    case backdrop(GPUIBackdrop)
    case beginShadow(GPUICastShadow)
    case endShadow
    case pushBlend(GPUIBlend, Float)
    case popBlend
    case pushLayer
    case popLayer
}

struct GPUIImageUpload {
    var resource: GPUIResource
    var width: Int
    var height: Int
    var bytesPerRow: Int
    var bgra: NSData
}

protocol GPUIDisplaySink: AnyObject {
    func begin(sequence: UInt64, time: Double)
    func register(_ image: GPUIImageUpload)
    func register(path: GPUIResource, commands: [GPUIPathCommand])
    func register(glyph: GPUIGlyph)
    func register(text: GPUIText, as resource: GPUIResource)
    func draw(_ item: GPUIItem)
    func release(image: GPUIResource)
    func release(path: GPUIResource)
    func release(glyph: GPUIResource)
    func release(text: GPUIResource)
    func end()
}

extension GPUIDisplaySink {
    func register(glyph: GPUIGlyph) {}
    func register(text: GPUIText, as resource: GPUIResource) {}
    func release(glyph: GPUIResource) {}
    func release(text: GPUIResource) {}
}

extension GPUIColor {
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func packed(_ color: CGColor) -> UInt32 {
        guard color.pattern == nil, let channels = color.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components else { return 0 }
        return pack(channels)
    }

    static func unpacked(_ color: UInt32) -> CGColor {
        let rgba = channels(color)
        return CGColor.loomSRGB(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
    }
}

final class GPUIDisplayEncoder: GPUIDisplaySink {
    private var writer = GPUIDisplayListWriter()
    private var pixels: [(wordOffset: Int, data: NSData)] = []
    private var sequence: UInt64 = 0
    private var records = GPUIFrameRecords()
    private(set) var changes: Bool {
        get { records.changes }
        set { records.changes = newValue }
    }

    func begin(sequence: UInt64, time: Double) {
        records.begin(after: self.sequence)
        self.sequence = sequence
        pixels.removeAll()
        writer.begin(sequence: sequence, time: time)
    }

    func register(_ image: GPUIImageUpload) {
        changes = true
        writer.register(image)
        pixels.append((writer.count, image.bgra))
    }

    func register(path: GPUIResource, commands: [GPUIPathCommand]) {
        changes = true
        writer.register(path: path, commands: commands)
    }

    func register(glyph: GPUIGlyph) {
        changes = true
        writer.register(glyph: glyph)
        pixels.append((writer.count, Data(glyph.pixels) as NSData))
    }

    func register(text: GPUIText, as resource: GPUIResource) {
        changes = true
        writer.register(text: text, as: resource)
    }

    func keep(_ range: Range<Int>) {
        switch records.keep(range) {
        case let .starts(range, base)?: writer.keep(range, of: base)
        case let .extends(count)?: writer.extendKeep(to: count)
        case nil: break
        }
    }

    func draw(_ item: GPUIItem) {
        records.draw()
        writer.draw(item)
    }

    func release(image: GPUIResource) {
        changes = true
        writer.release(image: image)
    }

    func release(path: GPUIResource) {
        changes = true
        writer.release(path: path)
    }

    func release(glyph: GPUIResource) {
        changes = true
        writer.release(glyph: glyph)
    }

    func release(text: GPUIResource) {
        changes = true
        writer.release(text: text)
    }

    func end() {
        records.end()
        writer.end()
    }

    func take() -> [NSData] {
        let parts = GPUIDisplaySegments.segments(pixels, count: writer.count, isEmpty: { $0.length == 0 }) { writer.bytes($0) as NSData }
        pixels.removeAll()
        return parts
    }
}

private struct GPUIDisplayListWriter {
    private enum Opcode: UInt32 {
        case begin = 1, end, quad, linearGradient, image, path
        case pushClip, popClip, pushOpacity, popOpacity, pushTransform, popTransform
        case registerImage, releaseImage, registerPath, releasePath
        case registerGlyph, releaseGlyph, registerText, releaseText, text, registerColorGlyph
        case keep = 32
        case radialGradient = 64, sweepGradient, beginMask, maskContent, endMask
        case backdrop, beginShadow, endShadow, pushBlend, popBlend, pushLayer, popLayer, ring
    }

    private var words = ContiguousArray<UInt32>()
    var count: Int { words.count }

    private mutating func word(_ value: UInt32) { words.append(value) }

    private mutating func wide(_ value: UInt64) {
        word(UInt32(truncatingIfNeeded: value))
        word(UInt32(truncatingIfNeeded: value >> 32))
    }

    private mutating func scalar(_ value: Float) { word(value.isFinite ? value.bitPattern : 0) }
    private mutating func scalar(_ value: CGFloat) { scalar(Float(value)) }

    private mutating func point(_ value: CGPoint) {
        scalar(value.x)
        scalar(value.y)
    }

    private mutating func rect(_ value: CGRect) {
        scalar(value.origin.x)
        scalar(value.origin.y)
        scalar(value.size.width)
        scalar(value.size.height)
    }

    private mutating func radii(_ value: GPUIRadii) {
        scalar(value.topLeft)
        scalar(value.topRight)
        scalar(value.bottomRight)
        scalar(value.bottomLeft)
    }

    private mutating func curve(_ value: GPUIRadii) {
        if value.continuous { word(1) }
    }

    private mutating func resource(_ value: GPUIResource) {
        wide(value.handle)
        wide(value.generation)
    }

    private mutating func record(_ opcode: Opcode, _ payload: Int = 0) {
        word(opcode.rawValue)
        word(UInt32(8 + payload))
    }

    mutating func begin(sequence: UInt64, time: Double) {
        words.removeAll(keepingCapacity: true)
        record(.begin, 24)
        word(2)
        word(2)
        wide(sequence)
        wide(time.bitPattern)
    }

    mutating func keep(_ range: Range<Int>, of base: UInt64) {
        record(.keep, 16)
        wide(base)
        word(UInt32(range.lowerBound))
        word(UInt32(range.count))
    }

    mutating func extendKeep(to count: Int) { words[words.count - 1] = UInt32(count) }

    mutating func register(_ image: GPUIImageUpload) {
        record(.registerImage, 28 + image.bgra.length)
        resource(image.resource)
        word(UInt32(image.width))
        word(UInt32(image.height))
        word(UInt32(image.bytesPerRow))
    }

    mutating func register(path: GPUIResource, commands: [GPUIPathCommand]) {
        record(.registerPath, 20 + commands.count * 28)
        resource(path)
        word(UInt32(commands.count))
        for command in commands {
            word(command.verb.rawValue)
            point(command.first)
            point(command.second)
            point(command.third)
        }
    }

    mutating func release(image: GPUIResource) {
        record(.releaseImage, 16)
        resource(image)
    }

    mutating func release(path: GPUIResource) {
        record(.releasePath, 16)
        resource(path)
    }

    mutating func register(glyph: GPUIGlyph) {
        record(glyph.colored ? .registerColorGlyph : .registerGlyph, 24 + glyph.pixels.count)
        resource(glyph.resource)
        word(UInt32(glyph.width))
        word(UInt32(glyph.height))
    }

    mutating func register(text: GPUIText, as resource: GPUIResource) {
        record(.registerText, 20 + text.spots.count * 20)
        self.resource(resource)
        word(UInt32(text.spots.count))
        for spot in text.spots {
            wide(spot.glyph.resource.handle)
            scalar(Float(spot.x))
            scalar(Float(spot.y))
            word(spot.color)
        }
    }

    mutating func release(glyph: GPUIResource) {
        record(.releaseGlyph, 16)
        resource(glyph)
    }

    mutating func release(text: GPUIResource) {
        record(.releaseText, 16)
        resource(text)
    }

    mutating func draw(_ item: GPUIItem) {
        switch item {
        case let .quad(quad):
            record(.quad, 64 + quad.radii.curveBytes)
            rect(quad.rect)
            radii(quad.radii)
            word(quad.fill)
            scalar(quad.borderWidth)
            word(quad.border)
            scalar(quad.shadow.x)
            scalar(quad.shadow.y)
            scalar(quad.shadow.blur)
            scalar(quad.shadow.spread)
            word(quad.shadow.color)
            curve(quad.radii)
        case let .gradient(gradient):
            let opcode: Opcode = gradient.kind == .linear ? .linearGradient : gradient.kind == .radial ? .radialGradient : .sweepGradient
            record(opcode, 52 + gradient.stops.count * 8 + gradient.radii.curveBytes)
            rect(gradient.rect)
            radii(gradient.radii)
            point(gradient.start)
            point(gradient.end)
            word(UInt32(gradient.stops.count))
            for stop in gradient.stops {
                scalar(stop.location)
                word(stop.color)
            }
            curve(gradient.radii)
        case let .image(image):
            record(.image, 68 + image.radii.curveBytes)
            resource(image.resource)
            rect(image.rect)
            radii(image.radii)
            rect(image.source)
            scalar(image.opacity)
            curve(image.radii)
        case let .path(path):
            record(.path, 60 + path.dashes.count * 4)
            resource(path.resource)
            word(path.paint.rawValue)
            word(path.color)
            scalar(path.width)
            word(path.cap.rawValue)
            word(path.join.rawValue)
            word(path.evenOdd ? 1 : 0)
            scalar(path.miterLimit)
            scalar(path.trimStart)
            scalar(path.trimEnd)
            scalar(path.dashPhase)
            word(UInt32(path.dashes.count))
            for dash in path.dashes { scalar(dash) }
        case let .ring(ring):
            record(.ring, 36 + ring.arcs.count * 8)
            rect(ring.rect)
            scalar(ring.radius)
            scalar(ring.width)
            word(ring.top)
            word(ring.bottom)
            word(UInt32(ring.arcs.count))
            for arc in ring.arcs {
                scalar(arc.start)
                scalar(arc.length)
            }
        case let .text(run):
            record(.text, 44)
            resource(run.resource)
            rect(run.rect)
            scalar(run.size.width)
            scalar(run.size.height)
            scalar(run.opacity)
        case let .pushClip(clip, corners):
            record(.pushClip, 32 + corners.curveBytes)
            rect(clip)
            radii(corners)
            curve(corners)
        case .popClip: record(.popClip)
        case let .pushOpacity(opacity):
            record(.pushOpacity, 4)
            scalar(opacity)
        case .popOpacity: record(.popOpacity)
        case let .pushTransform(transform):
            record(.pushTransform, 24)
            scalar(transform.a)
            scalar(transform.b)
            scalar(transform.c)
            scalar(transform.d)
            scalar(transform.tx)
            scalar(transform.ty)
        case .popTransform: record(.popTransform)
        case .beginMask: record(.beginMask)
        case .maskContent: record(.maskContent)
        case .endMask: record(.endMask)
        case let .backdrop(backdrop):
            record(.backdrop, 68 + backdrop.radii.curveBytes)
            rect(backdrop.rect)
            radii(backdrop.radii)
            scalar(backdrop.look.blur)
            scalar(backdrop.look.chroma)
            scalar(backdrop.look.level)
            scalar(backdrop.look.slope)
            scalar(backdrop.look.bend)
            word(backdrop.tint)
            word(backdrop.fallback)
            word(backdrop.isLinear ? 1 : 0)
            scalar(backdrop.look.rim)
            curve(backdrop.radii)
        case let .beginShadow(shadow):
            record(.beginShadow, 20)
            scalar(shadow.x)
            scalar(shadow.y)
            scalar(shadow.blur)
            word(shadow.color)
            word(shadow.hidesContent ? 1 : 0)
        case .endShadow: record(.endShadow)
        case let .pushBlend(blend, opacity):
            record(.pushBlend, 8)
            word(blend.rawValue)
            scalar(opacity)
        case .popBlend: record(.popBlend)
        case .pushLayer: record(.pushLayer)
        case .popLayer: record(.popLayer)
        }
    }

    mutating func end() { record(.end) }

    func bytes(_ range: Range<Int>) -> Data {
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 10.14.4, *) {
            let source = Span<UInt8>(viewing: words.span.extracting(range).bytes)
            var data = Data(count: source.count)
            var target = data.mutableSpan
            for i in 0..<source.count { target[i] = source[i] }
            return data
        }
        #endif
        var data = Data(capacity: range.count * 4)
        LoomWireBytes.appendWords(Array(words[range]), to: &data)
        return data
    }
}
#endif
