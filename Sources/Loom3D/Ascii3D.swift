import Foundation
import LoomCore
import LoomGeometry
import LoomSIMD

public struct Ascii3DConfig: Equatable {
    public static let defaultRamp = " .:-=+*#%@"
    public static let defaultEdges = "|/-\\"
    public static let defaultWater = " .-~=≈"
    public static let defaultGrass = " .,;!|"
    public static let defaultStars = "·+*"
    public static let quietGlyphs = " .,"
    public static let maxRamp = 24
    public static let maxSet = 8
    public static let maxPalette = 16
    public static let cellWidth: ClosedRange<Float> = 4...32
    public static let cellHeight: ClosedRange<Float> = 6...48

    public var cell = SIMD2<Float>(6, 10)
    public var ramp = Ascii3DConfig.defaultRamp
    public var edges = true
    public var edgeGlyphs = Ascii3DConfig.defaultEdges
    public var water = Ascii3DConfig.defaultWater
    public var grass = Ascii3DConfig.defaultGrass
    public var stars: Float = 0
    public var palette: [UInt32] = []
    public var hueShift: Float = 0
    public var fog: SIMD2<Float>? = nil
    public var fogColor: UInt32? = nil
    public var background: UInt32? = nil
    public var horizon: UInt32? = nil
    public var shade: Float = 0.12
    public var exposure: Float = 1
    public var edgeThreshold: Float = 0.15
    public var glow: Float = 1
    public var vignette: Float = 0
    public var animate = true
    public var bold = false
    public var crisp = false
    public var levels = 0
    public var quiet: Float = 0
    public var outline: Float = 0
    public var outlineColor: UInt32? = nil
    public var focus: Float = 0.5
    public var groundDim: Float = 0
    public var aerial: Float = 0
    public var aerialRange: SIMD2<Float>? = nil

    public init() {}

    public init?(_ value: Value?) {
        guard let value else { return nil }
        if case .bool(false) = value { return nil }
        if case .null = value { return nil }
        guard case let .record(r) = value else {
            if value.isTruthy { self.init() } else { return nil }
            return
        }
        if let enabled = r["enabled"], !enabled.isTruthy { return nil }
        self.init()
        if let c = r["cell"] {
            if let list = c.asList, list.count == 2, let w = list[0].asDouble, let h = list[1].asDouble, w.isFinite, h.isFinite {
                cell = SIMD2(Float(w).clamped(Self.cellWidth), Float(h).clamped(Self.cellHeight))
            } else if let s = c.asDouble, s.isFinite {
                cell = SIMD2(Float(s).clamped(Self.cellWidth), (Float(s) * 5 / 3).clamped(Self.cellHeight))
            }
        }
        if let s = r["ramp"]?.asString, !s.isEmpty { ramp = String(s.prefix(Self.maxRamp)) }
        if let e = r["edges"] { edges = e.isTruthy }
        if let s = r["edgeGlyphs"]?.asString, s.count == 4 { edgeGlyphs = s }
        if let s = r["water"]?.asString, !s.isEmpty { water = String(s.prefix(Self.maxSet)) }
        if let s = r["grass"]?.asString, !s.isEmpty { grass = String(s.prefix(Self.maxSet)) }
        stars = Self.number(r["stars"], stars, 0...0.25)
        if let list = r["palette"]?.asList {
            palette = list.prefix(Self.maxPalette).map { Scene3DModel.color($0, 0xFFFF_FFFF) }
        }
        hueShift = Self.number(r["hueShift"], hueShift, 0...1)
        if let f = r["fog"]?.asList, f.count == 2, let near = f[0].asDouble, let far = f[1].asDouble, near.isFinite, far.isFinite {
            let n = Float(near).clamped(0...100_000)
            fog = SIMD2(n, max(n + 0.01, Float(far).clamped(0...100_000)))
        }
        if let c = r["fogColor"] { fogColor = Scene3DModel.color(c, 0xFF00_0000) }
        if let c = r["background"] { background = Scene3DModel.color(c, 0xFF00_0000) }
        if let c = r["horizon"] { horizon = Scene3DModel.color(c, 0xFF00_0000) }
        shade = Self.number(r["shade"], shade, 0...1)
        exposure = Self.number(r["exposure"], exposure, 0.05...8)
        edgeThreshold = Self.number(r["edgeThreshold"], edgeThreshold, 0.02...1)
        glow = Self.number(r["glow"], glow, 0...4)
        vignette = Self.number(r["vignette"], vignette, 0...1)
        if let a = r["animate"] { animate = a.isTruthy }
        if let b = r["bold"] { bold = b.isTruthy }
        if let c = r["crisp"] { crisp = c.isTruthy }
        if let l = r["levels"]?.asDouble, l.isFinite { levels = l < 2 ? 0 : Int(Float(l).clamped(2...64)) }
        quiet = Self.number(r["quiet"], quiet, 0...1)
        (outline, outlineColor) = Self.outline(r["outline"])
        focus = Self.number(r["focus"], focus, 0...1)
        groundDim = Self.number(r["groundDim"], groundDim, 0...1)
        aerial = Self.number(r["aerial"], aerial, 0...1)
        if let f = r["aerialRange"]?.asList, f.count == 2, let near = f[0].asDouble, let far = f[1].asDouble, near.isFinite, far.isFinite {
            let n = Float(near).clamped(0...100_000)
            aerialRange = SIMD2(n, max(n + 0.01, Float(far).clamped(0...100_000)))
        }
    }

    static func outline(_ v: Value?) -> (Float, UInt32?) {
        guard let v else { return (0, nil) }
        if case .bool(let on) = v { return (on ? 1 : 0, nil) }
        if let d = v.asDouble { return (d.isFinite ? Float(d).clamped(0...1) : 0, nil) }
        if v.asString != nil { return (1, Scene3DModel.color(v, 0xFFFF_FFFF)) }
        if let list = v.asList, list.count == 2, list[0].asString != nil {
            let strength = list[1].asDouble.map { $0.isFinite ? Float($0).clamped(0...1) : 1 } ?? 1
            return (strength, Scene3DModel.color(list[0], 0xFFFF_FFFF))
        }
        return (0, nil)
    }

    var asciiAerialRange: SIMD2<Float> { aerialRange ?? fog ?? SIMD2(12, 60) }

    static func number(_ v: Value?, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
        guard let d = v?.asDouble, d.isFinite else { return fallback }
        return Float(d).clamped(range)
    }
}

struct AsciiGlyphSet: Equatable {
    var ramp: [Character] = []
    var edges: [Character] = []
    var water: [Character] = []
    var grass: [Character] = []
    var stars: [Character] = []
    var quiet: [Character] = Array(Ascii3DConfig.quietGlyphs)

    var all: [Character] { ramp + edges + water + grass + stars + quiet }
    var edgeStart: Int { ramp.count }
    var waterStart: Int { ramp.count + edges.count }
    var grassStart: Int { waterStart + water.count }
    var starStart: Int { grassStart + grass.count }
    var quietStart: Int { starStart + stars.count }
}

struct GlyphFace3D {
    let font: LoomFont

    init(size: CGFloat, weight: LoomFontWeight, legacyBold: Bool) {
        if #available(macOS 10.15, *) {
            font = LoomFont.monospacedSystemFont(ofSize: size, weight: weight)
        } else {
            font = LoomFont.loomMonospaced(ofSize: size, weight: legacyBold ? .bold : .regular)
        }
    }

    private var lineHeight: CGFloat { font.lineAscent + font.lineDescent }

    func size(fittingWidth width: CGFloat, height: CGFloat) -> CGFloat {
        let size = font.pointSize
        let advance = font.advance(of: font.glyph(for: Array("M".utf16)) ?? 0)
        return max(1, min(width / max(0.4, advance / size), height / max(0.8, lineHeight / size)))
    }

    func baseline(height: CGFloat) -> CGFloat {
        ((height - font.lineAscent - font.lineDescent) / 2 + font.lineDescent).rounded()
    }

    func contains(_ character: Character) -> Bool {
        let units = Array(String(character).utf16)
        guard units.count == 1 else { return false }
        return character == " " || font.glyph(for: units) != nil
    }

    private func fallback(for text: String) -> LoomFont? {
        let font = font.substitute(for: text)
        if font.hasColorGlyphs { return nil }
        let name = font.fontName
        return name.contains("Emoji") || name == "LastResort" ? nil : font
    }

    func draw(_ character: Character, in slot: CGRect, baseline: CGFloat, maxWidth: CGFloat? = nil, fallback usesFallback: Bool = false, context: CGContext) {
        let text = String(character), units = Array(text.utf16)
        var face = font, found = font.glyph(for: units)
        if found == nil, usesFallback, let other = fallback(for: text) {
            face = other
            found = other.glyph(for: units)
        }
        guard let glyph = found else { return }
        var width = face.advance(of: glyph)
        if let maxWidth, width > maxWidth, width > 0 {
            face = face.scaled(by: maxWidth / width)
            width = face.advance(of: glyph)
        }
        face.draw(glyph, at: CGPoint(x: slot.minX + (slot.width - width) / 2, y: baseline), in: context)
    }
}

final class GlyphCanvas3D {
    let width: Int
    let height: Int
    let context: CGContext

    init?(width: Int, height: Int) {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(false)
        self.width = width
        self.height = height
        self.context = context
    }

    func clear() {
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 1, alpha: 1)
    }

    func pixels() -> [UInt8]? {
        guard let image = context.makeImage(), let data = image.dataProvider?.data as Data?,
              image.bytesPerRow >= width, data.count >= image.bytesPerRow * height else { return nil }
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height)
        for y in 0 ..< height {
            let row = data.startIndex + y * image.bytesPerRow
            pixels.append(contentsOf: data[row ..< row + width])
        }
        return pixels
    }
}

extension AsciiGlyphAtlas {
    struct Key: Equatable {
        var slot: SIMD2<Int>
        var config: Ascii3DConfig
        var fontName: String
    }

    static func face(size: CGFloat, bold: Bool) -> GlyphFace3D {
        GlyphFace3D(size: size, weight: bold ? .semibold : .medium, legacyBold: bold)
    }

    static func glyphSet(_ config: Ascii3DConfig, face: GlyphFace3D) -> AsciiGlyphSet {
        func filtered(_ s: String, keepSpace: Bool) -> [Character] {
            var out: [Character] = []
            for c in s where face.contains(c) && !out.contains(c) { out.append(c) }
            if out.isEmpty && keepSpace { out = [" "] }
            return out
        }
        var set = AsciiGlyphSet()
        set.ramp = Array(filtered(config.ramp, keepSpace: true).prefix(Ascii3DConfig.maxRamp))
        set.edges = config.edgeGlyphs.map { face.contains($0) ? $0 : " " }
        if set.edges.count != 4 { set.edges = Array(Ascii3DConfig.defaultEdges) }
        set.water = Array(filtered(config.water, keepSpace: true).prefix(Ascii3DConfig.maxSet))
        set.grass = Array(filtered(config.grass, keepSpace: true).prefix(Ascii3DConfig.maxSet))
        set.stars = Array(filtered(Ascii3DConfig.defaultStars, keepSpace: true).prefix(4))
        return set
    }

    static func draw(slot: SIMD2<Int>, config: Ascii3DConfig) -> (glyphs: AsciiGlyphSet, pixels: [UInt8])? {
        guard slot.x >= 2, slot.y >= 2, slot.x <= 256, slot.y <= 256 else { return nil }
        let probe = AsciiGlyphAtlas.face(size: 10, bold: config.bold)
        let set = AsciiGlyphAtlas.glyphSet(config, face: probe)
        let characters = set.all
        guard !characters.isEmpty, characters.count <= 64 else { return nil }
        let face = AsciiGlyphAtlas.face(size: probe.size(fittingWidth: CGFloat(slot.x), height: CGFloat(slot.y)), bold: config.bold)
        let baseline = face.baseline(height: CGFloat(slot.y))
        guard let canvas = GlyphCanvas3D(width: slot.x * characters.count, height: slot.y) else { return nil }
        canvas.clear()
        let context = canvas.context
        context.setAllowsFontSubpixelPositioning(true)
        for (i, c) in characters.enumerated() where c != " " {
            let cell = CGRect(x: i * slot.x, y: 0, width: slot.x, height: slot.y)
            context.saveGState()
            context.clip(to: cell)
            face.draw(c, in: cell, baseline: baseline, context: context)
            context.restoreGState()
        }
        return canvas.pixels().map { (glyphs: set, pixels: $0) }
    }
}

extension GlyphAtlas3D {
    static let slot = SIMD2<Int>(40, 64)
    static let first: UInt8 = 33
    static let count = 94
    static let weights = 3
    static let ascii: [UInt32] = (0..<UInt32(count)).map { UInt32(first) + $0 }

    static func bytes(glyphs: Int) -> Int {
        let w = slot.x, h = slot.y
        var total = 0, lw = w, lh = h
        while true {
            total += lw * lh
            if lw == 1 && lh == 1 { break }
            lw = max(1, lw / 2)
            lh = max(1, lh / 2)
        }
        return total * glyphs * weights
    }

    static func face(size: CGFloat, weight: Int) -> GlyphFace3D {
        GlyphFace3D(size: size, weight: weight == 0 ? .medium : (weight == 1 ? .bold : .heavy), legacyBold: weight != 0)
    }

    static func draw(_ scalars: [UInt32]) -> [[UInt8]]? {
        guard let canvas = GlyphCanvas3D(width: slot.x, height: slot.y) else { return nil }
        let cell = CGRect(x: 0, y: 0, width: slot.x, height: slot.y)
        let size = Self.face(size: 10, weight: 0).size(fittingWidth: cell.width * 0.86, height: cell.height * 0.94)
        var slices: [[UInt8]] = []
        for weight in 0 ..< weights {
            let face = Self.face(size: size, weight: weight), baseline = face.baseline(height: cell.height)
            for scalar in scalars {
                canvas.clear()
                if let scalar = UnicodeScalar(scalar) {
                    face.draw(Character(scalar), in: cell, baseline: baseline, maxWidth: cell.width * 0.96, fallback: true, context: canvas.context)
                }
                guard let pixels = canvas.pixels() else { return nil }
                slices.append(pixels)
            }
        }
        return slices
    }
}

extension AsciiPipelines {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct AU {
        float4 grid; float4 target; float4 sets0; float4 sets1; float4 sets2;
        float4 tone; float4 fog; float4 fogColor; float4 background; float4 view; float4 horizon;
        float4 read0; float4 read1; float4 read2; float4 read3; float4 fineRects[8]; float4 nodeSets[8]; float4 nodeTints[8]; float4 palette[16];
    };

    constant int SX = \(samplesX);
    constant int SY = \(samplesY);

    vertex float4 loomAsciiVertex(uint vid [[vertex_id]]) {
        return float4(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0, 0.0, 1.0);
    }

    static float3 toLinear(float3 c) { return pow(max(c, 0.0), 2.2); }
    static float3 toDisplay(float3 c) { return pow(max(c, 0.0), 1.0 / 2.2); }

    static float3 oklab(float3 c) {
        float l = 0.4122214708 * c.r + 0.5363325363 * c.g + 0.0514459929 * c.b;
        float m = 0.2119034982 * c.r + 0.6806995451 * c.g + 0.1073969566 * c.b;
        float s = 0.0883024619 * c.r + 0.2817188376 * c.g + 0.6299787005 * c.b;
        l = pow(max(l, 0.0), 1.0 / 3.0); m = pow(max(m, 0.0), 1.0 / 3.0); s = pow(max(s, 0.0), 1.0 / 3.0);
        return float3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                      1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                      0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s);
    }

    static float3 fromOklab(float3 L) {
        float l = L.x + 0.3963377774 * L.y + 0.2158037573 * L.z;
        float m = L.x - 0.1055613458 * L.y - 0.0638541728 * L.z;
        float s = L.x - 0.0894841775 * L.y - 1.2914855480 * L.z;
        l = l * l * l; m = m * m * m; s = s * s * s;
        return max(float3(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                         -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                         -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s), 0.0);
    }

    static float3 shiftHue(float3 lab, float k) {
        if (k <= 0.0) { return lab; }
        float t = clamp((lab.x - 0.5) * 2.4, -1.0, 1.0);
        float c = length(lab.yz) + abs(t) * k * 0.025;
        float h = atan2(lab.z, lab.y);
        float target = t > 0.0 ? 1.4835 : 4.6251;
        float d = target - h;
        d -= 6.2831853 * floor((d + 3.1415927) / 6.2831853);
        h += d * abs(t) * k * 0.55;
        return float3(lab.x, c * cos(h), c * sin(h));
    }

    static float hash12(float2 p) {
        float3 p3 = fract(float3(p.xyx) * 0.1031);
        p3 += dot(p3, p3.yzx + 33.33);
        return fract((p3.x + p3.y) * p3.z);
    }

    static float luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

    static float3 quantize(float3 c, float levels) {
        if (levels < 1.5) { return c; }
        float steps = levels - 1.0;
        return floor(saturate(c) * steps + 0.5) / steps;
    }

    static int direction(float2 g) {
        float a = atan2(g.y, g.x);
        if (a < 0.0) { a += 3.1415927; }
        int bin = int(floor(a / 0.7853982 + 0.5)) % 4;
        return bin;
    }

    struct CellOut { float4 a [[color(0)]]; float4 b [[color(1)]]; };

    static uint2 clampTexel(int2 p, int2 size) { return uint2(clamp(p, int2(0), size - 1)); }

    fragment float loomAsciiDog(float4 pos [[position]], texture2d<float> scene [[texture(0)]]) {
        int2 p = int2(pos.xy);
        int2 size = int2(scene.get_width(), scene.get_height());
        const float w3[3] = {0.25, 0.5, 0.25};
        const float w5[5] = {0.0625, 0.25, 0.375, 0.25, 0.0625};
        float g1 = 0.0, g2 = 0.0;
        for (int b = -2; b <= 2; b++) {
            for (int a = -2; a <= 2; a++) {
                float l = luma(scene.read(clampTexel(p + int2(a, b), size)).rgb);
                g2 += w5[a + 2] * w5[b + 2] * l;
                if (abs(a) <= 1 && abs(b) <= 1) { g1 += w3[a + 1] * w3[b + 1] * l; }
            }
        }
        return (g1 - g2) > 0.004 ? 1.0 : 0.0;
    }

    fragment float loomAsciiEdge(float4 pos [[position]], texture2d<float> dog [[texture(0)]], depth2d<float> depth [[texture(1)]], texture2d<float> gbuf [[texture(2)]]) {
        int2 p = int2(pos.xy);
        int2 size = int2(dog.get_width(), dog.get_height());
        float d[3][3], f[3][3], e[3][3];
        for (int b = -1; b <= 1; b++) {
            for (int a = -1; a <= 1; a++) {
                uint2 t = clampTexel(p + int2(a, b), size);
                d[b + 1][a + 1] = depth.read(t);
                f[b + 1][a + 1] = gbuf.read(t).a;
                e[b + 1][a + 1] = dog.read(t).r;
            }
        }
        uint style = uint(gbuf.read(uint2(p)).g * 7.0 + 0.5);
        float2 gd = float2((d[0][2] + 2.0 * d[1][2] + d[2][2]) - (d[0][0] + 2.0 * d[1][0] + d[2][0]),
                           (d[2][0] + 2.0 * d[2][1] + d[2][2]) - (d[0][0] + 2.0 * d[0][1] + d[0][2]));
        float lap = abs(4.0 * d[1][1] - d[0][1] - d[2][1] - d[1][0] - d[1][2]);
        float near = max(min(min(1.0 - d[0][1], 1.0 - d[2][1]), min(min(1.0 - d[1][0], 1.0 - d[1][2]), 1.0 - d[1][1])), 1.0e-6);
        if (lap / near > 0.6 && length(gd) > 0.0) { return float(direction(gd) + 5) * 0.125; }
        float2 gf = float2((f[0][2] + 2.0 * f[1][2] + f[2][2]) - (f[0][0] + 2.0 * f[1][0] + f[2][0]),
                           (f[2][0] + 2.0 * f[2][1] + f[2][2]) - (f[0][0] + 2.0 * f[0][1] + f[0][2]));
        if (length(gf) > 0.55 && d[1][1] < 1.0) { return float(direction(gf) + 1) * 0.125; }
        if (style == 1u || style == 2u) { return 0.0; }
        float2 gl = float2((e[0][2] + 2.0 * e[1][2] + e[2][2]) - (e[0][0] + 2.0 * e[1][0] + e[2][0]),
                           (e[2][0] + 2.0 * e[2][1] + e[2][2]) - (e[0][0] + 2.0 * e[0][1] + e[0][2]));
        if (length(gl) > 1.5) { return float(direction(gl) + 1) * 0.125; }
        return 0.0;
    }

    static CellOut shadeCell(float2 cell, float2 grid, float2 cellPx, int sx, int sy, constant AU &u,
                             texture2d<float> scene, texture2d<float> gbuf, texture2d<float> edges, sampler ls, bool fineCell, thread float &fineShare) {
        float2 inv = 1.0 / u.target.xy;
        float2 sceneSize = float2(scene.get_width(), scene.get_height());
        int2 sceneMax = int2(sceneSize) - 1;
        float time = u.target.z;
        int samples = sx * sy;
        float3 sum = float3(0.0);
        float depthSum = 0.0;
        int sky = 0;
        int classes[8] = {0, 0, 0, 0, 0, 0, 0, 0};
        int votes[4] = {0, 0, 0, 0};
        int silhouette = 0;
        float fillSum = 0.0;
        float4 tintSum = float4(0.0);
        float lumSum = 0.0, lumSquares = 0.0;
        for (int j = 0; j < sy; j++) {
            for (int i = 0; i < sx; i++) {
                float2 at = (cell + (float2(i, j) + 0.5) / float2(sx, sy)) / grid * sceneSize;
                uint2 t = uint2(clamp(int2(at), int2(0), sceneMax));
                float4 c = scene.read(t);
                float4 g = gbuf.read(t);
                uint setIndex = min(uint(g.b * 15.0 + 0.5) >> 1, 7u);
                float4 node = u.nodeSets[setIndex];
                float4 tint = u.nodeTints[setIndex];
                tintSum += float4(tint.rgb * tint.a, tint.a);
                c.rgb *= node.x;
                fillSum += node.y;
                uint code = uint(edges.read(t).r * 8.0 + 0.5);
                if (code > 4u || (code > 0u && node.z < 0.5)) { votes[(code - 1u) & 3u] += 1; }
                if (code > 4u) { silhouette += 1; }
                sum += c.rgb;
                float l = luma(c.rgb);
                lumSum += l;
                lumSquares += l * l;
                if (g.r > 0.998) { sky += 1; } else { depthSum += g.r; }
                classes[clamp(int(g.g * 7.0 + 0.5), 0, 7)] += 1;
            }
        }
        fineShare = float(classes[6] + classes[7]) / float(samples);
        classes[5] += classes[6];
        classes[0] += classes[7];
        int cls = 0;
        for (int k = 1; k < 5; k++) { if (classes[k] > classes[cls]) { cls = k; } }
        bool isSky = sky * 2 > samples;
        if (!isSky && classes[5] * 4 >= samples) { cls = 5; }
        float meanLuma = lumSum / float(samples);
        float contrast = sqrt(max(lumSquares / float(samples) - meanLuma * meanLuma, 0.0));
        int best = 0;
        for (int k = 1; k < 4; k++) { if (votes[k] > votes[best]) { best = k; } }

        float3 avg = sum / float(samples);
        float depthCode = isSky ? 1.0 : depthSum / float(max(1, samples - sky));
        float distance = depthCode >= 0.999 ? 1.0e6 : 8.0 * depthCode / max(1.0 - depthCode, 1.0e-3);

        float halo = 0.0;
        float3 haloColor = float3(0.0);
        float haloWeight = 0.0;
        float2 origin = cell * cellPx;
        float2 center = origin + cellPx * 0.5;
        for (int k = 0; k < 12; k++) {
            float angle = float(k) * 0.5235988 + (k >= 6 ? 0.26 : 0.0);
            float radius = (k % 2 == 0 ? 1.6 : 3.4) * cellPx.y;
            float2 uv = (center + float2(cos(angle), sin(angle)) * radius) * inv;
            uint2 gt = uint2(clamp(uv * sceneSize, float2(0.0), sceneSize - 1.0));
            float m = float(uint(gbuf.read(gt).b * 15.0 + 0.5) & 1u);
            float w = k % 2 == 0 ? 1.0 : 0.6;
            halo += m * w;
            haloWeight += w;
            haloColor += scene.sample(ls, uv).rgb * m;
        }
        float glowAround = halo / haloWeight;
        haloColor = halo > 1.0e-3 ? haloColor / max(halo / 0.8, 1.0e-3) : float3(0.0);
        float haloStrength = u.tone.w * smoothstep(0.0, 0.5, glowAround);

        float3 lin = toLinear(avg) * u.tone.x;
        float3 haloLin = toLinear(min(haloColor, 1.0));
        lin += haloLin * haloStrength * 0.3;
        float3 lab = oklab(lin);
        float fogAmount = 0.0;
        if (u.fog.z > 0.5 && !isSky) {
            fogAmount = smoothstep(u.fog.x, u.fog.y, distance);
            lab = mix(lab, oklab(toLinear(u.fogColor.rgb)), fogAmount);
        }
        lab = shiftHue(lab, u.tone.z);
        float lightness = lab.x;
        float hash = hash12(cell);

        int rampCount = int(u.sets0.x);
        float level = saturate((lightness - 0.12) / 0.78);
        float quiet = u.read0.x, focus = u.read0.y, groundDim = u.read0.z;
        float far = (u.read0.w > 0.0 && !isSky) ? u.read0.w * smoothstep(u.read1.y, u.read1.z, distance) : 0.0;
        bool ground = cls == 2;
        int edgeVotes = votes[0] + votes[1] + votes[2] + votes[3];
        bool outlined = u.read1.x > 0.0 && !isSky && cls != 4 && float(silhouette) >= u.sets0.w * float(samples);
        float activity = contrast * 2.2 + float(edgeVotes) / float(samples);
        bool calm = quiet > 0.0 && !isSky && !outlined && ground && activity < mix(0.05, 0.22, quiet);
        level *= 1.0 - 0.5 * far;
        if (ground) { level *= 1.0 - 0.4 * groundDim; }
        if (cls == 5) { level = saturate(level + 0.2 * focus); }
        int glyph = min(int(level * float(rampCount)), rampCount - 1);

        float3 fgLab = lab;
        fgLab.x = min(1.0, lab.x * 1.12 + 0.1);
        fgLab.yz *= 1.2;
        float3 bgLin = toLinear(avg) * u.tone.x * u.tone.y + haloLin * haloStrength * 0.1;
        if (u.fog.z > 0.5 && !isSky) { bgLin = mix(bgLin, toLinear(u.fogColor.rgb) * u.tone.y, fogAmount); }
        if (ground || calm) {
            float dim = ground ? groundDim : groundDim * 0.6;
            fgLab.x *= 1.0 - 0.45 * dim;
            fgLab.yz *= 1.0 - 0.65 * dim;
            bgLin *= 1.0 - 0.5 * dim;
        }
        float fill = isSky ? 0.0 : fillSum / float(samples);
        if (fill > 0.0) { bgLin = mix(bgLin, toLinear(avg) * u.tone.x * 0.85, fill); }
        if (cls == 5) {
            fgLab.x = min(1.0, fgLab.x + 0.12 * focus);
            fgLab.yz *= 1.0 + 0.4 * focus;
            bgLin *= 1.0 + 0.8 * focus;
        }

        float animate = u.target.w;
        float plain = 0.0;
        bool edge = u.sets0.z > 0.5 && float(votes[best]) >= u.sets0.w * float(samples);
        if (isSky) {
            float down = saturate(cell.y / max(grid.y - 1.0, 1.0));
            bgLin = u.horizon.w > 0.5 ? mix(toLinear(u.background.rgb), toLinear(u.horizon.rgb), smoothstep(0.0, 0.55, down) * 0.85 + 0.15 * down)
                                      : toLinear(u.background.rgb) * mix(0.6, 1.5, down);
            glyph = 0;
            float starCount = u.sets2.y;
            if (u.sets2.z > 0.0 && starCount > 0.0 && hash < u.sets2.z) {
                float twinkle = animate > 0.5 ? 0.65 + 0.35 * sin(time * (1.3 + hash * 3.0) + hash * 40.0) : 1.0;
                glyph = int(u.sets2.x) + min(int(hash12(cell + 17.0) * starCount), int(starCount) - 1);
                fgLab = oklab(float3(0.86, 0.85, 0.80) * twinkle);
            }
            edge = false;
        } else if (cls == 1) {
            int count = int(u.sets1.y);
            float wave = animate > 0.5 ? sin(time * 1.9 + cell.x * 0.55 + cell.y * 1.35 + hash * 2.0) : 0.0;
            float shimmer = 0.88 + 0.18 * wave;
            float3 skyLab = oklab(toLinear(u.horizon.w > 0.5 ? mix(u.background.rgb, u.horizon.rgb, 0.6) : u.background.rgb * 1.4));
            float fresnel = 0.38 + 0.12 * wave;
            fgLab = mix(fgLab, float3(max(skyLab.x, fgLab.x), skyLab.yz), fresnel);
            bgLin = mix(bgLin, toLinear(fromOklab(skyLab)) * u.tone.y * 1.5, fresnel * 0.6);
            level = saturate(level + fresnel * 0.25);
            fgLab.x = min(1.0, fgLab.x * shimmer);
            int w = clamp(int(level * float(count) + wave * 0.9 + 0.35), 0, count - 1);
            glyph = int(u.sets1.x) + w;
            if (animate > 0.5 && lightness > 0.32 && hash12(cell + floor(time * 2.5 + hash * 7.0)) > 0.975) {
                glyph = int(u.sets2.x) + int(u.sets2.y) - 1;
                fgLab.x = 0.97;
            }
        } else if (cls == 2) {
            int count = int(u.sets1.w);
            float sway = animate > 0.5 ? sin(time * 1.3 + cell.x * 0.35 + hash * 6.2831) : 0.0;
            float band = animate > 0.5 ? sin(cell.x * 0.09 - time * 1.1 + cell.y * 0.05 + 0.8 * sin(time * 0.31 + cell.y * 0.13)) : -1.0;
            float patch = 0.5 + 0.5 * sin(cell.y * 0.19 - cell.x * 0.03 + time * 0.37);
            float gust = smoothstep(0.955, 0.995, band) * smoothstep(0.3, 0.75, patch);
            int g = clamp(int(level * float(count) + 0.3 * sway + (hash - 0.5) * 0.9), 0, count - 1);
            glyph = int(u.sets1.z) + g;
            if (gust > 0.4 && level > 0.12) { glyph = int(u.sets0.y) + 1; fgLab.x = min(1.0, fgLab.x + 0.07 * gust); }
        } else if (cls == 3) {
            glyph = rampCount - 1;
            fgLab.x = min(1.0, max(fgLab.x, 0.82));
            fgLab.yz *= 1.25;
            bgLin = toLinear(avg) * 0.55;
            edge = false;
        } else if (cls == 4) {
            plain = 1.0;
            edge = false;
        }
        if (calm) {
            int quietStart = int(u.read2.w);
            float density = mix(0.5, 0.07, quiet);
            bool gusting = cls == 2 && glyph == int(u.sets0.y) + 1;
            if (!gusting) {
                glyph = quietStart + (hash < density ? (hash12(cell + 5.0) < 0.6 ? 1 : 2) : 0);
                fgLab.x = mix(fgLab.x, oklab(bgLin).x + 0.16, 0.45 * quiet);
            }
            bgLin = mix(bgLin, toLinear(avg) * u.tone.x * max(u.tone.y, 0.1), 0.35 * quiet);
            edge = false;
        }
        if (edge) { glyph = int(u.sets0.y) + best; }
        float outlineStrength = 0.0;
        if (outlined) {
            int dir = 0;
            for (int k = 1; k < 4; k++) { if (votes[k] > votes[dir]) { dir = k; } }
            glyph = int(u.sets0.y) + dir;
            outlineStrength = u.read1.x;
            float3 ink = u.read1.w > 0.5 ? u.read2.xyz : float3(0.97, fgLab.yz * 0.45);
            fgLab = mix(fgLab, ink, outlineStrength);
            bgLin *= 1.0 - 0.6 * outlineStrength;
        }
        if (far > 0.0) {
            float3 bgFar = oklab(bgLin);
            bgFar.yz *= 1.0 - 0.75 * far;
            bgLin = fromOklab(bgFar);
            fgLab.yz *= 1.0 - 0.85 * far;
            fgLab.x = mix(fgLab.x, bgFar.x + 0.16, 0.55 * far);
        }

        if (!isSky && tintSum.w > 0.0) {
            fgLab = mix(fgLab, tintSum.rgb / tintSum.w, min(1.0, tintSum.w / float(samples)));
        }
        if (fineCell && !isSky && silhouette > 0 && plain < 0.5) {
            int dir = 0;
            for (int k = 1; k < 4; k++) { if (votes[k] > votes[dir]) { dir = k; } }
            glyph = int(u.sets0.y) + dir;
            fgLab = float3(max(fgLab.x, 0.93), fgLab.yz * 0.4);
        }
        int paletteCount = int(u.sets2.w);
        if (paletteCount > 0) {
            float bestDistance = 1.0e9;
            float3 pick = fgLab;
            for (int k = 0; k < 16; k++) {
                if (k >= paletteCount) { break; }
                float3 p = u.palette[k].xyz;
                float3 d = (p - fgLab) * float3(1.0, 1.6, 1.6);
                float dd = dot(d, d);
                if (dd < bestDistance) { bestDistance = dd; pick = p; }
            }
            fgLab = float3(mix(pick.x, fgLab.x, 0.35), pick.yz);
        }
        float3 bgLab = oklab(bgLin);
        if (!isSky && fill > 0.25 && bgLab.x > 0.55 && cls != 3) {
            fgLab.x = min(fgLab.x, bgLab.x - 0.3);
        } else if (!isSky && !(outlined && u.read1.w > 0.5)) {
            fgLab.x = max(fgLab.x, bgLab.x + 0.14);
        }
        CellOut o;
        o.a = float4(toDisplay(fromOklab(fgLab)), float(glyph) / 255.0);
        o.b = float4(toDisplay(bgLin), plain);
        return o;
    }

    fragment CellOut loomAsciiCell(float4 pos [[position]], constant AU &u [[buffer(0)]],
                                   texture2d<float> scene [[texture(0)]], texture2d<float> gbuf [[texture(1)]],
                                   texture2d<float> edges [[texture(2)]], sampler ls [[sampler(0)]]) {
        float2 cell = floor(pos.xy);
        float fineShare = 0.0;
        CellOut o = shadeCell(cell, u.grid.xy, u.grid.zw, SX, SY, u, scene, gbuf, edges, ls, false, fineShare);
        int rects = int(u.read3.y);
        bool inside = false;
        for (int i = 0; i < 8; i++) {
            if (i >= rects) { break; }
            float4 r = u.fineRects[i];
            if (cell.x >= r.x && cell.x < r.z && cell.y >= r.y && cell.y < r.w) { inside = true; break; }
        }
        if (inside && fineShare >= 0.5 && o.b.a < 0.75) { o.b.a = 0.5; }
        return o;
    }

    fragment CellOut loomAsciiFine(float4 pos [[position]], constant AU &u [[buffer(0)]],
                                   texture2d<float> scene [[texture(0)]], texture2d<float> gbuf [[texture(1)]],
                                   texture2d<float> edges [[texture(2)]], texture2d<float> parent [[texture(3)]], sampler ls [[sampler(0)]]) {
        float2 sub = floor(pos.xy);
        float level = max(u.read3.x, 1.0);
        float flag = parent.read(uint2(sub / level)).a;
        if (flag < 0.25 || flag > 0.75) {
            CellOut z;
            z.a = float4(0.0);
            z.b = float4(0.0);
            return z;
        }
        float fineShare = 0.0;
        int n = int(level);
        return shadeCell(sub, u.grid.xy * level, u.grid.zw / level, max(1, SX / n), max(1, SY / n), u, scene, gbuf, edges, ls, true, fineShare);
    }

    fragment float4 loomAsciiCompose(float4 pos [[position]], constant AU &u [[buffer(0)]],
                                     texture2d<float> cellA [[texture(0)]], texture2d<float> cellB [[texture(1)]],
                                     texture2d<float> atlas [[texture(2)]], texture2d<float> scene [[texture(3)]],
                                     texture2d<float> fineA [[texture(4)]], texture2d<float> fineB [[texture(5)]],
                                     texture2d<float> fineAtlas [[texture(6)]], texture2d<float> gbuf [[texture(7)]], sampler ls [[sampler(0)]]) {
        float2 p = pos.xy;
        uint2 cellSize = uint2(u.grid.zw);
        uint2 cell = uint2(p) / cellSize;
        float4 a = cellA.read(cell);
        float mode = cellB.read(cell).a;
        float3 color;
        if (mode > 0.75) {
            float2 gsize = float2(gbuf.get_width(), gbuf.get_height());
            uint2 gt = uint2(clamp(p / u.target.xy * gsize, float2(0.0), gsize - 1.0));
            color = scene.sample(ls, p / u.target.xy).rgb * u.nodeSets[min(uint(gbuf.read(gt).b * 15.0 + 0.5) >> 1, 7u)].x;
        } else if (mode > 0.25) {
            uint level = uint(max(u.read3.x, 1.0));
            uint2 halfCell = max(cellSize / level, uint2(1u));
            uint2 sub = min(uint2(p) / halfCell, cell * level + (level - 1u));
            float4 fa = fineA.read(sub);
            uint glyph = uint(fa.a * 255.0 + 0.5);
            uint2 local = min(uint2(p) - sub * halfCell, halfCell - 1u);
            float coverage = fineAtlas.read(uint2(glyph * halfCell.x + local.x, local.y)).r;
            color = mix(quantize(fineB.read(sub).rgb, u.read3.w), quantize(fa.rgb, u.read3.w), coverage);
        } else {
            bool crisp = u.read3.z > 0.5;
            float3 bg = crisp ? cellB.read(cell).rgb : cellB.sample(ls, p / (u.grid.zw * u.grid.xy)).rgb;
            uint glyph = uint(a.a * 255.0 + 0.5);
            uint2 local = uint2(p) - cell * cellSize;
            float coverage = atlas.read(uint2(glyph * cellSize.x + local.x, local.y)).r;
            color = mix(quantize(bg, u.read3.w), quantize(a.rgb, u.read3.w), coverage);
        }
        if (u.fog.w > 0.0) {
            float2 at = u.read3.z > 0.5 ? (float2(cell) + 0.5) * float2(cellSize) : p;
            float2 q = at / u.view.xy * 2.0 - 1.0;
            color *= 1.0 - u.fog.w * 0.45 * dot(q, q) * 0.5;
        }
        return float4(color, 1.0);
    }
    """
}

extension Ascii3DConfig {
    struct GlyphKey: Equatable {
        var ramp: String
        var edgeGlyphs: String
        var water: String
        var grass: String
        var bold: Bool
    }

    var glyphKey: GlyphKey { GlyphKey(ramp: ramp, edgeGlyphs: edgeGlyphs, water: water, grass: grass, bold: bold) }

    var animatesWithoutNodes: Bool { animate && stars > 0 }
}
