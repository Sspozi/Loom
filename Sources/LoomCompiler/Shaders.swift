import LoomCore

extension Codegen {
    static let shaderModifiers: Set<String> = ["shader", "colorEffect", "distortionEffect", "layerEffect"]

    private mutating func shaderInfo(at index: Int, named name: String) -> LoomShaderInfo? {
        if let info = analyzedShaders[index], info.name.utf8.elementsEqual(name.utf8) { return info }
        let shader = file.shaders[index]
        let info = LoomShaderCode.analyze(name: name, source: shader.source, line: shader.loc.line)
        analyzedShaders[index] = info
        return info
    }

    mutating func shaderTable() throws -> Value {
        var table: [String: Value] = [:]
        for (index, s) in file.shaders.enumerated() {
            guard trust == .app else { throw error("shader \(s.name): custom Metal needs app trust; this document is \(trust.name), which may only use the built-in shaders", s.loc) }
            guard let info = shaderInfo(at: index, named: s.name) else {
                throw error("shader \(s.name) must define LOOM_COLOR_EFFECT(\(s.name)), LOOM_DISTORTION_EFFECT(\(s.name)), LOOM_LAYER_EFFECT(\(s.name)) or LOOM_FILL(\(s.name))", s.loc)
            }
            table[s.name] = info.value
        }
        return .record(table)
    }

    mutating func checkShaderCall(_ name: ExprAST, _ positional: [ExprAST], via: String, fill: Bool, instanced: Bool = false, loc: Location) throws {
        guard case let .literal(.string(n)) = name else { return }
        guard let index = file.shaders.firstIndex(where: { $0.name == n }) else {
            if trust < .app && !LoomShaderCode.curated.contains(n) {
                throw error("shader \(n) is not one of the built-in shaders (\(LoomShaderCode.curated.sorted().joined(separator: ", "))) that a \(trust.name) document may use", loc)
            }
            let builtIn = LoomShaderCode.curated.contains(n)
            if LoomShaderCode.instanced.contains(n) != instanced && (builtIn || !instanced) {
                throw error(instanced ? "MetalView(instances:) needs a LOOM_INSTANCE shader such as atlas or quad; \(n) is not one" : "\(n) is an instanced shader; use it with MetalView(\"\(n)\", instances: ...)", loc)
            }
            return
        }
        guard let info = shaderInfo(at: index, named: n) else { return }
        if info.kind == "material" { throw error("\(n) is a LOOM_MATERIAL shader; use it on a Scene3D node with .material(.shader(\"\(n)\"))", loc) }
        if instanced && info.kind != "instance" { throw error("MetalView(instances:) needs a LOOM_INSTANCE shader; \(n) is a \(info.kind) shader", loc) }
        if !instanced && info.kind == "instance" { throw error("\(n) is a LOOM_INSTANCE shader; use it with MetalView(\"\(n)\", instances: ...)", loc) }
        if fill && !instanced && info.kind != "fill" { throw error("MetalView needs a LOOM_FILL shader; \(n) is a \(info.kind) shader", loc) }
        if !fill && info.kind == "fill" { throw error("\(n) is a LOOM_FILL shader; use it with MetalView(\"\(n)\")", loc) }
        if let want = LoomShaderCode.modifierKinds[via], want != info.kind { throw error(".\(via) needs a \(want) shader; \(n) is a \(info.kind) shader", loc) }
        try checkShaderArguments(n, positional, info, loc: loc)
    }

    func checkShaderArguments(_ n: String, _ positional: [ExprAST], _ info: LoomShaderInfo, zeroMeansNoColor: Bool = false, loc: Location) throws {
        if positional.count > info.argCount { throw error("shader \(n) reads \(info.argCount) argument\(info.argCount == 1 ? "" : "s") but gets \(positional.count)", loc) }
        for (i, a) in positional.enumerated() {
            guard case let .literal(v) = a else { continue }
            let isColor = info.colorArgs.contains(i)
            switch v {
            case .int, .double, .bool:
                if isColor && !(zeroMeansNoColor && v.asDouble == 0) { throw error("argument \(i + 1) of shader \(n) is a colour (loom_color(u.args[\(i)])); got a number", loc) }
            case .string:
                if !isColor, !info.readsColorsByComputedIndex { throw error("argument \(i + 1) of shader \(n) is a number; got a colour", loc) }
            default: break
            }
        }
    }

    mutating func noteTextureSources(_ expression: ExprAST) {
        switch expression {
        case let .list(items):
            for item in items { noteTextureSources(item) }
        case let .ternary(_, yes, no):
            noteTextureSources(yes)
            noteTextureSources(no)
        case let .record(fields):
            for (key, value) in fields where key == "element" {
                if case let .literal(.string(id)) = value { textureSourceIDs.insert(id) }
                else { dynamicTextureSource = true }
            }
        default: dynamicTextureSource = true
        }
    }

    private mutating func checkShaderPasses(_ e: ExprAST, loc: Location) throws {
        guard case let .list(items) = e else { return }
        guard items.count <= 8 else { throw error("shader takes at most 8 passes", loc) }
        for item in items {
            guard case let .record(fields) = item else { continue }
            var hasBlur = false
            var hasEdge = false
            var shader: ExprAST?
            var args: [ExprAST]?
            var hasPointer = false
            for (key, value) in fields {
                switch key {
                case "blur", "scale":
                    if key == "blur" { hasBlur = true }
                    if case let .list(list) = value, list.count != 2 { throw error("a pass \(key) is one number or [x, y]", loc) }
                case "shader": shader = value
                case "edge":
                    hasEdge = true
                    if case let .literal(.string(mode)) = value, mode != "clear", mode != "extend" { throw error("a blur edge is \"clear\" or \"extend\"", loc) }
                case "within":
                    hasEdge = true
                    if case let .list(list) = value, list.count != 4 { throw error("a blur within is [x, y, width, height] in points", loc) }
                case "linear":
                    hasEdge = true
                    if case let .literal(flag) = value, flag != .bool(true), flag != .bool(false) { throw error("a blur linear is true or false", loc) }
                case "args":
                    if case let .list(list) = value { args = list }
                case "pointer":
                    hasPointer = true
                    if case let .literal(slot) = value, !(slot.asInt.map { $0 >= 0 && $0 < 8 } ?? false) { throw error("a pass pointer is an argument slot from 0 to 7", loc) }
                default: throw error("unknown shader pass field \(key); a pass takes blur (with edge, within and linear) or shader (with args and pointer), and scale", loc)
                }
            }
            if hasBlur == (shader != nil) { throw error("a shader pass takes exactly one of blur: or shader:", loc) }
            if hasBlur, args != nil { throw error("a blur pass takes no args", loc) }
            if hasEdge, !hasBlur { throw error("edge:, within: and linear: apply to blur passes only", loc) }
            if hasPointer, hasBlur { throw error("pointer: applies to shader passes only", loc) }
            guard let shader else { continue }
            guard trust == .app else { throw error("custom shader passes need app trust; a \(trust.name) document may use blur passes only", loc) }
            guard case let .literal(.string(n)) = shader, let index = file.shaders.firstIndex(where: { $0.name == n }), let info = shaderInfo(at: index, named: n) else { continue }
            if info.kind == "instance" || info.kind == "material" { throw error("\(n) is a LOOM_\(info.kind.uppercased()) shader; a shader pass takes a colour, distortion, layer or fill shader", loc) }
            let positional = args ?? []
            if positional.count > info.argCount { throw error("shader \(n) reads \(info.argCount) argument\(info.argCount == 1 ? "" : "s") but gets \(positional.count)", loc) }
        }
    }

    mutating func shaderValue(_ args: [Arg], fill: Bool, via: String = "shader", scope: Scope, loc: Location) throws -> PropValue {
        var name: ExprAST?
        var positional: [ExprAST] = []
        var fields: [(String, ExprAST)] = []
        var instanced = false
        for a in args {
            let loc = a.loc ?? loc
            guard case let .expr(e) = a.value else { throw error("shader takes values, not actions", loc) }
            switch a.label {
            case nil:
                if name == nil { name = e } else { positional.append(e) }
            case "shader", "name":
                name = e
            case "textures":
                guard trust == .app else { throw error("independent shader textures require app trust", loc) }
                if case let .list(items) = e, items.count > 2 { throw error("shader takes at most two independent textures", loc) }
                noteTextureSources(e)
                fields.append(("textures", e))
            case "animated":
                fields.append(("animated", e))
            case "animatesArgs":
                fields.append(("animatesArgs", e))
            case "clock":
                if case let .record(items) = e {
                    for (key, _) in items where !["speed", "boost", "boostDuration", "boostCurve", "key", "name", "since", "from", "to", "duration", "curve"].contains(key) {
                        throw error("unknown shader clock field \(key); a clock takes speed, boost, boostDuration, boostCurve, key, name, since, from, to, duration and curve", loc)
                    }
                }
                fields.append(("clock", e))
            case "still":
                guard fill else { throw error("still: belongs to MetalView", loc) }
                fields.append(("still", e))
            case "passes":
                try checkShaderPasses(e, loc: loc)
                fields.append(("passes", e))
            case "instances":
                guard fill else { throw error("instances: belongs to MetalView", loc) }
                if case let .list(items) = e, items.count > (trust == .app ? LoomShaderCode.maxAppInstances : LoomShaderCode.maxInstances) {
                    throw error("MetalView takes at most \(trust == .app ? LoomShaderCode.maxAppInstances : LoomShaderCode.maxInstances) instances in a \(trust.name) document", loc)
                }
                instanced = true
                fields.append(("instances", e))
            case "args":
                guard case let .list(items) = e else { throw error("shader args: takes a list", loc) }
                positional += items
            case let label?:
                throw error("unknown shader argument \(label)", loc)
            }
        }
        guard let n = name else { throw error("shader needs a function name", loc) }
        guard positional.count <= 8 else { throw error("shader takes at most 8 arguments", loc) }
        try checkShaderCall(n, positional, via: via, fill: fill, instanced: instanced, loc: loc)
        fields.insert(("value", n), at: 0)
        fields.append(("args", .list(positional)))
        if fill { fields.append(("fill", .literal(.bool(true)))) }
        return try propValue(.record(fields), scope)
    }

    mutating func snapshotSourceValue(_ args: [Arg], scope: Scope, loc: Location) throws -> PropValue {
        var fields: [(String, ExprAST)] = []
        for (i, a) in args.enumerated() {
            let loc = a.loc ?? loc
            guard case let .expr(e) = a.value else { throw error("snapshotSource takes values, not actions", loc) }
            switch a.label ?? (i == 0 ? "ids" : "") {
            case "ids":
                if case let .list(items) = e {
                    guard items.count <= 8 else { throw error("snapshotSource takes at most 8 ids", loc) }
                    for item in items {
                        if case let .literal(.string(id)) = item { textureSourceIDs.insert(id) } else { dynamicTextureSource = true }
                    }
                } else if case let .literal(.string(id)) = e {
                    textureSourceIDs.insert(id)
                } else {
                    dynamicTextureSource = true
                }
                fields.append(("ids", e))
            case "padding":
                fields.append(("padding", e))
            default:
                throw error("snapshotSource takes ids and padding:", loc)
            }
        }
        guard fields.contains(where: { $0.0 == "ids" }) else { throw error("snapshotSource needs the ids of the elements to capture", loc) }
        return try propValue(.record(fields), scope)
    }
}
