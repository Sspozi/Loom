import LoomCore

extension Lexer {
    mutating func documentTokens() throws -> [Token] {
        do {
            let document = try tokens()
            if let unclosedComment { try checkDocument(document, before: unclosedComment) }
            return document
        } catch let error as CompileError where unclosedComment == nil {
            let end = Location(line: line, column: col, offset: u16)
            var parser = Parser(produced + [Token(kind: .eof, loc: end)])
            guard !spanningStrings.isEmpty, let failure = parser.fileFailure(), !parser.foundUnclosedBrace, (failure.line, failure.column) < (end.line, end.column) else { throw error }
            guard let unclosed = spanningStrings.last(where: { ($0.line, $0.column) <= (failure.line, failure.column) }) else { throw failure }
            throw CompileError(message: "unterminated string", line: unclosed.line, column: unclosed.column)
        }
    }

    private mutating func checkDocument(_ document: [Token], before comment: Location) throws {
        var parser = Parser(document)
        let isHidden: Bool
        do {
            let file = try parser.file()
            isHidden = file.roots.isEmpty && !file.isModule
        } catch let failure as CompileError {
            isHidden = parser.foundUnclosedBrace || (failure.line, failure.column) >= (comment.line, comment.column)
        }
        guard !isHidden else { throw CompileError(message: "unterminated comment", line: comment.line, column: comment.column) }
        var warning = CompileError(message: "this /* has no */, so the rest of the document is a comment", line: comment.line, column: comment.column)
        warning.strict = true
        warnings.append(warning)
    }
}

struct Parser {
    var tokens: [Token]
    var p = 0
    let recordsViewSpans: Bool
    var spans: [Int: Int] = [:]
    var nameOffsets: [Int] = []
    var valueOffsets: [Int] = []
    var imports: Set<String> = []
    var moduleAliases: Set<String> = []
    var enumNames: Set<String> = []
    var environmentSlots: [(String, Location)] = []
    var warnings: [CompileError] = []
    static let environmentDirectionSlot = "env.rtl"
    static let environmentFields: Set<String> = ["rtl", "reduceMotion", "reduceTransparency"]
    var depth = 0
    static let maxDepth = 128
    static let maxReturnChain = 1024
    var returnChain = 0
    var returnChainTooLong = false
    var foundUnclosedBrace = false
    static let gameAssetKeywords: Set<String> = ["pixels", "tilemap", "spritesheet"]
    static let maxConditionalChain = 1024
    var conditionalChain = 0
    var awaits = 0

    mutating func enter() throws {
        depth += 1
        guard depth <= Parser.maxDepth else { throw error("nesting deeper than \(Parser.maxDepth) levels") }
    }

    init(_ tokens: [Token], recordsViewSpans: Bool = false) {
        self.tokens = tokens
        self.recordsViewSpans = recordsViewSpans
    }

    var tok: Token { tokens[p] }
    var loc: Location { tok.loc }

    func error(_ m: String) -> CompileError { CompileError(message: m, line: loc.line, column: loc.column) }

    func isSymbol(_ s: String, at offset: Int = 0) -> Bool {
        guard p + offset < tokens.count else { return false }
        if case let .symbol(x) = tokens[p + offset].kind { return x == s }
        return false
    }

    func isIdent(_ s: String) -> Bool {
        if case let .ident(x) = tok.kind { return x == s }
        return false
    }

    mutating func next() { if p < tokens.count - 1 { p += 1 } }

    mutating func nextName() {
        if recordsViewSpans { nameOffsets.append(loc.offset) }
        next()
    }

    mutating func expect(_ s: String) throws {
        guard isSymbol(s) else { throw error("expected '\(s)'") }
        next()
    }

    mutating func ident() throws -> String {
        guard case let .ident(s) = tok.kind else { throw error("expected identifier") }
        nextName()
        return s
    }

    mutating func fileFailure() -> CompileError? {
        do {
            _ = try file()
            return nil
        } catch {
            return error as? CompileError
        }
    }

    mutating func file(allowingComponentOverrides: Bool = false) throws -> FileAST {
        var f = FileAST()
        var handlerNames: Set<String> = []
        var functionNames: Set<String> = []
        while tok.kind != .eof {
            if isIdent("export"), case let .ident(kw) = tokens[min(p + 1, tokens.count - 1)].kind,
               ["type", "enum", "func", "async", "component", "let"].contains(kw) {
                next()
                continue
            }
            if isIdent("exclusive"), case let .ident(kw) = tokens[min(p + 1, tokens.count - 1)].kind, kw == "on", case .ident = tokens[min(p + 2, tokens.count - 1)].kind, isSymbol("(", at: 3) || isSymbol("{", at: 3) {
                next()
                try parseHandler(&f, names: &handlerNames, exclusive: true)
            } else if isIdent("on"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("(", at: 2) || isSymbol("{", at: 2) {
                try parseHandler(&f, names: &handlerNames, exclusive: false)
            } else if isIdent("meta"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("=", at: 2) {
                next()
                let l = loc
                let key = try ident()
                try expect("=")
                guard !f.meta.contains(where: { $0.key == key }) else { throw error("duplicate meta \(key)") }
                guard !Codegen.headerMeta.contains(key) else { throw error("meta \(key) is written by the compiler from `requires` and `import`") }
                f.meta.append((key, try expr(), l))
            } else if isIdent("requires"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind {
                repeat {
                    next()
                    let l = loc
                    let name = try ident()
                    guard !f.requirements.contains(where: { $0.name == name }) else {
                        throw CompileError(message: "\(name) is required twice", line: l.line, column: l.column)
                    }
                    f.requirements.append((name, l))
                } while isSymbol(",")
            } else if (isIdent("type") || isIdent("enum")), case .ident = tokens[min(p + 1, tokens.count - 1)].kind {
                let isEnum = isIdent("enum")
                next()
                let l = loc
                let name = try ident()
                guard f.types[name] == nil, !LoomType.builtins.contains(name) else { throw error("duplicate type \(name)") }
                f.types[name] = try typeDeclaration(isEnum: isEnum, loc: l)
                if isEnum { enumNames.insert(name) }
            } else if isIdent("async"), case let .ident(kw) = tokens[min(p + 1, tokens.count - 1)].kind, kw == "func", case .ident = tokens[min(p + 2, tokens.count - 1)].kind, isSymbol("(", at: 3) {
                next()
                try parseFunc(&f, names: &functionNames, forceAsync: true)
            } else if isIdent("func"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("(", at: 2) || isSymbol("<", at: 2) {
                try parseFunc(&f, names: &functionNames, forceAsync: false)
            } else if isIdent("voxels"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("(", at: 2) {
                next()
                let l = loc
                let name = try ident()
                let args = try argList()
                guard !f.voxels.contains(where: { $0.name == name }) else { throw CompileError(message: "voxels \(name) is declared twice", line: l.line, column: l.column) }
                f.voxels.append((name, args, l))
            } else if case let .ident(keyword) = tok.kind, Parser.gameAssetKeywords.contains(keyword), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("(", at: 2) {
                next()
                let l = loc
                let name = try ident()
                let args = try argList()
                guard !f.gameAssets.contains(where: { $0.keyword == keyword && $0.name == name }) else { throw CompileError(message: "\(keyword) \(name) is declared twice", line: l.line, column: l.column) }
                f.gameAssets.append((keyword, name, args, l))
            } else if isIdent("import") {
                next()
                let l = loc
                var alias: String?
                if case .ident = tok.kind {
                    let name = try ident()
                    guard name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { throw error("bad import name \(name)") }
                    if !isIdent("from") {
                        guard !moduleAliases.contains(name) else { throw CompileError(message: "duplicate import name \(name)", line: l.line, column: l.column) }
                        f.imports.insert(name)
                        imports.insert(name)
                        continue
                    }
                    next()
                    guard !imports.contains(name), moduleAliases.insert(name).inserted else { throw CompileError(message: "duplicate import name \(name)", line: l.line, column: l.column) }
                    alias = name
                }
                guard case let .string(path) = tok.kind else { throw error("expected library name or relative module path") }
                next()
                f.moduleImports.append(ModuleImport(path: path, alias: alias, loc: l))
            } else if isIdent("title") && !isSymbol("(", at: 1) {
                next()
                guard case let .string(s) = tok.kind else { throw error("expected title string") }
                guard tok.interpolations.isEmpty else { throw error("title is plain text and cannot hold \\(…)") }
                f.title = s
                next()
            } else if isIdent("state") || isIdent("let") || isIdent("var") {
                let isConstant = isIdent("let")
                next()
                let l = loc
                let name = try ident()
                if isConstant { f.constantNames.insert(name) }
                if isSymbol(":") {
                    next()
                    f.stateTypes[name] = try typeName()
                }
                try expect("=")
                f.state.append((name, try expr(), l))
                if isIdent("from") {
                    next()
                    let cl = loc
                    guard isQualifiedCall(importedOnly: false) else { throw error("expected library.source(…) after from") }
                    let (call, args) = try qualifiedCall()
                    f.sources.append((name, call, args, cl))
                }
            } else if isIdent("shader"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind {
                var l = loc
                next()
                let declaration = loc
                let name = try ident()
                guard case let .string(source) = tok.kind else { throw error("expected \"\"\" Metal source \"\"\" after shader \(name)") }
                l.line = tok.contentLine
                next()
                guard !f.shaders.contains(where: { $0.name == name }) else { throw CompileError(message: "shader \(name) is declared twice", line: declaration.line, column: declaration.column) }
                f.shaders.append((name, source, l))
            } else if isIdent("component") {
                next()
                let declaration = loc
                let name = try ident()
                guard allowingComponentOverrides || f.components[name] == nil else {
                    throw CompileError(message: "duplicate component \(name)", line: declaration.line, column: declaration.column)
                }
                var params: [(String, ExprAST?)] = []
                var annotations: [String: LoomType] = [:]
                if isSymbol("(") {
                    next()
                    while !isSymbol(")") {
                        let pn = try ident()
                        if isSymbol(":") { next(); annotations[pn] = try typeName() }
                        var def: ExprAST? = nil
                        if isSymbol("=") { next(); def = try expr() }
                        guard !params.contains(where: { $0.0 == pn }) else { throw error("duplicate parameter \(pn)") }
                        params.append((pn, def))
                        if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
                    }
                    try expect(")")
                }
                f.components[name] = ComponentAST(name: name, params: params, body: try viewBlock(), paramTypes: annotations, loc: declaration)
            } else {
                guard !isSymbol("}") else { throw surplusBrace() }
                f.roots.append(try view())
            }
        }
        for (slot, l) in environmentSlots where !f.state.contains(where: { $0.0 == slot }) {
            f.state.append((slot, .literal(.bool(false)), l))
        }
        f.spans = spans
        return f
    }

    mutating func parseHandler(_ f: inout FileAST, names: inout Set<String>, exclusive: Bool) throws {
        next()
        let l = loc
        let name = try ident()
        var params: [String] = []
        if isSymbol("(") {
            next()
            while !isSymbol(")") {
                params.append(try ident())
                if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
            }
            next()
        }
        guard name != Document.openingMetaHandler else { throw error("on \(name) is written by the compiler for `meta` values that read state") }
        guard names.insert(name).inserted else { throw error("duplicate handler \(name)") }
        f.handlers.append((name, params, try actionBlock(), exclusive, l))
    }

    mutating func parseFunc(_ f: inout FileAST, names: inout Set<String>, forceAsync: Bool) throws {
        next()
        let l = loc
        let name = try ident()
        var generics = Set<String>()
        if isSymbol("<") {
            next()
            while true {
                let parameter = try ident()
                guard generics.count < 8, generics.insert(parameter).inserted, !LoomType.builtins.contains(parameter) else { throw error("invalid type parameter \(parameter)") }
                if !isSymbol(",") { break }
                next()
            }
            try expect(">")
        }
        try expect("(")
        var params: [String] = []
        var annotations: [String: LoomType] = [:]
        while !isSymbol(")") {
            let parameter = try ident()
            guard !params.contains(parameter) else { throw error("duplicate parameter \(parameter)") }
            params.append(parameter)
            if isSymbol(":") { next(); annotations[parameter] = try typeName() }
            if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
        }
        next()
        let result: LoomType?
        if isSymbol("->") { next(); result = try typeName() } else { result = nil }
        if !annotations.isEmpty || result != nil || !generics.isEmpty { f.functionTypes[name] = FunctionTypes(parameters: annotations, result: result, generics: generics) }
        guard names.insert(name).inserted else { throw error("duplicate func \(name)") }
        guard params.count <= 16 else { throw error("func \(name) takes at most 16 parameters") }
        if forceAsync {
            f.actionFunctions[name] = ActionFuncAST(name: name, params: params, body: try actionBlock(), isAsync: true, loc: l)
            return
        }
        if isSymbol("{") {
            let savedP = p
            let savedDepth = depth
            let savedWarningCount = warnings.count
            let savedNameCount = nameOffsets.count
            var pureFailure: CompileError? = nil
            var actionFailure: CompileError? = nil
            do {
                let pureBlock = try parsePureFunctionBlock()
                guard !pureBlock.body.containsAwait, !pureBlock.bindings.contains(where: { $0.value.containsAwait }) else {
                    throw CompileError(message: "await is only allowed inside actions", line: l.line, column: l.column)
                }
                if !pureBlock.bindings.isEmpty { f.funcBindings[name] = pureBlock.bindings }
                f.functions.append((name, params, pureBlock.body, l))
                if !pureBlock.bindings.isEmpty, generics.isEmpty, let stmts = actionReading(endingIn: pureBlock.body, from: savedP) {
                    f.actionReadings[name] = ActionFuncAST(name: name, params: params, body: stmts, isAsync: false, loc: l)
                }
                return
            } catch let failure as CompileError {
                if returnChainTooLong { throw failure }
                pureFailure = failure
            }
            p = savedP
            depth = savedDepth
            warnings.removeLast(warnings.count - savedWarningCount)
            nameOffsets.removeLast(nameOffsets.count - savedNameCount)
            var actionBody: [StmtAST]? = nil
            do {
                actionBody = try actionBlock()
            } catch let failure as CompileError {
                if foundUnclosedBrace { throw failure }
                actionFailure = failure
            }
            if let stmts = actionBody {
                let isPureBuiltinCall: Bool
                if stmts.count == 1, case let .callAction(cname, _, _) = stmts[0], Builtin.named(cname) != nil || EachOp.named(cname) != nil {
                    isPureBuiltinCall = true
                } else {
                    isPureBuiltinCall = false
                }
                if !isPureBuiltinCall {
                    guard generics.isEmpty else { throw error("type parameters need a pure function") }
                    f.actionFunctions[name] = ActionFuncAST(name: name, params: params, body: stmts, isAsync: false, loc: l)
                    return
                }
            }
            p = savedP
            depth = savedDepth
            warnings.removeLast(warnings.count - savedWarningCount)
            nameOffsets.removeLast(nameOffsets.count - savedNameCount)
            next()
            do {
                let body = try expr()
                try expect("}")
                f.functions.append((name, params, body, l))
                return
            } catch let failure as CompileError {
                throw Parser.furthest([actionFailure, pureFailure, failure].compactMap { $0 })
            }
        }
        try expect("=")
        f.functions.append((name, params, try expr(), l))
    }

    private mutating func actionReading(endingIn result: ExprAST, from start: Int) -> [StmtAST]? {
        guard case let .call(callee, _, _) = result, Builtin.named(callee) == nil, EachOp.named(callee) == nil else { return nil }
        let end = p, savedDepth = depth, savedWarningCount = warnings.count
        defer {
            p = end
            depth = savedDepth
            warnings.removeLast(warnings.count - savedWarningCount)
        }
        p = start
        return try? actionBlock()
    }

    static func furthest(_ failures: [CompileError]) -> CompileError {
        var best = failures[0]
        for failure in failures.dropFirst() where (failure.line, failure.column) > (best.line, best.column) {
            best = failure
        }
        return best
    }

    mutating func parsePureFunctionBlock() throws -> (bindings: [PureBinding], body: ExprAST) {
        try expect("{")
        var bindings: [PureBinding] = []
        while isIdent("let"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("=", at: 2) || isSymbol(":", at: 2) {
            next()
            let bl = loc
            let bname = try ident()
            var btype: LoomType? = nil
            if isSymbol(":") {
                next()
                btype = try typeName()
            }
            try expect("=")
            let value = try expr()
            bindings.append(PureBinding(name: bname, type: btype, value: value, loc: bl))
        }
        if isIdent("if") {
            let body = try pureReturns()
            try expect("}")
            return (bindings, body)
        }
        if isIdent("return") {
            next()
            let body = try expr()
            try expect("}")
            return (bindings, body)
        }
        if !bindings.isEmpty {
            let body = try expr()
            try expect("}")
            return (bindings, body)
        }
        throw error("not a pure let/return block")
    }

    mutating func pureReturns() throws -> ExprAST {
        returnChain += 1
        defer { returnChain -= 1 }
        if returnChain > Parser.maxReturnChain {
            returnChainTooLong = true
            throw error("more than \(Parser.maxReturnChain) chained returns in one function")
        }
        if isIdent("return") {
            next()
            return try expr()
        }
        guard isIdent("if") else { throw error("not a pure let/return block") }
        next()
        let condition = try expr()
        let then = try pureBranch()
        if isIdent("else") {
            next()
            let otherwise = isIdent("if") ? try pureReturns() : try pureBranch()
            guard isSymbol("}") else { throw error("not a pure let/return block") }
            return .ternary(condition, then, otherwise)
        }
        return .ternary(condition, then, try pureReturns())
    }

    mutating func pureBranch() throws -> ExprAST {
        try expect("{")
        let body = try pureReturns()
        try expect("}")
        return body
    }

    func isQualifiedCall(at offset: Int = 0, importedOnly: Bool = true) -> Bool {
        guard p + offset + 3 < tokens.count, case let .ident(lib) = tokens[p + offset].kind,
              !importedOnly || imports.contains(lib) else { return false }
        var index = offset
        while p + index + 3 < tokens.count, isSymbol(".", at: index + 1),
              case .ident = tokens[p + index + 2].kind {
            index += 2
            if isSymbol("(", at: index + 1) { return index == offset + 2 || imports.contains(lib) || moduleAliases.contains(lib) }
        }
        return false
    }

    mutating func qualifiedCall() throws -> (String, [ExprAST]) {
        var name = try ident()
        try expect(".")
        name += "." + (try ident())
        while isSymbol(".") {
            next()
            name += "." + (try ident())
        }
        try expect("(")
        return (name, try callArguments())
    }

    mutating func viewBlock() throws -> [ViewAST] {
        try expect("{")
        var out: [ViewAST] = []
        while !isSymbol("}") {
            try checkBlockContinues()
            out.append(try view())
        }
        next()
        return out
    }

    mutating func view() throws -> ViewAST {
        try enter()
        defer { depth -= 1 }
        if isIdent("if") {
            next()
            let cond = try expr()
            let then = try viewBlock()
            var otherwise: [ViewAST]? = nil
            if isIdent("else") {
                next()
                otherwise = isIdent("if") ? [try view()] : try viewBlock()
            }
            return .conditional(cond, then, otherwise)
        }
        if isIdent("inline"), case .ident("for") = tokens[min(p + 1, tokens.count - 1)].kind {
            let l = loc
            next()
            next()
            let item = try ident()
            var index: String? = nil
            if isSymbol(",") { next(); index = try ident() }
            guard isIdent("in") else { throw error("expected 'in'") }
            next()
            let items = try expr()
            let body = try viewBlock()
            guard !isSymbol(".") else { throw error("an inline for takes no modifiers") }
            return .inlineFor(item: item, index: index, items: items, body: body, loc: l)
        }
        if isIdent("for") || isIdent("ForEach") {
            let l = loc
            next()
            let item = try ident()
            var index: String? = nil
            if isSymbol(",") { next(); index = try ident() }
            guard isIdent("in") else { throw error("expected 'in'") }
            next()
            let items = try expr()
            var key: ExprAST? = nil
            if isIdent("key") || isIdent("id") { next(); key = try expr() }
            let body = try viewBlock()
            return .forEach(item: item, index: index, items: items, key: key, body: body, modifiers: try modifierList(), loc: l)
        }
        if isIdent("slot"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind {
            let l = loc
            next()
            let name = try ident()
            var arguments: [ExprAST] = []
            if isSymbol("(") {
                next()
                while !isSymbol(")") {
                    arguments.append(try expr())
                    if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
                }
                next()
            }
            let body = isSymbol("{") ? try viewBlock() : nil
            return .slot(name, arguments, body, l)
        }
        if isIdent("content") && !isSymbol("(", at: 1) {
            next()
            return .content
        }
        if isIdent("let") || isIdent("var"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("=", at: 2) || isSymbol(":", at: 2) {
            next()
            let l = loc
            let name = try ident()
            var declaredType: LoomType? = nil
            if isSymbol(":") {
                next()
                declaredType = try typeName()
            }
            try expect("=")
            return .local(name, try expr(), l, declaredType)
        }
        let l = loc
        var name = try ident()
        if moduleAliases.contains(name), isSymbol("."), case .ident = tokens[p + 1].kind {
            next()
            name += "." + (try ident())
        }
        let args = try argList()
        var children: [ViewAST]? = nil
        var trailing: [StmtAST]? = nil
        if isSymbol("{") {
            let takesAction = name == "Button" && args.contains { $0.label == nil }
            if takesAction { trailing = try actionBlock() } else { children = try viewBlock() }
            if isSymbol("{") {
                throw error(name == "Button" ? "Button takes (\"title\") { actions } or { label views }.onTap { actions }, not two blocks" : "\(name) takes one { … } block")
            }
        }
        let modifiers = try modifierList()
        if recordsViewSpans { spans[l.offset] = tokens[p - 1].end }
        return .call(name: name, args: args, children: children, trailingAction: trailing, modifiers: modifiers, loc: l)
    }

    mutating func modifierList() throws -> [Modifier] {
        var modifiers: [Modifier] = []
        while isSymbol("."), case .ident = tokens[p + 1].kind {
            next()
            let ml = loc
            let mname = try ident()
            var margs = try argList()
            if mname == "mask" && margs.isEmpty && isSymbol("{") {
                modifiers.append(Modifier(name: mname, args: [], loc: ml, views: try viewBlock()))
                continue
            }
            if isSymbol("{") { margs.append(Arg(label: nil, value: .action(try actionBlock()))) }
            modifiers.append(Modifier(name: mname, args: margs, loc: ml))
        }
        return modifiers
    }

    private mutating func argList() throws -> [Arg] {
        guard consume("("), !consume(")") else { return [] }
        let first = try argument()
        guard try moreArguments() else { return [first] }
        var args = [first, try argument()]
        while try moreArguments() { args.append(try argument()) }
        return args
    }

    private mutating func argument() throws -> Arg {
        let l = loc
        let label = consumeArgumentLabel()
        let value: ArgValue = isSymbol("{") && !isSymbol("...", at: 1) ? .action(try actionBlock()) : .expr(try expr())
        return Arg(label: label, value: value, loc: l)
    }

    mutating func actionBlock() throws -> [StmtAST] {
        try expect("{")
        var out: [StmtAST] = []
        while !isSymbol("}") {
            try checkBlockContinues()
            out.append(try statement())
        }
        next()
        return out
    }

    mutating func parseAwaitTarget() throws -> (name: String, args: [ExprAST], timeout: ExprAST?) {
        var timeout: ExprAST? = nil
        if isSymbol("(") {
            next()
            if isIdent("timeout"), isSymbol(":", at: 1) { next(); next() }
            timeout = try expr()
            try expect(")")
        }
        if isQualifiedCall(importedOnly: false) {
            let (name, args) = try qualifiedCall()
            return (name, args, timeout)
        }
        if case let .ident(name) = tok.kind, isSymbol("(", at: 1) {
            next()
            try expect("(")
            return (name, try callArguments(), timeout)
        }
        throw error("expected a function call after await")
    }

    private var mutatesVariable: Bool {
        ["=", "+=", "-=", "*=", ".", "["].contains { isSymbol($0, at: 1) }
    }

    mutating func statement() throws -> StmtAST {
        try enter()
        defer { depth -= 1 }
        let l = loc
        if isTimerAction, hasTimerBody() { return try timerAction(.discard, loc: l) }
        if isIdent("await") {
            next()
            let target = try parseAwaitTarget()
            return .awaitStmt(name: target.name, args: target.args, timeout: target.timeout, loc: l)
        }
        if isIdent("try"), !mutatesVariable {
            next()
            let body = try actionBlock()
            guard isIdent("catch") else { throw error("expected 'catch' after try block") }
            next()
            var errName: String? = nil
            if case let .ident(n) = tok.kind, !isSymbol("{") { errName = n; nextName() }
            let catchBody = try actionBlock()
            return .tryCatch(body: body, error: errName, catchBody: catchBody, loc: l)
        }
        if isIdent("for") {
            next()
            let item = try ident()
            var index: String? = nil
            if isSymbol(",") { next(); index = try ident() }
            guard isIdent("in") else { throw error("expected 'in'") }
            next()
            let items = try expr()
            return .forEach(item: item, index: index, items: items, body: try actionBlock(), loc: l)
        }
        if isIdent("return") {
            let retLine = l.line
            next()
            if isSymbol("}") || tok.kind == .eof || loc.line > retLine {
                return .returnStmt(nil, l)
            }
            return .returnStmt(try expr(), l)
        }
        if isQualifiedCall() {
            let (name, args) = try qualifiedCall()
            return .host(name, args, l)
        }
        if isIdent("emit") || isIdent("send"), !mutatesVariable {
            let word = isIdent("send") ? "send" : "emit"
            next()
            try expect("(")
            guard case let .string(name) = tok.kind, tok.interpolations.isEmpty else {
                throw error(word == "send" ? "send(…) is emit(…), which needs an event name as a string literal first: send(\"name\", …); name a function of your own something else" : "emit needs an event name as a string literal first: emit(\"name\", value, …); the name cannot be a variable")
            }
            next()
            var args: [ExprAST] = []
            while consume(","), !isSymbol(")") { args.append(try expr()) }
            try expect(")")
            return .emit(name, args)
        }
        if isIdent("withAnimation") || isIdent("animate"), !mutatesVariable {
            next()
            var d = 0.25
            if isSymbol("(") {
                next()
                if case let .number(v, _) = tok.kind { d = v; next() }
                try expect(")")
            }
            return .animate(d, try actionBlock())
        }
        if isIdent("let") || isIdent("var"), case .ident = tokens[min(p + 1, tokens.count - 1)].kind, isSymbol("=", at: 2) || isSymbol(":", at: 2) {
            let mutable = isIdent("var")
            next()
            let name = try ident()
            var declaredType: LoomType? = nil
            if isSymbol(":") {
                next()
                declaredType = try typeName()
            }
            try expect("=")
            if isTimerAction, hasTimerBody() { return try timerAction(.local(name, mutable: mutable), loc: l) }
            return .local(name, try expr(), mutable: mutable, l, declaredType)
        }
        if isIdent("if") {
            next()
            let c = try expr()
            let t = try actionBlock()
            var o: [StmtAST] = []
            if isIdent("else") {
                next()
                o = isIdent("if") ? [try statement()] : try actionBlock()
            }
            return .ifElse(c, t, o)
        }
        let name = try ident()
        if consume("(") { return .callAction(name: name, args: try callArguments(), loc: l) }
        var awaited: [StmtAST] = []
        var index: ExprAST? = nil
        var field: String? = nil
        var fieldLocation = l
        if isSymbol("[") {
            next()
            index = try operand("$index", awaited: &awaited)
            try expect("]")
        }
        if isSymbol("."), case let .ident(member) = tokens[min(p + 1, tokens.count - 1)].kind, !isSymbol("(", at: 2) {
            next()
            fieldLocation = loc
            next()
            field = member
        }
        let target = Parser.targetText(name, index: index, field: field)
        if isSymbol("[") || (isSymbol(".") && !isSymbol("(", at: 2)) {
            throw error("\(target) cannot be extended here: an assignment target is name, name.field, name[i] or name[i].field; to change something deeper, assign the whole item (name[i] = [...name[i], \"field\": value])")
        }
        if isSymbol(".") {
            next()
            let method = try ident()
            switch method {
            case "cancel" where index == nil && field == nil:
                try expect("("); try expect(")")
                return .cancelTimer(name, l)
            case "toggle":
                try expect("("); try expect(")")
                guard index != nil || field != nil else { return .toggle(name, l) }
                return Parser.after(awaited, Parser.store(name, index, field, .unary(.not, Parser.read(name, index, field, l, fieldLocation)), l))
            case "append":
                try expect("(")
                let e = try index == nil && field == nil ? expr() : operand("$value", awaited: &awaited)
                _ = consume(",")
                try expect(")")
                guard index != nil || field != nil else { return .append(name, e, l) }
                let current = Parser.read(name, index, field, l, fieldLocation)
                let appended = ExprAST.binary(.add, .binary(.coalesce, current, .list([])), .list([e]))
                return Parser.after(awaited, Parser.store(name, index, field, .binary(.coalesce, appended, current), l))
            case "remove":
                try expect("(")
                if isIdent("at"), isSymbol(":", at: 1) { next(); next() }
                let e = try index == nil && field == nil ? expr() : operand("$value", awaited: &awaited)
                _ = consume(",")
                try expect(")")
                guard index != nil || field != nil else { return .remove(name, e, l) }
                return Parser.after(awaited, Parser.store(name, index, field, .call("$removeAt", [Parser.read(name, index, field, l, fieldLocation), e], l), l))
            default:
                throw error("unknown mutation .\(method)(): \(target) takes = value, += value, -= value, *= value, .toggle(), .append(value) or .remove(at: index)")
            }
        }
        if isSymbol("=") {
            next()
            if index == nil, field == nil, isTimerAction, hasTimerBody() {
                return try timerAction(.assign(name), loc: l)
            }
            return Parser.after(awaited, Parser.store(name, index, field, try expr(), l))
        }
        let compound: BinaryOp?
        switch tok.kind {
        case .symbol("+="): compound = .add
        case .symbol("-="): compound = .sub
        case .symbol("*="): compound = .mul
        default: compound = nil
        }
        if let op = compound {
            next()
            var value: [StmtAST] = []
            let e = try index == nil && field == nil ? expr() : operand("$value", awaited: &value)
            guard index != nil || field != nil else { return .compound(name, op, e, l) }
            if let i = index, !value.isEmpty, awaited.isEmpty {
                awaited.append(.local("$index", i, mutable: false, l, nil))
                index = .ident("$index", l)
            }
            awaited += value
            return Parser.after(awaited, Parser.store(name, index, field, .binary(op, Parser.read(name, index, field, l, fieldLocation), e), l))
        }
        if index == nil && field == nil { throw error("expected an assignment") }
        throw error("expected =, +=, -=, *=, .toggle(), .append(value) or .remove(at: index) after \(target)")
    }

    private mutating func operand(_ name: String, awaited: inout [StmtAST]) throws -> ExprAST {
        let l = loc
        let before = awaits
        let e = try expr()
        guard awaits > before else { return e }
        awaited.append(.local(name, e, mutable: false, l, nil))
        return .ident(name, l)
    }

    private static func after(_ awaited: [StmtAST], _ change: StmtAST) -> StmtAST {
        awaited.isEmpty ? change : .ifElse(.literal(.bool(true)), awaited + [change], [])
    }

    static func targetText(_ name: String, index: ExprAST?, field: String?) -> String {
        name + (index == nil ? "" : "[…]") + (field.map { "." + $0 } ?? "")
    }

    static func read(_ name: String, _ index: ExprAST?, _ field: String?, _ l: Location, _ fieldLocation: Location) -> ExprAST {
        var e = ExprAST.ident(name, l)
        if let i = index { e = .index(e, i) }
        if let f = field { e = .field(e, f, fieldLocation) }
        return e
    }

    static func store(_ name: String, _ index: ExprAST?, _ field: String?, _ value: ExprAST, _ l: Location) -> StmtAST {
        switch (index, field) {
        case (nil, nil): return .assign(name, value, l)
        case let (i?, nil): return .setIndex(name, i, value, l)
        case let (i, f?): return .setField(name, i, f, value, l)
        }
    }

    mutating func expr() throws -> ExprAST {
        let c = try binary(0)
        if consume("?") {
            conditionalChain += 1
            defer { conditionalChain -= 1 }
            guard conditionalChain <= Parser.maxConditionalChain else { throw error("more than \(Parser.maxConditionalChain) chained conditionals in one expression") }
            let a = try expr()
            try expect(":")
            let b = try expr()
            return .ternary(c, a, b)
        }
        return c
    }

    private static func infixOperator(_ symbol: String) -> (operation: BinaryOp, precedence: Int)? {
        guard let first = symbol.utf8.first else { return nil }
        switch first {
        case UInt8(ascii: "?") where symbol == "??": return (.coalesce, 1)
        case UInt8(ascii: "|") where symbol == "||": return (.or, 2)
        case UInt8(ascii: "&") where symbol == "&&": return (.and, 3)
        case UInt8(ascii: "=") where symbol == "==": return (.eq, 4)
        case UInt8(ascii: "!") where symbol == "!=": return (.ne, 4)
        case UInt8(ascii: "<") where symbol == "<": return (.lt, 5)
        case UInt8(ascii: "<") where symbol == "<=": return (.le, 5)
        case UInt8(ascii: ">") where symbol == ">": return (.gt, 5)
        case UInt8(ascii: ">") where symbol == ">=": return (.ge, 5)
        case UInt8(ascii: "+") where symbol == "+": return (.add, 6)
        case UInt8(ascii: "-") where symbol == "-": return (.sub, 6)
        case UInt8(ascii: "*") where symbol == "*": return (.mul, 7)
        case UInt8(ascii: "/") where symbol == "/": return (.div, 7)
        case UInt8(ascii: "%") where symbol == "%": return (.mod, 7)
        default: return nil
        }
    }

    mutating func binary(_ minPrec: Int) throws -> ExprAST {
        var lhs = try unary()
        var operators = 0
        while let op = try consumeInfixOperator(above: minPrec, counted: &operators) {
            let rhs = try binary(op.precedence)
            lhs = .binary(op.operation, lhs, rhs)
        }
        return lhs
    }

    private mutating func consumeInfixOperator(above minPrec: Int, counted operators: inout Int) throws -> (operation: BinaryOp, precedence: Int)? {
        guard case let .symbol(s) = tok.kind, let op = Parser.infixOperator(s), op.precedence > minPrec else { return nil }
        operators += 1
        guard operators <= Parser.maxDepth else { throw error("too many operators in one expression") }
        next()
        return op
    }

    mutating func unary() throws -> ExprAST {
        try enter()
        defer { depth -= 1 }
        if consume("!") { return .unary(.not, try unary()) }
        if consume("-") {
            let isMinimumMagnitude = tok.integerMagnitude == Int.min.magnitude
            let operand = try unary()
            if isMinimumMagnitude, case .literal(.double) = operand { return .literal(.int(.min)) }
            return .unary(.neg, operand)
        }
        if let l = consumeIdentifier("await") { return try awaitExpression(l) }
        return try postfix(try primary())
    }

    private mutating func awaitExpression(_ l: Location) throws -> ExprAST {
        awaits += 1
        let target = try parseAwaitTarget()
        return try postfix(.awaitCall(name: target.name, args: target.args, timeout: target.timeout, loc: l))
    }

    private mutating func consume(_ symbol: String) -> Bool {
        guard isSymbol(symbol) else { return false }
        next()
        return true
    }

    private mutating func consumeIdentifier(_ name: String) -> Location? {
        guard isIdent(name) else { return nil }
        let l = loc
        next()
        return l
    }

    mutating func postfix(_ base: ExprAST) throws -> ExprAST {
        var e = base
        var count = 0
        while true {
            guard count < Parser.maxDepth else { throw error("too many member operations in one expression") }
            count += 1
            if isSymbol("."), case let .ident(f) = tokens[p + 1].kind {
                if isSymbol("(", at: 2), Builtin.named(f) != nil || EachOp.named(f) != nil {
                    next()
                    let callLocation = loc
                    next()
                    var args = [e]
                    try expect("(")
                    args.append(contentsOf: try callArguments())
                    e = .call(f, args, callLocation)
                } else {
                    next()
                    let fieldLocation = loc
                    next()
                    guard !isSymbol("(") else {
                        throw CompileError(message: "unknown function \(f): a value takes only functions of the standard library, as in name.upper()", line: fieldLocation.line, column: fieldLocation.column)
                    }
                    if Parser.environmentFields.contains(f), case let .ident("env", identLocation) = e {
                        let slot = "env." + f
                        if !environmentSlots.contains(where: { $0.0 == slot }) { environmentSlots.append((slot, identLocation)) }
                        e = .ident(slot, identLocation)
                    } else {
                        e = .field(e, f, fieldLocation)
                    }
                }
            } else if isSymbol("?.") {
                next()
                let fieldLocation = loc
                e = .field(e, try ident(), fieldLocation)
            } else if isSymbol("[") {
                next()
                let i = try expr()
                try expect("]")
                e = .index(e, i)
            } else {
                return e
            }
        }
    }

    static func colorArguments(_ args: [ExprAST], _ labels: [String?], _ l: Location) throws -> [ExprAST] {
        guard labels.contains(where: { $0 != nil }) else { return args }
        var named: [String: ExprAST] = [:]
        var positional: [ExprAST] = []
        for (a, label) in zip(args, labels) {
            if let label = label {
                guard ["light", "dark", "opacity", "alpha", "setAlpha"].contains(label) else { throw CompileError(message: "color() takes light:, dark:, opacity: and setAlpha:, not \(label):", line: l.line, column: l.column) }
                let key = label == "alpha" ? "opacity" : label
                guard named[key] == nil else { throw CompileError(message: "duplicate color() argument \(key):", line: l.line, column: l.column) }
                named[key] = a
            } else {
                positional.append(a)
            }
        }
        var out = positional
        if let light = named["light"] { out.append(light) }
        if let dark = named["dark"] { out.append(dark) }
        if let o = named["opacity"] { out.append(o) }
        if let a = named["setAlpha"] {
            guard named["opacity"] == nil else { throw CompileError(message: "color() takes opacity: or setAlpha:, not both", line: l.line, column: l.column) }
            out.append(.list([a]))
        }
        guard out.count <= 3 else { throw CompileError(message: "too many color() arguments", line: l.line, column: l.column) }
        return out
    }

    private enum PrimaryForm {
        case number(Double, isInt: Bool)
        case string(String)
        case qualifiedCall
        case lambda(String)
        case parenthesizedLambda
        case identifier(String)
        case binding
        case enumCase
        case parenthesized
        case spreadRecord
        case bracket
        case invalid
    }

    mutating func primary() throws -> ExprAST {
        try enter()
        defer { depth -= 1 }
        let (form, l) = primaryForm()
        switch form {
        case let .number(v, isInt):
            let magnitude = tok.integerMagnitude
            next()
            if let magnitude, let exact = Int(exactly: magnitude) { return .literal(.int(exact)) }
            return .literal(isInt && v < 9e15 ? .int(Int(v)) : .double(v))
        case let .string(s): return try stringLiteral(s, l)
        case .qualifiedCall: return try qualifiedCallExpression(l)
        case let .lambda(name): return try singleParameterLambda(name, l)
        case .parenthesizedLambda: return try parenthesizedLambda(l)
        case let .identifier(name): return try identifierExpression(name, l)
        case .binding:
            next()
            return .binding(try ident(), l)
        case .enumCase: return try enumCaseExpression(l)
        case .parenthesized:
            next()
            let e = try expr()
            try expect(")")
            return e
        case .spreadRecord:
            next()
            return try parseSpreadRecord(closing: "}", loc: l)
        case .bracket: return try bracketExpression(l)
        case .invalid: throw unexpectedExpression()
        }
    }

    private mutating func primaryForm() -> (PrimaryForm, Location) {
        let l = loc
        switch tok.kind {
        case let .number(v, isInt): return (.number(v, isInt: isInt), l)
        case let .string(s): return (.string(s), l)
        case .ident where isQualifiedCall(importedOnly: false) && !isMethodCall(): return (.qualifiedCall, l)
        case let .ident(name) where isSymbol("=>", at: 1): return (.lambda(name), l)
        case .symbol("(") where isLambdaHead(): return (.parenthesizedLambda, l)
        case let .ident(name): return (.identifier(name), l)
        case .symbol("$"): return (.binding, l)
        case .symbol("."): return (.enumCase, l)
        case .symbol("("): return (.parenthesized, l)
        case .symbol("{") where isSymbol("...", at: 1): return (.spreadRecord, l)
        case .symbol("["): return (.bracket, l)
        default: return (.invalid, l)
        }
    }

    private mutating func unexpectedExpression() -> CompileError {
        error("expected an expression")
    }

    private mutating func stringLiteral(_ s: String, _ l: Location) throws -> ExprAST {
        let starts = tok.interpolations
        next()
        return try interpolate(s, l, starts: starts)
    }

    private mutating func qualifiedCallExpression(_ l: Location) throws -> ExprAST {
        let (name, args) = try qualifiedCall()
        return .call(name, args, l)
    }

    private mutating func singleParameterLambda(_ name: String, _ l: Location) throws -> ExprAST {
        nextName(); next()
        return .lambda([name], try expr(), l)
    }

    private mutating func parenthesizedLambda(_ l: Location) throws -> ExprAST {
        next()
        var params: [String] = []
        while !isSymbol(")") {
            params.append(try ident())
            if isSymbol(",") { next() }
        }
        next(); next()
        return .lambda(params, try expr(), l)
    }

    private mutating func identifierExpression(_ name: String, _ l: Location) throws -> ExprAST {
        if recordsViewSpans { valueOffsets.append(l.offset) }
        nextName()
        switch name {
        case "true": return .literal(.bool(true))
        case "false": return .literal(.bool(false))
        case "nil", "null": return .literal(.null)
        case "infinity": return .literal(.string("infinity"))
        default: break
        }
        guard consume("(") else { return .ident(name, l) }
        let isColor = name == "color" || name == "colour"
        return .call(name, try callArguments(colorAt: isColor ? l : nil), l)
    }

    private mutating func callArguments(colorAt location: Location? = nil) throws -> [ExprAST] {
        guard !consume(")") else { return [] }
        let firstLabel = consumeArgumentLabel()
        var args = [try expr()]
        var labels: [String?] = location == nil ? [] : [firstLabel]
        while try moreArguments() {
            let label = consumeArgumentLabel()
            if location != nil { labels.append(label) }
            args.append(try expr())
        }
        if let location { return try Parser.colorArguments(args, labels, location) }
        return args
    }

    private mutating func consumeArgumentLabel() -> String? {
        guard case let .ident(label) = tok.kind, isSymbol(":", at: 1) else { return nil }
        next(); next()
        return label
    }

    private mutating func moreArguments() throws -> Bool {
        if consume(")") { return false }
        guard consume(",") else { throw error("expected ',' or ')'") }
        return !consume(")")
    }

    private mutating func enumCaseExpression(_ l: Location) throws -> ExprAST {
        next()
        let name = try ident()
        guard isSymbol("(") else { return .enumCase(name, l) }
        next()
        var fields: [(String, ExprAST)] = [("case", .literal(.string(name)))]
        var position = 0
        while !isSymbol(")") {
            var key = "_\(position)"
            if case let .ident(label) = tok.kind, isSymbol(":", at: 1) { key = label; next(); next() } else { position += 1 }
            guard !fields.contains(where: { $0.0 == key }) else { throw error("duplicate argument \(key)") }
            fields.append((key, try expr()))
            guard fields.count <= 16 else { throw error("at most 16 arguments") }
            if isSymbol(",") { next() } else if !isSymbol(")") { throw error("expected ',' or ')'") }
        }
        next()
        return .record(fields)
    }

    private mutating func bracketExpression(_ l: Location) throws -> ExprAST {
        next()
        if isSymbol(":") { next(); try expect("]"); return .record([]) }
        if isSymbol("...") { return try parseSpreadRecord(closing: "]", loc: l) }
        var items: [ExprAST] = []
        var fields: [(String, ExprAST)] = []
        var spreadParts: [ExprAST] = []
        while !isSymbol("]") {
            if isSymbol("...") {
                guard items.isEmpty else { throw error("record spread cannot mix with list items") }
                if !fields.isEmpty { spreadParts.append(.record(fields)); fields = [] }
                next()
                spreadParts.append(try expr())
            } else {
                let first = try expr()
                if isSymbol(":") {
                    guard items.isEmpty else { throw error("record fields cannot mix with list items") }
                    next()
                    let key: String
                    switch first {
                    case let .literal(v): key = v.text
                    case let .ident(n, _): key = n
                    default: throw error("record keys must be names or strings")
                    }
                    fields.append((key, try expr()))
                } else {
                    guard spreadParts.isEmpty else { throw error("record spread entries need key: value") }
                    guard fields.isEmpty else { throw error("record fields cannot mix with list items") }
                    items.append(first)
                }
            }
            if isSymbol(",") { next() } else if !isSymbol("]") { throw error("expected ',' or ']'") }
        }
        next()
        if !spreadParts.isEmpty {
            if !fields.isEmpty { spreadParts.append(.record(fields)) }
            return .call("$mergeRecord", spreadParts, l)
        }
        if !fields.isEmpty { return .record(fields) }
        return .list(items)
    }

    mutating func parseSpreadRecord(closing: String, loc l: Location) throws -> ExprAST {
        var parts: [ExprAST] = []
        var fields: [(String, ExprAST)] = []
        while !isSymbol(closing) {
            if isSymbol("...") {
                if !fields.isEmpty { parts.append(.record(fields)); fields = [] }
                next()
                parts.append(try expr())
            } else {
                let first = try expr()
                try expect(":")
                let key: String
                switch first {
                case let .literal(v): key = v.text
                case let .ident(n, _): key = n
                default: throw error("record keys must be names or strings")
                }
                fields.append((key, try expr()))
            }
            if isSymbol(",") { next() } else if !isSymbol(closing) { throw error("expected ',' or '\(closing)'") }
        }
        next()
        if !fields.isEmpty { parts.append(.record(fields)) }
        guard !parts.isEmpty, parts.count <= 16 else { throw error("record spread needs 1…16 segments") }
        return .call("$mergeRecord", parts, l)
    }

    func isMethodCall() -> Bool {
        guard case let .ident(base) = tok.kind, !imports.contains(base), !moduleAliases.contains(base), !enumNames.contains(base), p + 2 < tokens.count, case let .ident(f) = tokens[p + 2].kind else { return false }
        return Builtin.named(f) != nil || EachOp.named(f) != nil
    }

    func isLambdaHead() -> Bool {
        var k = 1
        while p + k < tokens.count {
            if isSymbol(")", at: k) { return isSymbol("=>", at: k + 1) }
            guard case .ident = tokens[p + k].kind else { return false }
            k += 1
            if isSymbol(",", at: k) { k += 1 } else if !isSymbol(")", at: k) { return false }
        }
        return false
    }

    mutating func interpolate(_ s: String, _ l: Location, starts: [Location] = []) throws -> ExprAST {
        guard !starts.isEmpty || s.utf8.contains(UInt8(ascii: "\u{1}")) else { return .literal(.string(s)) }
        var parts: [ExprAST] = []
        var literal = ""
        var code = ""
        var inCode = false
        var segment = 0
        for ch in s {
            if ch == "\u{1}" {
                if !literal.isEmpty { parts.append(.literal(.string(literal))); literal = "" }
                inCode = true
            } else if ch == "\u{2}" {
                let start = segment < starts.count ? starts[segment] : l
                segment += 1
                var lexer = Lexer(code, offsetBase: start.offset)
                lexer.line = start.line
                lexer.col = start.column
                var sub = Parser(try lexer.tokens())
                sub.imports = imports
                sub.moduleAliases = moduleAliases
                sub.enumNames = enumNames
                sub.environmentSlots = environmentSlots
                sub.depth = depth
                parts.append(try sub.expr())
                guard sub.tok.kind == .eof else { throw CompileError(message: "bad interpolation", line: sub.loc.line, column: sub.loc.column) }
                environmentSlots = sub.environmentSlots
                awaits += sub.awaits
                warnings.append(contentsOf: lexer.warnings)
                warnings.append(contentsOf: sub.warnings)
                code = ""
                inCode = false
            } else if inCode {
                code.append(ch)
            } else {
                literal.append(ch)
            }
        }
        if !literal.isEmpty { parts.append(.literal(.string(literal))) }
        return .interpolation(parts)
    }
}
