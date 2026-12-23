import LoomCore

public struct LoomFixtureStep {
    public let name: String
    public let line: Int
    public let arguments: [Argument]

    public struct Argument {
        public let label: String?
        public let expression: LoomFixtureExpression
    }
}

public struct LoomFixtureBlock {
    public let name: String
    public let line: Int
    public let steps: [LoomFixtureStep]

    public static func parse(_ source: String, keyword: String) throws -> [Self] {
        var lexer = Lexer(source)
        var parser = Parser(try lexer.tokens())
        var blocks: [Self] = []
        var names = Set<String>()
        while parser.tok.kind != .eof {
            let line = parser.loc.line
            guard try parser.ident() == keyword else { throw parser.error("expected \(keyword)") }
            guard case let .string(name) = parser.tok.kind, !name.isEmpty else { throw parser.error("expected a quoted name") }
            guard names.insert(name).inserted else { throw parser.error("duplicate \(keyword) \(name)") }
            parser.next()
            try parser.expect("{")
            var steps: [LoomFixtureStep] = []
            while !parser.isSymbol("}") {
                let line = parser.loc.line
                let name = try parser.ident()
                guard parser.isSymbol("(") else {
                    if ["let", "var", "if", "for", "while", "func", "else"].contains(name) {
                        throw parser.error("a \(keyword) takes only command calls such as set(…), tap(…) and expect(…); `\(name)` is not supported. Write the value inside expect(…), for example expect(count(state(\"items\")) == 3)")
                    }
                    throw parser.error("expected '(' after \(name): each step of a \(keyword) is a command call such as tap(\"id\") or expect(…)")
                }
                parser.next()
                var arguments: [LoomFixtureStep.Argument] = []
                while !parser.isSymbol(")") {
                    var label: String?
                    if case let .ident(key) = parser.tok.kind, parser.isSymbol(":", at: 1) {
                        label = key
                        parser.next()
                        parser.next()
                        guard !arguments.contains(where: { $0.label == label }) else { throw parser.error("duplicate argument \(key)") }
                    }
                    let expression = LoomFixtureExpression(expression: try parser.expr())
                    arguments.append(.init(label: label, expression: expression))
                    if parser.isSymbol(",") { parser.next() }
                    else if !parser.isSymbol(")") { throw parser.error("expected ',' or ')'") }
                }
                parser.next()
                steps.append(.init(name: name, line: line, arguments: arguments))
            }
            parser.next()
            blocks.append(.init(name: name, line: line, steps: steps))
        }
        return blocks
    }
}

public struct LoomFixtureError: Error, CustomStringConvertible {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

public struct LoomFixtureExpression {
    fileprivate let expression: ExprAST

    package static func parse(_ source: String) throws -> Self {
        var lexer = Lexer(source)
        var parser = Parser(try lexer.tokens())
        let expression = try parser.expr()
        guard parser.tok.kind == .eof else { throw parser.error("unexpected token after test expression") }
        return Self(expression: expression)
    }

    public func evaluate(resolve: (String, [Value]) throws -> Value) throws -> Value {
        try Self.evaluate(expression, functions: [], resolve: resolve)
    }

    public func evaluate(functions: Set<String>, resolve: (String, [Value]) throws -> Value) throws -> Value {
        try Self.evaluate(expression, functions: functions, resolve: resolve)
    }

    public func constant() throws -> Value {
        try Self.evaluate(expression, functions: [], constant: true) { name, _ in
            throw CompileError(message: "expected a constant, got \(name)", line: 0, column: 0)
        }
    }

    public var source: String { Self.source(expression) }

    public func failure(resolve: (String, [Value]) throws -> Value) throws -> String {
        try Self.failure(expression, functions: [], resolve: resolve)
    }

    public func failure(functions: Set<String>, resolve: (String, [Value]) throws -> Value) throws -> String {
        try Self.failure(expression, functions: functions, resolve: resolve)
    }

    private static func compute(_ instructions: [Instr]) -> Value {
        VM.eval(Expr(code: instructions), slots: [], locals: [], env: nil)
    }

    private static func evaluate(_ expression: ExprAST, functions: Set<String>, constant: Bool = false, resolve: (String, [Value]) throws -> Value) throws -> Value {
        func evaluate(_ expression: ExprAST) throws -> Value {
            try Self.evaluate(expression, functions: functions, constant: constant, resolve: resolve)
        }
        switch expression {
        case let .literal(value): return value
        case let .enumCase(name, _): return .string(name)
        case let .interpolation(parts): return .string(try parts.map { try evaluate($0).text }.joined())
        case let .list(values): return .list(try values.map(evaluate))
        case let .record(fields):
            var values: [String: Value] = [:]
            for (key, expression) in fields { values[key] = try evaluate(expression) }
            return .record(values)
        case let .field(base, key, _):
            let value = try evaluate(base)
            if case let .call("element", args, _) = base, case let .record(fields) = value, fields[key] == nil {
                let id = (try? args.first.map(evaluate)?.text) ?? ""
                if fields["exists"] == .bool(false) {
                    throw LoomFixtureError("no element has id \(id), so element(\"\(id)\").\(key) has no value; check element(\"\(id)\").exists first. Rows of a lazy List exist only near the viewport; scroll(…) first")
                }
                throw LoomFixtureError("element(\"\(id)\") has no \(key); it has \(fields.keys.sorted().joined(separator: ", "))")
            }
            return compute([.push(value), .field(.make(key))])
        case let .index(base, index):
            return compute([.push(try evaluate(base)), .push(try evaluate(index)), .index])
        case let .unary(op, value):
            return compute([.push(try evaluate(value)), .unary(op)])
        case let .binary(op, lhs, rhs):
            let left = try evaluate(lhs)
            if op == .and && !left.isTruthy { return left }
            if op == .or && left.isTruthy { return left }
            if op == .coalesce && left != .null { return left }
            return compute([.push(left), .push(try evaluate(rhs)), .binary(op)])
        case let .ternary(condition, yes, no):
            return try evaluate(condition).isTruthy ? evaluate(yes) : evaluate(no)
        case let .ident(name, l), let .binding(name, l):
            if constant {
                throw CompileError(message: "expected a constant, got \(name)", line: l.line, column: l.column)
            }
            do {
                return try resolve("state", [.string(name)])
            } catch let error as CompileError where error.line == 0 {
                throw CompileError(message: error.message, line: l.line, column: l.column)
            }
        case let .call(name, args, l):
            var readsField = false
            if args.count == 2, case .literal(.string) = args[1] { readsField = true }
            if !functions.contains(name), let op = EachOp.named(name), Builtin.named(name) == nil || (readsField && (op == .count || op == .find)) {
                throw CompileError(message: "\(name) takes a lambda (x => …), which a test expression cannot hold; count matching records with count(where(list, \"field\", value)). \(allowed)", line: l.line, column: l.column)
            }
            let values = try args.map(evaluate)
            if !functions.contains(name), let builtin = Builtin.named(name), values.count <= 255, builtin != .random, builtin != .imageSize {
                if let message = Codegen.builtinArityProblem(builtin, name: name, count: values.count) {
                    throw CompileError(message: message, line: l.line, column: l.column)
                }
                return compute(values.map(Instr.push) + [.call(builtin, UInt8(values.count))])
            }
            do {
                return try resolve(name, values)
            } catch let error as CompileError where error.line == 0 {
                throw CompileError(message: error.message, line: l.line, column: l.column)
            }
        case let .lambda(_, _, l):
            throw CompileError(message: "a test expression cannot hold a lambda (x => …); count matching records with count(where(list, \"field\", value)). \(allowed)", line: l.line, column: l.column)
        case let .awaitCall(_, _, _, l):
            throw CompileError(message: "a test expression cannot await. \(allowed)", line: l.line, column: l.column)
        }
    }

    static let allowed = "A test expression holds literals, operators, .field, [index], a ? b : c, slot names or state(\"slot\"), element(\"id\"), the document's pure functions (statusText([\"count\": 3]), or call(\"statusText\", [[\"count\": 3]])) and built-in functions without lambdas (count, where, contains, indexOf, first, last, slice, keys, join, …); lambdas, handlers and action functions are not available"

    public static func unknownFunction(_ name: String) -> String {
        "unknown function \(name) in a test: the document has no func \(name). \(allowed)"
    }

    private static func failure(_ expression: ExprAST, functions: Set<String>, resolve: (String, [Value]) throws -> Value) throws -> String {
        func evaluate(_ expression: ExprAST, resolve: (String, [Value]) throws -> Value) throws -> Value {
            try Self.evaluate(expression, functions: functions, resolve: resolve)
        }
        func failure(_ expression: ExprAST, resolve: (String, [Value]) throws -> Value) throws -> String {
            try Self.failure(expression, functions: functions, resolve: resolve)
        }
        switch expression {
        case let .binary(.and, lhs, rhs):
            return try evaluate(lhs, resolve: resolve).isTruthy ? failure(rhs, resolve: resolve) : failure(lhs, resolve: resolve)
        case let .binary(op, lhs, rhs) where [.eq, .ne, .lt, .le, .gt, .ge].contains(op):
            let left = try evaluate(lhs, resolve: resolve), right = try evaluate(rhs, resolve: resolve)
            let leftPart = isLiteral(lhs) ? describe(left) : "\(source(lhs)) is \(describe(left))"
            if isLiteral(rhs) {
                return "\(source(expression)): \(leftPart), expected \(op == .eq ? "" : symbol(op) + " ")\(describe(right))"
            }
            return "\(source(expression)): \(leftPart) and \(source(rhs)) is \(describe(right))"
        case let .unary(.not, inner):
            return "\(source(expression)): \(source(inner)) is \(describe(try evaluate(inner, resolve: resolve)))"
        default:
            return "\(source(expression)) is \(describe(try evaluate(expression, resolve: resolve)))"
        }
    }

    private static func isLiteral(_ expression: ExprAST) -> Bool {
        switch expression {
        case .literal, .enumCase: return true
        case let .unary(.neg, inner): return isLiteral(inner)
        default: return false
        }
    }

    static func describe(_ value: Value) -> String {
        switch value {
        case .null: return "nil"
        case let .string(text): return "\"\(text)\""
        case let .list(items): return "[" + items.prefix(8).map(describe).joined(separator: ", ") + (items.count > 8 ? ", … \(items.count) items" : "") + "]"
        case let .record(fields) where fields.isEmpty: return "[:]"
        case let .record(fields): return "[" + fields.sorted(by: { $0.key < $1.key }).prefix(8).map { "\($0.key): \(describe($0.value))" }.joined(separator: ", ") + (fields.count > 8 ? ", … \(fields.count) fields" : "") + "]"
        default: return value.text
        }
    }

    static func symbol(_ op: BinaryOp) -> String {
        switch op {
        case .add: return "+"
        case .sub: return "-"
        case .mul: return "*"
        case .div: return "/"
        case .mod: return "%"
        case .eq: return "=="
        case .ne: return "!="
        case .lt: return "<"
        case .le: return "<="
        case .gt: return ">"
        case .ge: return ">="
        case .and: return "&&"
        case .or: return "||"
        case .coalesce: return "??"
        }
    }

    static func source(_ expression: ExprAST) -> String {
        func nested(_ e: ExprAST) -> String {
            switch e {
            case .binary, .ternary: return "(" + source(e) + ")"
            default: return source(e)
            }
        }
        switch expression {
        case let .literal(value): return describe(value)
        case let .enumCase(name, _): return "." + name
        case let .interpolation(parts): return "\"" + parts.map { part -> String in
            if case let .literal(.string(text)) = part { return text }
            return "\\(" + source(part) + ")"
        }.joined() + "\""
        case let .list(values): return "[" + values.map(source).joined(separator: ", ") + "]"
        case let .record(fields) where fields.isEmpty: return "[:]"
        case let .record(fields): return "[" + fields.map { "\"\($0.0)\": " + source($0.1) }.joined(separator: ", ") + "]"
        case let .unary(op, value): return (op == .not ? "!" : "-") + nested(value)
        case let .binary(op, lhs, rhs): return nested(lhs) + " " + symbol(op) + " " + nested(rhs)
        case let .ternary(condition, yes, no): return nested(condition) + " ? " + nested(yes) + " : " + nested(no)
        case let .field(base, key, _): return nested(base) + "." + key
        case let .index(base, index): return nested(base) + "[" + source(index) + "]"
        case let .ident(name, _): return name
        case let .binding(name, _): return "$" + name
        case let .call(name, args, _): return String(name.drop { $0 == "$" }) + "(" + args.map(source).joined(separator: ", ") + ")"
        default: return "…"
        }
    }
}

public enum LoomSourceIndex {
    public static func scan(_ source: String) throws -> (strings: [(key: String, line: Int)], imports: [String]) {
        var lexer = Lexer(source)
        return scan(try lexer.tokens())
    }

    static func scan(_ tokens: [Token]) -> (strings: [(key: String, line: Int)], imports: [String]) {
        var strings: [(key: String, line: Int)] = []
        var imports: [String] = []
        for i in tokens.indices {
            if case let .string(value) = tokens[i].kind {
                for (part, start) in zip(value.split(separator: "\u{1}", omittingEmptySubsequences: false).dropFirst(), tokens[i].interpolations) {
                    var lexer = Lexer(part.prefix { $0 != "\u{2}" }, line: start.line)
                    if let inner = try? lexer.tokens() { strings += scan(inner).strings }
                }
            }
            guard case let .ident(name) = tokens[i].kind else { continue }
            switch name {
            case "import":
                if i + 1 < tokens.count, case let .ident(library) = tokens[i + 1].kind { imports.append(library) }
            case "l10n", "tr", "l10nPlural":
                if (i == 0 || tokens[i - 1].kind != .symbol(".")),
                   i + 3 < tokens.count, tokens[i + 1].kind == .symbol("("),
                   case let .string(key) = tokens[i + 2].kind, !key.contains("\u{1}"),
                   tokens[i + 3].kind == .symbol(")") || tokens[i + 3].kind == .symbol(",") {
                    let catalogKey = name == "l10nPlural" && !key.hasSuffix("_other") ? key + "_other" : key
                    strings.append((catalogKey, tokens[i].loc.line))
                }
            default:
                break
            }
        }
        return (strings, imports)
    }
}
