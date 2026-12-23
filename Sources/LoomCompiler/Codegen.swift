import Foundation
import LoomCore

public enum LoomCompiler {
    static let preludeBase = 1 << 40

    public static func compile(_ source: String, prelude: String? = nil, libraries: LoomLibraries? = nil, trust: LoomTrust = .app, resources: ((String) -> String?)? = nil, modules: LoomModuleResolver? = nil, sourceID: String? = nil, theme: LoomThemeVocabulary? = nil, warnings: ((CompileError) -> Void)? = nil) throws -> Document {
        try compileDocument(source, preparePrelude: { try prelude.map(PreparedPrelude.init) }, libraries: libraries, trust: trust,
                            resources: resources, modules: modules, sourceID: sourceID, theme: theme, warnings: warnings, includesSourceMap: false).document
    }

    public struct PreparedPrelude {
        fileprivate var core: PreludeParts
        fileprivate let families: PreludeFamilyIndex?
        fileprivate var appended: PreludeParts?
        fileprivate var appendedFamilies = Set<Int>()

        public init(_ source: String) throws {
            guard let bundle = LoomPreludeBundle(source) else {
                core = try PreludeParts.parse(source, ordinal: 0)
                families = nil
                return
            }
            let cache = PreludeSectionCache.shared
            let coreSection = cache.section(name: "", ordinal: 0, text: bundle.core)
            core = try coreSection.parts()
            families = PreludeFamilyIndex(core: coreSection, families: bundle.families.enumerated().map {
                cache.section(name: $0.element.name, ordinal: $0.offset + 1, text: $0.element.text)
            })
        }

        public func appending(_ source: String) throws -> PreparedPrelude {
            let parts = try PreludeParts.parse(source, ordinal: 0)
            if let duplicate = parts.types.keys.first(where: declaresType) {
                throw CompileError(message: "duplicate type \(duplicate)", line: 1, column: 1)
            }
            var result = self
            guard let families else {
                result.core.add(parts)
                return result
            }
            if var overlay = result.appended {
                overlay.add(parts)
                result.appended = overlay
            } else {
                result.appended = parts
            }
            families.collect(source, into: &result.appendedFamilies)
            return result
        }

        private func declaresType(_ name: String) -> Bool {
            if core.types[name] != nil || appended?.types[name] != nil { return true }
            guard let families, let index = families.owner[name] else { return false }
            return (try? families.families[index].parts().types[name]) != nil
        }

        public var familyNames: [String] { families?.names ?? [] }

        public func families(referencing texts: [String]) -> [(name: String, text: String)] {
            guard let families else { return [] }
            return families.needed(referencing: texts, including: appendedFamilies).map { (families.families[$0].name, families.families[$0].text) }
        }

        fileprivate func resolved(referencing texts: [String]) throws -> PreludeParts {
            guard let families else { return core }
            var parts = core
            for index in families.needed(referencing: texts, including: appendedFamilies) { parts.add(try families.families[index].parts()) }
            if let appended { parts.add(appended) }
            return parts
        }
    }

    static func identicalSource(_ cached: String, _ source: String) -> Bool {
        #if canImport(ObjectiveC)
        return (cached as NSString).isEqual(to: source)
        #else
        return cached.utf8.elementsEqual(source.utf8)
        #endif
    }

    public final class PreludeCache {
        private let lock = NSLock()
        private let capacity: Int
        private var entries: [(source: String, prelude: PreparedPrelude)] = []

        public init(capacity: Int = 1) {
            self.capacity = max(1, capacity)
        }

        fileprivate func prepare(_ source: String) throws -> PreparedPrelude {
            lock.lock()
            defer { lock.unlock() }
            if let index = entries.firstIndex(where: { identicalSource($0.source, source) }) {
                let entry = entries.remove(at: index)
                entries.insert(entry, at: 0)
                return entry.prelude
            }
            let prelude = try PreparedPrelude(source)
            entries.insert((source, prelude), at: 0)
            if entries.count > capacity { entries.removeLast(entries.count - capacity) }
            return prelude
        }
    }

    public static func compile(_ source: String, prelude: PreparedPrelude, libraries: LoomLibraries? = nil, trust: LoomTrust = .app, resources: ((String) -> String?)? = nil, modules: LoomModuleResolver? = nil, sourceID: String? = nil, theme: LoomThemeVocabulary? = nil, warnings: ((CompileError) -> Void)? = nil) throws -> Document {
        try compileDocument(source, preparePrelude: { prelude }, libraries: libraries, trust: trust, resources: resources, modules: modules, sourceID: sourceID, theme: theme, warnings: warnings, includesSourceMap: false).document
    }

    static func compile(_ source: String, prelude: PreparedPrelude, libraries: LoomLibraries, resources: ((String) -> String?)?, modules: @escaping LoomModuleResolver, sourceID: String, moduleParseCache: ModuleParseCache?) throws -> Document {
        try compileDocument(source, preparePrelude: { prelude }, libraries: libraries, trust: .app, resources: resources, modules: modules, sourceID: sourceID, warnings: nil, includesSourceMap: false, moduleParseCache: moduleParseCache).document
    }

    package static func compile(_ source: String, prelude: PreparedPrelude, libraries: LoomLibraries, trust: LoomTrust, resources: ((String) -> String?)?, modules: LoomModuleResolver?, sourceID: String? = nil, theme: LoomThemeVocabulary?, warnings: ((CompileError) -> Void)?, localizationReferences: (([(key: String, line: Int)]) -> Void)?) throws -> Document {
        try compileDocument(source, preparePrelude: { prelude }, libraries: libraries, trust: trust,
                            resources: resources, modules: modules, sourceID: sourceID, theme: theme, warnings: warnings,
                            includesSourceMap: false, localizationReferences: localizationReferences).document
    }

    public static func compileWithSourceMap(_ source: String, prelude: String? = nil, libraries: LoomLibraries? = nil, trust: LoomTrust = .app, resources: ((String) -> String?)? = nil, modules: LoomModuleResolver? = nil, sourceID: String? = nil, warnings: ((CompileError) -> Void)? = nil) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        try compileDocument(source, preparePrelude: { try prelude.map(PreparedPrelude.init) }, libraries: libraries, trust: trust,
                            resources: resources, modules: modules, sourceID: sourceID, warnings: warnings, includesSourceMap: true)
    }

    public static func compileWithSourceMap(_ source: String, prelude: String?, preludeCache: PreludeCache, libraries: LoomLibraries? = nil, trust: LoomTrust = .app, resources: ((String) -> String?)? = nil, modules: LoomModuleResolver? = nil, sourceID: String? = nil, warnings: ((CompileError) -> Void)? = nil) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        try compileWithSourceMap(source, prelude: prelude, preludeCache: preludeCache, libraries: libraries, trust: trust,
                                 resources: resources, modules: modules, sourceID: sourceID, moduleParseCache: nil, warnings: warnings)
    }

    package static func compileWithSourceMap(_ source: String, prelude: String?, preludeCache: PreludeCache, libraries: LoomLibraries?, trust: LoomTrust, resources: ((String) -> String?)? = nil, modules: LoomModuleResolver?, sourceID: String?, moduleParseCache: ModuleParseCache?, warnings: ((CompileError) -> Void)?) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        try compileDocument(source, preparePrelude: { try prelude.map(preludeCache.prepare) }, libraries: libraries, trust: trust,
                            resources: resources, modules: modules, sourceID: sourceID, warnings: warnings, includesSourceMap: true,
                            moduleParseCache: moduleParseCache)
    }

    private static func compileDocument(_ source: String, preparePrelude: () throws -> PreparedPrelude?, libraries: LoomLibraries?, trust: LoomTrust, resources: ((String) -> String?)?, modules: LoomModuleResolver? = nil, sourceID: String? = nil, theme: LoomThemeVocabulary? = nil, warnings: ((CompileError) -> Void)?, includesSourceMap: Bool, moduleParseCache: ModuleParseCache? = nil, localizationReferences: (([(key: String, line: Int)]) -> Void)? = nil) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        guard trust == .app || source.utf8.count <= LoomRuntimeLimits.sourceBytes else {
            throw CompileError(message: "source is larger than 1 MiB", line: 1, column: 1)
        }
        var lexer = Lexer(source)
        let tokens = try lexer.documentTokens()
        var parser = Parser(tokens, recordsViewSpans: includesSourceMap)
        var file = try parser.file()
        let sourceIsModule = file.isModule
        var graph: ModuleGraph?
        var referencing = [source]
        if !file.moduleImports.isEmpty {
            let first = file.moduleImports[0]
            let builtinOnly = file.moduleImports.allSatisfy { LoomBuiltinModules.isBuiltin($0.path) }
            guard let resolver = modules ?? (builtinOnly ? LoomBuiltinModules.noFiles : nil) else { throw CompileError(message: "module imports require a resolver", line: first.loc.line, column: first.loc.column) }
            var linker = ModuleGraph.Linker(resolver: resolver, entry: file)
            if trust == .app, let moduleParseCache {
                linker.parseModule = { try moduleParseCache.parse($0) }
            }
            let (linked, linkedGraph) = try linker.link(rootID: sourceID)
            file = linked
            graph = linkedGraph
            referencing += linker.texts
        }
        var opaquePreludeScreens: Set<String> = []
        var preludeTypesOnly = false
        var preludeFamilies: [String] = []
        if let prepared = try preparePrelude() {
            let prelude = try prepared.resolved(referencing: referencing)
            preludeFamilies = prepared.familyNames
            graph?.prelude = prelude.components
            if !prelude.components.isEmpty {
                opaquePreludeScreens = Codegen.opaqueScreens.filter { prelude.components[$0] != nil && file.components[$0] == nil }
                if file.components.count < prelude.components.count {
                    file.components = prelude.components.merging(file.components) { _, local in local }
                } else {
                    file.components.merge(prelude.components) { local, _ in local }
                }
            }
            if !prelude.types.isEmpty {
                preludeTypesOnly = file.types.isEmpty
                file.types.merge(prelude.types) { local, _ in local }
            }
            if !prelude.constants.isEmpty {
                var linked = graph ?? ModuleGraph()
                linked.prelude = prelude.components
                linked.addPreludeConstants(prelude.constants)
                graph = linked
            }
        }
        var gen = Codegen(file: file, includesSourceMap: includesSourceMap)
        gen.opaquePreludeScreens = opaquePreludeScreens
        gen.preludeFamilies = preludeFamilies
        gen.preludeTypesOnly = preludeTypesOnly
        gen.modules = graph
        gen.libraries = libraries ?? LoomLibraries.standard
        gen.trust = trust
        gen.resources = resources
        gen.moduleResolver = modules
        gen.sourceID = sourceID
        gen.collectsWarnings = warnings != nil
        gen.lintsUnscrolledLists = warnings != nil && trust < .app
        gen.themeVocabulary = theme
        if let localizationReferences { localizationReferences(LoomSourceIndex.scan(tokens).strings) }
        var document: Document
        do {
            document = try gen.run(sourceIsModule: sourceIsModule)
        } catch let error as CompileError where error.isViewlessModule {
            if let warnings { (lexer.warnings + parser.warnings).forEach(warnings) }
            throw error
        }
        gen.recorder.symbols.documentFunctions = gen.documentFunctionTable()
        document.symbols = gen.recorder.symbols
        if trust < .app {
            guard document.sources.count <= LoomRuntimeLimits.sourceSubscriptions else {
                throw CompileError(message: "too many source subscriptions", line: 1, column: 1)
            }
        }
        if let warnings = warnings {
            lexer.warnings.forEach(warnings)
            parser.warnings.forEach(warnings)
            gen.warnings.forEach(warnings)
        }
        var map: [Int32: Range<Int>] = [:]
        for (node, start) in gen.sourceMap ?? [:] {
            if let end = file.spans[start], end > start { map[node] = start..<end }
        }
        return (document, map)
    }

    public static func compileToData(_ source: String) throws -> [UInt8] {
        [UInt8](try compile(source).encoded())
    }
}

final class SymbolRecorder {
    let symbols = LoomDebugSymbols()
    var function: String?
    var call: Int32 = -1
    var callSites: [Int] = []

    func enter(_ name: String, site: LoomSourceSite) -> Int32 {
        let outer = call
        symbols.calls.append(LoomSymbol(name: name, kind: .component, site: site, parent: outer))
        call = Int32(symbols.calls.count - 1)
        return outer
    }
}

final class Scope {
    private static let constantScope = Scope(parent: nil)
    let parent: Scope?
    var locals: [String: Int32] = [:]
    var localTypes: [String: LoomType] = [:]
    var params: [String: (ExprAST, Scope)] = [:]
    var componentSlots: ComponentSlots?
    var componentCall: (name: String, loc: Location, module: Int)?
    var caller: Scope?
    var localCount: Int32
    var mutables: Set<String> = []
    var lets: Set<String> = []
    let depth: Int
    let module: Int
    let inComponent: Bool

    init(parent: Scope?, module: Int = 0, inComponent: Bool = false) {
        self.parent = parent
        self.module = parent?.module ?? module
        self.inComponent = parent?.inComponent ?? inComponent
        self.localCount = parent?.localCount ?? 0
        self.depth = (parent?.depth ?? 0) + 1
    }

    func lookupType(_ name: String) -> LoomType? {
        if let type = localTypes[name] { return type }
        if locals[name] != nil { return .unknown }
        if params[name] != nil { return nil }
        return parent?.lookupType(name)
    }

    enum Reference {
        case local(Int32)
        case parameter(ExprAST, Scope)
    }

    func lookupReference(_ name: String) -> Reference? {
        if let local = locals[name] { return .local(local) }
        if let (expression, scope) = params[name] { return .parameter(expression, scope) }
        if let parent { return parent.lookupReference(name) }
        return caller?.lookupLocal(name).map(Reference.local)
    }

    func lookupLocal(_ name: String) -> Int32? {
        guard case let .local(index) = lookupReference(name) else { return nil }
        return index
    }

    func declaresOwn(_ name: String) -> Bool {
        if locals[name] != nil || params[name] != nil { return true }
        return parent?.declaresOwn(name) ?? false
    }

    func declaresLet(_ name: String) -> Bool {
        if lets.contains(name) { return true }
        if locals[name] != nil || params[name] != nil { return false }
        return parent?.declaresLet(name) ?? false
    }

    func lookupParam(_ name: String) -> (ExprAST, Scope)? {
        if locals[name] != nil { return nil }
        if let p = params[name] { return p }
        return parent?.lookupParam(name)
    }

    var slotsInScope: ComponentSlots? { componentSlots ?? parent?.slotsInScope }

    var callInScope: (name: String, loc: Location, module: Int)? { componentCall ?? parent?.callInScope }

    func lookupMutable(_ name: String) -> Int32? {
        if let l = locals[name] { return mutables.contains(name) ? l : nil }
        if params[name] != nil { return nil }
        return parent?.lookupMutable(name)
    }

    func bindLocal(_ name: String, mutable: Bool = false, isLet: Bool = false) {
        if isLet { lets.insert(name) } else { lets.remove(name) }
        params[name] = nil
        locals[name] = localCount
        localCount += 1
        if mutable { mutables.insert(name) } else { mutables.remove(name) }
    }

    func defaultArgumentScope(for expression: ExprAST) -> Scope {
        switch expression {
        case .literal, .enumCase:
            return Self.constantScope
        case let .list(items) where items.isEmpty:
            return Self.constantScope
        default:
            let scope = Scope(parent: nil, module: module)
            scope.localCount = localCount
            scope.params = params
            scope.localTypes = localTypes
            return scope
        }
    }

    func bindConstant(_ name: String, _ value: Value) {
        locals[name] = nil
        mutables.remove(name)
        params[name] = (.literal(value), Self.constantScope)
    }
}

struct Codegen {
    let file: FileAST
    private let pureDeclarationIndices: [String: Int]
    var textureSourceIDs = Set<String>()
    var dynamicTextureSource = false
    var analyzedShaders: [Int: LoomShaderInfo] = [:]
    var nodes: [Node] = []
    var exprs: [Expr] = []
    private var exprIndex: Set<IndexedExpression> = []
    var actions: [Action] = []
    private var actionIndices: [Action: Int32] = [:]
    private var indexedActionCount = 0
    var slots: [String: Int32] = [:]
    var focusSlot: Int32?
    var expansionDepth = 0
    var sourceMap: [Int32: Int]?
    var libraries = LoomLibraries.standard
    var trust: LoomTrust = .app
    var functions: [String] = []
    var modules: ModuleGraph?
    var constantStack: Set<String> = []
    var moduleValues: [String: Value] = [:]
    var userFunctions: [String: (index: Int32, arity: Int)] = [:]
    var inlineBodies: [String: InlineBody] = [:]
    var inlining: Set<String> = []
    var inlineDepth = 0
    var inlineEnabled = true
    var emittedModuleConstant = false
    var preludeTypesOnly = false
    var unrolling: UInt16 = 0
    var resolvedActionFunctions: [String: ActionFuncAST] = [:]
    var pendingCPSActions: [CPSWorkItem] = []
    var generatedActionCount = 0
    var asyncTempCounter = 0
    var loweredExpressions: [String: ExprAST] = [:]
    var foldable: [Int32: Bool] = [:]
    private var jsonSchemas: [String: Value] = [:]
    var resources: ((String) -> String?)?
    var vectors: [LoomVector] = []
    var vectorIndex: [UInt64: Int] = [:]
    var warnings: [CompileError] = []
    var collectsWarnings = false
    var dynamicRepeatWarnings: [Int32: CompileError] = [:]
    var lintsUnscrolledLists = false
    var unscrolledLists: [Int32: CompileError] = [:]
    var constantRepeatSlots: [Int32: Int32] = [:]
    var lintedPadding: Set<Int> = []
    var lintedTransparent: Set<String> = []
    var opaquePreludeScreens: Set<String> = []
    var jointSources: [PropValue: [(ExprAST, Scope)]] = [:]
    var in3D = false
    var panel3D = false
    var voxelCache: [String: Value] = [:]
    var gameAssetCache: [String: Value] = [:]
    var order: [String: [String]] = [:]
    var moduleResolver: LoomModuleResolver?
    var sourceID: String?
    var foldExceeded = false
    var themeVocabulary: LoomThemeVocabulary?
    var lintedTheme: Set<ThemeLintSite> = []
    var recorder = SymbolRecorder()
    var preludeFamilies: [String] = []

    mutating func site(_ l: Location, module: Int) -> LoomSourceSite {
        let file: String?
        if module != 0, let source = modules?.sources[module] {
            file = source
        } else if l.offset >= LoomCompiler.preludeBase {
            file = LoomCompiler.preludeFile(offset: l.offset, families: preludeFamilies)
        } else {
            file = sourceID
        }
        return LoomSourceSite(file: file, line: l.line, column: l.column)
    }

    static func displayName(_ name: String) -> String {
        guard name.hasPrefix("@"), let dot = name.firstIndex(of: ".") else { return name }
        return String(name[name.index(after: dot)...])
    }

    func documentFunctionTable() -> [String: LoomDocumentFunction] {
        var table: [String: LoomDocumentFunction] = [:]
        func add(_ name: String, _ function: LoomDocumentFunction) {
            let shown = Codegen.displayName(name)
            if shown == name || table[shown] == nil { table[shown] = function }
        }
        for (name, types) in file.functionTypes where types.isHigherOrder { add(name, .higherOrder) }
        for (name, action) in resolvedActionFunctions { add(name, .action(async: action.isAsync)) }
        for (name, function) in userFunctions { add(name, .pure(index: function.index, arity: function.arity)) }
        return table
    }

    mutating func noteFunction(_ name: String, _ index: Int32, _ l: Location) {
        recorder.function = name
        recorder.symbols.exprs[index] = LoomSymbol(name: Codegen.displayName(name), kind: .function, site: site(l, module: modules?.origins[name] ?? 0))
    }

    mutating func noteLambda(_ ref: Int32, _ what: String, _ l: Location, module: Int) {
        guard recorder.symbols.exprs[ref] == nil else { return }
        let owner = recorder.function.map(Codegen.displayName) ?? "view"
        recorder.symbols.exprs[ref] = LoomSymbol(name: "\(what) in \(owner)", kind: .lambda, site: site(l, module: module))
    }

    mutating func hostFunction(_ name: String, _ argc: Int, kind: LoomFunction.Kind, _ l: Location, module: Int = 0) throws -> Int32 {
        let library = String(name.prefix { $0 != "." })
        if let visible = modules?.visible[module], visible.keys.contains(where: { $0.hasPrefix(library + ".") }) {
            throw error("\(name) is not a function \(library) exports: a module exports pure functions only, whose body is an expression or lets and ifs where every path returns", l)
        }
        guard (modules?.imports[module] ?? file.imports).contains(library) else { throw error("add `import \(library)` to use \(name)", l) }
        guard libraries.libraries[library] != nil else { throw error("unknown library \(library)", l) }
        guard let f = libraries.function(name, kind: kind) else {
            guard let other = libraries.function(name) else { throw error("unknown function \(name)", l) }
            switch (kind, other.kind) {
            case (.source, _): throw error("\(name) is not a source; only sources go after `from`", l)
            case (_, .source): throw error("\(name) is a source; use it as `state x = initial from \(name)(…)`", l)
            case (.async, _): throw error("\(name) is not async; remove `await`", l)
            case (.action, .async): throw error("\(name) is async; call it with `await`", l)
            case (.pure, .async): throw error("\(name) is async; call it with `await` inside an action", l)
            case (.pure, _): throw error("\(name) is an action; call it in an action block", l)
            default: throw error("\(name) returns a value; use it in an expression", l)
            }
        }
        guard trust.allows(f.access) else { throw error("\(name) needs \(f.access.name) access; this document is \(trust.name)", l) }
        if let refused = libraries.refusal(name, f) { throw error(refused, l) }
        guard f.arity.contains(argc) else { throw error("\(f.signature) takes \(f.arity.lowerBound == f.arity.upperBound ? "\(f.arity.lowerBound)" : "\(f.arity.lowerBound)…\(f.arity.upperBound)") arguments", l) }
        if let i = functions.firstIndex(of: name) { return Int32(i) }
        functions.append(name)
        return Int32(functions.count - 1)
    }

    init(file: FileAST, includesSourceMap: Bool) {
        self.file = file
        self.pureDeclarationIndices = Dictionary(
            file.functions.enumerated().lazy.map { ($0.element.name, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        self.sourceMap = includesSourceMap ? [:] : nil
    }

    func pureDeclaration(_ name: String) -> PureFunction? {
        pureDeclarationIndices[name].map { file.functions[$0] }
    }

    static let literalChunk = 64

    func error(_ m: String, _ l: Location?) -> CompileError {
        Self.compileError(m, l)
    }

    static func compileError(_ m: String, _ l: Location?) -> CompileError {
        CompileError(message: m, line: l?.line ?? 0, column: l?.column ?? 0)
    }

    static func located(_ error: CompileError, in module: Int, of modules: ModuleGraph?) -> CompileError {
        guard !error.isLocated else { return error }
        var error = error
        error.isLocated = true
        if module != 0, error.file == nil { error.file = modules?.sources[module] }
        return error
    }

    private static func isLiteralData(_ expression: ExprAST, budget: inout Int) -> Bool {
        switch expression {
        case .literal, .enumCase: return true
        case let .list(items):
            budget -= items.count
            return budget >= 0 && items.allSatisfy { isLiteralData($0, budget: &budget) }
        case let .record(fields):
            budget -= fields.count
            return budget >= 0 && fields.allSatisfy { isLiteralData($0.1, budget: &budget) }
        default: return false
        }
    }

    mutating func run(sourceIsModule: Bool) throws -> Document {
        var state: [StateSlot] = []
        let global = Scope(parent: nil)
        for (i, s) in file.state.enumerated() {
            guard slots[s.0] == nil else { throw error("duplicate state \(s.0)", s.2) }
            slots[s.0] = Int32(i)
        }
        try validateDeclarations()
        try compileFunctions()
        if let modules, !modules.orderedConstants.isEmpty {
            let functionsUseConstants = emittedModuleConstant
            var dataBudget = functionsUseConstants ? 0 : exprs.reduce(0) { $0 + $1.code.count }
            var recompileFunctions = false
            for name in modules.orderedConstants {
                guard let (expression, loc) = modules.constants[name] else { continue }
                let module = modules.origins[name] ?? 0
                if let type = modules.constantTypes[name] {
                    do {
                        try validateType(type, loc)
                        try requireType(expression, type, scope: Scope(parent: nil, module: module), loc: loc)
                    } catch let error as CompileError {
                        throw Self.located(error, in: module, of: modules)
                    }
                }
                guard let value = try constant(expression, Scope(parent: nil, module: module)) else {
                    throw Self.located(error(foldExceeded ? Codegen.foldBudgetMessage("module let \(name)") : "module let needs a constant initial value", loc), in: module, of: modules)
                }
                moduleValues[name] = value
                if recompileFunctions { continue }
                if case .literal = expression { continue }
                recompileFunctions = functionsUseConstants || !Self.isLiteralData(expression, budget: &dataBudget)
            }
            if recompileFunctions {
                exprs.removeAll(keepingCapacity: true)
                exprIndex.removeAll(keepingCapacity: true)
                userFunctions.removeAll(keepingCapacity: true)
                foldable.removeAll(keepingCapacity: true)
                recorder.symbols.exprs.removeAll(keepingCapacity: true)
                try compileFunctions()
            }
        }
        for (name, e, l) in file.state {
            if let type = file.stateTypes[name] { try requireType(e, type, scope: global, loc: l) }
            guard let v = try constant(e, global) else {
                throw error(foldExceeded ? Codegen.foldBudgetMessage("state \(name)") : "state \(name) needs a constant initial value" + (file.constantNames.contains(name) ? ". A top-level let is a state slot; to compute a value from state, move the let inside the root view, where it is a local" : ""), l)
            }
            state.append(StateSlot(name: name, initial: v))
        }
        guard !file.roots.isEmpty else {
            throw CompileError(message: "no views", line: 0, column: 0, isViewlessModule: sourceIsModule)
        }
        let rootViews = try views(file.roots, global)
        let root: Int32
        if rootViews.count == 1 {
            root = rootViews[0]
        } else {
            root = add(Node(kind: .vstack, props: [], children: rootViews))
        }
        var sources: [Source] = []
        for s in file.sources {
            guard let slot = slots[s.slot] else { throw error("unknown state \(s.slot)", s.loc) }
            guard !sources.contains(where: { $0.slot == slot }) else { throw error("state \(s.slot) already has a source", s.loc) }
            let index = try hostFunction(s.call, s.args.count, kind: .source, s.loc)
            sources.append(Source(slot: slot, function: index, args: try s.args.map { try exprRef($0, global) }))
        }
        var meta = LoomRecord()
        if !file.shaders.isEmpty { meta["shaders"] = try shaderTable() }
        var opening: [ActionOp] = []
        for m in file.meta {
            if let v = try constant(m.value, global) { meta[m.key] = v; continue }
            if foldExceeded { throw error(Codegen.foldBudgetMessage("meta \(m.key)"), m.loc) }
            let index = try exprRef(m.value, global)
            meta[m.key] = VM.eval(exprs[Int(index)], slots: state.map(\.initial), locals: [], env: nil, program: exprs)
            opening.append(.emit(name: m.key, args: [index]))
        }
        try writeHeader(into: &meta)
        var handlers: [Handler] = []
        if !opening.isEmpty {
            handlers.append(Handler(name: Document.openingMetaHandler, parameters: 0, action: Int32(actions.count)))
            actions.append(Action(ops: opening))
        }
        for h in file.handlers {
            guard h.params.count <= 16 else { throw error("handler \(h.name) takes at most 16 parameters", h.loc) }
            if let limit = Codegen.engineHandlerParameters[h.name], h.params.count > limit.count {
                throw error("on \(h.name) receives at most \(limit.count) arguments: \(limit.joined(separator: ", "))", h.loc)
            }
            let scope = Scope(parent: nil)
            for (i, p) in h.params.enumerated() { scope.locals[p] = Int32(i) }
            scope.localCount = Int32(h.params.count)
            handlers.append(Handler(name: h.name, parameters: h.params.count, action: try action(h.body, scope, exclusive: h.exclusive)))
        }
        if !dynamicRepeatWarnings.isEmpty { warnAboutEagerRepeats(root, written: Codegen.writtenSlots(actions)) }
        if !unscrolledLists.isEmpty { warnAboutUnscrolledLists(root) }
        if dynamicTextureSource || !textureSourceIDs.isEmpty {
            let indices = nodes.indices.filter { index in
                nodes[index].props.contains { prop in
                    guard prop.key == .id else { return false }
                    if dynamicTextureSource { return true }
                    if case let .constant(.string(id)) = prop.value { return textureSourceIDs.contains(id) }
                    return true
                }
            }
            meta["shaderTextureLayers"] = .list(indices.map(Value.int))
        }
        if nodes.contains(where: { $0.props.contains { $0.key == .pixelSnap } }) { meta["pixelSnap"] = .bool(true) }
        if focusSlot != nil { state.append(StateSlot(name: Codegen.focusedFieldSlotName, initial: Codegen.noFocusedField)) }
        return Document(title: file.title, state: state, exprs: exprs, actions: actions, nodes: nodes, root: root, functions: functions, handlers: handlers, sources: sources, meta: meta, vectors: vectors)
    }

    static let headerMeta: Set<String> = ["requires", "libraries"]

    func writeHeader(into meta: inout LoomRecord) throws {
        for requirement in file.requirements where requirement.name != "account" && slots[requirement.name] == nil {
            throw error("requires \(requirement.name) needs `state \(requirement.name) = …`: a document requires `account` or its own state slots", requirement.loc)
        }
        if !file.requirements.isEmpty { meta["requires"] = .list(file.requirements.map { .string($0.name) }) }
        let imported = modules?.imports.values.reduce(into: file.imports) { $0.formUnion($1) } ?? file.imports
        let bound = imported.filter { libraries.libraries[$0]?.binding != nil }.sorted()
        if !bound.isEmpty { meta["libraries"] = .list(bound.map(Value.string)) }
    }

    mutating func compileFunctions() throws {
        var pureFunctions = file.functions
        resolvedActionFunctions = file.actionFunctions
        for (name, action) in file.actionReadings where callsAction(name) { resolvedActionFunctions[name] = action }
        pureFunctions.removeAll { resolvedActionFunctions[$0.name] != nil }
        if !resolvedActionFunctions.isEmpty {
            let knownPure = Set(pureFunctions.map(\.name))
            var waiting: [String: [String]] = [:]
            var ready: [String] = []
            for (name, action) in file.actionFunctions where !action.isAsync && action.body.count == 1 {
                switch action.body[0] {
                case let .host(callee, _, _):
                    if libraries.function(callee, kind: .pure) != nil && libraries.function(callee, kind: .action) == nil {
                        ready.append(name)
                    }
                case let .callAction(callee, _, _):
                    let linked = modules?.symbol(callee, module: modules?.origins[name] ?? 0) ?? callee
                    if Builtin.named(callee) != nil || EachOp.named(callee) != nil || knownPure.contains(linked) {
                        ready.append(name)
                    } else if file.actionFunctions[linked] != nil {
                        waiting[linked, default: []].append(name)
                    }
                default:
                    break
                }
            }
            while let name = ready.popLast(), let action = resolvedActionFunctions.removeValue(forKey: name) {
                switch action.body[0] {
                case let .host(callee, args, loc), let .callAction(callee, args, loc):
                    pureFunctions.append((name, action.params, .call(callee, args, loc), action.loc))
                default:
                    break
                }
                if let callers = waiting.removeValue(forKey: name) { ready.append(contentsOf: callers) }
            }
        }
        pureFunctions.sort { $0.loc.offset < $1.loc.offset }
        for name in resolvedActionFunctions.keys where (modules?.origins[name] ?? 0) != 0 {
            resolvedActionFunctions[name] = nil
        }
        for (_, af) in resolvedActionFunctions {
            guard Builtin.named(af.name) == nil, EachOp.named(af.name) == nil else { throw error("func \(af.name) has the name of a built-in function", af.loc) }
        }
        for f in pureFunctions where file.functionTypes[f.name]?.isHigherOrder != true {
            let builtin = Builtin.named(f.name)
            let each = EachOp.named(f.name)
            guard builtin.map({ $0.rawValue < Builtin.unique.rawValue }) != true, each == nil || each == .groupBy else { throw Self.located(error("func \(f.name) has the name of a built-in function", f.loc), in: modules?.origins[f.name] ?? 0, of: modules) }
            userFunctions[f.name] = (Int32(exprs.count), f.params.count)
            exprs.append(Expr(code: [.push(.null)]))
        }
        for f in pureFunctions where file.functionTypes[f.name]?.isHigherOrder != true && (file.funcBindings[f.name] ?? []).isEmpty {
            let module = modules?.origins[f.name] ?? 0
            if inlineCandidate(f.body, module: module) { inlineBodies[f.name] = InlineBody(params: f.params, body: f.body, module: module) }
        }
        for f in pureFunctions where file.functionTypes[f.name]?.isHigherOrder != true {
            guard let slot = userFunctions[f.name] else { continue }
            let index = Int(slot.index)
            noteFunction(f.name, slot.index, f.loc)
            do {
                exprs[index] = Expr(code: try functionCode(f))
                if exprs[index].code.count > 4096 {
                    inlineEnabled = false
                    defer { inlineEnabled = true }
                    exprs[index] = Expr(code: try functionCode(f))
                }
            } catch let error as CompileError {
                throw Self.located(error, in: modules?.origins[f.name] ?? 0, of: modules)
            }
        }
        recorder.function = nil
    }

    private func callsAction(_ name: String, visited: Set<String> = []) -> Bool {
        guard !visited.contains(name), let function = file.actionReadings[name] ?? file.actionFunctions[name] else { return false }
        guard file.actionReadings[name] != nil || function.isSingleCall else { return true }
        switch function.body.last {
        case let .host(callee, _, _):
            return libraries.function(callee, kind: .action) != nil
        case let .callAction(callee, _, _):
            return !function.params.contains(callee) && callsAction(callee, visited: visited.union([name]))
        case .emit, .append, .remove, .toggle, .cancelTimer:
            guard case let .call(callee, _, _)? = pureDeclaration(name)?.body else { return true }
            return pureDeclaration(modules?.symbol(callee, module: 0) ?? callee) == nil && enumConstructor(callee, Scope(parent: nil)) == nil
        default:
            return false
        }
    }

    mutating func functionCode(_ f: (name: String, params: [String], body: ExprAST, loc: Location)) throws -> [Instr] {
        let scope = Scope(parent: nil, module: modules?.origins[f.name] ?? 0)
        for p in f.params { scope.bindLocal(p) }
        let types = file.functionTypes[f.name]
        if let types { scope.localTypes = types.parameters }
        let bindings = file.funcBindings[f.name] ?? []
        var code: [Instr] = []
        if bindings.isEmpty {
            if let result = types?.result { try requireType(f.body, result, scope: scope, loc: f.loc) }
            try emit(f.body, scope, &code)
        } else {
            guard f.params.count + bindings.count <= 64 else { throw error("func \(f.name) has too many local bindings (max 64)", f.loc) }
            code = [.frame(UInt8(f.params.count + bindings.count))]
            try emitPureBindings(bindings[...], body: f.body, resultType: types?.result, generics: types?.generics ?? [], scope: scope, loc: f.loc, code: &code)
        }
        return code
    }

    mutating func emitPureBindings(_ bindings: ArraySlice<PureBinding>, body: ExprAST, resultType: LoomType?, generics: Set<String>, scope: Scope, loc: Location, code: inout [Instr]) throws {
        var current = scope
        for binding in bindings {
            if let declared = binding.type {
                try validateType(declared, binding.loc, generics: generics)
                try requireType(binding.value, declared, scope: current, loc: binding.loc)
            }
            try emit(binding.value, current, &code)
            let inner = Scope(parent: current)
            code.append(.store(UInt8(current.localCount)))
            inner.bindLocal(binding.name)
            inner.localTypes[binding.name] = binding.type ?? (checksTypes ? typeOf(binding.value, current) : nil)
            current = inner
        }
        if let resultType { try requireType(body, resultType, scope: current, loc: loc) }
        try emit(body, current, &code)
    }

    mutating func isFoldable(_ f: Int32) -> Bool {
        if let known = foldable[f] { return known }
        var visited: Set<Int32> = [f]
        var pending = [f]
        while let current = pending.popLast() {
            for i in exprs[Int(current)].code {
                let callee: Int32
                switch i {
                case .slot, .host:
                    foldable[f] = false
                    return false
                case let .call(fn, _) where fn.requiresEnvironment:
                    foldable[f] = false
                    return false
                case let .apply(g, _), let .each(_, g, _):
                    callee = g
                default:
                    continue
                }
                if foldable[callee] == false {
                    foldable[f] = false
                    return false
                }
                if foldable[callee] == nil, visited.insert(callee).inserted { pending.append(callee) }
            }
        }
        for visitedFunction in visited { foldable[visitedFunction] = true }
        return true
    }

    func lowestCapture(_ f: Int32, depth: Int = 0) -> Int {
        guard depth < VM.callDepthLimit, Int(f) < exprs.count else { return Int.max }
        var low = exprs[Int(f)].lowestLocal
        for i in exprs[Int(f)].code {
            if case let .each(_, g, base) = i {
                let inner = lowestCapture(g, depth: depth + 1)
                if inner < Int(base) { low = min(low, inner) }
            }
        }
        return low
    }

    mutating func lambda(_ op: EachOp, _ fn: ExprAST, element: LoomType?, _ scope: Scope, _ l: Location) throws -> Instr {
        let base = scope.localCount
        guard base + Int32(op.frame) <= Self.maxLocals else { throw error("more than \(Self.maxLocals) locals in scope", l) }
        let resolved = closure(fn, in: scope)
        let inner = Scope(parent: resolved?.scope ?? scope)
        inner.localCount = base
        let params: [String]
        let body: ExprAST
        switch resolved?.expression ?? fn {
        case let .lambda(p, b, _):
            guard p.count <= op.frame else { throw error("this lambda takes at most \(op.frame) parameters", l) }
            params = p
            body = b
        case let .literal(.string(field)):
            params = ["@item"]
            body = .field(.ident("@item", l), field)
        default:
            throw error("expected a lambda like x => x.value", l)
        }
        for p in params { inner.bindLocal(p) }
        let itemIndex = op == .reduce ? 1 : 0
        if params.indices.contains(itemIndex) { inner.localTypes[params[itemIndex]] = element }
        if params.indices.contains(itemIndex + 1) { inner.localTypes[params[itemIndex + 1]] = .named("int") }
        inner.localCount = base + Int32(op.frame)
        let ref = try exprRef(body, inner)
        noteLambda(ref, "\(op) lambda", l, module: scope.module)
        return .each(op, ref, UInt8(base))
    }

    mutating func add(_ n: Node) -> Int32 {
        nodes.append(n)
        if recorder.call >= 0 { recorder.symbols.nodeCalls[Int32(nodes.count - 1)] = recorder.call }
        return Int32(nodes.count - 1)
    }

    static let maxLocals = Int32(LoomRuntimeLimits.actionLocals)

    mutating func views(_ list: [ViewAST], _ scope: Scope) throws -> [Int32] {
        do {
            return try viewNodes(list, scope)
        } catch let error as CompileError {
            throw Self.located(error, in: scope.module, of: modules)
        }
    }

    private mutating func viewNodes(_ list: [ViewAST], _ scope: Scope) throws -> [Int32] {
        var out: [Int32] = []
        var i = 0
        while i < list.count {
            guard case .local = list[i] else {
                if list.count == 1 { return try view(list[i], scope) }
                out += try view(list[i], scope)
                i += 1
                continue
            }
            let inner = Scope(parent: scope)
            var props: [Prop] = []
            while i < list.count, case let .local(name, e, l, declaredType) = list[i], props.count < 64 {
                if let declaredType {
                    try validateType(declaredType, l)
                    try requireType(e, declaredType, scope: inner, loc: l)
                }
                if let closure = closure(e, in: inner) {
                    if !props.isEmpty { break }
                    guard scope.depth < 128 else { throw error("too many closure bindings", l) }
                    let binding = Scope(parent: inner)
                    binding.params[name] = (closure.expression, closure.scope)
                    binding.lets.insert(name)
                    out += try views(Array(list[(i + 1)...]), binding)
                    return out
                }
                let inferred = declaredType ?? (checksTypes ? typeOf(e, inner) : nil)
                let value = try propValue(e, inner)
                if case let .constant(c) = value {
                    inner.bindConstant(name, c)
                } else {
                    guard inner.localCount < Self.maxLocals else { throw error("more than \(Self.maxLocals) locals in scope", l) }
                    props.append(Prop(.items, value))
                    inner.bindLocal(name)
                }
                inner.lets.insert(name)
                inner.localTypes[name] = inferred
                i += 1
            }
            let rest = try views(Array(list[i...]), inner)
            if props.isEmpty {
                out += rest
            } else if !rest.isEmpty {
                out.append(add(Node(kind: .bind, props: props, children: rest, locals: UInt8(clamping: scope.localCount))))
            }
            return out
        }
        return out
    }

    static let focusedFieldName = "focusedField"
    static let focusedFieldSlotName = "$focusedField"
    static let noFocusedField: Value = .string("")

    mutating func focusedFieldSlot() -> Int32 {
        if let focusSlot { return focusSlot }
        let slot = Int32(file.state.count)
        focusSlot = slot
        return slot
    }

    func modifierTargetLocals(_ index: Int32, callerLocals: Int32) -> Int32 {
        var node = nodes[Int(index)]
        guard node.kind == .bind else { return callerLocals }
        while node.children.count == 1, nodes[Int(node.children[0])].kind == .bind { node = nodes[Int(node.children[0])] }
        return Int32(node.locals) + Int32(node.props.count)
    }

    static let inputKinds: Set<NodeKind> = [.textField, .searchField, .tokenField, .codeField]

    static func isFieldEvent(_ m: Modifier) -> Bool {
        m.name == "onFocus" || m.name == "onChange" && !m.args.contains { $0.label == "of" }
    }

    func onlyField(below target: Int32, locals: Int32, modifiers: ArraySlice<Modifier>) -> (index: Int32, locals: Int32)? {
        guard !Self.inputKinds.contains(nodes[Int(target)].kind),
              modifiers.contains(where: Self.isFieldEvent) else { return nil }
        var found: [(index: Int32, locals: Int32)] = []
        var repeated = false
        func visit(_ index: Int32, _ active: Int32, inLoop: Bool) {
            let node = nodes[Int(index)]
            if Self.inputKinds.contains(node.kind) {
                found.append((index, active))
                repeated = repeated || inLoop
                return
            }
            let inner = node.kind == .bind ? max(active, Int32(node.locals) + Int32(node.props.count)) : active
            for child in node.children { visit(child, inner, inLoop: inLoop || node.kind == .forEach) }
        }
        visit(target, locals, inLoop: false)
        guard found.count == 1, !repeated else { return nil }
        return found[0]
    }

    mutating func modifierTarget(_ index: Int32) -> Int32 {
        let node = nodes[Int(index)]
        guard node.kind == .bind else { return index }
        if node.children.count == 1 { return modifierTarget(node.children[0]) }
        let stack = add(Node(kind: .vstack, children: node.children))
        nodes[Int(index)].children = [stack]
        return stack
    }

    static func writtenSlots(_ actions: [Action]) -> Set<Int32> {
        var written = Set<Int32>()
        func visit(_ ops: [ActionOp]) {
            for op in ops {
                switch op {
                case let .set(slot, _), let .append(slot, _), let .remove(slot, _), let .toggle(slot), let .setField(slot, _, _, _), let .setIndex(slot, _, _):
                    written.insert(slot)
                case let .animate(_, inner):
                    visit(inner)
                case let .timer(_, _, _, target, inner):
                    if case let .state(slot) = target { written.insert(slot) }
                    visit(inner)
                case let .ifElse(_, a, b):
                    visit(a)
                    visit(b)
                case .emit, .cancelTimer, .host, .bind, .setLocal, .awaitHost, .awaitGroup, .jump:
                    break
                }
            }
        }
        for action in actions { visit(action.ops) }
        return written
    }

    mutating func warnAboutUnscrolledLists(_ root: Int32) {
        var pending: [(Int32, Bool)] = [(root, false)]
        while let (index, scrolled) = pending.popLast() {
            let node = nodes[Int(index)]
            if !scrolled, let warning = unscrolledLists[index] {
                warnings.append(warning)
            }
            let inside = scrolled || node.kind == .scroll
            pending.append(contentsOf: node.children.map { ($0, inside) })
        }
    }

    mutating func warnAboutEagerRepeats(_ root: Int32, written: Set<Int32>) {
        var pending: [(Int32, NodeKind?)] = [(root, nil)]
        var warned: Set<String> = []
        while let (index, parent) = pending.popLast() {
            let node = nodes[Int(index)]
            if parent != .list, parent != .hlist, let warning = dynamicRepeatWarnings[index], constantRepeatSlots[index].map(written.contains) ?? true,
               warned.insert("\(warning.file ?? ""):\(warning.line):\(warning.column)").inserted {
                warnings.append(warning)
            }
            let container = node.kind.isTransparent ? parent : node.kind
            pending.append(contentsOf: node.children.reversed().map { ($0, container) })
        }
    }

    func hasStaticRepeatBound(_ items: ExprAST) -> Bool {
        switch items {
        case .list, .record:
            return true
        case let .call(name, args, _):
            switch (name, args.count) {
            case ("slice", 3):
                if case .literal(.int) = args[1], case .literal(.int) = args[2] { return true }
                return hasStaticRepeatBound(args[0])
            case ("filter", 2), ("sortBy", 2), ("map", 2):
                return hasStaticRepeatBound(args[0])
            default:
                return false
            }
        case let .ternary(_, yes, no):
            return hasStaticRepeatBound(yes) && hasStaticRepeatBound(no)
        default:
            return false
        }
    }

    mutating func view(_ v: ViewAST, _ scope: Scope) throws -> [Int32] {
        if let unrolled = try unrolledView(v, scope) { return unrolled }
        switch v {
        case .local, .inlineFor:
            return []
        case .content:
            return try expandSlot("content", arguments: [], fallback: [], scope: scope, loc: nil)
        case let .slot(name, arguments, fallback, loc):
            return try expandSlot(name, arguments: arguments, fallback: fallback, scope: scope, loc: loc)
        case let .conditional(cond, then, otherwise):
            var children = [add(Node(kind: .group, children: try views(then, scope)))]
            if let o = otherwise { children.append(add(Node(kind: .group, children: try views(o, scope)))) }
            let condition = try foldedProperty(cond, scope) ?? propValue(cond, scope)
            if case let .constant(c) = condition {
                let pick = c.isTruthy ? children.first : children.dropFirst().first
                return pick.map { nodes[Int($0)].children.array } ?? []
            }
            return [add(Node(kind: .conditional, props: [Prop(.condition, condition)], children: children))]
        case let .forEach(item, index, items, key, body, modifiers, loc):
            let inner = Scope(parent: scope)
            let base = scope.localCount
            inner.locals[item] = base
            if checksTypes { inner.localTypes[item] = typeOf(items, scope).element }
            inner.locals[index ?? "@index"] = base + 1
            inner.localCount = base + 2
            var props = [Prop(.items, try propValue(items, scope))]
            let identity = key == nil ? loopIdentity(items, scope, reorderable: modifiers.contains { $0.name == "onMove" }) : nil
            let rowKey = key ?? identity.map { defaultLoopKey($0, item: item, index: index ?? "@index", loc: loc) }
            if let k = rowKey { props.append(Prop(.key, try propValue(k, inner))) }
            for m in modifiers {
                if m.name == "rowHeight" {
                    guard m.args.count == 1, let first = m.args.first, first.label == nil, case let .expr(value) = first.value,
                          !props.contains(where: { $0.key == .rowHeight }) else { throw error("use one .rowHeight(height) per loop", m.loc) }
                    let row = Scope(parent: scope)
                    row.locals[item] = base
                    row.localCount = base + 1
                    if checksTypes { row.localTypes[item] = typeOf(items, scope).element }
                    props.append(Prop(.rowHeight, try propValue(value, row)))
                    continue
                }
                guard m.name == "onMove", let last = m.args.last, case let .action(stmts) = last.value else { throw error("a for loop takes .rowHeight(height) and .onMove { … }", m.loc) }
                var moveExclusive = false
                for a in m.args.dropLast() {
                    if a.label == "exclusive", case let .expr(e) = a.value, case let .bool(b)? = try constant(e, scope) {
                        moveExclusive = b
                        continue
                    }
                    guard a.label == "hold", case let .expr(e) = a.value else { throw error(".onMove takes only hold: and exclusive:", m.loc) }
                    props.append(Prop(.hold, try propValue(e, scope)))
                }
                props.append(Prop(.onMove, .action(try action(stmts, actionScope(.onMove, scope), exclusive: moveExclusive))))
            }
            let children = try views(body, inner)
            let node = add(Node(kind: .forEach, props: props, children: children, locals: UInt8(clamping: base)))
            if collectsWarnings {
                let importedFile = scope.module == 0 ? nil : modules?.sources[scope.module]
                if loc.offset < LoomCompiler.preludeBase || importedFile != nil {
                    if case .expr = props[0].value, !hasStaticRepeatBound(items) {
                        let collection: String
                        if case let .ident(name, _) = items { collection = name } else { collection = "items" }
                        var warning = error("This for loop builds every row at once and its collection has no compile-time bound. Use a List in a ScrollView (or HList, LazyGrid) for long data, or bound it with slice(\(collection), 0, 50) using the largest count the design allows, not the length of your mock data", loc)
                        warning.file = importedFile
                        dynamicRepeatWarnings[node] = warning
                        if case let .ident(name, _) = items, file.constantNames.contains(name), scope.lookupReference(name) == nil,
                           let slot = slots[name], case .list? = file.state.first(where: { $0.0 == name })?.1, file.sources.allSatisfy({ $0.slot != name }) {
                            constantRepeatSlots[node] = slot
                        }
                    }
                    if let identity, var warning = positionalRecordWarning(identity, item: item, local: base, children: children, loc: loc) {
                        warning.file = importedFile
                        appendLoopKeyWarning(warning)
                    }
                }
            }
            return [node]
        case let .call(name, args, children, trailing, modifiers, loc):
            let site: Int? = if sourceMap != nil {
                loc.offset < LoomCompiler.preludeBase ? loc.offset : recorder.callSites.last
            } else {
                nil
            }
            let linked = modules?.symbol(name, module: scope.module) ?? name
            let fromPrelude = scope.module != 0 && file.components[linked] == nil
            if let comp = fromPrelude ? modules?.prelude[name] : file.components[linked] {
                if Codegen.opaqueScreens.contains(name), (fromPrelude || opaquePreludeScreens.contains(linked)), clearBackground {
                    throw error("\(name) paints .background over the whole view, so a document with meta background = \"clear\" hides what is under it. Use a bare ZStack or VStack with .fillWidth().fillHeight()", loc)
                }
                if let site = site { recorder.callSites.append(site) }
                let outerCall = recorder.enter(Codegen.displayName(linked), site: self.site(loc, module: scope.module))
                defer { recorder.call = outerCall }
                let out = try expand(comp, args: args, children: children, modifiers: modifiers, scope: scope, loc: loc, module: modules?.origins[linked] ?? 0)
                if let site = site {
                    recorder.callSites.removeLast()
                    for o in out where sourceMap?[o] == nil { sourceMap?[o] = site }
                }
                return out
            }
            if in3D, let out = try node3D(name, args, children, trailing, modifiers, scope, loc) {
                if let site = site { for o in out { sourceMap?[o] = site } }
                return out
            }
            guard var kind = NodeKind.named(name) else {
                if !in3D {
                    switch name {
                    case "Mesh", "Light", "Voxels", "Terrain", "Model", "GlyphGrass", "NavGrid", "Particles3D":
                        if let out = try node3D(name, args, children, trailing, modifiers, scope, loc) {
                            if let site = site { for o in out { sourceMap?[o] = site } }
                            return out
                        }
                    default: break
                    }
                }
                throw error("unknown view \(name)", loc)
            }
            var args = args
            if kind == .list {
                kind = try listAxis(&args, loc)
                if name == "LazyGrid" || name == "LazyVGrid" {
                    if let first = args.indices.first(where: { args[$0].label == nil }), case .expr = args[first].value { args[first].label = "columns" }
                    guard kind == .list, args.contains(where: { $0.label == "columns" || $0.label == "minCellWidth" }) else { throw error("\(name) needs columns: or minCellWidth:", loc) }
                }
            }
            if kind == .scroll {
                kind = try scrollAxis(&args, loc)
            }
            var modifiers = modifiers
            if kind == .scene3D, let at = modifiers.firstIndex(where: { $0.name == "hoverPaused" }) {
                let m = modifiers.remove(at: at)
                guard m.args.count <= 1, m.args.first?.label == nil, !args.contains(where: { $0.label == "hoverPaused" }) else { throw error("Scene3D takes one .hoverPaused(bool)", m.loc) }
                if case let .expr(e)? = m.args.first?.value { args.append(Arg(label: "hoverPaused", value: .expr(e))) } else { args.append(Arg(label: "hoverPaused", value: .expr(.literal(.bool(true))))) }
            }
            if kind == .scene3D, let at = modifiers.firstIndex(where: { $0.name == "ascii" }) {
                let m = modifiers.remove(at: at)
                guard !modifiers.contains(where: { $0.name == "ascii" }), !args.contains(where: { $0.label == "ascii" }) else { throw error("Scene3D takes one .ascii(…)", m.loc) }
                args.append(Arg(label: "ascii", value: .expr(try ascii3D(m))))
            }
            var props: [Prop] = []
            var childIdx: [Int32] = []
            var plain = args
            switch kind {
            case .rect:
                if name == "MetalView" {
                    props.append(Prop(.shader, try shaderValue(args, fill: true, scope: scope, loc: loc)))
                    plain = []
                } else if name == "Tilemap" || name == "Sprite" {
                    props.append(contentsOf: try gameView(name, args, scope: scope, loc: loc))
                    plain = []
                }
            case .hscroll:
                if name == "Pager" {
                    props.append(Prop(.pager, .constant(true)))
                    plain = []
                    for a in args {
                        let loc = a.loc ?? loc
                        guard a.label == "selection", case let .expr(e) = a.value else { throw error("Pager takes selection: $page (or a value with .onChange) and its pages as children", loc) }
                        if Codegen.isBinding(e, scope) {
                            props.append(Prop(.binding, try bindingSlot(e, loc, scope)))
                        } else {
                            props.append(Prop(.value, try propValue(e, scope)))
                        }
                    }
                }
            case .zstack:
                if name == "Physics" {
                    var fields: [(String, ExprAST)] = []
                    var aligned = false
                    for a in args {
                        let loc = a.loc ?? loc
                        guard case let .expr(e) = a.value, let label = a.label else { throw error("Physics takes labelled values (\(Codegen.physicsLabels.sorted().joined(separator: ", ")))", loc) }
                        if label == "alignment" { aligned = true; props.append(Prop(.align, try propValue(e, scope))); continue }
                        guard Codegen.physicsLabels.contains(label) else { throw error("unknown Physics argument \(label) (\(Codegen.physicsLabels.sorted().joined(separator: ", ")))", loc) }
                        if label == "fields" { try validateFields(e, loc) }
                        if label == "camera" { try validateCamera2D(e, loc) }
                        fields.append((label, e))
                    }
                    plain = []
                    props.append(Prop(.physics, try propValue(.record(fields), scope)))
                    if !aligned { props.append(Prop(.align, .constant("topLeading"))) }
                }
            case .storyRing:
                props.append(Prop(.storyRing, try propValue(.record(try storyRingFields(args, loc)), scope)))
                plain = []
            case .glassWave:
                let fields = try glassWaveFields(args, loc)
                if let level = fields.first(where: { $0.0 == "level" }) { props.append(Prop(.value, try propValue(level.1, scope))) }
                props.append(Prop(.glassWave, try propValue(.record(fields.filter { $0.0 != "level" }), scope)))
                plain = []
            default:
                break
            }
            let metal3D = kind == .scene3D && Codegen.isScene3D(args)
            if metal3D {
                props.append(try scene3DProps(args, scope: scope, loc: loc))
                plain = []
            } else if kind == .particles || kind == .scene3D {
                if collectsWarnings, kind == .scene3D { reportUnknownOptions(args, of: name, known: Codegen.scene3DLabels.union(["perspective"]), docs: name, loc: loc, scope: scope) }
                var fields: [(String, ExprAST)] = []
                plain = []
                for a in args {
                    if case let .expr(e) = a.value, a.label != nil || kind == .scene3D {
                        fields.append((a.label ?? "perspective", e))
                    } else {
                        plain.append(a)
                    }
                }
                if !fields.isEmpty { props.append(Prop(kind == .particles ? .particles : .transform, try propValue(.record(fields), scope))) }
            } else if kind == .chart || kind == .chartPreview || kind == .chartLegend {
                var optionFields: [(String, ExprAST)] = []
                var explicitOptions: ExprAST? = nil
                plain = []
                for (i, a) in args.enumerated() {
                    let loc = a.loc ?? loc
                    if case let .action(stmts) = a.value {
                        guard let key = Codegen.argumentActionKey(a.label) else { throw error(Codegen.unknownActionArgument(a.label ?? ""), loc) }
                        props.append(Prop(key, .action(try action(stmts, actionScope(key, scope)))))
                        continue
                    }
                    guard case let .expr(e) = a.value else { continue }
                    switch a.label {
                    case "type":
                        props.append(Prop(.chartType, try propValue(e, scope)))
                    case "series":
                        props.append(Prop(.series, try propValue(e, scope)))
                    case "x":
                        props.append(Prop(.axisX, try propValue(e, scope)))
                    case "range":
                        if Codegen.isBinding(e, scope) {
                            props.append(Prop(.chartRange, try bindingSlot(e, loc, scope)))
                        } else {
                            props.append(Prop(.chartRange, try propValue(e, scope)))
                        }
                    case "visible":
                        if Codegen.isBinding(e, scope) {
                            props.append(Prop(.chartVisible, try bindingSlot(e, loc, scope)))
                        } else {
                            props.append(Prop(.chartVisible, try propValue(e, scope)))
                        }
                    case "options":
                        explicitOptions = e
                    case let label? where Codegen.chartOptionLabels.contains(label):
                        optionFields.append((label, e))
                    case nil where i == 0 && kind == .chartLegend:
                        props.append(Prop(.series, try propValue(e, scope)))
                    case nil where i == 0:
                        props.append(Prop(.chartType, try propValue(e, scope)))
                    default:
                        plain.append(a)
                    }
                }
                if let base = explicitOptions {
                    if optionFields.isEmpty {
                        props.append(Prop(.chartOptions, try propValue(base, scope)))
                    } else {
                        var merged: [(String, ExprAST)] = [("_base", base)]
                        merged.append(contentsOf: optionFields)
                        props.append(Prop(.chartOptions, try propValue(.record(merged), scope)))
                    }
                } else if !optionFields.isEmpty {
                    props.append(Prop(.chartOptions, try propValue(.record(optionFields), scope)))
                }
            }
            var buttonExclusive = false
            if kind == .button, let idx = plain.firstIndex(where: { $0.label == "exclusive" }) {
                guard case let .expr(e) = plain[idx].value, case let .bool(b)? = try constant(e, scope) else {
                    throw error("exclusive: must be a constant Bool", plain[idx].loc ?? loc)
                }
                buttonExclusive = b
                plain.remove(at: idx)
            }
            if collectsWarnings, plain.count > 1, kind != .button, kind != .toggle, let extra = plain.filter(\.isUnlabelledValue).dropFirst().first {
                reportLostInput("\(name) takes one argument without a label, so this one replaces the one before it" + (kind == .text ? ". Join the parts in one string: Text(\"\\(name): \\(value)\")" : ""), at: extra.loc ?? loc, scope: scope)
            }
            props.reserveCapacity(props.count + plain.count + modifiers.count)
            for (i, a) in plain.enumerated() {
                try positional(kind: kind, index: i, arg: a, props: &props, children: &childIdx, scope: scope, loc: a.loc ?? loc, exclusive: buttonExclusive)
            }
            if kind == .waveform, !plain.contains(where: { $0.label == "to" }) { props.append(Prop(.maxValue, .constant(.double(.greatestFiniteMagnitude)))) }
            if let t = trailing { props.append(Prop(.onTap, .action(try action(t, scope, exclusive: buttonExclusive)))) }
            if kind == .text, let c = children {
                props.append(Prop(.spans, try propValue(try spans(c), scope)))
            } else if let c = children {
                let was = in3D, hadPanels = panel3D
                in3D = metal3D
                panel3D = false
                defer { in3D = was; panel3D = hadPanels || panel3D }
                let children = try views(c, scope)
                if childIdx.isEmpty {
                    childIdx = children
                } else {
                    childIdx += children
                }
                if metal3D && panel3D { props.append(Prop(.panel3d, .constant(.bool(true)))) }
            }
            let split = modifiers.firstIndex { $0.views != nil } ?? modifiers.count
            if collectsWarnings { lintFramePadding(modifiers[..<split]) }
            let titledButton = kind == .button && plain.contains(where: { $0.label == nil })
            if titledButton {
                for m in Codegen.titledButtonStyle(modifiers[..<split], loc) { try modifier(m, props: &props, scope: scope) }
                if collectsWarnings { lintTitledButtonInk(modifiers[..<split], loc: loc, scope: scope) }
            }
            for m in modifiers[..<split] { try modifier(m, props: &props, scope: scope) }
            if collectsWarnings {
                lintTextTransition(modifiers[..<split], kind: kind, view: name, titledButton: titledButton, scope: scope)
            }
            let checked = try Codegen.checkedProps(props, for: kind, at: loc)
            var index = add(Node(kind: kind, props: checked, children: childIdx))
            recorder.symbols.nodeSites[index] = self.site(loc, module: scope.module)
            if let site = site { sourceMap?[index] = site }
            if lintsUnscrolledLists, kind == .list {
                let importedFile = scope.module == 0 ? nil : modules?.sources[scope.module]
                if loc.offset < LoomCompiler.preludeBase || importedFile != nil {
                    var warning = error("This List doesn't scroll by itself, so rows past the visible area are cut off. Put it in a scroll view with a height: ScrollView { List { … } }.grow() (loom docs lists).", loc)
                    warning.file = importedFile
                    unscrolledLists[index] = warning
                }
            }
            if split < modifiers.count { index = try masked(index, Array(modifiers[split...]), scope: scope) }
            return [index]
        }
    }

    func spans(_ children: [ViewAST]) throws -> ExprAST {
        var items: [ExprAST] = []
        for child in children {
            guard case let .call(name, args, kids, trailing, modifiers, loc) = child, name == "Span", kids == nil, trailing == nil else {
                throw error("Text { … } takes only Span(\"…\") children", nil)
            }
            guard let first = args.first, case let .expr(text) = first.value, args.count == 1 else { throw error("Span takes one text argument", loc) }
            var fields: [(String, ExprAST)] = [("text", text)]
            for raw in modifiers {
                let m = try Codegen.colorModifier(raw) ?? raw
                var values: [(String?, ExprAST)] = []
                for a in m.args {
                    guard case let .expr(e) = a.value else { throw error("Span modifiers take values", m.loc) }
                    values.append((a.label, e))
                }
                let value = values.first?.1
                switch m.name {
                case "bold": fields.append(("weight", Codegen.boldWeight(value)))
                case "italic": fields.append(("italic", value ?? .literal(.bool(true))))
                case "monospaced", "mono": fields.append(("mono", value ?? .literal(.bool(true))))
                case "rounded": fields.append(("rounded", value ?? .literal(.bool(true))))
                case "code":
                    fields.append(("code", .literal(.bool(true))))
                    fields.append(("mono", .literal(.bool(true))))
                    fields.append(("background", .literal(.string(LoomRichMarkdown.codeFill.string))))
                case "fontWeight", "weight":
                    guard let v = value else { throw error(".\(m.name) needs a weight", m.loc) }
                    fields.append(("weight", v))
                case "fontSize", "size":
                    guard let v = value else { throw error(".\(m.name) needs a size", m.loc) }
                    fields.append(("size", v))
                case "font":
                    for (label, v) in values {
                        switch label {
                        case "size": fields.append(("size", v))
                        case "weight": fields.append(("weight", v))
                        default: throw error("Span .font takes size: and weight:", m.loc)
                        }
                    }
                case "color", "foreground":
                    guard let v = value else { throw error(".\(m.name) needs a colour", m.loc) }
                    fields.append(("color", v))
                case "background", "fill":
                    guard let v = value else { throw error(".\(m.name) needs a colour", m.loc) }
                    fields.append(("background", v))
                    if let pad = values.first(where: { $0.0 == "padding" })?.1 { fields.append(("backgroundPadding", pad)) }
                case "pill":
                    guard let v = value else { throw error(".pill needs a colour", m.loc) }
                    fields.append(("background", v))
                    fields.append(("pill", .literal(.bool(true))))
                    if let pad = values.first(where: { $0.0 == "padding" })?.1 { fields.append(("backgroundPadding", pad)) }
                case "badge":
                    guard let v = value else { throw error(".badge needs a colour", m.loc) }
                    fields.append(("background", v))
                    fields.append(("badge", .literal(.bool(true))))
                case "strikethrough": fields.append(("strike", value ?? .literal(.bool(true))))
                case "underline": fields.append(("underline", value ?? .literal(.bool(true))))
                case "kerning", "kern":
                    guard let v = value else { throw error(".\(m.name) needs a spacing in points", m.loc) }
                    fields.append(("kern", v))
                case "spoiler": fields.append(("spoiler", value ?? .literal(.bool(true))))
                case "emoji":
                    guard let v = value else { throw error(".emoji needs a custom emoji id", m.loc) }
                    fields.append(("emoji", v))
                case "image":
                    guard let v = value else { throw error(".image needs an image name", m.loc) }
                    fields.append(("image", v))
                case "link":
                    guard let v = value else { throw error(".link needs a target", m.loc) }
                    fields.append(("link", v))
                default: throw error("Span has no modifier .\(m.name)", m.loc)
                }
            }
            var seen = Set<String>()
            items.append(.record(fields.reversed().filter { seen.insert($0.0).inserted }.reversed()))
        }
        guard items.count <= LoomSpans.maxSpans else { throw error("a Text with more than \(LoomSpans.maxSpans) spans", nil) }
        return .list(items)
    }

    static func boldWeight(_ condition: ExprAST?) -> ExprAST {
        let bold = ExprAST.literal(.string("bold"))
        return condition.map { .ternary($0, bold, .literal(.null)) } ?? bold
    }

    static func dedupe(_ props: [Prop]) -> [Prop] {
        guard props.count > 1 else { return props }
        var seen = SIMD8<UInt64>.zero
        func insert(_ key: PropKey) -> Bool {
            if key == .changeOf || key == .onChangeOf { return true }
            let index = Int(key.rawValue)
            let word = index / 64
            let bit = UInt64(1) << (index % 64)
            if seen[word] & bit != 0 { return false }
            seen[word] |= bit
            return true
        }
        for i in props.indices.reversed() where !insert(props[i].key) {
            var result: [Prop] = []
            result.reserveCapacity(props.count - 1)
            result.append(contentsOf: props[(i + 1)...].reversed())
            for prop in props[..<i].reversed() where insert(prop.key) {
                result.append(prop)
            }
            result.reverse()
            return result
        }
        return props
    }

    mutating func expand(_ comp: ComponentAST, args: [Arg], children: [ViewAST]?, modifiers: [Modifier], scope: Scope, loc: Location, module: Int) throws -> [Int32] {
        guard expansionDepth < 32 else { throw error("component \(comp.name) expands too deeply", loc) }
        expansionDepth += 1
        defer { expansionDepth -= 1 }
        let inner = Scope(parent: nil, module: module, inComponent: true)
        inner.localCount = scope.localCount
        inner.componentCall = (comp.name, loc, scope.module)
        var positionalIndex = 0
        var positional: [Arg] = []
        var named = [Arg?](repeating: nil, count: comp.params.count)
        for arg in args {
            guard let label = arg.label else {
                positional.append(arg)
                continue
            }
            guard let index = comp.params.firstIndex(where: { $0.0 == label }) else { throw error("unknown parameter \(label) for \(comp.name)", arg.loc ?? loc) }
            guard named[index] == nil else { throw error("duplicate argument \(label)", arg.loc ?? loc) }
            named[index] = arg
        }
        inner.params.reserveCapacity(comp.params.count)
        for (index, (pname, def)) in comp.params.enumerated() {
            var value: ExprAST?
            var valueLoc = loc
            if let argument = named[index] {
                valueLoc = argument.loc ?? loc
                guard case let .expr(e) = argument.value else { throw error("parameter \(pname) needs a value", valueLoc) }
                value = e
            } else if positionalIndex < positional.count, case let .expr(e) = positional[positionalIndex].value {
                value = e
                valueLoc = positional[positionalIndex].loc ?? loc
                positionalIndex += 1
            }
            if let v = value {
                if let type = comp.paramTypes[pname] { try requireType(v, type, scope: scope, loc: valueLoc) }
                inner.params[pname] = (v, scope)
            } else if let d = def {
                let defaults = inner.defaultArgumentScope(for: d)
                if let type = comp.paramTypes[pname] { try requireType(d, type, scope: defaults, loc: loc) }
                inner.params[pname] = (d, defaults)
            } else {
                throw error("missing argument \(pname) for \(comp.name)", loc)
            }
            inner.localTypes[pname] = comp.paramTypes[pname] ?? (checksTypes ? value.map { typeOf($0, scope) } : nil)
        }
        if module == 0 { inner.caller = scope }
        guard positionalIndex == positional.count else { throw error("too many arguments for \(comp.name)", positional[positionalIndex].loc ?? loc) }
        if let children { inner.componentSlots = try ComponentSlots(children, scope: scope, loc: loc) }
        var out = try views(comp.body, inner)
        if let slots = inner.componentSlots, let name = slots.unused.sorted().first(where: { unrolling == 0 || !Codegen.declaresSlot($0, in: comp.body) }) {
            throw error("unknown slot \(name) for \(comp.name)", slots.bindings[name]?.loc ?? loc)
        }
        if inner.componentSlots?.losesContent == true, !Codegen.declaresSlot("content", in: comp.body) {
            reportLostInput("\(comp.name) has no `content`, so the views in this { … } are never shown. Write content in \(comp.name) where they belong, or fill one of its slots with slot name { … }", at: loc, scope: scope)
        }
        if !modifiers.isEmpty {
            if out.count != 1 {
                out = [add(Node(kind: .vstack, children: out))]
            }
            let split = modifiers.firstIndex { $0.views != nil } ?? modifiers.count
            let targetLocals = modifierTargetLocals(out[0], callerLocals: scope.localCount)
            let target = modifierTarget(out[0])
            var node = nodes[Int(target)]
            if collectsWarnings { lintFramePadding(modifiers[..<split]) }
            var added: [(String, ArraySlice<Prop>)] = []
            let modifierScope = targetLocals > scope.localCount ? Scope(parent: scope) : scope
            if modifierScope !== scope { modifierScope.localCount = targetLocals }
            let field = onlyField(below: target, locals: targetLocals, modifiers: modifiers[..<split])
            var fieldNode = field.map { nodes[Int($0.index)] }
            let fieldScope = field.map { found -> Scope in
                guard found.locals > scope.localCount else { return scope }
                let inner = Scope(parent: scope)
                inner.localCount = found.locals
                return inner
            }
            for m in modifiers[..<split] {
                if var routed = fieldNode, let fieldScope, m.name == "id" || Codegen.isFieldEvent(m) {
                    try modifier(m, props: &routed.props, scope: fieldScope)
                    fieldNode = routed
                    continue
                }
                let before = node.props.count
                try modifier(m, props: &node.props, scope: modifierScope)
                if collectsWarnings && node.kind.isTransparent { added.append((m.name, node.props[before...])) }
            }
            if !added.isEmpty { lintTransparentModifiers(added, all: node.props, component: comp.name, kind: node.kind, scope: scope, loc: loc) }
            node.props = try Codegen.checkedProps(node.props, for: node.kind, at: loc)
            nodes[Int(target)] = node
            if let field, var routed = fieldNode {
                routed.props = try Codegen.checkedProps(routed.props, for: routed.kind, at: loc)
                nodes[Int(field.index)] = routed
            }
            if split < modifiers.count { out = [try masked(out[0], Array(modifiers[split...]), scope: scope)] }
        }
        return out
    }

    mutating func masked(_ index: Int32, _ modifiers: [Modifier], scope: Scope) throws -> Int32 {
        guard let first = modifiers.first, let views = first.views else { return index }
        let content = try self.views(views, scope)
        let mask = add(Node(kind: .zstack, props: [Prop(.maskContent, .constant(true))], children: content))
        let rest = modifiers.dropFirst()
        let split = rest.firstIndex { $0.views != nil } ?? rest.endIndex
        var props: [Prop] = [Prop(.mask, .constant("content"))]
        for m in rest[..<split] { try modifier(m, props: &props, scope: scope) }
        let wrapper = add(Node(kind: .zstack, props: Codegen.dedupe(props), children: [index, mask]))
        return split < rest.endIndex ? try masked(wrapper, Array(rest[split...]), scope: scope) : wrapper
    }

    func listAxis(_ args: inout [Arg], _ loc: Location) throws -> NodeKind {
        var kind = NodeKind.list
        var kept: [Arg] = []
        for a in args {
            guard a.label == nil || a.label == "axis", case let .expr(e) = a.value else { kept.append(a); continue }
            let axis: String
            switch e {
            case let .enumCase(v, _): axis = v
            case let .literal(.string(v)) where a.label == "axis": axis = v
            default:
                if a.label == "axis" { throw error("List axis must be .horizontal or .vertical", a.loc ?? loc) }
                kept.append(a)
                continue
            }
            switch axis {
            case "horizontal": kind = .hlist
            case "vertical": kind = .list
            default: throw error("List axis must be .horizontal or .vertical", a.loc ?? loc)
            }
        }
        args = kept
        return kind
    }

    func scrollAxis(_ args: inout [Arg], _ loc: Location) throws -> NodeKind {
        var kind = NodeKind.scroll
        var kept: [Arg] = []
        for a in args {
            guard a.label == nil || a.label == "axis", case let .expr(e) = a.value else { kept.append(a); continue }
            let axis: String
            switch e {
            case let .enumCase(v, _): axis = v
            case let .literal(.string(v)) where a.label == "axis": axis = v
            default:
                if a.label == "axis" { throw error("ScrollView axis must be .horizontal or .vertical", a.loc ?? loc) }
                kept.append(a)
                continue
            }
            switch axis {
            case "horizontal": kind = .hscroll
            case "vertical": kind = .scroll
            default: throw error("ScrollView axis must be .horizontal or .vertical", a.loc ?? loc)
            }
        }
        if kind == .scroll, kept.contains(where: { $0.label == "reveal" }) { throw error("reveal: needs ScrollView(.horizontal)", loc) }
        args = kept
        return kind
    }

    mutating func positional(kind: NodeKind, index: Int, arg: Arg, props: inout [Prop], children: inout [Int32], scope: Scope, loc: Location, exclusive: Bool = false) throws {
        if case let .action(stmts) = arg.value {
            guard let key = Codegen.argumentActionKey(arg.label) else { throw error(Codegen.unknownActionArgument(arg.label ?? ""), loc) }
            try actionProp(key, stmts, scope: scope, exclusive: exclusive, props: &props)
            return
        }
        guard case let .expr(e) = arg.value else { return }
        if let label = arg.label {
            switch (kind, label) {
            case (.textField, "text"), (.searchField, "text"), (.tokenField, "text"), (.slider, "value"), (.toggle, "isOn"), (.codeField, "code"), (_, "binding"):
                props.append(Prop(.binding, try bindingSlot(e, loc, scope, advice: Codegen.bindingAdvice(kind, label))))
                return
            case (.vstack, "alignment"), (.hstack, "alignment"), (.zstack, "alignment"):
                lintValue(.align, e, of: "alignment:", scope: scope, loc: loc)
                props.append(Prop(.align, try propValue(e, scope)))
                return
            case (.hscroll, "reveal"):
                props.append(Prop(.text, try propValue(e, scope)))
                return
            case (.scroll, "offset"), (.hscroll, "offset"):
                props.append(Prop(.scrollBinding, try slotTarget(e, "offset: takes a state binding: ScrollView(offset: $y)", loc, scope)))
                return
            case (.hscroll, "wheel"):
                guard case .literal(.string("horizontal")) = e else { throw error("wheel: must be \"horizontal\"", loc) }
                props.append(Prop(.stripWheel, .constant(true)))
                return
            case (.fireTimer, "deadline"):
                props.append(Prop(.value, try propValue(e, scope)))
                return
            case (.fireTimer, "timeout"):
                props.append(Prop(.maxValue, try propValue(e, scope)))
                return
            case (.fireTimer, "colors"):
                props.append(Prop(.steps, try propValue(e, scope)))
                return
            case (.fireTimer, "disc"):
                props.append(Prop(.inset, try propValue(e, scope)))
                return
            case (.colorPicker, "color"):
                props.append(Prop(.markers, try propValue(e, scope)))
                return
            case (.timePicker, "time"):
                props.append(Prop(.markers, try propValue(e, scope)))
                return
            case (.fireTimer, "paused"):
                props.append(Prop(.hold, try propValue(e, scope)))
                return
            case (.fireTimer, "sparksWhilePaused"):
                props.append(Prop(.markers, try propValue(e, scope)))
                return
            case (.codeField, "count"):
                props.append(Prop(.columns, try propValue(e, scope)))
                return
            case (.searchField, "chrome"), (.tokenField, "chrome"), (.codeField, "chrome"):
                guard case let .literal(.bool(drawn)) = e else { throw error("chrome: takes true or false", loc) }
                if !drawn { props.append(Prop(.stripWheel, .constant(true))) }
                return
            case (.keyEntry, "text"):
                props.append(Prop(.text, try propValue(e, scope)))
                return
            case (.keyEntry, "selection"):
                props.append(Prop(.markers, try propValue(e, scope)))
                return
            case (.tokenField, "tokens"):
                props.append(Prop(.steps, try propValue(e, scope)))
                return
            case (.tokenField, "failed"):
                props.append(Prop(.markers, try propValue(e, scope)))
                return
            case (.media, "state"):
                props.append(Prop(.embedState, try propValue(e, scope)))
                return
            case (.pieChart, "items"):
                props.append(Prop(.steps, try propValue(e, scope)))
                return
            case (.waveform, "from"):
                props.append(Prop(.minValue, try propValue(e, scope)))
                return
            case (.waveform, "to"):
                props.append(Prop(.maxValue, try propValue(e, scope)))
                return
            case (.waveform, "outside"):
                props.append(Prop(.offTint, try propValue(e, scope)))
                return
            case (.waveform, "played"):
                props.append(Prop(.tint, try propValue(e, scope)))
                return
            default:
                guard let key = PropKey.named(label) else { throw error("unknown argument \(label)", loc) }
                let value = try propValue(e, scope)
                lintTheme(key, value, e, scope: scope, loc: loc)
                lintValue(key, e, of: label + ":", scope: scope, loc: loc)
                props.append(Prop(key, value))
                return
            }
        }
        if case .binding = e {
            props.append(Prop(.binding, try bindingSlot(e, loc, scope)))
            return
        }
        switch kind {
        case .text: props.append(Prop(.text, try propValue(e, scope)))
        case .image, .media, .particles: props.append(Prop(.image, try propValue(e, scope)))
        case .textField, .searchField, .tokenField: props.append(Prop(.placeholder, try propValue(e, scope)))
        case .progress, .slider, .stepSlider: props.append(Prop(.value, try propValue(e, scope)))
        case .grid: props.append(Prop(.columns, try propValue(e, scope)))
        case .radialProgress: props.append(Prop(.text, try propValue(e, scope)))
        case .infiniteProgress: props.append(Prop(.progress, try propValue(e, scope)))
        case .voiceBlob: props.append(Prop(.value, try propValue(e, scope)))
        case .waveform: props.append(Prop(.peaks, try propValue(e, scope)))
        case .pieChart: props.append(Prop(.steps, try propValue(e, scope)))
        case .rect: props.append(Prop(.pathData, try propValue(e, scope)))
        case .svg: props.append(Prop(.svg, .constant(.int(try svg(e, scope, loc)))))
        case .vstack, .hstack, .zstack, .list, .hlist, .wrap: props.append(Prop(.spacing, try propValue(e, scope)))
        case .button, .toggle:
            var labelProps = [Prop(.text, try propValue(e, scope))]
            if kind == .button { labelProps.append(Prop(.lineLimit, .constant(.int(1)))) }
            let label = add(Node(kind: .text, props: labelProps))
            children.append(label)
        default:
            throw error("\(kind) takes no positional arguments", loc)
        }
    }

    mutating func svg(_ e: ExprAST, _ scope: Scope, _ loc: Location) throws -> Int {
        guard case let .string(text)? = try constant(e, scope) else { throw error("Svg needs a constant: a file name or inline \"\"\"<svg …>\"\"\"", loc) }
        let source: String
        if text.drop(while: { $0.isWhitespace }).hasPrefix("<") {
            source = text
        } else {
            guard trust == .app else { throw error("Svg requires inline data at \(trust.name) trust", loc) }
            guard LoomSVG.isSafeResourceName(text) else { throw error("Svg file name \(text) must be relative, without ..", loc) }
            guard let loaded = resources?(text) ?? LoomSVG.bundleResource(text) else { throw error("Svg file \(text) not found", loc) }
            source = loaded
        }
        let compiled: (vector: LoomVector, warnings: [String])
        do {
            compiled = try LoomSVG.compile(source, limits: VectorLimits.of(trust))
        } catch let e as SVGError {
            throw error("\(e)", loc)
        }
        for w in compiled.warnings {
            var warning = error("svg: \(w)", loc)
            warning.file = scope.module == 0 ? nil : modules?.sources[scope.module]
            warnings.append(warning)
        }
        if let i = vectorIndex[compiled.vector.digest], vectors[i] == compiled.vector { return i }
        guard vectors.count < 4096 else { throw error("more than 4096 Svg drawings in one document", loc) }
        vectors.append(compiled.vector)
        vectorIndex[compiled.vector.digest] = vectors.count - 1
        return vectors.count - 1
    }

    static func declaresSlot(_ name: String, in views: [ViewAST]) -> Bool {
        views.contains { view in
            switch view {
            case let .slot(declared, _, fallback, _): return declared == name || declaresSlot(name, in: fallback ?? [])
            case let .conditional(_, then, otherwise): return declaresSlot(name, in: then) || declaresSlot(name, in: otherwise ?? [])
            case let .forEach(_, _, _, _, body, _, _), let .inlineFor(_, _, _, body, _): return declaresSlot(name, in: body)
            case let .call(_, _, children, _, modifiers, _): return declaresSlot(name, in: children ?? []) || modifiers.contains { declaresSlot(name, in: $0.views ?? []) }
            case .content: return name == "content"
            case .local: return false
            }
        }
    }

    static func isBinding(_ e: ExprAST, _ scope: Scope) -> Bool {
        if case .binding = e { return true }
        if case let .ident(name, _) = e, let (ast, s) = scope.lookupParam(name) { return isBinding(ast, s) }
        if let (ast, s) = literalMember(e, scope) { return isBinding(ast, s) }
        return false
    }

    static func literalMember(_ e: ExprAST, _ scope: Scope, depth: Int = 0) -> (ExprAST, Scope)? {
        guard depth < 16 else { return nil }
        func literal(_ e: ExprAST, _ scope: Scope) -> (ExprAST, Scope) {
            if case let .ident(name, _) = e, let (ast, s) = scope.lookupParam(name) { return literal(ast, s) }
            return literalMember(e, scope, depth: depth + 1) ?? (e, scope)
        }
        switch e {
        case let .field(base, name, _):
            let (b, s) = literal(base, scope)
            guard case let .record(fields) = b, let v = fields.last(where: { $0.0 == name }) else { return nil }
            return (v.1, s)
        case let .index(base, .literal(.int(k))):
            let (b, s) = literal(base, scope)
            guard case let .list(items) = b, k >= 0, k < items.count else { return nil }
            return (items[k], s)
        default:
            return nil
        }
    }

    func bindingSlot(_ e: ExprAST, _ loc: Location, _ scope: Scope? = nil, advice: String? = nil) throws -> PropValue {
        if case let .ident(name, _) = e, let (ast, s) = scope?.lookupParam(name) {
            return try bindingSlot(ast, loc, s, advice: advice)
        }
        if let scope, let (ast, s) = Codegen.literalMember(e, scope) {
            return try bindingSlot(ast, loc, s, advice: advice)
        }
        let rule = advice ?? Codegen.bindingAdvice(nil, "binding")
        guard case let .binding(name, l) = e else { throw error("expected a $binding: " + rule, Codegen.location(of: e) ?? loc) }
        if let (ast, s) = scope?.lookupParam(name) {
            return try bindingSlot(ast, l, s, advice: advice)
        }
        guard scope?.declaresOwn(name) != true, let s = slots[name] else { throw error("unknown state \(name): " + rule, l) }
        return .binding(s)
    }

    static func bindingAdvice(_ kind: NodeKind?, _ label: String) -> String {
        let rule = "\(label): takes $slot, a whole state slot, or a component parameter that was given one; a field or a list item cannot be bound"
        switch kind {
        case .toggle?: return rule + "; pass the value and change it in an action: Toggle(value: item.on).onTap { … }"
        case .slider?: return rule + "; pass the value and change it in an action: Slider(item.level).onChange { … newValue … }"
        case .textField?, .searchField?, .tokenField?, .codeField?: return rule + "; keep the text in a slot of its own and copy it into the item in .onChange { … newValue … }"
        case .segments?: return rule + "; pass the value and change it in an action: Segments(titles: …, selected: item.mode).onChange { … newValue … }"
        default: return rule + "; pass the value as a plain argument and change it in .onChange { … newValue … }"
        }
    }

    static func location(of e: ExprAST) -> Location? {
        switch e {
        case let .ident(_, l), let .binding(_, l), let .call(_, _, l), let .lambda(_, _, l): return l
        case let .awaitCall(_, _, _, l): return l
        case let .field(base, _, l): return location(of: base) ?? l
        case let .index(base, _): return location(of: base)
        case let .unary(_, inner): return location(of: inner)
        case let .binary(_, lhs, rhs): return location(of: lhs) ?? location(of: rhs)
        case let .ternary(c, a, b): return location(of: c) ?? location(of: a) ?? location(of: b)
        case let .interpolation(parts), let .list(parts): return parts.lazy.compactMap { location(of: $0) }.first
        case let .record(fields): return fields.lazy.compactMap { location(of: $0.1) }.first
        case .literal, .enumCase: return nil
        }
    }

    mutating func slotTarget(_ e: ExprAST, _ message: String, _ loc: Location, _ scope: Scope) throws -> PropValue {
        guard Codegen.isBinding(e, scope), case let .binding(slot) = try bindingSlot(e, loc, scope) else { throw error(message, loc) }
        return .constant(.int(Int(slot)))
    }

    static let physicsLabels: Set<String> = ["gravity", "bounds", "scale", "paused", "pauseAnimations", "substeps", "hz", "seed", "maxBodies", "inertia", "fields", "eventPairs", "camera", "world", "timeScale", "tickHz", "layers", "continuous"]
    static let deformableLabels: Set<String> = ["pressure", "compressibility", "stiffness", "particles", "tear", "pinned", "material", "category", "mask", "breakImpulse", "drag"]
    static let bodyTypes: Set<String> = ["dynamic", "static", "kinematic", "sensor", "breakable", "soft", "rope", "chain", "cloth", "fluid", "particles", "platformer", "custom"]
    static let physicsMaterials: Set<String> = ["rubber", "ice", "wood", "metal", "jelly"]
    static let bodyLabels = Set(["type", "shape", "density", "friction", "restitution", "bullet", "sensor", "fixedRotation", "linearDamping", "angularDamping", "gravityScale", "velocity", "spin", "drag", "radius", "events", "rolling", "collide", "oneWay", "minArea", "layer", "collidesWith"])
        .union(platformerLabels)
        .union(deformableLabels)
    static let platformerLabels: Set<String> = ["speed", "acceleration", "airControl", "jumpHeight", "coyote", "buffer", "slope", "airJumps", "keys", "snap", "fallGravity", "lowJumpGravity", "maxFall"]
    static let letterLabels: Set<String> = ["hertz", "damping", "catchAfter", "gravityScale", "density", "friction", "restitution", "linearDamping", "angularDamping", "collide"]
    static let jointLabels: Set<String> = ["to", "kind", "at", "anchor", "length", "min", "max", "hertz", "damping", "lower", "upper", "motor", "torque", "axis", "collide", "links", "width", "color", "force", "ratio", "pulleyAnchor", "breakImpulse"]
    static let jointKinds: Set<String> = ["spring", "distance", "revolute", "weld", "rope", "prismatic", "wheel", "motor", "mouse", "pulley", "gear"]
    static let chartOptionLabels: Set<String> = ["dualAxis", "xFormat", "currency", "rate", "zoomable", "zoomed", "zoomToPie", "header", "title", "style", "animated", "loading", "skeletonSeries", "error", "strings", "minRange", "paged"]

    static let paddingLabels: [String: PropKey] = ["h": .paddingH, "horizontal": .paddingH, "v": .paddingV, "vertical": .paddingV, "top": .paddingTop, "bottom": .paddingBottom, "leading": .paddingLeading, "trailing": .paddingTrailing, "left": .paddingLeading, "right": .paddingTrailing, "all": .padding]

    static let marginLabels: [String: PropKey] = ["h": .marginH, "horizontal": .marginH, "v": .marginV, "vertical": .marginV, "top": .marginTop, "bottom": .marginBottom, "leading": .marginLeading, "trailing": .marginTrailing, "left": .marginLeading, "right": .marginTrailing, "all": .margin]
    static let cornerLabels: Set<String> = ["topLeading", "topTrailing", "bottomLeading", "bottomTrailing", "all", "curve", "clamp"]
    static let sideLabels: [String: String] = ["top": "top", "bottom": "bottom", "leading": "leading", "trailing": "trailing", "left": "leading", "right": "trailing"]

    static func strokeMisuse(_ args: [Arg]) -> String? {
        let paint = "stroke(start:, end:) only trims a Path's stroke; draw the line with .border(color, width), and set caps and joins with .lineCap and .lineJoin"
        if args.contains(where: { $0.label.map { $0 != "start" && $0 != "end" } ?? false }) { return paint }
        let positional = args.filter { $0.label == nil }
        if positional.count > 1 { return paint }
        guard let first = positional.first, case let .expr(value) = first.value else { return nil }
        switch value {
        case .enumCase, .literal(.string), .call("color", _, _): return paint
        default: return nil
        }
    }

    static func effectKey(_ name: String) -> PropKey? {
        switch name {
        case "gradient": return .gradient
        case "shadow": return .shadowStyle
        case "alphaMorphology": return .alphaMorphology
        case "pointerTransform": return .pointerTransform
        case "rotation3D": return .rotation3D
        case "mask": return .mask
        case "particles": return .particles
        case "replicate": return .replicate
        case "transform": return .transform
        case "anchor": return .anchor
        case "backdrop": return .backdrop
        case "stroke": return .stroke
        case "scrub": return .scrub
        case "roll": return .roll
        case "alongPath": return .alongPath
        case "cube": return .cube
        default: return nil
        }
    }

    static let colorModifiers: Set<String> = ["color", "foreground", "background", "fill", "tint", "pressColor", "hoverColor", "ripple", "hoverTint", "pressTint", "borderColor", "border", "caretColor"]
    static let colorLabels: Set<String> = ["opacity", "alpha", "light", "dark"]

    static func colorModifier(_ m: Modifier) throws -> Modifier? {
        guard colorModifiers.contains(m.name), m.args.contains(where: { colorLabels.contains($0.label ?? "") }) else { return nil }
        var color: ExprAST? = nil
        var light: ExprAST? = nil, dark: ExprAST? = nil, opacity: ExprAST? = nil
        var rest: [Arg] = []
        for (i, a) in m.args.enumerated() {
            guard case let .expr(e) = a.value else { rest.append(a); continue }
            switch a.label {
            case "light": light = e
            case "dark": dark = e
            case "opacity", "alpha": opacity = e
            case "color", "token": color = e
            case nil where i == 0: color = e
            default: rest.append(a)
            }
        }
        var args: [ExprAST] = []
        if let c = color { args.append(c) }
        if let l = light { args.append(l) }
        if let d = dark { args.append(d) }
        guard !args.isEmpty, args.count <= 2, !(color != nil && light != nil) else { throw CompileError(message: ".\(m.name)(…) takes a colour, or light: and dark:, then opacity:", line: m.loc.line, column: m.loc.column) }
        if let o = opacity { args.append(o) }
        let call = ExprAST.call("color", args, m.loc)
        var out = m
        out.args = [Arg(label: m.name == "border" ? "color" : nil, value: .expr(call))] + rest
        return out
    }

    static let opaqueScreens: Set<String> = ["Screen", "FillScreen"]

    var clearBackground: Bool {
        file.meta.contains { m in
            guard m.key == "background", case let .literal(.string(v)) = m.value else { return false }
            return v == "clear"
        }
    }

    static func titledButtonStyle(_ modifiers: ArraySlice<Modifier>, _ loc: Location) -> [Modifier] {
        func m(_ name: String, _ args: [(String?, ExprAST)]) -> Modifier {
            Modifier(name: name, args: args.map { Arg(label: $0.0, value: .expr($0.1)) }, loc: loc)
        }
        var out = [
            m("font", [("size", .literal(.int(13))), ("weight", .literal(.string("medium")))]),
            m("color", [(nil, .enumCase("accentText", loc))]),
            m("padding", [("h", .literal(.int(12))), ("v", .literal(.int(6)))]),
            m("background", [(nil, .enumCase("accent", loc))]),
            m("cornerRadius", [(nil, .literal(.int(8)))]),
            m("pressScale", [(nil, .literal(.double(0.97)))]),
            m("cursor", [(nil, .literal(.string("pointingHand")))]),
        ]
        if let disabled = modifiers.last(where: { $0.name == "disabled" }) {
            let on: ExprAST
            if case let .expr(e)? = disabled.args.first?.value { on = e } else { on = .literal(.bool(true)) }
            out.append(m("opacity", [(nil, .ternary(on, .literal(.double(0.5)), .literal(.int(1))))]))
        }
        return out
    }

    static let horizontalPadding: Set<String> = ["leading", "trailing", "left", "right", "h", "horizontal", "all"]
    static let verticalPadding: Set<String> = ["top", "bottom", "v", "vertical", "all"]

    mutating func lintFramePadding(_ modifiers: ArraySlice<Modifier>) {
        var fixedWidth = false, fixedHeight = false
        for m in modifiers {
            if m.name == "frame" {
                for (i, a) in m.args.enumerated() {
                    if a.label == "width" || (a.label == nil && i == 0) { fixedWidth = true }
                    if a.label == "height" { fixedHeight = true }
                }
            } else if m.name == "padding", fixedWidth || fixedHeight, m.loc.offset < LoomCompiler.preludeBase {
                let hits = m.args.contains { a in
                    guard let label = a.label else { return true }
                    return (fixedWidth && Codegen.horizontalPadding.contains(label)) || (fixedHeight && Codegen.verticalPadding.contains(label))
                }
                guard hits, lintedPadding.insert(m.loc.offset).inserted else { continue }
                warnings.append(error("padding after a fixed .frame(...) is inside the frame: the view keeps the frame's size and its content shrinks. For space outside the view use .margin(...), or put the padding before the frame", m.loc))
                return
            }
        }
    }

    static let keptOnTransparent: Set<PropKey> = [.foreground, .font, .fontSize, .fontWeight, .fontDesign, .fontFeatures, .monospaced, .hidden, .aboveNatives, .belowNatives,
                                                  .onAppear, .onDisappear, .changeOf, .onChangeOf]

    static func exitOnly(_ p: Prop) -> Bool {
        guard case let .constant(.string(t)) = p.value else { return false }
        return t.hasPrefix("|")
    }

    static func mayExit(_ p: Prop) -> Bool {
        guard case let .constant(.string(t)) = p.value else { return true }
        return t.contains("|")
    }

    mutating func lintTransparentModifiers(_ added: [(String, ArraySlice<Prop>)], all: [Prop], component: String, kind: NodeKind, scope: Scope, loc: Location) {
        let exits = all.contains { $0.key == .transition && Codegen.mayExit($0) }
        func kept(_ p: Prop) -> Bool {
            if Codegen.keptOnTransparent.contains(p.key) { return true }
            if p.key == .transition { return Codegen.exitOnly(p) }
            if p.key == .animation { return exits }
            return false
        }
        let names = added.filter { !$0.1.allSatisfy(kept) }.map(\.0)
        guard !names.isEmpty else { return }
        let file: String?
        if loc.offset < LoomCompiler.preludeBase {
            file = nil
        } else if scope.module != 0, let path = modules?.sources[scope.module] {
            file = path
        } else {
            return
        }
        guard lintedTransparent.insert("\(scope.module):\(loc.offset)").inserted else { return }
        let root = kind == .forEach ? "a for loop" : kind == .group ? "a Group" : "an if"
        let list = names.map { "." + $0 }.joined(separator: ", ")
        let note = names.contains("transition") ? " (.transition keeps only its exit side)" : ""
        var warning = error("\(list) on \(component) \(names.count == 1 ? "is" : "are") dropped\(note): its body is \(root), which has no layer or frame, so the renderer ignores them. Give \(component) a ZStack root or move the modifiers into its branches", loc)
        warning.file = file
        warnings.append(warning)
    }

    private static let accessibilityLabels: [String: PropKey] = ["label": .accessibilityLabel, "role": .accessibilityRole, "value": .accessibilityValue, "help": .accessibilityHelp, "selected": .accessibilitySelected, "unclippedFrame": .accessibilityUnclippedFrame]
    private static let counterLabels: [String: PropKey] = ["mode": .counter, "count": .counterCount, "kerned": .counterKerned, "reversed": .counterReversed]

    private mutating func valueChange(_ m: Modifier, props: inout [Prop], scope: Scope) throws {
        let usage = ".onChange(of: value) { … } takes one value and one action block, which reads newValue and oldValue"
        guard m.args.count == 2, case let .expr(watched)? = m.args.first(where: { $0.label == "of" })?.value,
              let block = m.args.first(where: { $0.label != "of" }), block.label == nil, case let .action(stmts) = block.value else { throw error(usage, m.loc) }
        props.append(Prop(.changeOf, .expr(try exprRef(watched, scope))))
        props.append(Prop(.onChangeOf, .action(try action(stmts, actionScope(.onChangeOf, scope), exclusive: false))))
    }

    private mutating func recordModifierProp(_ key: PropKey, _ m: Modifier, props: inout [Prop], scope: Scope) throws {
        var fields: [(String, ExprAST)] = []
        for a in m.args {
            guard case let .expr(e) = a.value else { throw error("\(m.name) takes values, not actions", m.loc) }
            fields.append((a.label ?? "value", e))
        }
        props.append(Prop(key, try propValue(.record(fields), scope)))
    }

    mutating func modifier(_ m: Modifier, props: inout [Prop], scope: Scope) throws {
        if collectsWarnings, let known = Codegen.effectOptions[m.name] { reportUnknownOptions(m.args, of: "." + m.name, known: known, docs: m.name, loc: m.loc, scope: scope) }
        switch m.name {
        case "frame", "id", "fillWidth", "fillHeight", "padding", "font", "accessibility", "onTap", "margin",
             "lineLimit", "pixelCenter", "offset", "textAlign", "opacity", "clip", "pressOpacity", "pressScale":
            return try modifierArguments(m, props: &props, scope: scope)
        case "onMove":
            throw error(".onMove applies to a for loop", m.loc)
        case "onChange":
            if m.args.contains(where: { $0.label == "of" }) { return try valueChange(m, props: &props, scope: scope) }
            return try modifierArguments(m, props: &props, scope: scope)
        case "geometry":
            guard m.args.count == 1, m.args[0].label == nil, case let .expr(e) = m.args[0].value else { throw error(".geometry takes one state binding: .geometry($size)", m.loc) }
            props.append(Prop(.geometryBinding, try slotTarget(e, ".geometry takes one state binding: .geometry($size)", m.loc, scope)))
        case "game":
            throw error("unknown modifier .game; use Tilemap(\"name\") or Sprite(\"sheet\")", m.loc)
        case "bold":
            guard case let .expr(condition)? = m.args.first?.value else { return props.append(Prop(.fontWeight, .constant("bold"))) }
            props.append(Prop(.fontWeight, try propValue(Codegen.boldWeight(condition), scope)))
        case "italic":
            return
        case "onSwipeDrag":
            var args: [Arg] = [Arg(label: "drag", value: .expr(.literal(.bool(true))))]
            for a in m.args {
                switch a.value {
                case let .action(stmts):
                    let prelude: [StmtAST] = Codegen.swipeDragFields.map { .local($0, .field(.ident("action", m.loc), $0, m.loc), mutable: false, Location(line: 0, column: 0)) }
                    args.append(Arg(label: nil, value: .action(prelude + stmts)))
                case .expr:
                    guard let label = a.label, Codegen.swipeDragLabels.contains(label) else { throw error("onSwipeDrag takes leading:, trailing:, edge: and an action block", a.loc ?? m.loc) }
                    args.append(a)
                }
            }
            return try modifier(Modifier(name: "reveal", args: args, loc: m.loc), props: &props, scope: scope)
        case "accessibilityAdjustable":
            var blocks: [String: [StmtAST]] = [:]
            for a in m.args {
                guard case let .action(stmts) = a.value, let label = a.label, label == "increment" || label == "decrement", blocks[label] == nil else {
                    throw error("accessibilityAdjustable takes increment: { … } and decrement: { … }", a.loc ?? m.loc)
                }
                blocks[label] = stmts
            }
            guard let increment = blocks["increment"], let decrement = blocks["decrement"] else {
                throw error("accessibilityAdjustable needs both increment: { … } and decrement: { … }", m.loc)
            }
            let stmts: [StmtAST] = [.ifElse(.ident(Codegen.adjustDirection, m.loc), increment, decrement)]
            props.append(Prop(.onAccessibilityAdjust, .action(try action(stmts, actionScope(.onAccessibilityAdjust, scope), exclusive: false))))
        case "reveal":
            var fields: [(String, ExprAST)] = []
            var revealExclusive = false
            var revealActions: [[StmtAST]] = []
            for a in m.args {
                switch a.value {
                case let .action(stmts):
                    revealActions.append(stmts)
                case let .expr(e):
                    if a.label == "exclusive" {
                        guard case let .bool(b)? = try constant(e, scope) else { throw error("exclusive: must be a constant Bool", a.loc ?? m.loc) }
                        revealExclusive = b
                        continue
                    }
                    guard let label = a.label, Codegen.revealLabels.contains(label) else { throw error("reveal takes leading:, trailing:, trailingInset:, style:, surface:, surfaceRadius:, surfaceInset:, edge:, drag: and an action block", a.loc ?? m.loc) }
                    fields.append((label, e))
                }
            }
            for stmts in revealActions {
                props.append(Prop(.onReveal, .action(try action(stmts, actionScope(.onReveal, scope), exclusive: revealExclusive))))
            }
            if !fields.isEmpty { props.append(Prop(.reveal, try propValue(.record(fields), scope))) }
        case "sound":
            var fields: [(String, ExprAST)] = []
            for (i, a) in m.args.enumerated() {
                guard case let .expr(e) = a.value else { throw error("sound takes values, not actions", a.loc ?? m.loc) }
                let label = a.label ?? (i == 0 ? "name" : "")
                guard Codegen.soundLabels.contains(label) else {
                    throw error("sound takes a name, then \(Codegen.soundLabels.subtracting(["name"]).sorted().map { $0 + ":" }.joined(separator: ", "))", a.loc ?? m.loc)
                }
                guard !fields.contains(where: { $0.0 == label }) else { throw error("sound repeats \(label)", a.loc ?? m.loc) }
                fields.append((label, e))
            }
            guard fields.contains(where: { $0.0 == "name" }) else { throw error(".sound(\"name\") needs a sound name", m.loc) }
            props.append(Prop(.sound, try propValue(.record(fields), scope)))
        case "symbol":
            var fields: [(String, ExprAST)] = []
            for a in m.args {
                guard case let .expr(e) = a.value, let label = a.label, Codegen.symbolLabels.contains(label) else {
                    throw error("symbol takes \(Codegen.symbolLabels.sorted().map { $0 + ":" }.joined(separator: ", "))", a.loc ?? m.loc)
                }
                guard !fields.contains(where: { $0.0 == label }) else { throw error("symbol repeats \(label)", a.loc ?? m.loc) }
                if label == "weight", case let .enumCase(weight, _) = e {
                    fields.append((label, .literal(.string(weight))))
                } else {
                    fields.append((label, e))
                }
            }
            guard !fields.isEmpty else { throw error(".symbol takes size:, weight: or fallback:", m.loc) }
            props.append(Prop(.symbol, try propValue(.record(fields), scope)))
        case "audio":
            var fields: [(String, ExprAST)] = []
            for a in m.args {
                guard case let .expr(e) = a.value, let label = a.label, Codegen.audioLabels.contains(label) else {
                    throw error("audio takes \(Codegen.audioLabels.sorted().map { $0 + ":" }.joined(separator: ", "))", a.loc ?? m.loc)
                }
                guard !fields.contains(where: { $0.0 == label }) else { throw error("audio repeats \(label)", a.loc ?? m.loc) }
                if label == "spatial", case let .enumCase(mode, _) = e {
                    guard Codegen.audioSpatialModes.contains(mode) else {
                        throw error("audio spatial: is one of \(Codegen.audioSpatialModes.sorted().map { "." + $0 }.joined(separator: ", "))", a.loc ?? m.loc)
                    }
                    fields.append((label, .literal(.string(mode))))
                    continue
                }
                fields.append((label, e))
            }
            props.append(Prop(.audio, try propValue(.record(fields), scope)))
        case "loadMore":
            var fields: [(String, ExprAST)] = []
            for a in m.args {
                guard case let .expr(e) = a.value, let label = a.label, Codegen.loadMoreLabels.contains(label) else {
                    throw error("loadMore takes id:, threshold:, hasMore:, loading:, token: and enabled:; handle it in on loadMore(id)", a.loc ?? m.loc)
                }
                fields.append((label, e))
            }
            props.append(Prop(.loadMore, try propValue(.record(fields), scope)))
        case "body":
            var fields: [(String, ExprAST)] = []
            for (i, a) in m.args.enumerated() {
                guard case let .expr(e) = a.value else { throw error("body takes values, not actions", a.loc ?? m.loc) }
                let label = a.label ?? (i == 0 ? "type" : "")
                guard Codegen.bodyLabels.contains(label) else { throw error("unknown body argument \(label.isEmpty ? "#\(i + 1)" : label) (\(Codegen.bodyLabels.sorted().joined(separator: ", ")))", a.loc ?? m.loc) }
                if ["type", "shape", "material"].contains(label), case let .enumCase(c, _) = e {
                    let allowed: Set<String> = label == "type" ? Codegen.bodyTypes : (label == "material" ? Codegen.physicsMaterials : ["box", "circle", "capsule", "rounded"])
                    guard allowed.contains(c) else { throw error("body \(label) is one of \(allowed.sorted().map { "." + $0 }.joined(separator: ", "))", a.loc ?? m.loc) }
                }
                fields.append((label, e))
            }
            if !fields.contains(where: { $0.0 == "type" }) { fields.append(("type", .literal(.string("dynamic")))) }
            props.append(Prop(.body, try propValue(.record(fields), scope)))
        case "letters":
            var fields: [(String, ExprAST)] = [("type", .literal(.string("dynamic"))), ("letters", .literal(.bool(true)))]
            for a in m.args {
                guard case let .expr(e) = a.value else { throw error("letters takes values, not actions", a.loc ?? m.loc) }
                guard let label = a.label, Codegen.letterLabels.contains(label) else { throw error("letters takes \(Codegen.letterLabels.sorted().map { $0 + ":" }.joined(separator: ", "))", a.loc ?? m.loc) }
                fields.append((label, e))
            }
            props.append(Prop(.body, try propValue(.record(fields), scope)))
        case "joint":
            var fields: [(String, ExprAST)] = []
            for (i, a) in m.args.enumerated() {
                guard case let .expr(e) = a.value else { throw error("joint takes values, not actions", a.loc ?? m.loc) }
                let label = a.label ?? (i == 0 ? "to" : "")
                guard Codegen.jointLabels.contains(label) else { throw error("unknown joint argument \(label.isEmpty ? "#\(i + 1)" : label) (\(Codegen.jointLabels.sorted().joined(separator: ", ")))", a.loc ?? m.loc) }
                if label == "kind", case let .enumCase(c, _) = e, !Codegen.jointKinds.contains(c) {
                    throw error("joint kind is one of \(Codegen.jointKinds.sorted().map { "." + $0 }.joined(separator: ", "))", a.loc ?? m.loc)
                }
                fields.append((label, e))
            }
            if !fields.contains(where: { $0.0 == "kind" }) { fields.append(("kind", .literal(.string("spring")))) }
            var sources: [(ExprAST, Scope)] = [(.record(fields), scope)]
            if let i = props.lastIndex(where: { $0.key == .joint }) {
                sources = (jointSources[props[i].value] ?? []) + sources
                props.remove(at: i)
            }
            guard sources.count <= 16 else { throw error("at most 16 joints per element", m.loc) }
            let merged = Scope(parent: scope)
            var items: [ExprAST] = []
            for (index, (expression, origin)) in sources.enumerated() {
                if origin === scope {
                    items.append(expression)
                } else {
                    merged.params["$joint\(index)"] = (expression, origin)
                    items.append(.ident("$joint\(index)", m.loc))
                }
            }
            let value = try propValue(.list(items), merged)
            jointSources[value] = sources
            props.append(Prop(.joint, value))
        case "glassGroup":
            guard m.args.count <= 1 else { throw error("glassGroup takes one value, spacing:", m.loc) }
            guard let a = m.args.first else { props.append(Prop(.glassGroup, .constant(0))); return }
            guard case let .expr(e) = a.value, a.label == nil || a.label == "spacing" else { throw error("glassGroup takes spacing:", m.loc) }
            props.append(Prop(.glassGroup, try propValue(e, scope)))
        case "glass":
            var fields: [(String, ExprAST)] = [("material", .literal(.string("glass")))]
            for a in m.args {
                guard case let .expr(e) = a.value else { throw error("glass takes values, not actions", a.loc ?? m.loc) }
                fields.append((a.label ?? "radius", e))
            }
            props.append(Prop(.backdrop, try propValue(.record(fields), scope)))
        case "hitShape":
            guard m.args.count == 1, m.args[0].label == nil, case let .expr(e) = m.args[0].value else { throw error("hitShape takes \"circle\" or \"rect\"", m.loc) }
            if let shape = try constant(e, scope), shape != .string("circle"), shape != .string("rect") { throw error("hitShape takes \"circle\" or \"rect\"", m.loc) }
            try modifierArguments(m, props: &props, scope: scope)
        case "grayscale":
            guard m.args.count == 1, m.args[0].label == "linear", case let .expr(e) = m.args[0].value else { throw error("grayscale takes linear: and applies to an Image; .colorEffect(\"grayscale\", amount) is the shader", m.loc) }
            props.append(Prop(.grayscale, try propValue(e, scope)))
        case "renderingMode":
            guard m.args.count == 1, m.args[0].label == nil, case let .expr(e) = m.args[0].value else { throw error("renderingMode takes \"original\" or \"template\"", m.loc) }
            if let mode = try constant(e, scope), mode != .string("original"), mode != .string("template") { throw error("renderingMode takes \"original\" or \"template\"", m.loc) }
            try modifierArguments(m, props: &props, scope: scope)
        case "glyphRange":
            guard m.args.count == 2, m.args.allSatisfy({ $0.label == nil }), case let .expr(from) = m.args[0].value, case let .expr(to) = m.args[1].value else { throw error("glyphRange takes the first and the end UTF-16 index of the glyphs to draw: glyphRange(from, to)", m.loc) }
            props.append(Prop(.glyphRange, try propValue(.list([from, to]), scope)))
        case "snapshotSource":
            props.append(Prop(.snapshotSource, try snapshotSourceValue(m.args, scope: scope, loc: m.loc)))
        case "rowPin":
            var fields: [(String, ExprAST)] = []
            for a in m.args {
                guard case let .expr(e) = a.value, let label = a.label, Codegen.rowPinLabels.contains(label) else {
                    throw error("rowPin takes id:, from:, to: or until:, line:, edge:, top:, bottom: and level:", a.loc ?? m.loc)
                }
                if label == "edge", case let .enumCase(c, _) = e, c != "top", c != "bottom" { throw error("rowPin edge is .top or .bottom", a.loc ?? m.loc) }
                fields.append((label, e))
            }
            if fields.contains(where: { $0.0 == "to" }), fields.contains(where: { $0.0 == "until" }) { throw error("rowPin ends at to: or before until:, not both", m.loc) }
            guard fields.contains(where: { $0.0 == "from" }) else { throw error("rowPin needs the key of its first row: rowPin(from: row.k)", m.loc) }
            props.append(Prop(.rowPin, try propValue(.record(fields), scope)))
        case "flightTarget":
            var fields: [(String, ExprAST)] = []
            for (i, a) in m.args.enumerated() {
                guard case let .expr(e) = a.value else { throw error("flightTarget takes values, not actions", a.loc ?? m.loc) }
                let label = a.label ?? (i == 0 ? "id" : "")
                guard ["id", "hold", "content", "standIn"].contains(label) else { throw error("flightTarget takes the flight id, hold: seconds, content: [x, y, w, h] and standIn: bool", a.loc ?? m.loc) }
                fields.append((label, e))
            }
            guard fields.contains(where: { $0.0 == "id" }) else { throw error("flightTarget needs the flight id: flightTarget(\"send\", hold: 0.5)", m.loc) }
            props.append(Prop(.flightTarget, try propValue(.record(fields), scope)))
        case "stroke":
            if let problem = Codegen.strokeMisuse(m.args) { throw error(problem, m.loc) }
            if m.args.contains(where: { $0.label != nil }) {
                return try recordModifierProp(.stroke, m, props: &props, scope: scope)
            }
            try modifierArguments(m, props: &props, scope: scope)
        case "cornerRadius", "radius", "corner":
            if m.args.contains(where: { $0.label != nil }) {
                var fields: [(String, ExprAST)] = []
                for a in m.args {
                    guard case let .expr(e) = a.value else { throw error("\(m.name) takes values, not actions", a.loc ?? m.loc) }
                    let label = a.label ?? "all"
                    guard Codegen.cornerLabels.contains(label) else { throw error("unknown corner \(label) (topLeading, topTrailing, bottomLeading, bottomTrailing, curve, clamp)", a.loc ?? m.loc) }
                    fields.append((label, e))
                }
                props.append(Prop(.corners, try propValue(.record(fields), scope)))
                return
            }
            try modifierArguments(m, props: &props, scope: scope)
        case "contentInsets", "scrollerInsets":
            var fields: [(String, ExprAST)] = []
            for a in m.args {
                guard case let .expr(e) = a.value else { throw error("\(m.name) takes values, not actions", a.loc ?? m.loc) }
                guard let label = a.label, label == "top" || label == "bottom" else { throw error(".\(m.name) takes top: and bottom:", a.loc ?? m.loc) }
                fields.append((label, e))
            }
            guard !fields.isEmpty else { throw error(".\(m.name) needs top: or bottom:", m.loc) }
            props.append(Prop(m.name == "contentInsets" ? .contentInsets : .scrollerInsets, try propValue(.record(fields), scope)))
        case "tint":
            var m = try Codegen.colorModifier(m) ?? m
            if let i = m.args.firstIndex(where: { $0.label == "grey" }) {
                guard case let .expr(e) = m.args[i].value, m.args.count == 2 else { throw error("tint takes a colour, then opacity: and grey:", m.loc) }
                props.append(Prop(.greyTint, try propValue(e, scope)))
                m.args.remove(at: i)
            }
            try modifierArguments(m, props: &props, scope: scope)
        case "secretText":
            var m = m
            if let i = m.args.firstIndex(where: { $0.label == "format" }) {
                guard case let .expr(e) = m.args[i].value, m.args.count == 2 else { throw error("secretText takes a name, then format:", m.loc) }
                props.append(Prop(.secretFormat, try propValue(e, scope)))
                m.args.remove(at: i)
            }
            try modifierArguments(m, props: &props, scope: scope)
        case "border":
            var m = try Codegen.colorModifier(m) ?? m
            if m.args.contains(where: { $0.label.flatMap { Codegen.sideLabels[$0] } != nil }) {
                var fields: [(String, ExprAST)] = []
                var rest: [Arg] = []
                for a in m.args {
                    if let label = a.label, let side = Codegen.sideLabels[label] {
                        guard case let .expr(e) = a.value else { throw error("border takes values, not actions", a.loc ?? m.loc) }
                        fields.append((side, e))
                    } else {
                        rest.append(a)
                    }
                }
                props.append(Prop(.borderSides, try propValue(.record(fields), scope)))
                if !rest.contains(where: { $0.label == "color" || $0.label == nil }) { props.append(Prop(.borderColor, .constant("separator"))) }
                m.args = rest
                if rest.isEmpty { return }
            } else if !m.args.isEmpty, !m.args.enumerated().contains(where: { $0.element.label == "width" || ($0.element.label == nil && $0.offset > 0) }),
                      !props.contains(where: { $0.key == .borderWidth || $0.key == .borderSides }) {
                props.append(Prop(.borderWidth, .constant(1)))
            }
            try modifierArguments(m, props: &props, scope: scope)
        case "animation", "keyframes", "colorAnimation":
            if m.args.contains(where: { $0.label != nil }) {
                return try recordModifierProp(m.name == "animation" ? .animation : (m.name == "keyframes" ? .keyframes : .colorAnimation), m, props: &props, scope: scope)
            }
            try modifierArguments(m, props: &props, scope: scope)
        case "aboveNatives":
            if m.args.contains(where: { $0.label != nil }) {
                var fields: [(String, ExprAST)] = []
                for a in m.args {
                    guard case let .expr(e) = a.value else { throw error("aboveNatives takes values, not actions", a.loc ?? m.loc) }
                    let label = a.label ?? "value"
                    guard label == "value" || label == "inScroll" else { throw error("aboveNatives takes a condition and inScroll:", a.loc ?? m.loc) }
                    fields.append((label, e))
                }
                props.append(Prop(.aboveNatives, try propValue(.record(fields), scope)))
                return
            }
            try modifierArguments(m, props: &props, scope: scope)
        case "crossfade":
            if m.args.contains(where: { $0.label != nil }) {
                var fields: [(String, ExprAST)] = []
                for a in m.args {
                    guard case let .expr(e) = a.value, a.label == nil || a.label == "hosted" else { throw error("crossfade takes seconds and hosted:", a.loc ?? m.loc) }
                    fields.append((a.label ?? "value", e))
                }
                props.append(Prop(.crossfade, try propValue(.record(fields), scope)))
                return
            }
            try modifierArguments(m, props: &props, scope: scope)
        case "counter":
            if m.args.contains(where: { $0.label == nil || $0.label == "mode" }) {
                throw error("counter() has one behaviour; it takes count:, kerned: and reversed:", m.loc)
            }
            if !m.args.isEmpty {
                props.append(Prop(.counter, .constant(true)))
            }
            try modifierArguments(m, props: &props, scope: scope)
        default:
            if Codegen.shaderModifiers.contains(m.name) {
                props.append(Prop(.shader, try shaderValue(m.args, fill: false, via: m.name, scope: scope, loc: m.loc)))
                return
            }
            if let key = Codegen.effectKey(m.name), m.args.contains(where: { $0.label != nil }), m.name != "mask" || m.args.count > 1 || m.args[0].label != "shape" {
                return try recordModifierProp(key, m, props: &props, scope: scope)
            }
            try modifierArguments(try Codegen.colorModifier(m) ?? m, props: &props, scope: scope)
        }
    }

    static let frameModifiers: Set<String> = ["frame", "fillWidth", "fillHeight"]

    static func namesValue(_ label: String, of modifier: String, at index: Int) -> Bool {
        guard index == 0, PropKey.named(modifier) != nil else { return false }
        return label == LoomDocCatalog.valueLabels[modifier] || (label == "color" && colorModifiers.contains(modifier))
    }

    private mutating func modifierArguments(_ m: Modifier, props: inout [Prop], scope: Scope) throws {
        var m = m
        var actionExclusive = false
        if m.args.contains(where: { if case .action = $0.value { return true } else { return false } }),
           let idx = m.args.firstIndex(where: { $0.label == "exclusive" }) {
            guard case let .expr(e) = m.args[idx].value, case let .bool(b)? = try constant(e, scope) else {
                throw error("exclusive: must be a constant Bool", m.loc)
            }
            actionExclusive = b
            m.args.remove(at: idx)
        }
        for (i, a) in m.args.enumerated() {
            let loc = a.loc ?? m.loc
            if case let .action(stmts) = a.value {
                guard let key = Codegen.modifierActionKey(m.name) else { throw error(Codegen.unknownActionModifier(m.name), m.loc) }
                try actionProp(key, stmts, scope: scope, exclusive: actionExclusive, props: &props)
                continue
            }
            guard case let .expr(e) = a.value else { continue }
            let key: PropKey?
            if let label = a.label {
                switch m.name {
                case "padding": key = Codegen.paddingLabels[label]
                case "margin": key = Codegen.marginLabels[label]
                case "lineHeight": key = label == "points" ? .lineHeightPoints : (label == "multiple" ? .lineHeight : nil)
                case "offset": key = label == "x" ? .offsetX : (label == "y" ? .offsetY : nil)
                case "scale": key = label == "x" ? .scaleX : (label == "y" ? .scaleY : nil)
                case "font": key = label == "size" ? .fontSize : (label == "weight" ? .fontWeight : PropKey.named(label))
                case "border": key = label == "width" ? .borderWidth : (label == "color" ? .borderColor : (label == "dash" ? .dash : nil))
                case "accessibility": key = Self.accessibilityLabels[label]
                case "counter": key = Self.counterLabels[label]
                case "onLongPress": key = label == "delay" ? .longPressDelay : nil
                default:
                    if PropKey.named(m.name) == nil, !Codegen.frameModifiers.contains(m.name) {
                        reportLostInput("unknown modifier .\(m.name)\(Codegen.similarModifiers(m.name)); its labels set properties of the view itself", at: m.loc, scope: scope)
                    }
                    key = Codegen.namesValue(label, of: m.name, at: i) ? PropKey.named(m.name) : PropKey.named(label)
                }
            } else if i == 0 {
                switch m.name {
                case "border": key = .borderColor
                case "frame": key = .width
                case "accessibility": key = .accessibilityLabel
                case "weight": key = .fontWeight
                default: key = PropKey.named(m.name)
                }
            } else if m.name == "border" {
                key = .borderWidth
            } else {
                key = nil
            }
            guard let k = key else { throw error("unknown modifier argument .\(m.name)(\(a.label ?? "_"):)", loc) }
            if k == .binding {
                props.append(Prop(.binding, try bindingSlot(e, loc, scope)))
            } else {
                let value = try propValue(e, scope)
                if k == .prefix || k == .suffix, case .constant(.string("")) = value { continue }
                lintTheme(k, value, e, scope: scope, loc: loc)
                lintValue(k, e, of: "." + m.name, scope: scope, loc: loc)
                props.append(Prop(k, value))
            }
        }
        if m.args.isEmpty || m.name == "fillWidth" || m.name == "fillHeight" {
            switch m.name {
            case "border": props.append(Prop(.borderWidth, .constant(1))); props.append(Prop(.borderColor, .constant("separator")))
            case "grow", "fill", "flexible":
                props.append(Prop(.grow, .constant(1)))
            case "fillWidth": props.append(Prop(.maxWidth, .constant("infinity")))
            case "fillHeight": props.append(Prop(.maxHeight, .constant("infinity")))
            case "shadow": props.append(Prop(.shadow, .constant(6)))
            case "animation": props.append(Prop(.animation, .constant(0.25)))
            case "colorAnimation": props.append(Prop(.colorAnimation, .constant(0.25)))
            default:
                guard let k = PropKey.named(m.name) else { throw error("unknown modifier .\(m.name)", m.loc) }
                props.append(Prop(k, .constant(true)))
            }
        }
    }

    static let symbolLabels: Set<String> = ["size", "weight", "fallback"]
    static let soundLabels: Set<String> = ["name", "loop", "volume", "pitch", "pan", "playing", "trigger", "spatial", "range", "voices", "fade"]

    static let audioLabels: Set<String> = ["music", "musicVolume", "loopMusic", "crossfade", "volume", "effectsVolume", "paused", "listener", "range", "rolloff", "spatial", "voices"]

    static let audioSpatialModes: Set<String> = ["panning", "hrtf"]

    static let rowPinLabels: Set<String> = ["id", "from", "to", "until", "line", "edge", "top", "bottom", "level"]
    static let loadMoreLabels: Set<String> = ["id", "threshold", "hasMore", "loading", "token", "enabled"]

    static let revealLabels: Set<String> = ["leading", "trailing", "trailingInset", "style", "surface", "surfaceRadius", "surfaceInset", "edge", "drag"]
    static let swipeDragLabels: Set<String> = ["leading", "trailing", "edge"]
    static let swipeDragFields = ["phase", "progress", "velocity", "translation"]
    static let dragFields = ["dx", "dy", "ended", "x", "y", "vx", "vy", "began", "modifiers"]
    static let adjustDirection = "#increment"

    static func actionKey(_ name: String?) -> PropKey {
        switch name {
        case "onChange": return .onChange
        case "onMenu": return .onMenu
        case "onLink": return .onLink
        case "onTextAction": return .onTextAction
        case "onDrag": return .onDrag
        case "onMove": return .onMove
        case "reveal", "onReveal", "onSwipeDrag": return .onReveal
        case "onLongPress": return .onLongPress
        case "onSwipe": return .onSwipe
        case "onHover": return .onHover
        case "onRemove": return .onRemove
        case "onFocus": return .onFocus
        case "onScrub": return .onScrub
        case "onPage": return .onPage
        case "onDrop": return .onDrop
        case "onDropHover": return .onDropHover
        case "onDoubleTap": return .onDoubleTap
        case "onMagnify": return .onMagnify
        case "onRotate": return .onRotate
        case "onPress": return .onPress
        case "onScroll": return .onScroll
        case "onLook": return .onLook
        case "onZoom": return .onZoom
        case "onZoomOut": return .onZoomOut
        case "onAppear": return .onAppear
        case "onDisappear": return .onDisappear
        case "onFlight": return .onFlight
        case "accessibilityAction", "onAccessibilityAction": return .onAccessibilityAction
        case "onAccessibilityPress": return .onAccessibilityPress
        default: return .onTap
        }
    }

    static let engineHandlerParameters: [String: [String]] = [
        "liveScroll": ["phase", "y", "id", "t"],
        "windowInput": ["kind", "dx", "dy", "phase", "precise", "over", "momentum"],
    ]

    static let actionModifierNames = ["onTap", "onChange", "onMenu", "onLongPress", "onDoubleTap", "onMagnify", "onRotate", "onPress", "onScroll", "onLook", "onHover", "onDrag", "onSwipe", "onSwipeDrag", "onFocus", "onLink", "onTextAction", "onRemove", "onScrub", "onPage", "onDrop", "onDropHover", "onZoom", "onZoomOut", "reveal", "onReveal", "accessibilityAction", "onAccessibilityAction", "onAccessibilityPress", "onAppear", "onDisappear", "onFlight"]

    static func modifierActionKey(_ name: String) -> PropKey? {
        guard actionModifierNames.contains(name) else { return nil }
        return actionKey(name)
    }

    static func argumentActionKey(_ label: String?) -> PropKey? {
        guard let label, label != "action" else { return .onTap }
        return modifierActionKey(label)
    }

    static func unknownActionArgument(_ label: String) -> String {
        unknownAction("action argument \(label)", label)
    }

    static let swiftUIActionHints: [String: String] = [
        "onScrollGeometryChange": "bind the offset with ScrollView(offset: $y) or the extents with .geometry($g); .onChange { … } on the ScrollView runs as it scrolls",
        "onScrollPhaseChange": "bind the offset with ScrollView(offset: $y) or the extents with .geometry($g); .onChange { … } on the ScrollView runs as it scrolls",
        "task": "a document has no appear event; the host sets state or calls an `on` handler",
        "onSubmit": "a TextField runs its .onTap { … } on Return",
        "onCommit": "a TextField runs its .onTap { … } on Return",
        "onTapGesture": "use .onTap { … }",
        "onClick": "use .onTap { … }",
        "contextMenu": "use .onMenu { … }; the block runs on a right click or a long press",
        "onKeyPress": "keys reach a document through `on key(name, modifiers)`: arrows, escape, pageUp, pageDown, home, end, return, delete, space",
        "onReceive": "libraries publish values into state slots; an `on` handler runs when the host calls it",
        "onDelete": "use .reveal(trailing: […]) { … } on the row, or .onRemove { … }",
        "gesture": "use .onDrag { … }, .onLongPress { … } or .onSwipe { … }",
    ]

    static func unknownActionModifier(_ name: String) -> String {
        unknownAction("action modifier .\(name)", name)
    }

    static func unknownAction(_ what: String, _ name: String) -> String {
        if let hint = swiftUIActionHints[name] {
            return "unknown \(what): \(hint) (\(LoomDocs.unavailable(name) == nil ? "`loomc docs start`, What a document cannot see" : "`loomc docs \(name)`"))"
        }
        let lowered = name.lowercased()
        let limit = max(2, name.count / 3)
        var scored: [(name: String, distance: Int)] = []
        for candidate in actionModifierNames {
            let distance = editDistance(lowered, candidate.lowercased())
            if distance <= limit { scored.append((candidate, distance)) }
        }
        scored.sort { $0.distance != $1.distance ? $0.distance < $1.distance : $0.name < $1.name }
        let near: [String] = scored.prefix(3).map { "." + $0.name }
        let suggestion = near.isEmpty ? "" : " (did you mean \(near.joined(separator: ", "))?)"
        return "unknown \(what)\(suggestion); a block goes on .onTap, .onChange, .onMenu, .onLongPress, .onDoubleTap, .onMagnify, .onRotate, .onPress, .onScroll, .onLook, .onHover, .onDrag, .onSwipe, .onFocus, .onLink, .onTextAction, .onRemove, .onDrop, .onDropHover, .onScrub, .onPage, .onZoom, .onZoomOut, .reveal or .accessibilityAction"
    }

    func actionScope(_ key: PropKey, _ scope: Scope) -> Scope {
        switch key {
        case .onChange: return changeScope(scope)
        case .onChangeOf:
            let inner = Scope(parent: scope)
            for (i, name) in ["newValue", "oldValue"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 2
            return inner
        case .onLink: return linkScope(scope)
        case .onTextAction:
            let inner = Scope(parent: scope)
            for (i, name) in ["phase", "id", "payload", "x", "y", "width", "height"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 7
            return inner
        case .onDrag:
            let inner = Scope(parent: scope)
            for (i, name) in Codegen.dragFields.enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + Int32(Codegen.dragFields.count)
            return inner
        case .onReveal, .onAccessibilityAction:
            let inner = Scope(parent: scope)
            inner.locals["action"] = scope.localCount
            inner.localCount = scope.localCount + 1
            return inner
        case .onAccessibilityAdjust:
            let inner = Scope(parent: scope)
            inner.locals[Codegen.adjustDirection] = scope.localCount
            inner.localCount = scope.localCount + 1
            return inner
        case .onSwipe:
            let inner = Scope(parent: scope)
            inner.locals["direction"] = scope.localCount
            inner.localCount = scope.localCount + 1
            return inner
        case .onHover:
            let inner = Scope(parent: scope)
            inner.locals["hovering"] = scope.localCount
            inner.localCount = scope.localCount + 1
            return inner
        case .onFlight:
            let inner = Scope(parent: scope)
            inner.locals["landing"] = scope.localCount
            inner.localCount = scope.localCount + 1
            return inner
        case .onRemove:
            let inner = Scope(parent: scope)
            inner.locals["id"] = scope.localCount
            inner.localCount = scope.localCount + 1
            return inner
        case .onFocus:
            let inner = Scope(parent: scope)
            for (i, name) in ["focused", "responder", "animated"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 3
            return inner
        case .onDropHover, .onDrop:
            let inner = Scope(parent: scope)
            let names = key == .onDrop ? ["kinds", "files", "text", "pasteboard"] : ["hovering", "kinds", "files", "text"]
            for (i, name) in names.enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + Int32(names.count)
            return inner
        case .onDoubleTap:
            let inner = Scope(parent: scope)
            for (i, name) in ["x", "y"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 2
            return inner
        case .onPress:
            let inner = Scope(parent: scope)
            for (i, name) in ["pressed", "x", "y"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 3
            return inner
        case .onMagnify, .onRotate:
            let inner = Scope(parent: scope)
            for (i, name) in [key == .onMagnify ? "magnification" : "degrees", "ended", "x", "y", "cancelled"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 5
            return inner
        case .onScroll:
            let inner = Scope(parent: scope)
            for (i, name) in ["dx", "dy", "phase", "momentum", "x", "y", "t", "precise", "modifiers", "inverted", "momentumPhase"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 11
            return inner
        case .onLook:
            let inner = Scope(parent: scope)
            for (i, name) in ["dx", "dy", "locked"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 3
            return inner
        case .onMove:
            let inner = Scope(parent: scope)
            for (i, name) in ["from", "to"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 2
            return inner
        case .onScrub:
            let inner = Scope(parent: scope)
            for (i, name) in ["phase", "value"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 2
            return inner
        case .onPage:
            let inner = Scope(parent: scope)
            for (i, name) in ["position", "animated"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 2
            return inner
        case .onZoom:
            let inner = Scope(parent: scope)
            for (i, name) in ["x", "index"].enumerated() { inner.locals[name] = scope.localCount + Int32(i) }
            inner.localCount = scope.localCount + 2
            return inner
        case .onZoomOut:
            return scope
        default: return scope
        }
    }

    func linkScope(_ scope: Scope) -> Scope {
        let inner = Scope(parent: scope)
        inner.locals["url"] = scope.localCount
        inner.localCount = scope.localCount + 1
        return inner
    }

    func changeScope(_ scope: Scope) -> Scope {
        let inner = Scope(parent: scope)
        inner.locals["newValue"] = scope.localCount
        inner.localCount = scope.localCount + 1
        return inner
    }

    mutating func propValue(_ e: ExprAST, _ scope: Scope) throws -> PropValue {
        try foldedProperty(e, scope) ?? .expr(exprRef(e, scope))
    }

    private mutating func foldedProperty(_ e: ExprAST, _ scope: Scope) throws -> PropValue? {
        let expressionCount = exprs.count
        var code: [Instr] = []
        if let value = try constant(e, scope, &code) { return .constant(value) }
        if !foldExceeded, exprs.count == expressionCount, code.count <= 4096 {
            return .expr(internExpr(code))
        }
        return nil
    }

    mutating func exprRef(_ e: ExprAST, _ scope: Scope) throws -> Int32 {
        let code = try expressionCode(e, scope)
        return internExpr(code)
    }

    mutating func fieldIndexRef(_ index: ExprAST?, _ scope: Scope) throws -> Int32 {
        guard let index else { return internExpr([.push(.null)]) }
        let code = try expressionCode(index, scope)
        if code.count == 1, case .push(.null) = code[0] {
            return internExpr([.push(.string(""))])
        }
        return internExpr(code)
    }

    private mutating func expressionCode(_ e: ExprAST, _ scope: Scope) throws -> [Instr] {
        var code: [Instr] = []
        try emit(e, scope, &code)
        if code.count > 4096 && inlineEnabled {
            inlineEnabled = false
            defer { inlineEnabled = true }
            code = []
            try emit(e, scope, &code)
        }
        guard code.count <= 4096 else { throw error("expression too long", nil) }
        return code
    }

    private struct IndexedExpression: Hashable {
        let code: [Instr]
        let index: Int32

        func hash(into hasher: inout Hasher) {
            hasher.combine(code)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            guard lhs.code.count == rhs.code.count else { return false }
            for i in lhs.code.indices {
                if case let .push(x) = lhs.code[i], case let .push(y) = rhs.code[i] {
                    if !sameLiteral(x, y) { return false }
                } else if lhs.code[i] != rhs.code[i] {
                    return false
                }
            }
            return true
        }

        private static func sameLiteral(_ a: Value, _ b: Value) -> Bool {
            switch (a, b) {
            case let (.string(x), .string(y)):
                return LoomCompiler.identicalSource(x, y)
            case let (.list(x), .list(y)):
                return x.elementsEqual(y, by: sameLiteral)
            case let (.record(x), .record(y)):
                return x.keys == y.keys && x.values.elementsEqual(y.values, by: sameLiteral)
            default:
                return a == b
            }
        }
    }

    mutating func internExpr(_ code: [Instr]) -> Int32 {
        let entry = IndexedExpression(code: code, index: Int32(exprs.count))
        let (inserted, expression) = exprIndex.insert(entry)
        if inserted { exprs.append(Expr(code: code)) }
        return expression.index
    }

    static func conversionHint(_ name: String) -> String {
        switch name {
        case "Double", "Int", "Float", "CGFloat", "Int64", "Number":
            return ". Numbers need no casts: / is real division (7 / 2 is 3.5) and whole results print without a fraction; use floor, round or fixed(x, 0) for whole numbers and parseInt or parseDouble for strings"
        case "String":
            return ". Use str(x) or \"\\(x)\""
        case "Bool":
            return ". Compare instead, for example x != 0"
        default:
            return ""
        }
    }

    static func foldBudgetMessage(_ subject: String) -> String {
        "\(subject): computing its value when compiling takes more than \(VM.stepLimit) evaluation steps, the compile-time limit. Build fewer or smaller records here; supply large data from the host (runtime.set) or, for tests and shots, from \"state\" in the screen's .mock.json"
    }

    mutating func constant(_ e: ExprAST, _ scope: Scope) throws -> Value? {
        var code: [Instr] = []
        return try constant(e, scope, &code)
    }

    private mutating func constant(_ e: ExprAST, _ scope: Scope, _ code: inout [Instr]) throws -> Value? {
        switch e {
        case let .literal(value):
            foldExceeded = false
            return value
        case let .enumCase(name, _):
            foldExceeded = false
            return .string(name)
        default:
            try emit(e, scope, &code)
        }
        foldExceeded = false
        if code.count == 1, case let .push(value) = code[0] { return value }
        for i in code {
            switch i {
            case .slot, .local, .host: return nil
            case let .call(fn, _) where fn.requiresEnvironment: return nil
            case let .apply(f, _): if !isFoldable(f) { return nil }
            case let .each(_, f, base): if !isFoldable(f) || lowestCapture(f) < Int(base) { return nil }
            default: continue
            }
        }
        var work = 0
        let value = VM.eval(Expr(code: code), slots: [], locals: [], env: nil, program: exprs, work: &work)
        if work > VM.stepLimit, value.isNull {
            foldExceeded = true
            return nil
        }
        return value
    }

    private func checkEnumComparison(_ a: ExprAST, _ b: ExprAST, scope: Scope) throws {
        let left = typeOf(a, scope).unwrapped
        let right = typeOf(b, scope).unwrapped
        if case .enumeration? = declaration(left), case let .enumCase(_, loc) = b { try requireType(b, left, scope: scope, loc: loc) }
        if case .enumeration? = declaration(right), case let .enumCase(_, loc) = a { try requireType(a, right, scope: scope, loc: loc) }
    }

    mutating func emit(_ e: ExprAST, _ scope: Scope, _ code: inout [Instr]) throws {
        do {
            try emitExpression(e, scope, &code)
        } catch let error as CompileError {
            throw Self.located(error, in: scope.module, of: modules)
        }
    }

    private mutating func emitExpression(_ e: ExprAST, _ scope: Scope, _ code: inout [Instr]) throws {
        if unrolling > 0, try emitUnrolled(e, scope, &code) { return }
        switch e {
        case let .literal(v): code.append(.push(v))
        case let .enumCase(name, _): code.append(.push(.string(name)))
        case let .ident(name, l): try emitIdentifier(name, l, scope, &code)
        case let .binding(name, l): try emitBinding(name, l, scope, &code)
        case let .interpolation(parts): try emitInterpolation(parts, scope, &code)
        case let .list(items): try emitList(items, scope, &code)
        case let .record(fields): try emitRecord(fields, scope, &code)
        case let .unary(op, x):
            try emitExpression(x, scope, &code)
            code.append(.unary(op))
        case let .binary(op, a, b): try emitBinary(op, a, b, scope, &code)
        case let .ternary(c, a, b): try emitTernary(c, a, b, scope, &code)
        case let .field(base, name, loc): try emitField(base, name, loc, scope, &code)
        case let .index(base, i): try emitIndex(base, i, scope, &code)
        case let .awaitCall(_, _, _, l): throw Self.compileError("await is only allowed inside actions", l)
        case let .lambda(_, _, l): throw Self.compileError("a lambda only goes in map, filter, sum, sortBy, any, all, count, first, findIndex, minBy, maxBy groupBy or reduce", l)
        case let .call(name, args, l): try emitCall(name, args, scope, &code, loc: l)
        }
        if code.count > 4096 { throw Self.compileError("expression too long", nil) }
    }

    private mutating func emitIdentifier(_ name: String, _ l: Location, _ scope: Scope, _ code: inout [Instr]) throws {
        if try emitPreludeConstant(name, loc: l, scope: scope, code: &code) { return }
        switch scope.lookupReference(name) {
        case let .local(index):
            code.append(.local(index))
        case let .parameter(expression, origin):
            try emit(expression, origin, &code)
        case nil:
            if scope.module == 0, let slot = slots[name] {
                code.append(.slot(slot))
            } else if name == Codegen.focusedFieldName {
                code.append(.slot(focusedFieldSlot()))
            } else if try !emitModuleConstant(name, scope: scope, code: &code) {
                throw Self.compileError("unknown name \(name)", l)
            }
        }
    }

    private mutating func emitBinding(_ name: String, _ l: Location, _ scope: Scope, _ code: inout [Instr]) throws {
        guard scope.module == 0 || scope.declaresOwn(name), case let .binding(slot) = try bindingSlot(.binding(name, l), l, scope) else { throw Self.compileError("unknown state \(name)", l) }
        code.append(.slot(slot))
    }

    private mutating func emitInterpolation(_ parts: [ExprAST], _ scope: Scope, _ code: inout [Instr]) throws {
        guard parts.count <= Self.literalChunk * 2 else { throw Self.compileError("a string with more than \(Self.literalChunk * 2) interpolated parts; split it", nil) }
        for p in parts { try emitExpression(p, scope, &code) }
        code.append(.concat(UInt16(clamping: parts.count)))
    }

    private mutating func emitList(_ items: [ExprAST], _ scope: Scope, _ code: inout [Instr]) throws {
        guard items.count <= VM.collectionLimit else { throw Self.compileError("a list literal with more than \(VM.collectionLimit) items", nil) }
        var start = 0
        repeat {
            let chunk = items[start..<min(items.count, start + Self.literalChunk)]
            for i in chunk { try emitExpression(i, scope, &code) }
            code.append(.makeList(UInt16(chunk.count)))
            if start > 0 { code.append(.binary(.add)) }
            start += Self.literalChunk
        } while start < items.count
    }

    private mutating func emitRecord(_ fields: [(String, ExprAST)], _ scope: Scope, _ code: inout [Instr]) throws {
        guard fields.count <= Self.literalChunk * 2 else { throw Self.compileError("a record literal with more than \(Self.literalChunk * 2) fields; nest it", nil) }
        for (_, v) in fields { try emitExpression(v, scope, &code) }
        code.append(.makeRecord(fields.map { $0.0 }))
    }

    private mutating func emitBinary(_ op: BinaryOp, _ a: ExprAST, _ b: ExprAST, _ scope: Scope, _ code: inout [Instr]) throws {
        if op == .eq || op == .ne { try checkComparison(a, b, scope) }
        try emitExpression(a, scope, &code)
        if op.shortCircuits {
            let test = code.count
            code.append(.shortCircuit(op, 0))
            try emitExpression(b, scope, &code)
            Self.closeShortCircuit(op, at: test, &code)
        } else {
            try emitExpression(b, scope, &code)
            code.append(.binary(op))
        }
    }

    private mutating func checkComparison(_ a: ExprAST, _ b: ExprAST, _ scope: Scope) throws {
        if checksTypes { try checkEnumComparison(a, b, scope: scope) }
    }

    private mutating func emitTernary(_ c: ExprAST, _ a: ExprAST, _ b: ExprAST, _ scope: Scope, _ code: inout [Instr]) throws {
        try emitExpression(c, scope, &code)
        let jf = code.count
        code.append(.jumpIfFalse(0))
        try emitExpression(a, scope, &code)
        let j = code.count
        code.append(.jump(0))
        code[jf] = .jumpIfFalse(Int32(code.count))
        try emitExpression(b, scope, &code)
        code[j] = .jump(Int32(code.count))
    }

    private enum FieldRoute {
        case emitted
        case literalField(ExprAST, Scope)
        case base
    }

    private mutating func emitField(_ base: ExprAST, _ name: String, _ loc: Location?, _ scope: Scope, _ code: inout [Instr]) throws {
        switch try fieldRoute(base, name, loc, scope, &code) {
        case .emitted:
            return
        case let .literalField(value, origin):
            try emit(value, origin, &code)
        case .base:
            try emitExpression(base, scope, &code)
            code.append(.field(name))
        }
    }

    private mutating func fieldRoute(_ base: ExprAST, _ name: String, _ loc: Location?, _ scope: Scope, _ code: inout [Instr]) throws -> FieldRoute {
        if case let .ident(prefix, site) = base, try emitPrefixedField(prefix, site, name, scope, &code) { return .emitted }
        if name == "allCases", let enumName = enumReference(base, scope), let decl = file.types[enumName] {
            code.append(.push(.list(decl.bareCases.map(Value.string))))
            return .emitted
        }
        if checksTypes, let value = try checkMember(base, name, scope: scope, loc: loc) {
            code.append(.push(.string(value)))
            return .emitted
        }
        if let (fields, origin) = recordLiteral(base, scope), let field = fields.last(where: { $0.0 == name }) {
            return .literalField(field.1, origin)
        }
        return .base
    }

    private mutating func emitPrefixedField(_ prefix: String, _ site: Location, _ name: String, _ scope: Scope, _ code: inout [Instr]) throws -> Bool {
        let reference = scope.lookupReference(prefix)
        let slot = reference == nil && scope.module == 0 ? slots[prefix] : nil
        if reference == nil, slot == nil, modules != nil,
           try emitModuleConstant(prefix + "." + name, scope: scope, code: &code) { return true }
        guard site.offset < LoomCompiler.preludeBase, !checksTypes else { return false }
        if let slot {
            code.append(.slot(slot))
            code.append(.field(name))
            return true
        }
        if case let .local(index) = reference {
            code.append(.local(index))
            code.append(.field(name))
            return true
        }
        return false
    }

    private mutating func emitIndex(_ base: ExprAST, _ i: ExprAST, _ scope: Scope, _ code: inout [Instr]) throws {
        if let (item, origin) = try literalListItem(base, i, scope) {
            try emit(item, origin, &code)
            return
        }
        try emitExpression(base, scope, &code)
        try emitExpression(i, scope, &code)
        code.append(.index)
    }

    private mutating func literalListItem(_ base: ExprAST, _ i: ExprAST, _ scope: Scope) throws -> (ExprAST, Scope)? {
        if checksTypes, case let .literal(.string(field)) = i {
            _ = try checkMember(base, field, scope: scope, loc: nil)
        }
        guard case let .literal(.int(k)) = i, let (items, origin) = listLiteral(base, scope), k >= 0, k < items.count else { return nil }
        return (items[k], origin)
    }

    static func closeShortCircuit(_ op: BinaryOp, at test: Int, _ code: inout [Instr]) {
        if isOperand(code[(test + 1)...]) {
            code.remove(at: test)
            code.append(.binary(op))
        } else {
            code[test] = .shortCircuit(op, Int32(code.count))
        }
    }

    static func isOperand(_ code: ArraySlice<Instr>) -> Bool {
        guard let first = code.first else { return false }
        switch code.count {
        case 1:
            switch first {
            case .push, .slot, .local: return true
            case let .makeList(count): return count == 0
            case let .makeRecord(literal): return literal.keys.isEmpty
            default: return false
            }
        case 2:
            guard case .field = code[code.startIndex + 1] else { return false }
            switch first {
            case .slot, .local: return true
            default: return false
            }
        default:
            return false
        }
    }

    private enum CallRoute {
        case cubicBezier
        case enumConstructor(String, String)
        case match
        case closure(ExprAST, Scope)
        case higherOrder
        case user(String, Int32, Int)
        case host
        case action(isAsync: Bool)
        case each(EachOp)
        case builtin
    }

    mutating func emitCall(_ name: String, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        switch callRoute(name, args, scope) {
        case .cubicBezier: try emitCubicBezier(args, scope, &code, loc: l)
        case let .enumConstructor(enumeration, member): try emitEnumConstructor(enumeration, member, args, scope, &code, loc: l)
        case .match: try emitMatch(args, scope, &code, loc: l)
        case let .closure(expression, origin): try emitClosureCall(name, expression, origin, args, scope, &code, loc: l)
        case .higherOrder: try emitHigherOrder(name, args, scope, &code, loc: l)
        case let .user(resolvedName, index, arity): try emitUserFunctionCall(name, resolvedName, index, arity, args, scope, &code, loc: l)
        case .host: try emitHostCall(name, args, scope, &code, loc: l)
        case let .action(isAsync): throw Self.compileError(isAsync ? "\(name) is async; call it with `await` inside an action" : "\(name) is an action function; call it inside an action", l)
        case let .each(op): try emitEachCall(op, name, args, scope, &code, loc: l)
        case .builtin: try emitBuiltinCall(name, args, scope, &code, loc: l)
        }
    }

    private mutating func callRoute(_ name: String, _ args: [ExprAST], _ scope: Scope) -> CallRoute {
        if name == "cubicBezier" { return .cubicBezier }
        if let (enumeration, member) = enumConstructor(name, scope) { return .enumConstructor(enumeration, member) }
        if name == "match" && userFunctions[name] == nil { return .match }
        if let target = closure(named: name, in: scope) { return .closure(target.expression, target.scope) }
        let resolvedName = modules?.symbol(name, module: scope.module) ?? name
        if file.functionTypes[resolvedName]?.isHigherOrder == true { return .higherOrder }
        if let f = userFunctions[resolvedName] { return .user(resolvedName, f.index, f.arity) }
        if name.utf8.contains(UInt8(ascii: ".")) { return .host }
        if let af = resolvedActionFunctions[name] { return .action(isAsync: af.isAsync) }
        if let op = EachOp.named(name), args.contains(where: { closure($0, in: scope) != nil }) || (args.count == 2 && (Builtin.named(name) == nil || Codegen.readsField(op, args[1]))) { return .each(op) }
        return .builtin
    }

    private static func readsField(_ op: EachOp, _ argument: ExprAST) -> Bool {
        guard op == .count || op == .find, case .literal(.string) = argument else { return false }
        return true
    }

    private mutating func emitCubicBezier(_ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        guard args.count == 4 else { throw Self.compileError("cubicBezier takes 4 numbers: cubicBezier(x1, y1, x2, y2)", l) }
        for a in args { try emitExpression(a, scope, &code) }
        code.append(.makeList(4))
    }

    private mutating func emitEnumConstructor(_ enumeration: String, _ member: String, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        if member == "from", let decl = file.types[enumeration] {
            guard args.count == 1 else { throw Self.compileError("\(Self.displayName(enumeration)).from takes one string argument", l) }
            let allowed = Value.list(decl.bareCases.map(Value.string))
            let ref = internExpr([.push(allowed), .local(0), .call(.contains, 2), .jumpIfFalse(6), .local(0), .jump(7), .push(.null)])
            try emitExpression(args[0], scope, &code)
            code.append(.apply(ref, 1))
            return
        }
        guard let payload = file.types[enumeration]?.payloads[member], args.count == 1 else { throw Self.compileError("expected an enum case with one payload", l) }
        try requirePayloadType(args[0], payload, scope, loc: l)
        code.append(.push(.string(enumeration)))
        code.append(.push(.string(member)))
        try emitExpression(args[0], scope, &code)
        code.append(.makeRecord(["$enum", "$case", "$payload"]))
    }

    private mutating func requirePayloadType(_ value: ExprAST, _ payload: LoomType, _ scope: Scope, loc l: Location) throws {
        try requireType(value, payload, scope: scope, loc: l)
    }

    private mutating func emitClosureCall(_ name: String, _ expression: ExprAST, _ origin: Scope, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        guard case let .lambda(parameters, body, _) = expression, parameters.count == args.count else { throw Self.compileError("wrong number of closure arguments for \(name)", l) }
        try emitScopedCall(args, parameters: parameters, body: body, caller: scope, closureScope: origin, bindings: [:], code: &code, loc: l)
    }

    private mutating func emitUserFunctionCall(_ name: String, _ resolvedName: String, _ index: Int32, _ arity: Int, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        guard args.count == arity else { throw Self.compileError("\(name) takes \(arity) argument\(arity == 1 ? "" : "s")", l) }
        try checkUserFunctionArguments(resolvedName, args, scope, loc: l)
        if try emitInlined(resolvedName, args, scope, &code) { return }
        for a in args { try emitExpression(a, scope, &code) }
        code.append(.apply(index, UInt8(arity)))
    }

    private mutating func checkUserFunctionArguments(_ resolvedName: String, _ args: [ExprAST], _ scope: Scope, loc l: Location) throws {
        guard let types = file.functionTypes[resolvedName], let function = pureDeclaration(resolvedName) else { return }
        let bindings = types.generics.isEmpty ? [:] : try genericBindings(types, parameters: function.params, arguments: args, scope: scope, loc: l)
        for (parameter, value) in zip(function.params, args) {
            if let type = types.parameters[parameter] { try requireType(value, substitute(type, generics: types.generics, bindings: bindings), scope: scope, loc: l) }
        }
    }

    private mutating func emitHostCall(_ name: String, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        let owner = String(name.prefix { $0 != "." })
        let ownerIsValue = scope.lookupReference(owner) != nil || (scope.module == 0 && slots[owner] != nil)
        if ownerIsValue, !(modules?.imports[scope.module] ?? file.imports).contains(owner) {
            let function = String(name.dropFirst(owner.count + 1))
            let isDeclared = userFunctions[modules?.symbol(function, module: scope.module) ?? function] != nil
            throw Self.compileError("unknown function \(function) on \(owner)" + (isDeclared ? "; write \(function)(\(owner))" : ": a value takes only functions of the standard library, as in \(owner).upper()"), l)
        }
        let index = try hostFunction(name, args.count, kind: .pure, l, module: scope.module)
        for a in args { try emitExpression(a, scope, &code) }
        code.append(.host(index, UInt8(clamping: args.count)))
    }

    private mutating func emitEachCall(_ op: EachOp, _ name: String, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        if try emitUnrolledQuantifier(op, args, scope, &code) { return }
        guard args.count == (op == .reduce ? 3 : 2) else { throw Self.compileError(op == .reduce ? "reduce(list, initial, (acc, x) => …)" : "\(name)(list, x => …)", l) }
        for a in args.dropLast() { try emitExpression(a, scope, &code) }
        let element = elementType(of: args[0], scope)
        code.append(try lambda(op, args[args.count - 1], element: element, scope, l))
    }

    private mutating func elementType(of list: ExprAST, _ scope: Scope) -> LoomType? {
        checksTypes ? typeOf(list, scope).iterated : nil
    }

    private mutating func emitBuiltinCall(_ name: String, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        guard let fn = Builtin.named(name) else { throw Self.compileError("unknown function \(name)" + Codegen.conversionHint(name), l) }
        if fn == .jsonDecode {
            try emitJSONDecode(args, scope, &code, loc: l)
            return
        }
        if let message = Codegen.builtinArityProblem(fn, name: name, count: args.count) { throw Self.compileError(message, l) }
        for a in args { try emitExpression(a, scope, &code) }
        code.append(.call(fn, UInt8(clamping: args.count)))
    }

    static func builtinArityProblem(_ fn: Builtin, name: String, count: Int) -> String? {
        switch fn {
        case .jsonParse, .jsonEncode, .dateParse, .parseInt, .parseDouble:
            return count == 1 ? nil : "\(name) takes one argument"
        case .dateFormat, .dateDayRange:
            return (1...2).contains(count) ? nil : "\(name) takes a date and an optional time zone"
        case .regexExtract:
            return (2...3).contains(count) ? nil : "regexExtract takes string, pattern and optional group"
        case .regexFindAll:
            return (2...4).contains(count) ? nil : "regexFindAll takes string, pattern, optional limit and optional group"
        case .mergeRecord:
            return (1...16).contains(count) ? nil : "mergeRecord takes 1…16 records"
        case .indexOf:
            return (2...3).contains(count) ? nil : "indexOf takes a text or a list, the part to find and an optional start index"
        case .removeAt:
            return count == 2 ? nil : "removeAt takes a list and an index"
        case .oklch:
            return count == 1 ? nil : "oklch takes an sRGB colour [r, g, b]"
        case .luma:
            return count == 1 ? nil : "luma takes one colour: \"#rrggbb\" or [r, g, b]"
        case .oklchToRGB:
            return (1...3).contains(count) ? nil : "oklchToRGB takes an OKLCH colour [l, c, h], optional steps and an optional chroma factor"
        case .log:
            return (1...2).contains(count) ? nil : "log takes a positive number and an optional base"
        case .darker, .lighter:
            return (1...2).contains(count) ? nil : "\(name) takes a colour and an optional amount 0…1"
        case .mix:
            return (2...3).contains(count) ? nil : "mix takes two colours and an optional amount 0…1 of the second"
        case .mixColors:
            return count == 3 || count == 4 ? nil : "mixColors takes two colours, a fraction from 0 to 1 and an optional space \"hsb\""
        case .textRuns:
            return (2...3).contains(count) ? nil : "textRuns takes a string, a list of marks with UTF-16 offset and length, and an optional base span record"
        case .bitAnd, .bitOr, .bitXor, .shiftLeft, .shiftRight, .wrapMul, .hash32:
            return count == 2 ? nil : "\(fn) takes two integers"
        case .splitWhitespace, .codepoints, .fromCodepoints, .emojiStripSkinTone, .emojiNormalize:
            return count == 1 ? nil : "\(fn) takes one argument"
        case .emojiWithSkinTone:
            return count == 2 ? nil : "emojiWithSkinTone takes an emoji and a skin tone modifier"
        case .dateParts:
            return (1...2).contains(count) ? nil : "dateParts takes Unix seconds and an optional time zone"
        case .shortTime:
            return (2...3).contains(count) ? nil : "shortTime takes an hour, a minute and an optional locale"
        case .uses12HourClock:
            return (0...1).contains(count) ? nil : "uses12HourClock takes an optional locale"
        case .datePattern:
            return (1...2).contains(count) ? nil : "datePattern takes a date template and an optional locale"
        case .formatDatePattern:
            return (2...5).contains(count) ? nil : "formatDatePattern takes Unix seconds, a date pattern, an optional locale, an optional time zone and an optional calendar (\"locale\" or \"current\")"
        case .formatPercent:
            return (1...3).contains(count) ? nil : "formatPercent takes a fraction, an optional maximum of fraction digits and an optional locale"
        case .formatCompactNumber:
            return (1...2).contains(count) ? nil : "formatCompactNumber takes an integer and an optional locale"
        case .currencyName:
            return (1...2).contains(count) ? nil : "currencyName takes a currency code and an optional locale"
        case .formatUnits:
            return (2...6).contains(count) ? nil : "formatUnits takes an integer, its decimals, optional maximum and minimum fraction digits and optional decimal and grouping separators"
        case .formatDate:
            return (1...4).contains(count) ? nil : "formatDate takes Unix seconds, a style or date template, an optional locale and an optional time zone"
        case .percentEncode:
            return (1...2).contains(count) ? nil : "percentEncode takes a text and an optional set: \"path\", \"segment\", \"query\", \"fragment\", \"host\" or \"unreserved\""
        case .placeDisc:
            return count == 1 ? nil : "placeDisc takes one record: size, step, margin, rects, discs, mode and the fields of the mode"
        case .capitalize:
            return count == 1 ? nil : "capitalize takes one string"
        case .symbolAvailable:
            return count == 1 ? nil : "symbolAvailable takes one SF Symbol name"
        case .imageSize:
            return count == 1 ? nil : "imageSize takes one image name"
        case .count, .str, .upper, .lower, .trim, .isEmpty, .utf16, .keys, .first, .last, .reverse, .unique,
             .abs, .round, .floor, .ceil, .hex, .compact, .sin, .cos, .tan, .sqrt,
             .sha256, .uuid, .base64, .base64Decode, .formatFileSize:
            return count == 1 ? nil : "\(name) takes one argument"
        case .contains, .startsWith, .endsWith, .split, .regexMatches, .zip, .chunk, .atan2, .pow:
            return count == 2 ? nil : "\(name) takes two arguments"
        case .formatCurrency:
            return (1...2).contains(count) ? nil : "formatCurrency takes an amount and a currency code"
        case .relativeDate:
            return (1...2).contains(count) ? nil : "relativeDate takes Unix seconds and reference Unix seconds"
        case .clamp, .replace, .filterEq:
            return count == 3 ? nil : "\(name) takes three arguments"
        case .join, .sum, .sort, .range, .random, .fixed, .formatNumber, .formatDuration:
            return (1...2).contains(count) ? nil : "\(name) takes one or two arguments"
        case .slice, .substring, .padStart, .padEnd:
            return (2...3).contains(count) ? nil : "\(name) takes two or three arguments"
        case .hsl:
            return (3...4).contains(count) ? nil : "\(name) takes a hue, a saturation, a lightness and an optional alpha"
        default:
            return nil
        }
    }

    mutating func emitMatch(_ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc: Location) throws {
        guard args.count == 4, case let .field(base, member, _) = args[1], let name = enumReference(base, scope),
              let payload = file.types[name]?.payloads[member], case let .lambda(parameters, body, _) = args[2],
              parameters.count == 1 else { throw error("use match(value, Enum.case, payload => expression, fallback)", loc) }
        let subjectType = typeOf(args[0], scope).unwrapped
        let pattern = LoomType.named(name)
        guard subjectType == .unknown || canonical(subjectType) == canonical(pattern) else { throw error("pattern expects \(pattern), got \(subjectType.description(beside: pattern))", loc) }
        guard scope.localCount + Int32(EachOp.map.frame) <= Self.maxLocals else { throw error("too many locals in match", loc) }
        let subject = ExprAST.ident("$subject", loc)
        let frame = Scope(parent: scope)
        frame.bindLocal("$subject")
        frame.localCount = scope.localCount + Int32(EachOp.map.frame)
        let matched = Scope(parent: frame)
        matched.params[parameters[0]] = (.field(subject, "$payload"), frame)
        matched.localTypes[parameters[0]] = payload
        try emitExpression(args[0], scope, &code)
        code.append(.makeList(1))
        var branch: [Instr] = [.local(scope.localCount), .field("$enum"), .push(.string(name)), .binary(.eq),
                               .local(scope.localCount), .field("$case"), .push(.string(member)), .binary(.eq), .binary(.and)]
        let test = branch.count
        branch.append(.jumpIfFalse(0))
        try emitExpression(body, matched, &branch)
        let jump = branch.count
        branch.append(.jump(0))
        branch[test] = .jumpIfFalse(Int32(branch.count))
        try emitExpression(args[3], frame, &branch)
        branch[jump] = .jump(Int32(branch.count))
        exprs.append(Expr(code: branch))
        noteLambda(Int32(exprs.count - 1), "match", loc, module: scope.module)
        code.append(.each(.map, Int32(exprs.count - 1), UInt8(scope.localCount)))
        code.append(.push(.int(0)))
        code.append(.index)
    }

    private mutating func emitJSONDecode(_ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc l: Location) throws {
        guard args.count == 2, let type = jsonDecodeTypeName(args[1], scope: scope) else { throw error("use jsonDecode(text, Type)", l) }
        let schema = try jsonSchema(named: type, loc: l)
        try emitExpression(args[0], scope, &code)
        code.append(.push(schema))
        code.append(.call(.jsonDecode, 2))
    }

    private mutating func jsonSchema(named name: String, loc: Location) throws -> Value {
        if let schema = jsonSchemas[name] { return schema }
        var budget = 1024
        let schema = try jsonSchema(.named(name), depth: 0, budget: &budget, loc: loc)
        jsonSchemas[name] = schema
        return schema
    }

    private func jsonSchema(_ type: LoomType, depth: Int, budget: inout Int, loc: Location) throws -> Value {
        guard depth < 14, budget > 0 else { throw error("JSON type is recursive or too large", loc) }
        budget -= 1
        switch type {
        case let .named(name):
            switch file.types[name]?.shape {
            case let .record(fields):
                var schema: [String: Value] = [:]
                for (key, fieldType) in fields.sorted(by: { $0.key < $1.key }) { schema[key] = try jsonSchema(fieldType, depth: depth + 1, budget: &budget, loc: loc) }
                return .list([.string("record"), .record(schema)])
            case let .enumeration(cases):
                let payloadTypes = file.types[name]?.payloads ?? [:]
                var payloads: [String: Value] = [:]
                for (key, payloadType) in payloadTypes.sorted(by: { $0.key < $1.key }) { payloads[key] = try jsonSchema(payloadType, depth: depth + 1, budget: &budget, loc: loc) }
                return .list([.string("enum"), .record(["name": .string(modules?.typeSymbol(name, module: 0) ?? name), "bare": .list(cases.subtracting(payloadTypes.keys).sorted().map(Value.string)), "payloads": .record(payloads)])])
            case nil:
                try validateType(type, loc)
                guard name != "fn" else { throw error("closures cannot be decoded", loc) }
                return .string(name)
            }
        case let .optional(member): return .list([.string("optional"), try jsonSchema(member, depth: depth + 1, budget: &budget, loc: loc)])
        case let .list(member): return .list([.string("list"), try jsonSchema(member, depth: depth + 1, budget: &budget, loc: loc)])
        case let .dictionary(key, member):
            guard key == .named("string") else { throw error("JSON object keys must be strings", loc) }
            return .list([.string("dictionary"), try jsonSchema(member, depth: depth + 1, budget: &budget, loc: loc)])
        case .unknown, .null: throw error("expected a JSON type", loc)
        }
    }

    mutating func action(_ stmts: [StmtAST], _ scope: Scope, exclusive: Bool = false) throws -> Int32 {
        if exclusive || needsCPS(stmts) {
            return try compileAsyncAction(stmts, scope, exclusive: exclusive)
        }
        let ops = try actionOps(stmts, scope)
        let a = Action(ops: ops, exclusive: exclusive)
        let index = Int32(actions.count)
        if actions.count < 24 {
            if let i = actions.firstIndex(of: a) { return Int32(i) }
        } else {
            for i in indexedActionCount..<actions.count {
                let existing = actions[i]
                if actionIndices[existing] == nil { actionIndices[existing] = Int32(i) }
            }
            indexedActionCount = actions.count
            if let i = actionIndices[a] { return i }
            actionIndices[a] = index
            indexedActionCount += 1
        }
        actions.append(a)
        return index
    }

    func slot(_ name: String, _ l: Location, scope: Scope) throws -> Int32 {
        if scope.declaresLet(name) { throw error("\(name) is a let; declare it with var to change it", l) }
        let parameter = scope.lookupParam(name)
        if let (ast, origin) = parameter, Codegen.isBinding(ast, origin), case let .binding(bound) = try bindingSlot(ast, l, origin) {
            return bound
        }
        guard parameter == nil, scope.module == 0, let s = slots[name] else {
            if parameter != nil { throw error("\(name) was not given a $binding, so an action cannot change it; pass $slot", l) }
            throw error("unknown state \(name)", l)
        }
        return s
    }

    func changedSlot(_ name: String, _ l: Location, scope: Scope) throws -> Int32 {
        guard scope.lookupMutable(name) == nil else { throw error("\(name) is a local var here; assign it a new value with =", l) }
        return try slot(name, l, scope: scope)
    }

    func checkStateMutation(_ statement: StmtAST, scope: Scope) throws {
        guard !file.stateTypes.isEmpty else { return }
        func targetType(_ name: String, _ loc: Location) throws -> LoomType? {
            if scope.lookupParam(name) == nil { return scope.declaresLet(name) ? nil : file.stateTypes[name] }
            let index = try slot(name, loc, scope: scope)
            return file.stateTypes[file.state[Int(index)].0]
        }
        func indexedType(_ type: LoomType, _ index: ExprAST, _ loc: Location) throws -> LoomType? {
            if let element = type.element { return element }
            guard case let .record(fields)? = declaration(type) else { return nil }
            guard case let .literal(.string(field)) = index, let expected = fields[field] else {
                throw error("use a declared field to update \(type)", loc)
            }
            return expected
        }
        func fieldType(_ type: LoomType, _ field: String, _ loc: Location) throws -> LoomType? {
            if case let .dictionary(_, element) = type.unwrapped { return element }
            let holder = type.element ?? type
            guard case let .record(fields)? = declaration(holder) else { return nil }
            guard let expected = fields[field] else { throw error("unknown field \(field) on \(holder)", loc) }
            return expected
        }
        switch statement {
        case let .assign(name, value, loc):
            if scope.lookupMutable(name) == nil, let type = try targetType(name, loc) { try requireType(value, type, scope: scope, loc: loc) }
        case let .compound(name, op, value, loc):
            if scope.lookupMutable(name) == nil, let type = try targetType(name, loc) { try requireType(.binary(op, .ident(name, loc), value), type, scope: scope, loc: loc) }
        case let .toggle(name, loc):
            if let type = try targetType(name, loc) { try requireType(.literal(.bool(false)), type, scope: scope, loc: loc) }
        case let .append(name, value, loc):
            if let element = try targetType(name, loc)?.element { try requireType(value, element, scope: scope, loc: loc) }
        case let .setIndex(name, index, value, loc):
            if let type = try targetType(name, loc), let expected = try indexedType(type, index, loc) {
                try requireType(value, expected, scope: scope, loc: loc)
            }
        case let .setField(name, index, field, value, loc):
            if let type = try targetType(name, loc),
               let holder = try index.map({ try indexedType(type, $0, loc) }) ?? type,
               let expected = try fieldType(holder, field, loc) {
                try requireType(value, expected, scope: scope, loc: loc)
            }
        default:
            break
        }
    }

    mutating func actionOps(_ stmts: [StmtAST], _ scope: Scope) throws -> [ActionOp] {
        var ops: [ActionOp] = []
        var scope = scope
        for s in stmts {
            try checkStateMutation(s, scope: scope)
            switch s {
            case let .local(name, e, mutable, l, declaredType):
                let declaredType = linkedType(declaredType, scope)
                if let declaredType {
                    try validateType(declaredType, l)
                    try requireType(e, declaredType, scope: scope, loc: l)
                }
                if let target = closure(e, in: scope) {
                    guard !mutable else { throw error("a closure needs an immutable let binding", l) }
                    let inner = Scope(parent: scope)
                    inner.params[name] = (target.expression, target.scope)
                    inner.lets.insert(name)
                    scope = inner
                    continue
                }
                guard scope.localCount < Self.maxLocals else { throw error("more than \(Self.maxLocals) locals in scope", l) }
                ops.append(.bind(expr: try exprRef(e, scope)))
                let inner = Scope(parent: scope)
                inner.bindLocal(name, mutable: mutable, isLet: !mutable && l.line > 0)
                if let declaredType { inner.localTypes[name] = declaredType }
                else if checksTypes { inner.localTypes[name] = inferredLocalType(e, mutable: mutable, scope) }
                scope = inner
            case let .assign(name, e, l):
                if let local = scope.lookupMutable(name) {
                    ops.append(.setLocal(index: local, expr: try exprRef(e, scope)))
                } else if scope.lookupLocal(name) != nil && slots[name] == nil {
                    throw error("\(name) is a let; declare it with var to change it", l)
                } else {
                    ops.append(.set(slot: try slot(name, l, scope: scope), expr: try exprRef(e, scope)))
                }
            case let .compound(name, op, e, l):
                if let local = scope.lookupMutable(name) {
                    ops.append(.setLocal(index: local, expr: try exprRef(.binary(op, .ident(name, l), e), scope)))
                } else if scope.lookupLocal(name) != nil && slots[name] == nil {
                    throw error("\(name) is a let; declare it with var to change it", l)
                } else {
                    ops.append(.set(slot: try slot(name, l, scope: scope), expr: try exprRef(.binary(op, .ident(name, l), e), scope)))
                }
            case let .toggle(name, l):
                ops.append(.toggle(slot: try changedSlot(name, l, scope: scope)))
            case let .append(name, e, l):
                ops.append(.append(slot: try changedSlot(name, l, scope: scope), expr: try exprRef(e, scope)))
            case let .remove(name, e, l): ops.append(.remove(slot: try changedSlot(name, l, scope: scope), index: try exprRef(e, scope)))
            case let .setIndex(name, i, e, l):
                ops.append(.setIndex(slot: try changedSlot(name, l, scope: scope), index: try exprRef(i, scope), expr: try exprRef(e, scope)))
            case let .setField(name, i, f, e, l):
                ops.append(.setField(slot: try changedSlot(name, l, scope: scope), index: try fieldIndexRef(i, scope), field: f, expr: try exprRef(e, scope)))
            case let .emit(name, args): ops.append(.emit(name: name, args: try args.map { try exprRef($0, scope) }))
            case let .timer(kind, key, delay, binding, body, loc):
                ops.append(try timerOperation(kind, key: key, delay: delay, binding: binding, body: body, scope: &scope, loc: loc))
            case let .cancelTimer(name, loc):
                ops.append(.cancelTimer(expr: try exprRef(.ident(name, loc), scope)))
            case let .animate(d, inner): ops.append(.animate(duration: Int32(max(0, min(60_000, d * 1000))), ops: try actionOps(inner, scope)))
            case let .ifElse(c, t, o):
                if let folded = try foldedBranch(c, t, o, scope) {
                    let branch = try actionOps(folded, scope)
                    let declaresLocals = branch.contains {
                        switch $0 {
                        case .bind, .timer(_, _, _, .bind, _): true
                        default: false
                        }
                    }
                    if declaresLocals {
                        ops.append(.ifElse(cond: try exprRef(.literal(.bool(true)), scope), then: branch, otherwise: []))
                    } else {
                        ops += branch
                    }
                } else {
                    ops.append(.ifElse(cond: try exprRef(c, scope), then: try actionOps(t, scope), otherwise: try actionOps(o, scope)))
                }
            case let .host(name, args, l):
                let index = try hostFunction(name, args.count, kind: .action, l, module: scope.module)
                ops.append(.host(function: index, args: try args.map { try exprRef($0, scope) }))
            case .awaitStmt, .forEach, .tryCatch, .callAction, .returnStmt:
                break
            }
        }
        return ops
    }
}
