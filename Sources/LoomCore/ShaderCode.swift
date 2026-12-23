import Foundation

public struct LoomShaderInfo: Equatable {
    public var name: String
    public var kind: String
    public var argCount: Int
    public var colorArgs: [Int]
    public var source: String
    public var line: Int
    public var readsColorsByComputedIndex = false

    public init(name: String, kind: String, argCount: Int, colorArgs: [Int], source: String, line: Int) {
        self.name = name
        self.kind = kind
        self.argCount = argCount
        self.colorArgs = colorArgs
        self.source = source
        self.line = line
    }

    public var value: Value {
        .record(["source": .string(source), "kind": .string(kind), "args": .int(argCount), "colors": .list(colorArgs.map { .int($0) }), "line": .int(line)])
    }

    public init?(name: String, value: Value) {
        guard case let .record(r) = value, let source = r["source"]?.text, let kind = r["kind"]?.text else { return nil }
        self.init(name: name, kind: kind, argCount: r["args"]?.asInt ?? 0, colorArgs: (r["colors"]?.asList ?? []).map { $0.asInt ?? 0 }, source: source, line: r["line"]?.asInt ?? 1)
    }
}

public enum LoomShaderCode {
    public static let curated: Set<String> = ["identity", "grayscale", "tint", "shimmer", "wave", "pixellate", "mosaic", "ripple", "aurora", "meshGradient", "blob", "glow", "noise", "gradient", "atlas", "quad"]
    public static let instanced: Set<String> = ["atlas", "quad"]
    public static let kinds: [String: String] = ["COLOR_EFFECT": "color", "DISTORTION_EFFECT": "distortion", "LAYER_EFFECT": "layer", "FILL": "fill", "INSTANCE": "instance", "MATERIAL": "material"]
    public static let modifierKinds: [String: String] = ["colorEffect": "color", "distortionEffect": "distortion", "layerEffect": "layer"]
    public static let maxUntrustedArgument: Float = 64
    public static let maxInstances = 512
    public static let maxAppInstances = 16384

    public static func analyze(name: String, source: String, line: Int) -> LoomShaderInfo? {
        let scanner = ShaderScanner(source)
        let nameUTF8 = name.utf8
        var kind: String?
        var count = 0
        var colors: Set<Int> = []
        var anyColor = false
        var i = scanner.startIndex
        while i < scanner.endIndex {
            switch scanner.utf8[i] {
            case 47:
                if let end = scanner.matchComment(at: i) {
                    i = end
                    continue
                }
            case 76:
                if let matched = scanner.matchDeclaration(at: i, name: nameUTF8) {
                    kind = matched
                }
            case 117:
                if let index = scanner.matchArgsSubscript(at: i) {
                    count = max(count, min(index, 7) + 1)
                }
            case 108:
                if let index = scanner.matchLoomArg(at: i) {
                    count = max(count, min(index, 7) + 1)
                } else if let read = scanner.matchLoomColor(at: i) {
                    if let index = read.index { colors.insert(index) } else { anyColor = true }
                }
            default:
                break
            }
            scanner.utf8.formIndex(after: &i)
        }
        guard let kind else { return nil }
        var info = LoomShaderInfo(name: name, kind: kind, argCount: min(count, 8), colorArgs: colors.sorted(), source: source, line: line)
        info.readsColorsByComputedIndex = anyColor
        return info
    }

    public static func shaders(in meta: LoomRecord) -> [LoomShaderInfo] {
        guard case let .record(r)? = meta["shaders"] else { return [] }
        return r.keys.sorted().compactMap { name in
            r[name].flatMap { LoomShaderInfo(name: name, value: $0) }
        }
    }

    public static func program(_ shaders: [LoomShaderInfo], file: String = "screen.loom") -> String {
        var out = header + "\n"
        for s in shaders { out += "#line \(s.line) \"\(file)\"\n" + s.source + "\n" }
        return out
    }

    public static func firstError(_ log: String, file: String = "screen.loom") -> (line: Int, column: Int, message: String)? {
        let scanner = ShaderScanner(log)
        let fileUTF8 = file.utf8
        let firstFileByte = fileUTF8.first
        var i = scanner.startIndex
        while true {
            if let firstFileByte {
                guard i < scanner.endIndex else { return nil }
                if scanner.utf8[i] != firstFileByte {
                    scanner.utf8.formIndex(after: &i)
                    continue
                }
            }
            if let parsed = scanner.matchError(at: i, file: fileUTF8) {
                return parsed
            }
            guard i < scanner.endIndex else { return nil }
            scanner.utf8.formIndex(after: &i)
        }
    }

    private struct ShaderScanner {
        typealias Index = String.UTF8View.Index
        let utf8: String.UTF8View
        let startIndex: Index
        let endIndex: Index

        init(_ source: String) {
            utf8 = source.utf8
            startIndex = utf8.startIndex
            endIndex = utf8.endIndex
        }

        private func isWhitespace(_ b: UInt8) -> Bool {
            b == 32 || (b >= 9 && b <= 13)
        }

        private func isIdentStart(_ b: UInt8) -> Bool {
            (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95
        }

        private func isIdentContinue(_ b: UInt8) -> Bool {
            isIdentStart(b) || (b >= 48 && b <= 57)
        }

        private func skipWhitespace(_ index: Index) -> Index {
            var i = index
            while i < endIndex, isWhitespace(utf8[i]) { utf8.formIndex(after: &i) }
            return i
        }

        private func match(_ literal: String.UTF8View, at index: Index) -> Index? {
            var i = index
            var j = literal.startIndex
            let literalEnd = literal.endIndex
            while j < literalEnd {
                guard i < endIndex, utf8[i] == literal[j] else { return nil }
                utf8.formIndex(after: &i)
                literal.formIndex(after: &j)
            }
            return i
        }

        private func matchByte(_ byte: UInt8, at index: Index) -> Index? {
            guard index < endIndex, utf8[index] == byte else { return nil }
            return utf8.index(after: index)
        }

        private func scanDigits(at index: Index) -> (value: Int, next: Index)? {
            var i = index
            var value = 0
            var overflow = false
            while i < endIndex {
                let b = utf8[i]
                guard b >= 48 && b <= 57 else { break }
                if !overflow {
                    let (mul, o1) = value.multipliedReportingOverflow(by: 10)
                    let (add, o2) = mul.addingReportingOverflow(Int(b - 48))
                    if o1 || o2 { overflow = true } else { value = add }
                }
                utf8.formIndex(after: &i)
            }
            guard i > index else { return nil }
            return (overflow ? 0 : value, i)
        }

        private static let loomPrefix = "LOOM_".utf8
        private static let colorEffect = "COLOR_EFFECT".utf8
        private static let distortionEffect = "DISTORTION_EFFECT".utf8
        private static let layerEffect = "LAYER_EFFECT".utf8
        private static let fillKind = "FILL".utf8
        private static let instanceKind = "INSTANCE".utf8
        private static let materialKind = "MATERIAL".utf8
        private static let argsWord = "args".utf8
        private static let loomArgWord = "loom_arg".utf8
        private static let loomColorWord = "loom_color".utf8
        private static let errorMarker = ": error: ".utf8

        func matchComment(at index: Index) -> Index? {
            guard let afterSlash = matchByte(47, at: index) else { return nil }
            if var i = matchByte(47, at: afterSlash) {
                while i < endIndex, utf8[i] != 10 { utf8.formIndex(after: &i) }
                return i
            }
            guard var i = matchByte(42, at: afterSlash) else { return nil }
            while i < endIndex {
                if let afterStar = matchByte(42, at: i), let end = matchByte(47, at: afterStar) { return end }
                utf8.formIndex(after: &i)
            }
            return i
        }

        func matchDeclaration(at index: Index, name: String.UTF8View) -> String? {
            guard let afterPrefix = match(Self.loomPrefix, at: index) else { return nil }
            let kind: String
            var i: Index
            if let next = match(Self.colorEffect, at: afterPrefix) {
                kind = "color"
                i = next
            } else if let next = match(Self.distortionEffect, at: afterPrefix) {
                kind = "distortion"
                i = next
            } else if let next = match(Self.layerEffect, at: afterPrefix) {
                kind = "layer"
                i = next
            } else if let next = match(Self.fillKind, at: afterPrefix) {
                kind = "fill"
                i = next
            } else if let next = match(Self.instanceKind, at: afterPrefix) {
                kind = "instance"
                i = next
            } else if let next = match(Self.materialKind, at: afterPrefix) {
                kind = "material"
                i = next
            } else {
                return nil
            }
            guard let afterOpen = matchByte(40, at: skipWhitespace(i)) else { return nil }
            let identStart = skipWhitespace(afterOpen)
            guard identStart < endIndex, isIdentStart(utf8[identStart]) else { return nil }
            var identEnd = utf8.index(after: identStart)
            while identEnd < endIndex, isIdentContinue(utf8[identEnd]) { utf8.formIndex(after: &identEnd) }
            guard matchByte(41, at: skipWhitespace(identEnd)) != nil else { return nil }
            guard utf8[identStart ..< identEnd].elementsEqual(name) else { return nil }
            return kind
        }

        func matchArgsSubscript(at index: Index) -> Int? {
            guard let (_, value) = parseArgsSubscript(at: index) else { return nil }
            return value ?? 7
        }

        private func parseArgsSubscript(at index: Index) -> (next: Index, value: Int?)? {
            guard let afterU = matchByte(117, at: index) else { return nil }
            guard let afterDot = matchByte(46, at: skipWhitespace(afterU)) else { return nil }
            guard let afterArgs = match(Self.argsWord, at: skipWhitespace(afterDot)) else { return nil }
            guard let afterOpen = matchByte(91, at: skipWhitespace(afterArgs)) else { return nil }
            let start = skipWhitespace(afterOpen)
            if let digits = scanDigits(at: start), let afterClose = matchByte(93, at: skipWhitespace(digits.next)) {
                return (afterClose, digits.value)
            }
            guard start < endIndex, utf8[start] != 93 else { return nil }
            var depth = 1
            var i = start
            while i < endIndex {
                let b = utf8[i]
                utf8.formIndex(after: &i)
                if b == 91 {
                    depth += 1
                } else if b == 93 {
                    depth -= 1
                    if depth == 0 { return (i, nil) }
                } else if b == 59 || b == 123 || b == 125 {
                    return nil
                }
            }
            return nil
        }

        func matchLoomArg(at index: Index) -> Int? {
            guard let afterName = match(Self.loomArgWord, at: index) else { return nil }
            guard let afterOpen = matchByte(40, at: skipWhitespace(afterName)) else { return nil }
            guard let afterU = matchByte(117, at: skipWhitespace(afterOpen)) else { return nil }
            guard let afterComma = matchByte(44, at: skipWhitespace(afterU)) else { return nil }
            let start = skipWhitespace(afterComma)
            if let digits = scanDigits(at: start) { return digits.value }
            guard start < endIndex, utf8[start] != 41, utf8[start] != 44 else { return nil }
            return 7
        }

        func matchLoomColor(at index: Index) -> (index: Int?, next: Index)? {
            guard let afterName = match(Self.loomColorWord, at: index) else { return nil }
            guard let afterOpen = matchByte(40, at: skipWhitespace(afterName)) else { return nil }
            guard let parsed = parseArgsSubscript(at: skipWhitespace(afterOpen)) else { return nil }
            guard let afterClose = matchByte(41, at: skipWhitespace(parsed.next)) else { return nil }
            return (parsed.value, afterClose)
        }

        func matchError(at index: Index, file: String.UTF8View) -> (line: Int, column: Int, message: String)? {
            guard let afterFile = match(file, at: index) else { return nil }
            guard let afterColon1 = matchByte(58, at: afterFile) else { return nil }
            guard let line = scanDigits(at: afterColon1) else { return nil }
            guard let afterColon2 = matchByte(58, at: line.next) else { return nil }
            guard let column = scanDigits(at: afterColon2) else { return nil }
            guard let msgStart = match(Self.errorMarker, at: column.next) else { return nil }
            var msgEnd = msgStart
            while msgEnd < endIndex, utf8[msgEnd] != 10 { utf8.formIndex(after: &msgEnd) }
            return (line.value, column.value, String(decoding: utf8[msgStart ..< msgEnd], as: UTF8.self))
        }
    }

    public static let header = """
#ifndef LOOM_SHADER_HEADER
#define LOOM_SHADER_HEADER

#include <metal_stdlib>
using namespace metal;

struct LoomUniforms {
    float2 size;
    float time;
    float scale;
    float4 args[8];
    float contentScale;
    float sourceScale;
    float2 targetSize;
};

struct LoomContent {
    texture2d<half> texture;
    float scale;

    half4 sample(float2 position) const {
        constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_zero);
        return texture.sample(s, position * scale);
    }
};

struct LoomShaderInputs {
    texture2d<half> first;
    texture2d<half> second;
    sampler firstSampler;
    sampler secondSampler;

    texture2d<half> sourceTexture;
    float sourceScale;

    half4 sample0(float2 uv) const { return first.sample(firstSampler, uv); }
    half4 sample1(float2 uv) const { return second.sample(secondSampler, uv); }
    half4 sample0(float2 uv, float lod) const { return first.sample(firstSampler, uv, level(lod)); }
    half4 sample1(float2 uv, float lod) const { return second.sample(secondSampler, uv, level(lod)); }
    half4 source(float2 position) const {
        constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_zero);
        return sourceTexture.sample(s, position * sourceScale);
    }
};

struct LoomInstanceData {
    float2 center;
    float2 size;
    float scale;
    float rotation;
    float opacity;
    float cell;
    float4 cellRect;
    float4 args;
    float4 cellBox;
};

struct LoomInstanceVertex {
    float4 position [[position]];
    float2 uv;
    float2 cellUV;
    float opacity [[flat]];
    float cell [[flat]];
    float index [[flat]];
    float4 args [[flat]];
    float4 cellRect [[flat]];
    float4 cellBox [[flat]];
};

struct LoomInstance {
    float2 uv;
    float2 cellUV;
    float opacity;
    float cell;
    float index;
    float4 args;
    float4 cellRect;
    float4 cellBox;
};

struct LoomSceneVertex {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float4 color;
    float4 lightPos;
    uint params [[flat]];
};

struct LoomSceneUniforms {
    float4 camera;
    float4 light;
    float2 viewport;
    float time;
    float scale;
    float4 args[8];
};

struct LoomSurface {
    float3 world;
    float3 normal;
    float4 color;
    float3 view;
    float2 screen;
};

#define LOOM_INPUTS LoomShaderInputs{loom_first, loom_second, loom_sampler0, loom_sampler1, loom_source, u.sourceScale}

static inline __attribute__((unused)) half4 loom_color(float4 c) {
    return half4(half3(c.rgb * c.a), half(c.a));
}

static inline __attribute__((unused)) float loom_arg(constant LoomUniforms &u, int i, float fallback) {
    return u.args[i].x != 0 ? u.args[i].x : fallback;
}

static inline __attribute__((unused)) float loom_arg(constant LoomSceneUniforms &u, int i, float fallback) {
    return u.args[i].x != 0 ? u.args[i].x : fallback;
}

#define LOOM_FRAGMENT(NAME) \\
fragment half4 NAME(float4 loom_frag [[position]], constant LoomUniforms &u [[buffer(0)]], texture2d<half> loom_texture [[texture(0)]], texture2d<half> loom_first [[texture(1)]], texture2d<half> loom_second [[texture(2)]], texture2d<half> loom_source [[texture(3)]], sampler loom_sampler0 [[sampler(0)]], sampler loom_sampler1 [[sampler(1)]])

#define LOOM_COLOR_EFFECT(NAME) \\
static half4 NAME##_body(float2 position, half4 color, constant LoomUniforms &u, LoomShaderInputs inputs); \\
LOOM_FRAGMENT(NAME) { \\
    LoomContent c = { loom_texture, u.contentScale }; \\
    float2 p = loom_frag.xy / u.scale; \\
    return NAME##_body(p, c.sample(p), u, LOOM_INPUTS); \\
} \\
static half4 NAME##_body(float2 position, half4 color, constant LoomUniforms &u, LoomShaderInputs inputs)

#define LOOM_DISTORTION_EFFECT(NAME) \\
static float2 NAME##_body(float2 position, constant LoomUniforms &u, LoomShaderInputs inputs); \\
LOOM_FRAGMENT(NAME) { \\
    LoomContent c = { loom_texture, u.contentScale }; \\
    return c.sample(NAME##_body(loom_frag.xy / u.scale, u, LOOM_INPUTS)); \\
} \\
static float2 NAME##_body(float2 position, constant LoomUniforms &u, LoomShaderInputs inputs)

#define LOOM_LAYER_EFFECT(NAME) \\
static half4 NAME##_body(float2 position, LoomContent layer, constant LoomUniforms &u, LoomShaderInputs inputs); \\
LOOM_FRAGMENT(NAME) { \\
    LoomContent c = { loom_texture, u.contentScale }; \\
    return NAME##_body(loom_frag.xy / u.scale, c, u, LOOM_INPUTS); \\
} \\
static half4 NAME##_body(float2 position, LoomContent layer, constant LoomUniforms &u, LoomShaderInputs inputs)

#define LOOM_FILL(NAME) \\
static half4 NAME##_body(float2 position, constant LoomUniforms &u, LoomShaderInputs inputs); \\
LOOM_FRAGMENT(NAME) { \\
    return NAME##_body(loom_frag.xy / u.scale, u, LOOM_INPUTS); \\
} \\
static half4 NAME##_body(float2 position, constant LoomUniforms &u, LoomShaderInputs inputs)


#define LOOM_INSTANCE(NAME) \\
static half4 NAME##_body(float2 position, LoomInstance instance, constant LoomUniforms &u, LoomShaderInputs inputs); \\
fragment half4 NAME(LoomInstanceVertex loom_in [[stage_in]], constant LoomUniforms &u [[buffer(0)]], texture2d<half> loom_first [[texture(1)]], texture2d<half> loom_second [[texture(2)]], texture2d<half> loom_source [[texture(3)]], sampler loom_sampler0 [[sampler(0)]], sampler loom_sampler1 [[sampler(1)]]) { \\
    LoomInstance i = { loom_in.uv, loom_in.cellUV, loom_in.opacity, loom_in.cell, loom_in.index, loom_in.args, loom_in.cellRect, loom_in.cellBox }; \\
    return NAME##_body(loom_in.position.xy / u.scale, i, u, LOOM_INPUTS); \\
} \\
static half4 NAME##_body(float2 position, LoomInstance instance, constant LoomUniforms &u, LoomShaderInputs inputs)

#define LOOM_MATERIAL(NAME) \\
static half4 NAME##_body(LoomSurface surface, constant LoomSceneUniforms &u, LoomShaderInputs inputs); \\
fragment half4 NAME(LoomSceneVertex loom_in [[stage_in]], constant LoomSceneUniforms &u [[buffer(4)]], texture2d<half> loom_first [[texture(5)]], texture2d<half> loom_second [[texture(6)]], texture2d<half> loom_source [[texture(7)]], sampler loom_sampler0 [[sampler(4)]], sampler loom_sampler1 [[sampler(5)]]) { \\
    LoomSurface s = { loom_in.world, normalize(loom_in.normal), loom_in.color, normalize(u.camera.xyz - loom_in.world), loom_in.position.xy / u.viewport }; \\
    return NAME##_body(s, u, LoomShaderInputs{loom_first, loom_second, loom_sampler0, loom_sampler1, loom_source, 1.0}); \\
} \\
static half4 NAME##_body(LoomSurface surface, constant LoomSceneUniforms &u, LoomShaderInputs inputs)
#endif
"""
}
