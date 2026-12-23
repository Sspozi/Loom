import Foundation
import LoomCore

public struct LoomParameterDoc: Equatable {
    public let name: String
    public let type: String?
    public let defaultValue: String?
    public let optional: Bool
    public let summary: String?

    public init(name: String, type: String? = nil, defaultValue: String? = nil, optional: Bool = false, summary: String? = nil) {
        self.name = name
        self.type = type
        self.defaultValue = defaultValue
        self.optional = optional
        self.summary = summary
    }

    public var displayLabel: String {
        var out = name
        if optional && defaultValue == nil { out += "?" }
        if let type, !type.isEmpty { out += ": \(type)" }
        if let defaultValue, !defaultValue.isEmpty { out += " = \(defaultValue)" }
        return out
    }
}

public enum LoomDocSource: Equatable {
    case document(NSRange)
    case module(path: String, symbol: String)
    case prelude(symbol: String, range: NSRange, snippet: String)
    case languageDoc(topic: String, section: String)
    case library(name: String, function: String?)
}

public struct LoomDocEntry: Equatable {
    public enum Kind: String, Equatable, CaseIterable {
        case pure
        case action
        case source
        case async
        case view
        case component
        case modifier
        case stdlib
        case timer
        case library
        case state
        case field
        case enumCase
        case type
        case keyword
        case token
        case string
        case value

        public var badgeText: String {
            switch self {
            case .pure: return "pure"
            case .action: return "action"
            case .source: return "source"
            case .async: return "async"
            case .view: return "view"
            case .component: return "component"
            case .modifier: return "modifier"
            case .stdlib: return "stdlib"
            case .timer: return "timer"
            case .library: return "library"
            case .state: return "state"
            case .field: return "field"
            case .enumCase: return "enum"
            case .type: return "type"
            case .keyword: return "keyword"
            case .token: return "token"
            case .string: return "string"
            case .value: return "value"
            }
        }
    }

    public let name: String
    public let qualifiedName: String
    public let category: String
    public let kind: Kind
    public let signature: String
    public let parameters: [LoomParameterDoc]
    public let returnType: String?
    public let returnShape: String?
    public let access: LoomAccess?
    public let permission: String?
    public let summary: String
    public let detail: String
    public let example: String?
    public let insertTemplate: String?
    public let sourceLocation: LoomDocSource?

    public init(name: String, qualifiedName: String? = nil, category: String, kind: Kind, signature: String, parameters: [LoomParameterDoc] = [], returnType: String? = nil, returnShape: String? = nil, access: LoomAccess? = nil, permission: String? = nil, summary: String, detail: String? = nil, example: String? = nil, insertTemplate: String? = nil, sourceLocation: LoomDocSource? = nil) {
        self.name = name
        self.qualifiedName = qualifiedName ?? name
        self.category = category
        self.kind = kind
        self.signature = signature
        self.parameters = parameters
        self.returnType = returnType
        self.returnShape = returnShape
        self.access = access
        self.permission = permission
        self.summary = summary
        self.detail = detail ?? summary
        self.example = example
        self.insertTemplate = insertTemplate
        self.sourceLocation = sourceLocation
    }

    public var trustDisplay: String? {
        if let permission, !permission.isEmpty {
            if let access, access != .public {
                return "\(permission) · \(access.name)"
            }
            return permission
        }
        return access?.name
    }

    public var formattedDocumentation: String {
        var lines: [String] = []
        lines.append(signature)
        var meta: [String] = [kind.badgeText]
        if let trustDisplay { meta.append(trustDisplay) }
        if !category.isEmpty { meta.append(category) }
        lines.append(meta.joined(separator: " · "))
        if !detail.isEmpty {
            lines.append("")
            lines.append(detail)
        }
        if !parameters.isEmpty {
            lines.append("")
            lines.append("Parameters:")
            for p in parameters {
                var row = "• \(p.displayLabel)"
                if let ps = p.summary, !ps.isEmpty { row += " — \(ps)" }
                lines.append(row)
            }
        }
        if let returnType, !returnType.isEmpty {
            lines.append("")
            lines.append("Returns: \(returnType)")
            if let returnShape, !returnShape.isEmpty {
                lines.append("Shape: \(returnShape)")
            }
        } else if let returnShape, !returnShape.isEmpty {
            lines.append("")
            lines.append("Shape: \(returnShape)")
        }
        if let example, !example.isEmpty {
            lines.append("")
            lines.append("Example:")
            lines.append(example)
        }
        return lines.joined(separator: "\n")
    }
}

public struct LoomSignatureHelp: Equatable {
    public let name: String
    public let signature: String
    public let parameters: [LoomParameterDoc]
    public let activeParameter: Int
    public let summary: String
    public let doc: LoomDocEntry?

    public init(name: String, signature: String, parameters: [LoomParameterDoc], activeParameter: Int, summary: String, doc: LoomDocEntry?) {
        self.name = name
        self.signature = signature
        self.parameters = parameters
        self.activeParameter = activeParameter
        self.summary = summary
        self.doc = doc
    }
}

enum LoomTokenScan {
    static func trimmedSlice(in ns: NSString, start: Int, end: Int) -> String? {
        guard end > start, end <= ns.length else { return nil }
        return ns.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespaces)
    }

    static func readDefaultValue(in tokens: [Token], from index: Int, source ns: NSString) -> (value: String?, nextIndex: Int) {
        var j = index
        let start = j < tokens.count ? tokens[j].loc.offset : 0
        var depth = 0
        var end = start
        while j < tokens.count {
            let kind = tokens[j].kind
            if kind == .symbol("(") || kind == .symbol("[") || kind == .symbol("{") {
                depth += 1
            } else if kind == .symbol(")") || kind == .symbol("]") || kind == .symbol("}") {
                if depth == 0 { break }
                depth -= 1
            } else if depth == 0 && kind == .symbol(",") {
                break
            }
            end = tokens[j].end
            j += 1
        }
        return (trimmedSlice(in: ns, start: start, end: end), j)
    }
}

public enum LoomDocCatalog {
    struct Spec {
        let name: String
        let signature: String
        let params: [LoomParameterDoc]
        let returnType: String?
        let summary: String
        let example: String?
        let insert: String?
        let section: String

        init(_ name: String, _ signature: String, _ params: [LoomParameterDoc] = [], returns: String? = nil, summary: String, example: String? = nil, insert: String? = nil, section: String = "") {
            self.name = name
            self.signature = signature
            self.params = params
            self.returnType = returns
            self.summary = summary
            self.example = example
            self.insert = insert
            self.section = section
        }
    }

    private static func p(_ name: String, _ type: String? = nil, defaultValue: String? = nil, optional: Bool = false, summary: String? = nil) -> LoomParameterDoc {
        LoomParameterDoc(name: name, type: type, defaultValue: defaultValue, optional: optional, summary: summary)
    }

    struct PageDocs {
        var views: [String: String] = [:]
        var modifiers: [String: String] = [:]
        var locations: [String: (topic: String, section: String)] = [:]
    }

    static let pageDocs: PageDocs = parsePages(LoomDocs.symbolPages.map { ($0, LoomDocs.page($0) ?? "") })
    static var languageViewDocs: [String: String] { pageDocs.views }
    static var languageModifierDocs: [String: String] { pageDocs.modifiers }
    private static let preludeDocsLock = NSLock()
    private static var preludeDocsCache: (source: String, table: [String: String])?

    private static func preludeDocs(_ source: String) -> [String: String] {
        preludeDocsLock.lock()
        defer { preludeDocsLock.unlock() }
        if let cache = preludeDocsCache, LoomCompiler.identicalSource(cache.source, source) { return cache.table }
        let table = parsePreludeTable(source)
        preludeDocsCache = (source, table)
        return table
    }

    public static func oneLineSummary(_ text: String, maxLength: Int = 140) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "<br>", with: " ")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        var sentence = cleaned
        if let range = cleaned.range(of: ". ") {
            let prefix = String(cleaned[..<range.lowerBound])
            if prefix.count >= 16 { sentence = prefix + "." }
        }
        if sentence.count <= maxLength { return sentence }
        let idx = sentence.index(sentence.startIndex, offsetBy: maxLength - 1)
        return String(sentence[..<idx]).trimmingCharacters(in: .whitespaces) + "…"
    }

    public static func extractPermission(from function: LoomFunction) -> String? {
        if let permission = function.permission, !permission.isEmpty { return permission }
        guard let marker = function.summary.range(of: "Permission ") else { return nil }
        let rest = function.summary[marker.upperBound...]
        let token = rest.prefix { $0 != " " && $0 != "," && $0 != ";" && $0 != "\n" }
        let trimmed = token.hasSuffix(".") ? String(token.dropLast()) : String(token)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func extractReturnType(from function: LoomFunction) -> String? {
        if let returnType = function.returnType, !returnType.isEmpty { return returnType }
        let summary = function.summary
        for prefix in ["One result. ", "Live results. ", "One local result. "] {
            if summary.hasPrefix(prefix) {
                let rest = summary.dropFirst(prefix.count)
                if let end = rest.range(of: ". Permission ") {
                    let value = String(rest[..<end.lowerBound]).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { return value }
                }
                if let dot = rest.firstIndex(of: ".") {
                    let value = String(rest[..<dot]).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { return value }
                }
            }
        }
        return nil
    }

    public static func entry(for function: LoomFunction, library: LoomLibrary, recordShapes: [LoomCompletionHints.RecordShape] = []) -> LoomDocEntry {
        let short = function.name.hasPrefix(library.name + ".") ? String(function.name.dropFirst(library.name.count + 1)) : function.name
        let parts = short.split(separator: ".").map(String.init)
        let leaf = parts.last ?? short
        let group = parts.count > 1 ? parts.dropLast().joined(separator: ".") : nil
        let category = group.map { "\(library.name) · \($0)" } ?? library.name
        let kind: LoomDocEntry.Kind
        switch function.kind {
        case .pure: kind = .pure
        case .action: kind = .action
        case .source: kind = .source
        case .async: kind = .async
        }
        let permission = extractPermission(from: function)
        let returnType = extractReturnType(from: function)
        let returnShape = LoomCompletionHints.recordShape(for: returnType, in: recordShapes)
        let requiredCount = function.parameters.count - function.optional
        let params: [LoomParameterDoc] = function.parameters.enumerated().map { index, name in
            let type = index < function.parameterTypes.count ? function.parameterTypes[index] : nil
            return LoomParameterDoc(name: name, type: type, optional: index >= requiredCount)
        }
        let paramSig = params.map(\.displayLabel).joined(separator: ", ")
        var sig = "\(function.name)(\(paramSig))"
        if let returnType, !returnType.isEmpty { sig += " -> \(returnType)" }
        let example: String
        if let explicit = function.example, !explicit.isEmpty {
            example = explicit
        } else {
            let callArgs = params.filter { !$0.optional }.map(\.name).joined(separator: ", ")
            switch function.kind {
            case .source: example = "state \(leaf) = nil from \(function.name)(\(callArgs))"
            case .async: example = "let result = await \(function.name)(\(callArgs))"
            case .action: example = "\(function.name)(\(callArgs))"
            case .pure: example = "let value = \(function.name)(\(callArgs))"
            }
        }
        let oneLine = oneLineSummary(function.summary.isEmpty ? library.summary : function.summary)
        let fullDetail = function.summary.isEmpty ? library.summary : function.summary
        let insertArgs = function.parameters.isEmpty ? "()" : "(" + function.parameters.prefix(requiredCount == 0 ? 0 : requiredCount).map { "\($0): " }.joined(separator: ", ") + ")"
        let insertName = function.name + (function.parameters.isEmpty ? "()" : insertArgs)
        return LoomDocEntry(
            name: leaf,
            qualifiedName: function.name,
            category: category,
            kind: kind,
            signature: sig,
            parameters: params,
            returnType: returnType,
            returnShape: returnShape,
            access: function.access,
            permission: permission,
            summary: oneLine,
            detail: fullDetail,
            example: example,
            insertTemplate: insertName,
            sourceLocation: .library(name: library.name, function: function.name)
        )
    }

    public static func libraryEntry(_ library: LoomLibrary) -> LoomDocEntry {
        let minAccess = library.functions.map(\.access).min() ?? .public
        let kinds = Dictionary(grouping: library.functions, by: \.kind)
        var counts: [String] = []
        if let n = kinds[.source]?.count, n > 0 { counts.append("\(n) source\(n == 1 ? "" : "s")") }
        if let n = kinds[.action]?.count, n > 0 { counts.append("\(n) action\(n == 1 ? "" : "s")") }
        if let n = kinds[.pure]?.count, n > 0 { counts.append("\(n) pure") }
        if let n = kinds[.async]?.count, n > 0 { counts.append("\(n) async") }
        let suffix = counts.isEmpty ? "" : " (\(counts.joined(separator: ", ")))"
        let full = library.summary + (suffix.isEmpty ? "" : "\n\nIncludes \(counts.joined(separator: ", ")).")
        return LoomDocEntry(
            name: library.name,
            qualifiedName: library.name,
            category: "Libraries",
            kind: .library,
            signature: "import \(library.name)",
            access: minAccess,
            summary: oneLineSummary(library.summary) + suffix,
            detail: full,
            example: "import \(library.name)",
            insertTemplate: library.name,
            sourceLocation: .library(name: library.name, function: nil)
        )
    }

    struct Prelude: Equatable {
        let source: String
        let host: String
        let docs: String

        init(_ source: String) {
            let profile = LoomHostProfile.current
            self.source = source
            host = profile.name
            docs = profile.preludeDocs ?? ""
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            LoomCompiler.identicalSource(lhs.source, rhs.source)
                && LoomCompiler.identicalSource(lhs.host, rhs.host)
                && LoomCompiler.identicalSource(lhs.docs, rhs.docs)
        }
    }

    public static func preludeEntries(from prelude: String) -> [LoomDocEntry] {
        preludeEntries(Prelude(prelude))
    }

    static func preludeEntries(_ input: Prelude) -> [LoomDocEntry] {
        let prelude = input.source
        let docs = preludeDocs(input.docs)
        var lexer = Lexer(prelude)
        let tokens = (try? lexer.tokens()) ?? lexer.produced
        let ns = prelude as NSString
        var out: [LoomDocEntry] = []
        var i = 0
        while i + 1 < tokens.count {
            if tokens[i].kind == .ident("component"), case let .ident(name) = tokens[i + 1].kind {
                let startOffset = tokens[i].loc.offset
                var j = i + 2
                var params: [LoomParameterDoc] = []
                if j < tokens.count, tokens[j].kind == .symbol("(") {
                    j += 1
                    while j < tokens.count, tokens[j].kind != .symbol(")") {
                        if case let .ident(paramName) = tokens[j].kind {
                            j += 1
                            var typeText: String?
                            if j < tokens.count, tokens[j].kind == .symbol(":") {
                                j += 1
                                let tStart = j < tokens.count ? tokens[j].loc.offset : 0
                                var bracketDepth = 0
                                var tEnd = tStart
                                while j < tokens.count {
                                    if tokens[j].kind == .symbol("[") { bracketDepth += 1 }
                                    else if tokens[j].kind == .symbol("]") { bracketDepth = max(0, bracketDepth - 1) }
                                    else if bracketDepth == 0, tokens[j].kind == .symbol("=") || tokens[j].kind == .symbol(",") || tokens[j].kind == .symbol(")") { break }
                                    tEnd = tokens[j].end
                                    j += 1
                                }
                                typeText = LoomTokenScan.trimmedSlice(in: ns, start: tStart, end: tEnd)
                            }
                            var defaultText: String?
                            if j < tokens.count, tokens[j].kind == .symbol("=") {
                                let (value, nextJ) = LoomTokenScan.readDefaultValue(in: tokens, from: j + 1, source: ns)
                                defaultText = value
                                j = nextJ
                            }
                            params.append(LoomParameterDoc(name: paramName, type: typeText, defaultValue: defaultText, optional: defaultText != nil))
                            if j < tokens.count, tokens[j].kind == .symbol(",") { j += 1 }
                        } else {
                            j += 1
                        }
                    }
                    if j < tokens.count, tokens[j].kind == .symbol(")") { j += 1 }
                }
                var bodyEnd = j < tokens.count ? tokens[j].end : startOffset
                if j < tokens.count, tokens[j].kind == .symbol("{") {
                    var braceDepth = 1
                    j += 1
                    while j < tokens.count && braceDepth > 0 {
                        if tokens[j].kind == .symbol("{") { braceDepth += 1 }
                        else if tokens[j].kind == .symbol("}") { braceDepth -= 1; bodyEnd = tokens[j].end }
                        j += 1
                    }
                }
                let declRange = NSRange(location: startOffset, length: max(1, min(bodyEnd, ns.length) - startOffset))
                let rawSnippet = declRange.location + declRange.length <= ns.length ? ns.substring(with: declRange) : ""
                let snippetLines = Array(LoomDocText.markdownLines(rawSnippet))
                let snippet = snippetLines.count > 12 ? snippetLines.prefix(12).joined(separator: "\n") + "\n    …" : rawSnippet
                let docBody = docs[name] ?? "\(input.host) prelude component."
                let paramSig = params.map(\.displayLabel).joined(separator: ", ")
                let signature = "\(name)(\(paramSig))"
                let insertArgs = params.map { "\($0.name): " }.joined(separator: ", ")
                let insert = params.isEmpty ? "\(name)()" : "\(name)(\(insertArgs))"
                let requiredArgs = params.filter { !$0.optional }.map { "\($0.name): …" }.joined(separator: ", ")
                let example = "\(name)(\(requiredArgs))"
                out.append(LoomDocEntry(
                    name: name,
                    qualifiedName: name,
                    category: "Prelude",
                    kind: .component,
                    signature: signature,
                    parameters: params,
                    summary: oneLineSummary(docBody),
                    detail: docBody,
                    example: example,
                    insertTemplate: insert,
                    sourceLocation: .prelude(symbol: name, range: declRange, snippet: snippet)
                ))
                i = max(i + 1, j)
                continue
            }
            i += 1
        }
        return out
    }

    private static func category(_ base: String, section: String?) -> String {
        guard let section, !section.isEmpty else { return base }
        return "\(base) · \(section)"
    }

    public static let viewEntries: [LoomDocEntry] = {
        let specsByName = Dictionary(uniqueKeysWithValues: viewSpecs.map { ($0.name, $0) })
        return LoomSyntax.views.map { name in
            let spec = specsByName[name]
            let langDoc = languageViewDocs[name]
            let summary = spec?.summary ?? langDoc.map { oneLineSummary($0) } ?? "Loom view."
            let detail = langDoc ?? spec?.summary ?? "Loom view."
            let sig = spec?.signature ?? "\(name)()"
            return LoomDocEntry(
                name: name,
                qualifiedName: name,
                category: category("Views", section: spec?.section),
                kind: .view,
                signature: sig,
                parameters: spec?.params ?? [],
                summary: summary,
                detail: detail,
                example: spec?.example,
                insertTemplate: spec?.insert ?? name,
                sourceLocation: pageDocs.locations[name].map { .languageDoc(topic: $0.topic, section: $0.section) } ?? .languageDoc(topic: "views", section: "Index")
            )
        }
    }()

    public static let modifierEntries: [LoomDocEntry] = {
        let specsByName = Dictionary(uniqueKeysWithValues: modifierSpecs.map { ($0.name, $0) })
        return LoomSyntax.modifiers.map { name in
            let spec = specsByName[name]
            let langDoc = languageModifierDocs[name]
            let summary = spec?.summary ?? langDoc.map { oneLineSummary($0) } ?? "View modifier .\(name)."
            let detail = langDoc ?? spec?.summary ?? "View modifier .\(name)."
            let sig = spec?.signature ?? ".\(name)()"
            let insert = spec?.insert ?? "\(name)()"
            return LoomDocEntry(
                name: name,
                qualifiedName: ".\(name)",
                category: category("Modifiers", section: spec?.section),
                kind: .modifier,
                signature: sig,
                parameters: spec?.params ?? [],
                summary: summary,
                detail: detail,
                example: spec?.example,
                insertTemplate: insert,
                sourceLocation: pageDocs.locations["." + name].map { .languageDoc(topic: $0.topic, section: $0.section) } ?? .languageDoc(topic: "reference", section: "Properties")
            )
        }
    }()

    public static let stdlibEntries: [LoomDocEntry] = {
        let specsByName = Dictionary(uniqueKeysWithValues: stdlibSpecs.map { ($0.name, $0) })
        var names: [String] = []
        var seen = Set<String>()
        for name in LoomSyntax.builtins + ["string", "sorted", "reversed", "length", "colour", "hsla", "substr"] {
            if seen.insert(name).inserted { names.append(name) }
        }
        return names.sorted().map { name in
            let spec = specsByName[name]
            let sig = spec?.signature ?? "\(name)()"
            let summary = spec?.summary ?? "Built-in Loom standard library function."
            return LoomDocEntry(
                name: name,
                qualifiedName: name,
                category: category("Standard Library", section: spec?.section),
                kind: .stdlib,
                signature: sig,
                parameters: spec?.params ?? [],
                returnType: spec?.returnType,
                access: .public,
                summary: summary,
                detail: summary,
                example: spec?.example,
                insertTemplate: spec?.insert ?? "\(name)()",
                sourceLocation: .languageDoc(topic: "stdlib", section: "Standard library")
            )
        }
    }()

    public static let timerEntries: [LoomDocEntry] = [
        LoomDocEntry(
            name: "after",
            qualifiedName: "after",
            category: "Timers",
            kind: .timer,
            signature: "after(seconds: number) { actions } -> TimerHandle?",
            parameters: [p("seconds", "number", summary: "Delay in seconds (minimum 0.01 s; max 300 s for user documents).")],
            returnType: "TimerHandle?",
            access: .public,
            summary: "Runs an action block once after a delay. Cancelled automatically on close or reload.",
            detail: "Schedules a one-shot action block after seconds. Assign to a local or state slot and call handle.cancel() to cancel early. Delayed blocks capture locals when scheduled and read current state when they run.",
            example: "let job = after(0.5) { ready = true }",
            insertTemplate: "after(0.3) {  }",
            sourceLocation: .languageDoc(topic: "state", section: "Timers")
        ),
        LoomDocEntry(
            name: "every",
            qualifiedName: "every",
            category: "Timers",
            kind: .timer,
            signature: "every(seconds: number) { actions } -> TimerHandle?",
            parameters: [p("seconds", "number", summary: "Repeat interval in seconds (minimum 0.1 s for user documents).")],
            returnType: "TimerHandle?",
            access: .public,
            summary: "Runs an action block repeatedly at each interval. Cancelled on close, reload, or handle.cancel().",
            detail: "Schedules a repeating action block every seconds. Store the returned handle in state and call clock.cancel() to stop it.",
            example: "clock = every(1) { seconds += 1 }",
            insertTemplate: "every(1) {  }",
            sourceLocation: .languageDoc(topic: "state", section: "Timers")
        ),
        LoomDocEntry(
            name: "debounce",
            qualifiedName: "debounce",
            category: "Timers",
            kind: .timer,
            signature: "debounce(key: string, seconds: number) { actions } -> TimerHandle?",
            parameters: [
                p("key", "string", summary: "Debounce key scoped to this document instance (max 128 UTF-8 bytes)."),
                p("seconds", "number", summary: "Quiet period in seconds before running the block (minimum 0.01 s)."),
            ],
            returnType: "TimerHandle?",
            access: .public,
            summary: "Replaces any pending call for the same key and runs after the quiet period.",
            detail: "Cancels any prior pending debounce timer with the same key and schedules the block to run once seconds elapse without another call.",
            example: "debounce(\"search\", 0.25) { results = query }",
            insertTemplate: "debounce(\"key\", 0.25) {  }",
            sourceLocation: .languageDoc(topic: "state", section: "Timers")
        ),
        LoomDocEntry(
            name: "throttle",
            qualifiedName: "throttle",
            category: "Timers",
            kind: .timer,
            signature: "throttle(key: string, seconds: number) { actions } -> TimerHandle?",
            parameters: [
                p("key", "string", summary: "Throttle key scoped to this document instance (max 128 UTF-8 bytes)."),
                p("seconds", "number", summary: "Cooldown window in seconds during which subsequent calls are dropped (minimum 0.1 s)."),
            ],
            returnType: "TimerHandle?",
            access: .public,
            summary: "Runs immediately on the first call and drops calls for the same key until the window expires.",
            detail: "Executes the block immediately when no cooldown window is active for key, then ignores repeated calls for key for seconds.",
            example: "throttle(\"ping\", 0.5) { emit(\"ping\") }",
            insertTemplate: "throttle(\"key\", 0.5) {  }",
            sourceLocation: .languageDoc(topic: "state", section: "Timers")
        ),
    ]

    public static let cancelTimerEntry = LoomDocEntry(
        name: "cancel",
        qualifiedName: "TimerHandle.cancel",
        category: "Timers",
        kind: .action,
        signature: "handle.cancel()",
        access: .public,
        summary: "Cancels a scheduled after, every, debounce, or throttle timer handle.",
        detail: "Stops the timer referenced by handle if still pending or repeating. Safe to call on nil or already-finished handles.",
        example: "clock.cancel()",
        insertTemplate: "cancel()",
        sourceLocation: .languageDoc(topic: "state", section: "Timers")
    )

    public static let builtinTypeEntries: [LoomDocEntry] = [
        LoomDocEntry(name: "string", category: "Types", kind: .type, signature: "type string", summary: "UTF-8 text string value.", example: "state name: string = \"\"", insertTemplate: "string", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "int", category: "Types", kind: .type, signature: "type int", summary: "64-bit signed integer value.", example: "state count: int = 0", insertTemplate: "int", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "double", category: "Types", kind: .type, signature: "type double", summary: "Double-precision floating-point number.", example: "state progress: double = 0.0", insertTemplate: "double", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "number", category: "Types", kind: .type, signature: "type number", summary: "Integer or floating-point numeric value.", example: "func scale(v: number) -> number = v * 2", insertTemplate: "number", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "bool", category: "Types", kind: .type, signature: "type bool", summary: "Boolean true or false value.", example: "state enabled: bool = true", insertTemplate: "bool", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "record", category: "Types", kind: .type, signature: "type record", summary: "Key-value record mapping string keys to Loom values.", example: "state item: record = [\"id\": 1]", insertTemplate: "record", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "value", category: "Types", kind: .type, signature: "type value", summary: "Any Loom runtime value (null, bool, number, string, list, record).", example: "state payload: value = nil", insertTemplate: "value", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "any", category: "Types", kind: .type, signature: "type any", summary: "Accepts any Loom value type without narrowing.", example: "func pass(x: any) -> any = x", insertTemplate: "any", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
    ]

    public static let keywordEntries: [LoomDocEntry] = [
        LoomDocEntry(name: "state", category: "Keywords", kind: .keyword, signature: "state name[: Type] = initial [from library.source()]", summary: "Declares a reactive state slot (the screen's contract with its host).", example: "state count = 0", insertTemplate: "state ", sourceLocation: .languageDoc(topic: "state", section: "Slots")),
        LoomDocEntry(name: "component", category: "Keywords", kind: .keyword, signature: "component Name(param = default) { views }", summary: "Declares a reusable compile-time UI component with optional defaults and slots.", example: "component Badge(text) { Text(text).padding(4) }", insertTemplate: "component ", sourceLocation: .languageDoc(topic: "language", section: "Components and slots")),
        LoomDocEntry(name: "func", category: "Keywords", kind: .keyword, signature: "func name(a, b) -> Type = expr", summary: "Declares a pure top-level helper function compiled to VM bytecode.", example: "func double(n: int) -> int = n * 2", insertTemplate: "func ", sourceLocation: .languageDoc(topic: "language", section: "Functions")),
        LoomDocEntry(name: "import", category: "Keywords", kind: .keyword, signature: "import library | import [alias from] \"./file.loom\"", summary: "Imports a declared host library or a relative .loom module, optionally under a namespace.", example: "import cards from \"./cards.loom\"", insertTemplate: "import ", sourceLocation: .languageDoc(topic: "language", section: "Document modules")),
        LoomDocEntry(name: "on", category: "Keywords", kind: .keyword, signature: "on eventName(params) { actions }", summary: "Declares a host reply or lifecycle event handler.", example: "on primary() { ui.done() }", insertTemplate: "on ", sourceLocation: .languageDoc(topic: "state", section: "Functions and handlers")),
        LoomDocEntry(name: "meta", category: "Keywords", kind: .keyword, signature: "meta key = constant", summary: "Declares screen presentation metadata read by the host.", example: "meta presentation = \"modal\"", insertTemplate: "meta ", sourceLocation: .languageDoc(topic: "screens", section: "Screen metadata")),
        LoomDocEntry(name: "requires", category: "Keywords", kind: .keyword, signature: "requires account, slot, …", summary: "Declares what the opener must supply: an account, or a value for one of the document's state slots.", example: "requires account, peerId", insertTemplate: "requires ", sourceLocation: .languageDoc(topic: "screens", section: "Opening a screen")),
        LoomDocEntry(name: "title", category: "Keywords", kind: .keyword, signature: "title \"Localization.Key\"", summary: "Sets the screen's title string or localization key.", example: "title \"Settings\"", insertTemplate: "title \"\"", sourceLocation: .languageDoc(topic: "language", section: "File structure")),
        LoomDocEntry(name: "type", category: "Keywords", kind: .keyword, signature: "type Name { field: Type, ... }", summary: "Declares a typed record schema for compile-time field checking and completion.", example: "type Message { id: string, text: string }", insertTemplate: "type ", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "enum", category: "Keywords", kind: .keyword, signature: "enum Name { caseA, caseB }", summary: "Declares a payload-free string enumeration type.", example: "enum Tab { all, unread }", insertTemplate: "enum ", sourceLocation: .languageDoc(topic: "language", section: "Typed records and enums")),
        LoomDocEntry(name: "slot", category: "Keywords", kind: .keyword, signature: "slot name(args) { fallback }", summary: "Declares or fills a named content slot inside a component.", example: "slot header { Text(\"Title\") }", insertTemplate: "slot ", sourceLocation: .languageDoc(topic: "language", section: "Components and slots")),
        LoomDocEntry(name: "content", category: "Keywords", kind: .keyword, signature: "content", summary: "Places the caller's trailing view block inside a component body.", example: "VStack { content }", insertTemplate: "content", sourceLocation: .languageDoc(topic: "language", section: "Components and slots")),
        LoomDocEntry(name: "if", category: "Keywords", kind: .keyword, signature: "if condition { ... } else { ... }", summary: "Conditional view or action branch.", example: "if visible { Text(\"Shown\") }", insertTemplate: "if ", sourceLocation: .languageDoc(topic: "lists", section: "Loops and keys")),
        LoomDocEntry(name: "else", category: "Keywords", kind: .keyword, signature: "else { ... }", summary: "Fallback branch for an if condition.", example: "if on { Text(\"On\") } else { Text(\"Off\") }", insertTemplate: "else ", sourceLocation: .languageDoc(topic: "lists", section: "Loops and keys")),
        LoomDocEntry(name: "for", category: "Keywords", kind: .keyword, signature: "for item, index in list key item.id { ... }", summary: "Iterates over a list or record in a view block with optional stable key.", example: "for item in items key item.id { Text(item.title) }", insertTemplate: "for ", sourceLocation: .languageDoc(topic: "lists", section: "Loops and keys")),
        LoomDocEntry(name: "inline", category: "Keywords", kind: .keyword, signature: "inline for item, index in [ ... ] { ... }", summary: "Repeats a view block once per item of a list literal when compiling, so conditions on the item fold and a record field can carry a $binding.", example: "inline for r in rows { if r.kind == \"switch\" { SwitchRow(title: r.title, on: r.on, id: r.id) } }", insertTemplate: "inline for ", sourceLocation: .languageDoc(topic: "lists", section: "Loops and keys")),
        LoomDocEntry(name: "in", category: "Keywords", kind: .keyword, signature: "for item in collection { ... }", summary: "Separates the loop variable from the collection in a for loop.", insertTemplate: "in ", sourceLocation: .languageDoc(topic: "lists", section: "Loops and keys")),
        LoomDocEntry(name: "key", category: "Keywords", kind: .keyword, signature: "key expr", summary: "Gives each row in a for loop a stable identity for diffing, animations and anchors.", example: "for row in rows key row.id { Row(row) }", insertTemplate: "key ", sourceLocation: .languageDoc(topic: "lists", section: "Loops and keys")),
        LoomDocEntry(name: "from", category: "Keywords", kind: .keyword, signature: "state x = initial from library.source()", summary: "Binds a state slot to a live or one-shot library source.", example: "state now = 0 from time.now(1000)", insertTemplate: "from ", sourceLocation: .languageDoc(topic: "state", section: "Sources")),
        LoomDocEntry(name: "let", category: "Keywords", kind: .keyword, signature: "let name = expr", summary: "Declares an immutable local value (or top-level constant).", example: "let title = trim(raw)", insertTemplate: "let ", sourceLocation: .languageDoc(topic: "language", section: "Locals")),
        LoomDocEntry(name: "var", category: "Keywords", kind: .keyword, signature: "var name = expr", summary: "Declares a mutable local variable inside an action block.", example: "var total = 0", insertTemplate: "var ", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "emit", category: "Keywords", kind: .keyword, signature: "emit(event: string, args...)", parameters: [p("event", "string", summary: "Event name sent to the host."), p("args", "any", optional: true, summary: "Optional payload arguments.")], summary: "Sends an event and arguments to the host screen.", example: "emit(\"open\", item.id)", insertTemplate: "emit(\"\")", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "withAnimation", category: "Keywords", kind: .keyword, signature: "withAnimation(duration?: number) { actions }", parameters: [p("duration", "number", defaultValue: "0.25", optional: true, summary: "Animation duration in seconds.")], summary: "Animates layout and property changes produced by the action block.", example: "withAnimation(0.25) { expanded.toggle() }", insertTemplate: "withAnimation {  }", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "async", category: "Keywords", kind: .keyword, signature: "async func name(params) { actions }", summary: "Declares a reusable action helper that can suspend.", example: "async func pause() { await time.sleep(500) }", insertTemplate: "async func ", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "await", category: "Keywords", kind: .keyword, signature: "await[(timeout: seconds)] function(...)", parameters: [p("timeout", "number", optional: true, summary: "Timeout in seconds.")], summary: "Suspends the current action until an async call completes.", example: "let ok = await(timeout: 2) time.sleep(500)", insertTemplate: "await ", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "try", category: "Keywords", kind: .keyword, signature: "try { actions } catch [error] { actions }", summary: "Handles failure from an awaited call.", insertTemplate: "try {  } catch {  }", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "catch", category: "Keywords", kind: .keyword, signature: "catch [error] { actions }", summary: "Runs when an awaited call in the try block fails.", insertTemplate: "catch {  }", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "exclusive", category: "Keywords", kind: .keyword, signature: "exclusive on event(params) { actions }", summary: "Ignores re-entry while the previous invocation of this handler is running.", insertTemplate: "exclusive on ", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "return", category: "Keywords", kind: .keyword, signature: "return [value]", summary: "Exits a function or action and optionally yields a value.", insertTemplate: "return ", sourceLocation: .languageDoc(topic: "state", section: "Actions")),
        LoomDocEntry(name: "true", category: "Keywords", kind: .keyword, signature: "true: bool", summary: "Boolean literal true.", insertTemplate: "true"),
        LoomDocEntry(name: "false", category: "Keywords", kind: .keyword, signature: "false: bool", summary: "Boolean literal false.", insertTemplate: "false"),
        LoomDocEntry(name: "nil", category: "Keywords", kind: .keyword, signature: "nil", summary: "Null / absent value literal.", insertTemplate: "nil"),
        LoomDocEntry(name: "shader", category: "Keywords", kind: .keyword, signature: "shader name \"\"\" ... \"\"\"", summary: "Declares a custom Metal shader function in the document.", insertTemplate: "shader ", sourceLocation: .languageDoc(topic: "shaders", section: "Shaders")),
        LoomDocEntry(name: "voxels", category: "Keywords", kind: .keyword, signature: "voxels name(palette:, size:, data:, scale:)", summary: "Declares a reusable 3D voxel model at the top level.", insertTemplate: "voxels ", sourceLocation: .languageDoc(topic: "scene3d", section: "3D scenes (Loom3D)")),
        LoomDocEntry(name: "pixels", category: "Keywords", kind: .keyword, signature: "pixels name(palette:, size:, data:)", summary: "Declares indexed pixel art at the top level, usable as a tileset or sprite atlas by name.", insertTemplate: "pixels ", sourceLocation: .languageDoc(topic: "game", section: "Game core (Loom2D and Loom3D)")),
        LoomDocEntry(name: "tilemap", category: "Keywords", kind: .keyword, signature: "tilemap name(tileset:, tile:, legend:, collision:, triggers:, markers:, data: | layers:) | tilemap name(tiled:)", summary: "Declares a 2D tile map from character rows or a Tiled .tmj map; place it with Tilemap(name) inside Physics.", insertTemplate: "tilemap ", sourceLocation: .languageDoc(topic: "game", section: "Game core (Loom2D and Loom3D)")),
        LoomDocEntry(name: "spritesheet", category: "Keywords", kind: .keyword, signature: "spritesheet name(image:, frame:, columns:, clips:)", summary: "Declares a sprite sheet with named clips (frames, fps, loop, next, events); show it with Sprite(name).", insertTemplate: "spritesheet ", sourceLocation: .languageDoc(topic: "game", section: "Game core (Loom2D and Loom3D)")),
    ]

    private static let viewSpecs: [Spec] = [
        Spec("VStack", "VStack(spacing?: number, alignment?: .leading|.center|.trailing) { views }", [p("spacing", "number", optional: true), p("alignment", ".leading|.center|.trailing", optional: true)], summary: "Arranges child views in a vertical stack.", example: "VStack(spacing: 8, alignment: .leading) {\n    Text(\"Title\")\n}", section: "Layout"),
        Spec("HStack", "HStack(spacing?: number, alignment?: .top|.center|.bottom|.firstBaseline) { views }", [p("spacing", "number", optional: true), p("alignment", ".top|.center|.bottom|.firstBaseline", optional: true)], summary: "Arranges child views in a horizontal stack.", example: "HStack(spacing: 8) {\n    Image(\"next\")\n    Text(\"Details\")\n}", section: "Layout"),
        Spec("ZStack", "ZStack(alignment?: Alignment) { views }", [p("alignment", "Alignment", optional: true)], summary: "Overlays child views on top of each other.", example: "ZStack(alignment: .center) {\n    Rect().fill(.card)\n    Text(\"Overlay\")\n}", section: "Layout"),
        Spec("ScrollView", "ScrollView(axis?: .vertical|.horizontal, anchor?: .bottom, offset?: $binding, reveal?: string, wheel?: \"horizontal\") { views }", [p("axis", ".vertical|.horizontal", defaultValue: ".vertical", optional: true), p("anchor", ".bottom", optional: true), p("offset", "$binding", optional: true), p("reveal", "string", optional: true), p("wheel", "\"horizontal\"", optional: true)], summary: "Scrollable container with pixel-snapped offsets and culling; offset: $y writes its scroll offset into state, scroll.to(id, edge) scrolls it from an action.", example: "ScrollView {\n    VStack { ... }\n}", section: "Layout"),
        Spec("Pager", "Pager(selection: $int) { pages }", [p("selection", "$int", summary: "Two-way bound page index.")], summary: "Horizontal paged container keeping each page's own scroll position.", example: "Pager(selection: $page) {\n    PageOne()\n    PageTwo()\n}", section: "Layout"),
        Spec("List", "List(axis?: .vertical|.horizontal, spacing?: number) { for ... }", [p("axis", ".vertical|.horizontal", optional: true), p("spacing", "number", optional: true)], summary: "Lazy virtualised list that realises only rows near the viewport.", example: "ScrollView {\n    List(spacing: 0) {\n        for item in items key item.id { Row(item) }\n    }\n}", section: "Layout"),
        Spec("LazyGrid", "LazyGrid(columns?: int, spacing?: number, rowSpacing?: number, minCellWidth?: number, cellHeight?: number) { for ... }", [p("columns", "int", optional: true), p("spacing", "number", optional: true), p("rowSpacing", "number", optional: true), p("minCellWidth", "number", optional: true), p("cellHeight", "number", optional: true)], summary: "Lazy keyed multi-column grid with viewport realisation and animations.", example: "LazyGrid(columns: 3, spacing: 8) {\n    for item in items key item.id { Tile(item) }\n}", section: "Layout"),
        Spec("Grid", "Grid(columns: int, spacing?: number) { views }", [p("columns", "int"), p("spacing", "number", optional: true)], summary: "Eager grid with N equal columns.", example: "Grid(columns: 2, spacing: 8) { ... }", section: "Layout"),
        Spec("Wrap", "Wrap(spacing?: number) { views }", [p("spacing", "number", optional: true)], summary: "Flow container that wraps children onto multiple rows.", example: "Wrap(spacing: 6) { ... }", section: "Layout"),
        Spec("Group", "Group { views }", [], summary: "Groups children without creating its own layout box or layer.", example: "Group {\n    Text(\"A\")\n    Text(\"B\")\n}", section: "Layout"),
        Spec("ViewThatFits", "ViewThatFits { views }", [], summary: "Renders the first child whose width fits the proposed width.", example: "ViewThatFits {\n    HStack { ... }\n    VStack { ... }\n}", section: "Layout"),
        Spec("Spacer", "Spacer()", [], summary: "Flexible space that expands to fill remaining space in a stack.", example: "HStack { Text(\"Left\"); Spacer(); Text(\"Right\") }", insert: "Spacer()", section: "Layout"),
        Spec("Divider", "Divider()", [], summary: "One-pixel horizontal separator line using the separator theme colour.", example: "Divider()", insert: "Divider()", section: "Layout"),
        Spec("Text", "Text(text: string) | Text(spans: [record]) | Text { Span(...) }", [p("text", "string", summary: "Text content with optional \\(expr) interpolation.")], summary: "Displays text with theme font/colour inheritance, markdown, spans, and counters.", example: "Text(\"Hello \\(name)\").font(.headline).color(.text)", insert: "Text(\"\")", section: "Text"),
        Spec("Span", "Span(text: string)", [p("text", "string")], summary: "Styled text run inside a Text { ... } paragraph.", example: "Text { Span(\"Copy \"); Span(\"code\").code().bold() }", insert: "Span(\"\")", section: "Text"),
        Spec("Image", "Image(name: string)", [p("name", "string", summary: "Theme image name, SF Symbol, or a key the host's image source owns (avatar:<id>, photo:<id>).")], summary: "Displays a theme image, SF Symbol, or async image source.", example: "Image(\"icon.settingsPrivacy\").frame(width: 24, height: 24)", insert: "Image(\"\")", section: "Media"),
        Spec("Rect", "Rect()", [], summary: "Rectangle shape filled with .fill/.background and rounded with .cornerRadius.", example: "Rect().fill(.accent).frame(width: 80, height: 32).cornerRadius(8)", insert: "Rect()", section: "Visuals"),
        Spec("Circle", "Circle()", [], summary: "Circle shape filled with .fill/.background.", example: "Circle().fill(.accent).frame(width: 12, height: 12)", insert: "Circle()", section: "Visuals"),
        Spec("Path", "Path(data: string)", [p("data", "string", summary: "SVG path commands (M L H V C S Q T A Z).")], summary: "Vector path scaled to its frame, filled with .fill and stroked with .border.", example: "Path(\"M0 0 L10 0 L5 8 Z\").fill(.accent).frame(width: 12, height: 10)", insert: "Path(\"\")", section: "Visuals"),
        Spec("Svg", "Svg(source: string)", [p("source", "string", summary: "Inline <svg> markup or relative .svg file name.")], summary: "Compile-time parsed SVG vector drawing supporting .color(.token) currentColor.", example: "Svg(\"<svg viewBox=\\\"0 0 24 24\\\">...</svg>\").frame(width: 24, height: 24)", insert: "Svg(\"\")", section: "Visuals"),
        Spec("MetalView", "MetalView(shader: string, args..., animated?: bool)", [p("shader", "string"), p("animated", "bool", optional: true)], summary: "Rectangle whose pixels are generated by a Metal fill shader.", example: "MetalView(\"aurora\", \"accent\", \"pink\", animated: true).frame(height: 160)", insert: "MetalView(\"\")", section: "Visuals"),
        Spec("Particles", "Particles(file?: string, birthRate?: number, ...)", [p("birthRate", "number", optional: true)], summary: "Core Animation or SpriteKit particle emitter filling its frame.", example: "Particles(birthRate: 30, velocity: 80).frame(height: 120)", section: "Visuals"),
        Spec("Media", "Media(source: string, state?: record)", [p("source", "string", summary: "Host media identifier (lottie:..., lottie:data:<id> for bytes registered with LoomMediaData, sticker:..., emoji:...) or a child document the host registered."), p("state", "record", optional: true, summary: "Fields written into a child document's state slots.")], summary: "Hosts animated native media such as Lottie animations, stickers, custom views, or a child document with its own runtime.", example: "Media(\"lottie:freeze_duck\").frame(width: 100, height: 100)", insert: "Media(\"\")", section: "Media"),
        Spec("Button", "Button(title: string) { actions } | Button { label }.onTap { actions }", [p("title", "string", optional: true)], summary: "Tappable button control with keyboard focus activation.", example: "Button(\"Save\") { emit(\"save\") }", insert: "Button(\"\") {  }", section: "Controls"),
        Spec("Toggle", "Toggle(isOn: $bool)", [p("isOn", "$bool", summary: "Bound boolean state slot.")], summary: "On/off switch control with spring physics and native SwitchView hosting.", example: "Toggle(isOn: $enabled)", insert: "Toggle(isOn: $)", section: "Controls"),
        Spec("TextField", "TextField(placeholder?: string, text: $string)", [p("placeholder", "string", optional: true), p("text", "$string")], summary: "Native single- or multi-line text input field with optional .allow, .rich, .prefix, .suffix.", example: "TextField(\"Name\", text: $name)", insert: "TextField(\"\", text: $)", section: "Controls"),
        Spec("SearchField", "SearchField(placeholder?: string, text: $string)", [p("placeholder", "string", optional: true), p("text", "$string")], summary: "Native search field with focus animation, clear button and Escape handling.", example: "SearchField(\"Search\", text: $query)", insert: "SearchField(\"\", text: $)", section: "Controls"),
        Spec("TokenField", "TokenField(placeholder?: string, text: $string, tokens: [record], failed?: [any])", [p("placeholder", "string", optional: true), p("text", "$string"), p("tokens", "[record]"), p("failed", "[any]", optional: true)], summary: "Tokenised search input showing removable chips alongside typed text.", example: "TokenField(\"Add\", text: $query, tokens: selected).onRemove { ... }", insert: "TokenField(\"\", text: $, tokens: )", section: "Controls"),
        Spec("Slider", "Slider(value: $number, min?: number, max?: number, step?: number, lineWidth?: number, vertical?: bool)", [p("value", "$number"), p("min", "number", defaultValue: "0", optional: true), p("max", "number", defaultValue: "1", optional: true), p("step", "number", optional: true)], summary: "Continuous value slider supporting plain, linear progress, knob, and vertical styles.", example: "Slider(value: $volume, min: 0, max: 1)", insert: "Slider(value: $)", section: "Controls"),
        Spec("StepSlider", "StepSlider(value: int, steps: [any], markers?: [number])", [p("value", "int"), p("steps", "[any]"), p("markers", "[number]", optional: true)], summary: "Discrete stepped slider with optional step titles and markers.", example: "StepSlider(value: sizeIndex, steps: [\"Small\", \"Medium\", \"Large\"])", insert: "StepSlider(value: , steps: [])", section: "Controls"),
        Spec("Segments", "Segments(titles: [string | record], selected: int, compact?: bool, position?: number, overlapping?: bool, fit?: bool, glassSize?: string)", [p("titles", "[string | record]"), p("selected", "int"), p("compact", "bool", optional: true), p("position", "number", optional: true), p("overlapping", "bool", optional: true, summary: "Use intrinsic overlapping tabs with individual accessibility radio buttons."), p("fit", "bool", optional: true, summary: "As wide as the titles (each + 32, plus 6), up to the space it gets, then it scrolls; no 68 pt minimum."), p("glassSize", "string", optional: true, summary: "Native macOS toolbar glass segmented control: \"xl\", \"large\" or \"regular\" (36, 28 or 24 pt). Native layout, platter glass, white pill, lifted lens with LIFT/DROP/MOVE springs, drag and selection on mouse-up; Metal glass only (TG_LOOM_METAL_GLASS=1), else the standard control at the native size.")], summary: "Liquid-glass segmented control with sliding pill and spring transitions. A record title takes an icon image name (`icon`) or a list of them (`icons`) drawn 18 pt after the title.", example: "Segments(titles: [\"All\", \"Unread\"], selected: tab).onChange { tab = newValue }", insert: "Segments(titles: [], selected: )", section: "Controls"),
        Spec("Progress", "Progress(value: number)", [p("value", "number", summary: "Progress fraction in 0…1.")], summary: "Horizontal 0…1 progress bar.", example: "Progress(0.65).frame(height: 4)", insert: "Progress()", section: "Controls"),
        Spec("Spinner", "Spinner()", [], summary: "12-fin Core Animation activity indicator.", example: "Spinner().color(.secondary)", insert: "Spinner()", section: "Controls"),
        Spec("RadialProgress", "RadialProgress(state: string, progress?: number)", [p("state", "string", summary: "remote, fetching, impossible, play, success, icon, or none."), p("progress", "number", optional: true)], summary: "Circular download/media progress indicator with animated glyph transitions.", example: "RadialProgress(\"fetching\", progress: p)", insert: "RadialProgress(\"fetching\", progress: )", section: "Controls"),
        Spec("InfiniteProgress", "InfiniteProgress(progress: number?, lineWidth?: number, inset?: number)", [p("progress", "number?"), p("lineWidth", "number", optional: true), p("inset", "number", optional: true)], summary: "Indeterminate spinning arc or determinate circular progress ring.", example: "InfiniteProgress(nil).color(.accent)", insert: "InfiniteProgress(nil)", section: "Controls"),
        Spec("VoiceBlob", "VoiceBlob(level: number, max?: number, animated?: bool, blobs?: [[number]])", [p("level", "number"), p("max", "number", optional: true), p("animated", "bool", optional: true), p("blobs", "[[number]]", optional: true)], summary: "Animated audio-reactive concentric speaking rings.", example: "VoiceBlob(level: audioLevel, animated: recording).color(.accent)", insert: "VoiceBlob(level: )", section: "Visuals"),
        Spec("GlassWave", "GlassWave(level: number, max?: number, crests?: int, amplitude?: number, travel?: number, rest?: number, colors?: [color], flat?: bool, animated?: bool, seed?: int, disc?: number)", [p("level", "number"), p("max", "number", defaultValue: "1.5", optional: true), p("crests", "int", defaultValue: "3", optional: true), p("amplitude", "number", defaultValue: "20", optional: true), p("travel", "number", defaultValue: "16", optional: true), p("rest", "number", defaultValue: "35", optional: true), p("colors", "[color]", optional: true), p("flat", "bool", defaultValue: "false", optional: true), p("animated", "bool", defaultValue: "true", optional: true), p("seed", "int", optional: true), p("disc", "number", optional: true)], summary: "A capsule bar whose bottom edge runs in audio-reactive waves, of liquid glass where the system has it.", example: "GlassWave(level: audioLevel, colors: [\"#33c659\", \"#0078ff\"])", insert: "GlassWave(level: )", section: "Visuals"),
        Spec("StoryRing", "StoryRing(count: number, unseen: number, active?: bool, close?: bool, live?: bool, rounded?: bool, colors?: [color], closeColors?: [color], liveColors?: [color], seen?: [color], lineWidth?: number, seenWidth?: number, spacing?: number, loading?: bool, loadingColors?: [color], upload?: number)", [p("count", "number", summary: "Stories in the ring; 2 to 49 draw one segment each."), p("unseen", "number", summary: "Unseen stories, drawn as the last segments."), p("active", "bool", optional: true, summary: "The ring has unseen stories (default unseen > 0): active colours and lineWidth."), p("close", "bool", optional: true, summary: "Unseen close-friends stories: closeColors."), p("live", "bool", optional: true, summary: "A live story: liveColors, never segmented."), p("rounded", "bool", optional: true, summary: "Forum shape: a rounded square, never segmented."), p("colors", "[color]", optional: true), p("closeColors", "[color]", optional: true), p("liveColors", "[color]", optional: true), p("seen", "[color]", optional: true), p("lineWidth", "number", optional: true), p("seenWidth", "number", optional: true), p("spacing", "number", optional: true, summary: "Segment gap fraction 0…1 (the gap is 3 pt times it)."), p("loading", "bool", optional: true, summary: "The story viewer is opening: rotating dashes."), p("loadingColors", "[color]", optional: true, summary: "The loading dashes in these colours instead of the defaults."), p("upload", "number", optional: true, summary: "Upload progress 0…1 drawn as a rotating arc.")], summary: "The AvatarUI story ring around an avatar: seen and unseen segments with vertical gradients, the loading dashes and upload arc.", example: "StoryRing(count: 3, unseen: 1).frame(width: 120, height: 120)", insert: "StoryRing(count: , unseen: )", section: "Visuals"),
        Spec("PieChart", "PieChart(items: [record], text?: string)", [p("items", "[record]"), p("text", "string", optional: true)], summary: "Interactive radial-gradient annulus pie chart with hover badges.", example: "PieChart(segments, text: totalText)", insert: "PieChart()", section: "Visuals"),
        Spec("FireTimer", "FireTimer(deadline: number, timeout: number, colors?: [string], disc?: number, paused?: bool)", [p("deadline", "number"), p("timeout", "number"), p("colors", "[string]", optional: true), p("disc", "number", optional: true), p("paused", "bool", optional: true)], summary: "Countdown ring with Core Animation spark emitter.", example: "FireTimer(deadline: expiresAt, timeout: 3600)", insert: "FireTimer(deadline: , timeout: )", section: "Controls"),
        Spec("TimePicker", "TimePicker(time: record)", [p("time", "record", summary: "Record with hours, minutes, and optional seconds.")], summary: "Keyboard-editable hours/minutes/seconds picker field.", example: "TimePicker(time: selectedTime).onChange { selectedTime = newValue }", insert: "TimePicker(time: )", section: "Controls"),
        Spec("ColorPicker", "ColorPicker(color: string)", [p("color", "string", summary: "Hex colour string such as #2481cc.")], summary: "Interactive HSB hue/saturation/brightness colour picker.", example: "ColorPicker(color: hex).onChange { hex = newValue }", insert: "ColorPicker(color: )", section: "Controls"),
        Spec("CodeField", "CodeField(count: int, code: $string)", [p("count", "int"), p("code", "$string")], summary: "Digit-by-digit verification code entry field.", example: "CodeField(count: 5, code: $code).onTap { submit() }", insert: "CodeField(count: 5, code: $)", section: "Controls"),
        Spec("KeyEntry", "KeyEntry(text: string, selection: [int])", [p("text", "string", summary: "The entry's text: what VoiceOver reads and what Copy takes from."), p("selection", "[int]", summary: "[start, end] in characters; equal ends are a caret.")], summary: "An invisible focusable entry for a document-drawn field: typed characters, editing and caret keys, paste, clicks and VoiceOver edits arrive in .onChange as records, Return runs .onTap and Copy copies the selected text. The document applies every edit and draws the text and caret itself.", example: "KeyEntry(text: amount, selection: sel).id(\"amount\").onChange { edit(newValue) }.onTap { submit() }", insert: "KeyEntry(text: , selection: [0, 0])", section: "Controls"),
        Spec("Physics", "Physics(gravity?: [number], bounds?: bool, scale?: number, paused?: bool) { views }", physicsParameters("Physics", existing: [p("gravity", "[number]", defaultValue: "[0, 1500]", optional: true), p("bounds", "bool", defaultValue: "true", optional: true), p("scale", "number", defaultValue: "50", optional: true), p("paused", "bool", defaultValue: "false", optional: true)]), summary: "Simulates rigid and deformable .body elements inside a Loom2D container.", example: "Physics(gravity: [0, 1500]) {\n    Circle().frame(width: 40, height: 40).body(.dynamic)\n}", section: "Physics"),
        Spec("Scene3D", "Scene3D(camera?: Camera, perspective?: number, background?: string, fog?: [number], shadows?: bool, linear?: bool, ticks?: bool) { nodes }", physicsParameters("Scene3D", existing: [p("camera", "Camera", optional: true), p("perspective", "number", optional: true), p("background", "string", optional: true), p("fog", "[number]", optional: true), p("shadows", "bool", optional: true), p("linear", "bool", defaultValue: "false", optional: true, summary: "Lights and blends in linear light, for glossy objects and emitters."), p("ticks", "bool", defaultValue: "true", optional: true, summary: "Turns `on tick` off while the scene needs no script.")]), summary: "3D transform container or Metal-rendered 3D scene (Loom3D).", example: "Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10])) {\n    Mesh(.box).color(\"#3e88f7\")\n}.frame(height: 360)", section: "3D"),
        Spec("Mesh", "Mesh(shape: .box|.sphere|.plane|.cylinder)", [p("shape", ".box|.sphere|.plane|.cylinder")], summary: "Unit 3D primitive mesh inside Scene3D.", example: "Mesh(.sphere).size([2, 2, 2]).material(.pbr(\"#3e88f7\", roughness: 0.4))", insert: "Mesh()", section: "3D"),
        Spec("Light", "Light(kind: .ambient|.directional|.point, color?: string, intensity?: number)", [p("kind", ".ambient|.directional|.point"), p("color", "string", optional: true), p("intensity", "number", optional: true)], summary: "3D light source inside Scene3D.", example: "Light(.directional, intensity: 0.9, direction: [-0.4, -1, -0.5])", insert: "Light()", section: "3D"),
        Spec("Particles3D", "Particles3D(count:, follow: \"camera\"|\"node\", at:, area:, velocity:, gravity:, wind:, drag:, wander:, life:, cycle:, size:, stretch:, color:, glyphs:, spin:, collide:, bounce:, splash:, rings:, farFade:, lit:, seed:)", [p("count", "number"), p("follow", "string", optional: true), p("area", "[w, h, d]", optional: true), p("velocity", "[x, y, z] | [[min], [max]]", optional: true), p("gravity", "number | [x, y, z]", optional: true), p("life", "number | [min, max]", optional: true), p("glyphs", "string", optional: true), p("stretch", "number", optional: true), p("collide", "bool", optional: true), p("splash", "string | record", optional: true)], summary: "GPU glyph particles with closed-form motion (velocity, gravity, wind, drag, wander), lifetimes, size and colour over life, streaks along velocity, ground collision with splashes or bounces and rings on water; no CPU work per particle. The weather module builds rain, snow, hail, debris, meteors and more from it.", example: "Particles3D(count: 4000, follow: \"camera\", area: [40, 2, 40], at: [0, 14, 0], velocity: [0, -10, 0], life: 3, glyphs: \"|\", stretch: 0.035, collide: true, splash: \".,'\")", insert: "Particles3D(count: 500)", section: "3D"),
        Spec("Emitter3D", "Emitter3D(image: string, frames:, fps:, rate:, life:, velocity:, direction:, across:, spread:, area:, from:, gravity:, fields:, size:, sizeCurve:, color:, variation:, colorCurve:, opacityCurve:, intensity:, angle:, stretch:, facing:, blend:, warmUp:, speed:, seed:)", [p("image", "string", summary: "A picture of the theme; app documents only."), p("rate", "number", defaultValue: "10", optional: true, summary: "Particles a second."), p("life", "number | [min, max]", defaultValue: "1", optional: true), p("velocity", "number | [min, max]", defaultValue: "1", optional: true), p("direction", "[x, y, z] | \"random\"", defaultValue: "[0, 1, 0]", optional: true), p("spread", "number", defaultValue: "0", optional: true, summary: "Degrees of the cone."), p("area", "[w, h, d]", optional: true), p("size", "number | [min, max]", defaultValue: "0.1", optional: true, summary: "Half of the picture's side."), p("blend", "\"alpha\" | \"additive\"", optional: true), p("warmUp", "number", defaultValue: "0", optional: true)], summary: "Throws picture particles with curves over their life, gravity and vortex fields; for sparkles, confetti and streaks.", example: "Emitter3D(image: \"spark.png\", rate: 40, life: [2, 3], direction: \"random\", size: 0.1, blend: \"additive\", warmUp: 3)", insert: "Emitter3D(image: \"\")", section: "3D"),
        Spec("GlyphGrass", "GlyphGrass(area: [w, d], density?:, glyphs?:, colors?:, height?:, sway?:, patches?:, seed?:, holes?:, paths?:)", [p("area", "[number]"), p("density", "number", defaultValue: "8", optional: true), p("glyphs", "string", defaultValue: "\"/\\\\|\"", optional: true), p("colors", "[color]", optional: true), p("height", "number", defaultValue: "0.35", optional: true), p("sway", "number", defaultValue: "1", optional: true), p("patches", "number", defaultValue: "0.35", optional: true), p("seed", "number", optional: true), p("holes", "[[x, z, r]]", optional: true), p("paths", "[[x0, z0, x1, z1, width]]", optional: true)], summary: "Rooted, camera-facing glyph cards (grass, reeds) scattered over an area in patches, with clear holes and paths, swaying on the GPU.", example: "GlyphGrass(area: [30, 30], density: 10, colors: [\"#4a8a5f\", \"#6fa36a\"], paths: [[-15, 0, 15, 2, 1.6]])", insert: "GlyphGrass(area: [10, 10])", section: "3D"),
        Spec("NavGrid", "NavGrid(id: string, origin?: [x, z], size: [w, d], cell?:, blocked?:, open?:)", [p("id", "string"), p("origin", "[number]", defaultValue: "[0, 0]", optional: true), p("size", "[number]"), p("cell", "number", defaultValue: "0.5", optional: true), p("blocked", "[[number]]", optional: true), p("open", "[[number]]", optional: true)], summary: "An invisible walking grid over the ground for g3d.path, g3d.reachable and g3d.nearestFree: blocked shapes ([x, z, r] circles, [x, z, w, d] boxes, [x, z, w, d, degrees] turned boxes) and open shapes cut back through them; changed shapes rebuild only nearby cells.", example: "NavGrid(\"farm\", origin: [-30, -30], size: [60, 60], cell: 0.5, blocked: [[0, 0, 4, 3], [6, 2, 0.4]])", insert: "NavGrid(\"\", size: [20, 20])", section: "3D"),
        Spec("Terrain", "Terrain(size:, cell:, height:, style:, step:, colors:, steep:)", [p("size", "[number]", optional: true), p("cell", "number", defaultValue: "1", optional: true), p("height", ".noise|.flat|.grid", optional: true), p("style", ".smooth|.blocks", defaultValue: ".smooth", optional: true), p("step", "number", optional: true), p("colors", "[[height, color]]", optional: true), p("steep", "color", optional: true)], summary: "Draws a chunked heightfield with interpolated slopes or stepped columns. A body3d on terrain is static.", example: "Terrain(size: [32, 32], height: .noise(seed: 7, amplitude: 3, scale: 12, octaves: 3))", section: "3D"),
        Spec("Voxels", "Voxels(name: string) | Voxels(palette:, size:, data:, scale:)", [p("name", "string")], summary: "Places a greedy-meshed 3D voxel model inside Scene3D.", example: "Voxels(\"hopper\").position([0, 0, 0])", insert: "Voxels(\"\")", section: "3D"),
        Spec("Tilemap", "Tilemap(name: string, scale?: number, layer?: string, collidesWith?: [string], friction?: number, draw?: [string], collide?: bool)", physicsParameters("Tilemap", existing: [p("name", "string", summary: "A tilemap declaration.")]), summary: "Draws a tilemap declaration inside Physics in culled, cached 16×16 chunks and adds its merged tile colliders, one-way platforms and triggers.", example: "Tilemap(\"level\", scale: 2, layer: \"ground\")", insert: "Tilemap(\"\")", section: "Game core (Loom2D and Loom3D)"),
        Spec("Sprite", "Sprite(sheet: string, clip?: string, flip?: bool, speed?: number, playing?: bool, scale?: number)", physicsParameters("Sprite", existing: [p("sheet", "string", summary: "A spritesheet declaration.")]), summary: "Shows a spritesheet clip; with .body(.platformer) and no clip it follows the controller state.", example: "Sprite(\"hero\").body(.platformer).id(\"hero\")", insert: "Sprite(\"\")", section: "Game core (Loom2D and Loom3D)"),
        Spec("Model", "Model(asset: string, color?: string, material?: Material) { attachments? }", [p("asset", "string"), p("color", "string", optional: true), p("material", "Material", optional: true)], summary: "Places an imported 3D model (glTF/GLB, USDZ, OBJ) with optional GPU skeletal animation inside Scene3D.", example: "Model(\"hero.usdz\").play(\"run\", loop: true, blend: 0.2)", insert: "Model(\"\")", section: "3D"),
        Spec("Panel3D", "Panel3D(mode?: .layers|.texture, width?: number, depth?: .auto|.front|.back, bevel?: number, shade?: number) { views }", [p("mode", ".layers|.texture", defaultValue: ".layers", optional: true), p("width", "number", optional: true), p("depth", ".auto|.front|.back", optional: true), p("bevel", "number", optional: true), p("shade", "number", defaultValue: "1", optional: true)], summary: "Places interactive 2D Loom views inside a 3D scene.", example: "Panel3D(width: 3) { Text(\"HUD\").padding(8) }", section: "3D"),
    ]

    static let valueLabels: [String: String] = Dictionary(uniqueKeysWithValues: modifierSpecs.compactMap { spec in spec.params.first.map { (spec.name, $0.name) } })

    private static let modifierSpecs: [Spec] = [
        Spec("padding", ".padding(all?: number, h?: number, v?: number, top?: number, bottom?: number, leading?: number, trailing?: number)", [p("all", "number", optional: true), p("h", "number", optional: true), p("v", "number", optional: true), p("top", "number", optional: true), p("bottom", "number", optional: true), p("leading", "number", optional: true), p("trailing", "number", optional: true)], summary: "Adds space inside the view's frame.", example: "Text(\"Hi\").padding(h: 12, v: 8)", section: "Layout"),
        Spec("margin", ".margin(all?: number, h?: number, v?: number, top?: number, bottom?: number, leading?: number, trailing?: number)", [p("all", "number", optional: true), p("h", "number", optional: true), p("v", "number", optional: true), p("top", "number", optional: true), p("bottom", "number", optional: true), p("leading", "number", optional: true), p("trailing", "number", optional: true)], summary: "Adds outer spacing outside the view's frame and background.", example: "Card { ... }.margin(h: 20)", section: "Layout"),
        Spec("frame", ".frame(width?: number, height?: number, minWidth?: number, maxWidth?: number, minHeight?: number, maxHeight?: number)", [p("width", "number", optional: true), p("height", "number", optional: true), p("minWidth", "number", optional: true), p("maxWidth", "number", optional: true), p("minHeight", "number", optional: true), p("maxHeight", "number", optional: true)], summary: "Constrains the view's width and height (supports percentages like 50%).", example: "Image(\"next\").frame(width: 24, height: 24)", section: "Layout"),
        Spec("fillWidth", ".fillWidth(alignment?: Alignment)", [p("alignment", "Alignment", optional: true)], summary: "Expands the view to fill all available horizontal space.", example: "VStack { ... }.fillWidth()", insert: "fillWidth()", section: "Layout"),
        Spec("fillHeight", ".fillHeight(alignment?: Alignment)", [p("alignment", "Alignment", optional: true)], summary: "Expands the view to fill all available vertical space.", example: "VStack { ... }.fillHeight()", insert: "fillHeight()", section: "Layout"),
        Spec("grow", ".grow(weight?: number)", [p("weight", "number", defaultValue: "1", optional: true)], summary: "Takes proportional free space inside a stack.", example: "Text(title).grow()", section: "Layout"),
        Spec("align", ".align(alignment: Alignment)", [p("alignment", "Alignment")], summary: "Sets cross-axis alignment on a stack.", example: "VStack { ... }.align(.leading)", section: "Layout"),
        Spec("alignSelf", ".alignSelf(alignment: Alignment)", [p("alignment", "Alignment")], summary: "Overrides the parent stack's alignment for this child only.", example: "Text(time).alignSelf(.trailing)", section: "Layout"),
        Spec("alignsOverflow", ".alignsOverflow(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Places children larger than the stack by its alignment (centred by default) instead of at the top or leading edge.", example: "ZStack { Text(note).frame(maxWidth: 120) }.frame(height: 36).alignsOverflow()", insert: "alignsOverflow()", section: "Layout"),
        Spec("justify", ".justify(mode: .start|.center|.end|.spaceBetween)", [p("mode", ".start|.center|.end|.spaceBetween")], summary: "Controls distribution along a stack's main axis.", example: "HStack { ... }.justify(.spaceBetween)", section: "Layout"),
        Spec("layoutDirection", ".layoutDirection(.leftToRight|.rightToLeft)", [p("direction", ".leftToRight|.rightToLeft")], summary: "Lays the view and its subtree out left to right (numbers, phone fields, code, media timelines, charts) or right to left again inside such a subtree. Only a right-to-left interface mirrors.", example: "HStack { Text(\"+1\"); Text(phone) }.layoutDirection(.leftToRight)", section: "Layout"),
        Spec("flipsForRightToLeft", ".flipsForRightToLeft(on?: bool)", [p("on", "bool", optional: true)], summary: "Mirrors a directional image or icon (back, chevrons, reply, forward, send) in a right-to-left interface.", example: "Image(\"icon.chevron\").flipsForRightToLeft()", section: "Layout"),
        Spec("offset", ".offset(x?: number, y?: number)", [p("x", "number", optional: true), p("y", "number", optional: true)], summary: "Shifts the view visually without changing layout.", example: "Badge().offset(x: 4, y: -4)", section: "Layout"),
        Spec("geometry", ".geometry($binding)", [p("binding", "$binding")], summary: "Writes the view's laid-out size into a state slot as [\"width\": w, \"height\": h] (a ScrollView adds x, y, contentWidth, contentHeight, fromBottom, fromTrailing); a change re-lays out in the same update.", example: "ScrollView { ... }.geometry($size)", insert: "geometry($)", section: "Layout"),
        Spec("aspect", ".aspect(ratio: number)", [p("ratio", "number")], summary: "Fixes width ÷ height aspect ratio.", example: "Rect().aspect(16 / 9)", section: "Layout"),
        Spec("priority", ".priority(value: number)", [p("value", "number")], summary: "Sets layout priority so higher-priority siblings measure first.", example: "Text(title).priority(1)", section: "Layout"),
        Spec("color", ".color(token: ColorToken, opacity?: number) | .color(light:, dark:)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], summary: "Sets foreground colour for text, icons, and strokes.", example: "Text(\"Info\").color(.secondary)", section: "Surface"),
        Spec("foreground", ".foreground(token: ColorToken, opacity?: number)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], summary: "Sets foreground colour (same as .color).", example: "Text(\"Info\").foreground(.accent)", section: "Surface"),
        Spec("background", ".background(token: ColorToken, opacity?: number) | .background(light:, dark:)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], summary: "Fills the view's background with a theme token or hex colour.", example: "Text(\"Tag\").padding(6).background(.accent, opacity: 0.14)", section: "Surface"),
        Spec("fill", ".fill(token: ColorToken, opacity?: number)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], summary: "Fills a shape or container background.", example: "Rect().fill(.surface)", section: "Surface"),
        Spec("tint", ".tint(token: ColorToken, opacity?: number, grey?: bool)", [p("token", "ColorToken"), p("opacity", "number", optional: true), p("grey", "bool", defaultValue: "false", optional: true, summary: "Also tints an Image whose picture has one grey channel.")], summary: "Sets accent tint for controls, progress bars, or SVG templates.", example: "Toggle(isOn: $on).tint(.green)", section: "Surface"),
        Spec("crossfade", ".crossfade(seconds?: number, hosted?: bool)", [p("seconds", "number", defaultValue: "0.2", optional: true), p("hosted", "bool", defaultValue: "false", optional: true, summary: "Also fades an image the host's image source delivers; without it the source decides.")], summary: "Cross-fades an Image when its name changes.", example: "Image(on ? \"call:mute:active\" : \"call:mute:normal\").crossfade(0.2, hosted: true)", insert: "crossfade(0.2)", section: "Surface"),
        Spec("holdsFirst", ".holdsFirst(on?: bool)", [p("on", "bool", defaultValue: "true", optional: true)], summary: "Keeps the first picture the host's image source delivers for a name; later ones show when it is off.", example: "Image(avatar).holdsFirst(revealing)", section: "Surface"),
        Spec("grayscale", ".grayscale(linear: bool)", [p("linear", "bool")], summary: "Draws an Image in grey, weighted in linear light as Core Graphics does.", example: "Image(icon).grayscale(linear: monochrome)", section: "Surface"),
        Spec("renderingMode", ".renderingMode(mode: \"original\"|\"template\")", [p("mode", "\"original\"|\"template\"")], summary: "Draws an asset image in its own colours instead of the foreground colour.", example: "Image(\"Icon_Device_Safari\").renderingMode(\"original\")", section: "Surface"),
        Spec("symbol", ".symbol(size?: number, weight?: string, fallback?: string)", [p("size", "number", optional: true, summary: "SF Symbol point size; the glyph keeps its natural size and only shrinks to fit the frame, or with an explicit contentMode is drawn as a bitmap of that size which the mode scales into the frame."), p("weight", "string", optional: true, summary: "Symbol weight, e.g. .semibold; defaults to the font weight."), p("fallback", "string", optional: true, summary: "Image drawn instead, tinted like the symbol, where the symbol is unavailable (macOS 10.13-10.15).")], summary: "Draws an SF Symbol Image at a fixed point size and weight instead of scaling it to the frame.", example: "Image(\"lock.fill\").symbol(size: 18, weight: .semibold, fallback: \"icon.optionLock\").frame(width: 24, height: 24).tint(.accent)", section: "Surface"),
        Spec("cornerRadius", ".cornerRadius(radius: number, curve?: \"continuous\"|\"drawn\", clamp?: bool)", [p("radius", "number"), p("curve", "string", optional: true), p("clamp", "bool", optional: true)], summary: "Rounds the view's corners.", example: "VStack { ... }.cornerRadius(12).clip()", section: "Surface"),
        Spec("clip", ".clip()", [], summary: "Clips children to the view's bounds and corner radius.", example: "Card { ... }.cornerRadius(16).clip()", insert: "clip()", section: "Surface"),
        Spec("border", ".border(color?: ColorToken, width?: number, dash?: [number])", [p("color", "ColorToken", optional: true), p("width", "number", defaultValue: "1", optional: true), p("dash", "[number]", optional: true)], summary: "Draws an inset border around all or selected sides.", example: "Rect().border(.separator, 1)", section: "Surface"),
        Spec("shadow", ".shadow(radius?: number, color?: ColorToken, x?: number, y?: number, opacity?: number)", [p("radius", "number", defaultValue: "6", optional: true), p("color", "ColorToken", optional: true), p("x", "number", optional: true), p("y", "number", optional: true), p("opacity", "number", optional: true)], summary: "Adds a drop shadow around the view.", example: "VStack { ... }.shadow(radius: 8, opacity: 0.16)", section: "Surface"),
        Spec("opacity", ".opacity(value: number)", [p("value", "number", summary: "Opacity from 0 (transparent) to 1 (opaque).")], summary: "Sets the view's opacity from 0 to 1.", example: "Text(\"Muted\").opacity(0.6)", section: "Surface"),
        Spec("gradient", ".gradient(colors: [ColorToken], angle?: number, stops?: [number], type?: string, start?: [number], end?: [number])", [p("colors", "[ColorToken]"), p("angle", "number", optional: true), p("stops", "[number]", optional: true), p("type", "string", optional: true), p("start", "[number]", optional: true), p("end", "[number]", optional: true)], summary: "Fills the view with a linear, radial, wallpaper, or shimmer gradient; a radial one is centred on start and reaches end.", example: "Rect().gradient(colors: [\"accent\", \"purple\"], angle: 90)", section: "Surface"),
        Spec("blur", ".blur(radius: number)", [p("radius", "number")], summary: "Applies an animatable Core Animation Gaussian blur filter.", example: "Image(\"photo\").blur(hidden ? 8 : 0)", section: "Surface"),
        Spec("backdrop", ".backdrop(material?: string, blur?: number, saturation?: number, tint?: ColorToken, appearance?: string, followsWindow?: bool, blending?: string)", [p("material", "string", optional: true), p("blur", "number", optional: true), p("saturation", "number", optional: true), p("tint", "ColorToken", optional: true), p("appearance", "string", optional: true), p("followsWindow", "bool", defaultValue: "false", optional: true), p("blending", "string", defaultValue: "\"withinWindow\"", optional: true)], summary: "Applies a live backdrop blur or system visual effect material.", example: "VStack { ... }.backdrop(material: \"window\")", section: "Surface"),
        Spec("glass", ".glass(radius?: number, tint?: ColorToken, tintAlpha?: number, appearance?: string, interactive?: bool)", [p("radius", "number", optional: true), p("tint", "ColorToken", optional: true), p("tintAlpha", "number", optional: true), p("appearance", "string", optional: true), p("interactive", "bool", optional: true)], summary: "Places liquid glass behind the view's children.", example: "HStack { ... }.glass(radius: 20, interactive: true)", section: "Surface"),
        Spec("glassGroup", ".glassGroup(spacing?: number)", [p("spacing", "number", defaultValue: "0", optional: true)], summary: "Shares one glass container across descendant .glass views.", example: "HStack { ... }.glassGroup(spacing: 5)", section: "Surface"),
        Spec("mask", ".mask(shape: \"circle\"|\"capsule\"|\"shimmer\") | .mask { views }", [p("shape", "string", optional: true)], summary: "Masks the view with a shape, image alpha, shimmer, or subtree.", example: "Image(\"avatar\").mask(\"circle\")", section: "Surface"),
        Spec("shader", ".shader(name: string, args..., animated?: bool)", [p("name", "string"), p("animated", "bool", optional: true)], summary: "Runs a built-in or custom Metal shader effect over the view.", example: "Image(\"art\").shader(\"glow\", \"accent\", 8, 0.5)", section: "Surface"),
        Spec("font", ".font(style: FontStyle) | .font(size: number, weight?: FontWeight, design?: FontDesign, features?: [string])", [p("style", "FontStyle", optional: true), p("size", "number", optional: true), p("weight", "FontWeight", optional: true), p("design", "FontDesign", optional: true), p("features", "[string]", optional: true)], summary: "Sets font style, size, weight, design or OpenType features such as a character variant (features: [\"cv09\"]); inherits to child Text.", example: "Text(\"Title\").font(size: 14, weight: .semibold)", section: "Text"),
        Spec("fontFeatures", ".fontFeatures(tags: [string])", [p("tags", "[string]")], summary: "Turns on OpenType features by their four-letter tags, such as a character variant or stylistic set. Inherits to child Text.", example: "Text(\"$5\").font(size: 24, design: .rounded).fontFeatures([\"cv09\"])", section: "Text"),
        Spec("fontDesign", ".fontDesign(design: .default|.rounded|.serif|.monospaced|.app)", [p("design", ".default|.rounded|.serif|.monospaced|.app")], summary: "Sets the system font design; .app uses the host's app font family.", example: "Text(\"42\").fontDesign(.rounded)", section: "Text"),
        Spec("bold", ".bold()", [], summary: "Uses the bold font weight.", example: "Text(\"Important\").bold()", insert: "bold()", section: "Text"),
        Spec("monospaced", ".monospaced(mode?: \"digits\")", [p("mode", "string", optional: true)], summary: "Uses SF Mono or tabular monospaced digits.", example: "Text(\"00:42\").monospaced(\"digits\")", insert: "monospaced()", section: "Text"),
        Spec("lineLimit", ".lineLimit(lines: int)", [p("lines", "int")], summary: "Limits text to at most N lines.", example: "Text(bio).lineLimit(2)", section: "Text"),
        Spec("lineBreak", ".lineBreak(mode: .tail|.middle|.head|.balance|.clip)", [p("mode", ".tail|.middle|.head|.balance|.clip")], summary: "Controls text truncation or balanced line wrapping.", example: "Text(filename).lineBreak(.middle)", section: "Text"),
        Spec("truncation", ".truncation(mode: .tail|.middle|.head|.balance|.clip)", [p("mode", ".tail|.middle|.head|.balance|.clip")], summary: "Controls text truncation placement.", example: "Text(filename).truncation(.middle)", section: "Text"),
        Spec("textAlign", ".textAlign(alignment: .leading|.center|.trailing|.natural)", [p("alignment", ".leading|.center|.trailing|.natural")], summary: "Sets text alignment. Natural alignment follows the shaped text direction.", example: "Text(desc).textAlign(.center)", section: "Text"),
        Spec("lineHeight", ".lineHeight(multiple: number) | .lineHeight(points: number)", [p("multiple", "number", optional: true), p("points", "number", optional: true)], summary: "Sets CSS-style line box height.", example: "Text(body).lineHeight(1.4)", section: "Text"),
        Spec("markdown", ".markdown(mode?: .rich|\"medium\"|\"links\")", [p("mode", "any", optional: true)], summary: "Parses markdown bold, links, and rich formatting inside Text.", example: "Text(note).markdown().onLink { navigate.link(url) }", insert: "markdown()", section: "Text"),
        Spec("selectable", ".selectable(mode?: \"all\")", [p("mode", "string", optional: true)], summary: "Allows drag selection and Cmd+C copying of text.", example: "Text(address).selectable(\"all\")", insert: "selectable()", section: "Text"),
        Spec("strikethrough", ".strikethrough(active?: bool)", [p("active", "bool", defaultValue: "true", optional: true)], summary: "Draws a strikethrough line through text.", example: "Text(oldPrice).strikethrough()", insert: "strikethrough()", section: "Text"),
        Spec("glyphRange", ".glyphRange(from: int, to: int)", [p("from", "int"), p("to", "int")], summary: "Lays out the whole Text but draws only the glyphs of the UTF-16 range from..<to in their contextual (joined) forms, so pieces stacked per text.clusters record are pixel-equal to the whole Text; the truncation ellipsis has index -1.", example: "Text(name).glyphRange(c.index, c.index + max(1, c.length))", insert: "glyphRange(0, 1)", section: "Text"),
        Spec("kerning", ".kerning(points: number)", [p("points", "number")], summary: "Adds points after every character of a Text, as CoreText kerning: the layout, truncation and drawing use the kerned advances.", example: "Text(address).kerning(0.9)", insert: "kerning(0.9)", section: "Text"),
        Spec("firstLineIndent", ".firstLineIndent(points: number)", [p("points", "number")], summary: "Reserves space before the first line of text.", example: "Text(message).firstLineIndent(21)", insert: "firstLineIndent(21)", section: "Text"),
        Spec("strikeStyle", ".strikeStyle(style: string)", [p("style", "string")], summary: "\"legacy\" draws the strikethrough as a 1 pt fill at baseline minus half the cap height.", example: "Text(spans: s).strikeStyle(\"legacy\")", insert: "strikeStyle(\"legacy\")", section: "Text"),
        Spec("underline", ".underline(active?: bool)", [p("active", "bool", defaultValue: "true", optional: true)], summary: "Underlines text.", example: "Text(link).underline()", insert: "underline()", section: "Text"),
        Spec("counter", ".counter(count?: string, reversed?: bool)", [p("count", "string", optional: true), p("reversed", "bool", optional: true)], summary: "Animates changed digits with Core Animation rolling transitions.", example: "Text(\"\\(unread)\").counter()", insert: "counter()", section: "Text"),
        Spec("scale", ".scale(factor: number) | .scale(x: number, y: number)", [p("factor", "number", optional: true), p("x", "number", optional: true), p("y", "number", optional: true)], summary: "Scales the view visually around its anchor.", example: "Circle().scale(active ? 1.1 : 1)", section: "Motion"),
        Spec("rotation", ".rotation(degrees: number)", [p("degrees", "number")], summary: "Rotates the view in degrees around its anchor.", example: "Image(\"next\").rotation(expanded ? 90 : 0)", section: "Motion"),
        Spec("rotation3D", ".rotation3D(angle: number, axis?: \"x\"|\"y\"|\"z\", perspective?: number)", [p("angle", "number"), p("axis", "string", optional: true), p("perspective", "number", optional: true)], summary: "Rotates the view in 3D with perspective.", example: "Card { ... }.rotation3D(flipped ? 180 : 0, axis: \"y\")", section: "Motion"),
        Spec("animation", ".animation(duration?: number, curve?: Curve, delay?: number)", [p("duration", "number", optional: true), p("curve", "Curve", optional: true), p("delay", "number", optional: true)], summary: "Animates property changes on this view using springs or timing curves.", example: "Rect().opacity(on ? 1 : 0).animation(0.25)", section: "Motion"),
        Spec("colorAnimation", ".colorAnimation(duration?: number, curve?: string, delay?: number)", [p("duration", "number", optional: true), p("curve", "string", optional: true), p("delay", "number", optional: true)], summary: "Gives fill and border colour changes their own animation curve.", example: "Rect().colorAnimation(duration: 0.25, curve: \"easeOut\")", section: "Motion"),
        Spec("transition", ".transition(kind: Transition)", [p("kind", "Transition")], summary: "Controls appear and disappear animations inside if / for branches.", example: "if shown { Banner().transition(.fade) }", section: "Motion"),
        Spec("contentTransition", ".contentTransition(kind: \"push\"|\"pushUp\"|\"fade\"|\"flip\"|\"textMorph\")", [p("kind", "string")], summary: "Animates text updates or container child swaps; \"textMorph\" moves the letters a changed text keeps to their new places and fades the rest.", example: "Text(status).contentTransition(\"textMorph\")", section: "Motion"),
        Spec("keyframes", ".keyframes(opacity?:, scale?:, rotation?:, x?:, y?:, matrix?:, maskRect?:, params?:, events?:, duration: number, repeat?: any)", [p("duration", "number"), p("repeat", "any", optional: true)], summary: "Runs a multi-track Core Animation keyframe timeline.", example: "Circle().keyframes(scale: [1, 1.2, 1], duration: 1.2, repeat: true)", section: "Motion"),
        Spec("matchedGeometry", ".matchedGeometry(id: string)", [p("id", "string")], summary: "Morphs frame and position between disappearing and appearing views sharing an id.", example: "Rect().matchedGeometry(\"pill\")", section: "Motion"),
        Spec("flightSource", ".flightSource(id: string)", [p("id", "string")], summary: "Marks the view a flight between documents starts from; the host launches it with LoomView.launchFlight(id), which parks a snapshot of the view at its window frame.", example: "Field().flightSource(\"send\")", section: "Motion"),
        Spec("flightTarget", ".flightTarget(id: string, hold?: number, content?: [number], standIn?: bool)", [p("id", "string"), p("hold", "number", defaultValue: "0.5", optional: true), p("content", "[number]", optional: true), p("standIn", "bool", optional: true)], summary: "Catches a pending flight with this id when the view first appears after the launch, in any document of the window: the view is lifted above every document for hold seconds and its onFlight runs with the source geometry. content: [x, y, w, h] names the part the source turns into (the whole view by default); standIn: true shows the snapshot in its host-loaded images until they have pixels.", example: "Bubble(m).flightTarget(m.unsent ? \"send\" : \"\", hold: 0.5).onFlight { arrival = landing }", insert: "flightTarget(\"\")", section: "Motion"),
        Spec("rowPin", ".rowPin(id?: string, from: any, to?: any, until?: any, line?: number, edge?: .top | .bottom, top?: number, bottom?: number, level?: number)", [p("id", "string", optional: true), p("from", "any"), p("to", "any", optional: true), p("until", "any", optional: true), p("line", "number", defaultValue: "0", optional: true), p("edge", "enum", defaultValue: ".top", optional: true), p("top", "number", defaultValue: "0", optional: true), p("bottom", "number", defaultValue: "0", optional: true), p("level", "number", defaultValue: "0", optional: true)], summary: "Keeps the view beside a run of rows in the list of another document that the host names with LoomView.pinRows(to:): it stays line points from the viewport's top or bottom edge while the rows from..to pass, and leaves with them. A higher level stays below lower ones; on rowPinHeld(id, held) runs when the view leaves or returns to its own row.", example: "Header(day).rowPin(id: day.id, from: day.first, to: day.last)", insert: "rowPin(from: row.id)", section: "Motion"),
        Spec("onFlight", ".onFlight { actions }", [], summary: "Runs when the view, or a flightTarget inside it without its own onFlight, catches a flight; landing has since, x, y, w, h (the source frame in the view's own points), r, tw, th, anchors, ghost (an image name of the source snapshot), count and index.", example: "Bubble(m).flightTarget(\"send\").onFlight { arrival = landing }", insert: "onFlight {  }", section: "Motion"),
        Spec("hidden", ".hidden(condition: bool)", [p("condition", "bool")], summary: "Removes the view from layout and rendering while condition is true.", example: "Footer(text: note).hidden(note == \"\")", section: "State"),
        Spec("disabled", ".disabled(condition: bool)", [p("condition", "bool")], summary: "Disables interaction and applies disabled styling.", example: "Button(\"Continue\") { submit() }.disabled(!valid)", section: "State"),
        Spec("id", ".id(identifier: string)", [p("identifier", "string")], summary: "Assigns a stable identifier used by tests, ui.reveal, ui.focus, physics, and inspector.", example: "Button(\"Save\") { ... }.id(\"save-button\")", insert: "id(\"\")", section: "State"),
        Spec("secretField", ".secretField(name: string)", [p("name", "string")], summary: "Makes a TextField or CodeField a secret input for a login code or password. Its text never enters state, a binding or an action argument: the host binds a LoomSecretField to name (LoomView.bindSecretField) and receives the text from it. onChange gets kind and length only; onTap runs with no arguments.", example: "CodeField(count: 6).secretField(\"authCode.code\").id(\"code\")", insert: "secretField(\"\")", section: "State"),
        Spec("secretText", ".secretText(name: string, format?: string)", [p("name", "string"), p("format", "string", optional: true, summary: "Visible text around the secret: its first %@ is replaced by the host's text when drawn.")], summary: "Makes a Text draw text the host holds under name (LoomView.setSecretText) instead of text in the document: the text never enters state, values, an action argument, the agent tree or the demo replay. VoiceOver reads it.", example: "Text(\"\").secretText(\"phrase.word.0\").id(\"word\")", insert: "secretText(\"\")", section: "State"),
        Spec("onTap", ".onTap { actions }", [], summary: "Runs when the view is clicked. Pointer actions can read x, y, rootX, rootY and modifiers.", example: "HStack { ... }.onTap { selected = item.id }", insert: "onTap {  }", section: "Interaction"),
        Spec("onDoubleTap", ".onDoubleTap { actions }", [], summary: "Runs an action block on double-click with x and y coordinates.", example: "Image(\"photo\").onDoubleTap { zoom = !zoom }", insert: "onDoubleTap {  }", section: "Interaction"),
        Spec("onScroll", ".onScroll { actions }", [], summary: "Runs with dx, dy, phase, momentum, x, y, t, precise, modifiers, inverted and momentumPhase for every trackpad or wheel scroll event over the view, without scrolling it.", example: "Rect().onScroll { if phase == \"ended\" { settle() } else { pos = pos + dy } }", insert: "onScroll {  }", section: "Interaction"),
        Spec("onLook", ".onLook { actions }", [], summary: "Mouse look for games: a click on the view gives the document keyboard focus and locks the pointer (the cursor hides and stays put), then every mouse move runs the block with dx, dy (points since the last call, at most once per frame) and locked true. Esc, a lost focus, a menu or another window unlocks it and runs the block once with locked false. Later clicks still run onTap at the lock point; the host shows a Press Esc to exit notice.", example: "Rect().onLook { yaw = yaw + dx * 0.2 }", insert: "onLook {  }", section: "Interaction"),
        Spec("onPress", ".onPress { actions }", [], summary: "Runs with pressed true on mouse down over the view, and pressed false when the mouse is released or the press is cancelled, with x and y in the view.", example: "Circle().onPress { held = pressed }", insert: "onPress {  }", section: "Interaction"),
        Spec("onMagnify", ".onMagnify { actions }", [], summary: "Runs with magnification (the change since the last event) and ended while a trackpad pinch is over the view.", example: "Image(\"photo\").onMagnify { zoom = zoom * (1 + magnification) }", insert: "onMagnify {  }", section: "Interaction"),
        Spec("onRotate", ".onRotate { actions }", [], summary: "Runs with degrees (the change since the last event, counterclockwise positive) and ended while a trackpad rotation is over the view.", example: "Image(\"photo\").onRotate { angle = angle + degrees }", insert: "onRotate {  }", section: "Interaction"),
        Spec("onLongPress", ".onLongPress(delay?: number) { actions }", [p("delay", "number", optional: true)], summary: "Runs an action block when held for 0.35 seconds (or delay:); an onDrag on the view then gets every later move and the release never taps.", example: "Row(item).onLongPress { ui.menu(\"act\", items) }", insert: "onLongPress {  }", section: "Interaction"),
        Spec("onChange", ".onChange { actions }", [], summary: "Runs an action block with newValue whenever a control's value changes.", example: "Slider(value: v).onChange { v = newValue }", insert: "onChange {  }", section: "Interaction"),
        Spec("onHover", ".onHover { actions }", [], summary: "Runs with hovering (bool) when the pointer enters or leaves the view; a block that reads x, y also runs on every pointer move over the view with the pointer in the view.", example: "Card { ... }.onHover { hovered = hovering }", insert: "onHover {  }", section: "Interaction"),
        Spec("onMenu", ".onMenu { actions }", [], summary: "Runs on right-click or Control-click to present a context menu, with x, y (the pointer in the view) and rootX, rootY (in the root view).", example: "Row(item).onMenu { ui.menu(\"ctx\", menuItems) }", insert: "onMenu {  }", section: "Interaction"),
        Spec("onLink", ".onLink { actions }", [], summary: "Runs with url when a markdown or Span link inside the view is clicked.", example: "Text(desc).markdown().onLink { navigate.link(url) }", insert: "onLink {  }", section: "Interaction"),
        Spec("onTextAction", ".onTextAction { actions }", [], summary: "Runs with phase (tap, menu, enter, exit), id, payload, x, y, width and height for host text action ranges and hotspots inside the view, and with phase reveal and id spoiler when a click reveals a spoiler.", example: "Text(spans: body).onTextAction { if phase == \"tap\" { emit(\"open\", id, payload) } }", insert: "onTextAction {  }", section: "Interaction"),
        Spec("onDrag", ".onDrag { actions }", [], summary: "Runs with dx, dy, ended, x, y, vx, vy (points per second), began (first call) and modifiers (held keys) while dragging the view.", example: "Rect().onDrag { offset = dx }", insert: "onDrag {  }", section: "Interaction"),
        Spec("onMove", ".onMove(hold?: bool) { actions }", [p("hold", "bool", optional: true)], summary: "Enables drag-to-reorder on a keyed for loop, supplying from and to indexes.", example: "for item in items key item.id { Row(item) }.onMove { ... }", insert: "onMove {  }", section: "Interaction"),
        Spec("onSwipe", ".onSwipe { actions }", [], summary: "Runs with direction (-1 or 1) after a horizontal trackpad swipe.", example: "ZStack { ... }.onSwipe { page += direction }", insert: "onSwipe {  }", section: "Interaction"),
        Spec("onPage", ".onPage { actions }", [], summary: "Reports Pager drag position and settle target via position and animated.", example: "Pager(selection: $page) { ... }.onPage { pos = position }", insert: "onPage {  }", section: "Interaction"),
        Spec("onScrub", ".onScrub { actions }", [], summary: "Reports linear slider scrubbing phase (start|move|end|hover) and value.", example: "Slider(value: t, lineWidth: 3).onScrub { ... }", insert: "onScrub {  }", section: "Interaction"),
        Spec("onFocus", ".onFocus { actions }", [], summary: "Reports SearchField focus changes with focused, responder, animated.", example: "SearchField(\"Search\", text: $q).onFocus { active = focused }", insert: "onFocus {  }", section: "Interaction"),
        Spec("onRemove", ".onRemove { actions }", [], summary: "Reports removed token id from a TokenField, or Backspace in an empty TextField.", example: "TokenField(...).onRemove { drop(id) }", insert: "onRemove {  }", section: "Interaction"),
        Spec("onSwipeDrag", ".onSwipeDrag(leading?: bool, trailing?: bool) { actions }", [p("leading", "bool", optional: true), p("trailing", "bool", optional: true)], summary: "Reports a horizontal trackpad swipe over a row as it moves, with phase, progress, velocity and translation; draws nothing itself.", example: "Row(post).onSwipeDrag(leading: true, trailing: true) { drag = progress; if phase == \"ended\" { settle(progress, velocity) } }", insert: "onSwipeDrag(leading: true, trailing: true) {  }", section: "Interaction"),
        Spec("reveal", ".reveal(leading?: [record], trailing?: [record]) { actions }", [p("leading", "[record]", optional: true), p("trailing", "[record]", optional: true)], summary: "Adds horizontal swipe action buttons to a row, supplying action id.", example: "Row(chat).reveal(trailing: [[\"id\": \"del\", \"title\": \"Delete\", \"color\": .red]]) { ... }", section: "Interaction"),
        Spec("loadMore", ".loadMore(id?: string, threshold?: number, hasMore?: bool, loading?: bool, token?: any, enabled?: bool)", [p("id", "string", defaultValue: "\"list\"", optional: true), p("threshold", "number", defaultValue: "1500", optional: true), p("hasMore", "bool", defaultValue: "true", optional: true), p("loading", "bool", defaultValue: "false", optional: true), p("token", "any", optional: true), p("enabled", "bool", defaultValue: "true", optional: true)], summary: "Runs on loadMore(id) once when the enclosing ScrollView comes within threshold of its end; re-arms when token changes or loading ends.", example: "List { ... }.loadMore(hasMore: data.hasMore, token: count(data.rows))", insert: "loadMore(token: )", section: "Layout"),
        Spec("sticky", ".sticky(condition?: bool|\"fixed\")", [p("condition", "bool|\"fixed\"", defaultValue: "true", optional: true)], summary: "Pins a List or LazyGrid section header at the top of the scroll view.", example: "Header(text: section.title).sticky(item.isHeader)", insert: "sticky()", section: "Layout"),
        Spec("section", ".section(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Makes a LazyGrid row span all columns as a full-width section header.", example: "Header(text: item.title).section(item.isHeader)", insert: "section()", section: "Layout"),
        Spec("zIndex", ".zIndex(value: number)", [p("value", "number")], summary: "Draws the view above or below siblings without affecting layout.", example: "Card { ... }.zIndex(active ? 1 : 0)", section: "Surface"),
        Spec("aboveNatives", ".aboveNatives(condition?: bool, inScroll?: bool)", [p("condition", "bool", defaultValue: "true", optional: true), p("inScroll", "bool", defaultValue: "false", optional: true)], summary: "Draws the view subtree above hosted native views (Media, text fields); inScroll: true also raises it inside a horizontal ScrollView or HList.", example: "ActionBar().aboveNatives()", insert: "aboveNatives()", section: "Surface"),
        Spec("belowNatives", ".belowNatives(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Draws the view subtree in a plane below hosted native views, even natives the host sank under the document; ignored inside a ScrollView, List or aboveNatives subtree.", example: "Rect().background(.card).fillWidth().fillHeight().belowNatives()", insert: "belowNatives()", section: "Surface"),
        Spec("scrollIndicators", ".scrollIndicators(visible?: bool)", [p("visible", "bool", defaultValue: "true", optional: true)], summary: "Shows or hides a vertical ScrollView's indicator knob; hidden draws no knob and takes no clicks or drags on its 12 pt scroller strip.", example: "ScrollView { ... }.scrollIndicators(false)", insert: "scrollIndicators(false)", section: "Surface"),
        Spec("bendsBottom", ".bendsBottom(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Curves a vertical ScrollView's rows away as they scroll over its bottom edge.", example: "ScrollView { ... }.bendsBottom()", insert: "bendsBottom()", section: "Surface"),
        Spec("contentInsets", ".contentInsets(top?: number, bottom?: number)", [p("top", "number", optional: true), p("bottom", "number", optional: true)], summary: "Insets a vertical ScrollView's content: the first row starts top points down and the last ends bottom points above the bottom edge, while the rows still scroll under that space. Applies to this ScrollView only.", example: "ScrollView { List { ... } }.contentInsets(top: 136, bottom: inset)", insert: "contentInsets(top: 0, bottom: 0)", section: "Surface"),
        Spec("scrollerInsets", ".scrollerInsets(top?: number, bottom?: number)", [p("top", "number", optional: true), p("bottom", "number", optional: true)], summary: "Shortens the track of a vertical ScrollView's indicator knob by top and bottom points; use the values of .contentInsets so the knob stays beside the visible rows.", example: "ScrollView { List { ... } }.contentInsets(top: 136).scrollerInsets(top: 136)", insert: "scrollerInsets(top: 0, bottom: 0)", section: "Surface"),
        Spec("yieldsToControls", ".yieldsToControls(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Makes the view's onDrag, onPress, onMenu, onScroll, onMagnify and onRotate step aside when a control (button, tappable view, slider, field, scroll view) sits above it at the pointer.", example: "Rect().onDrag { pan(dx, dy) }.yieldsToControls()", insert: "yieldsToControls()", section: "Interaction"),
        Spec("takesFocus", ".takesFocus(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "With false, a click on the view leaves the keyboard focus where it is instead of making the LoomView the first responder.", example: "Rect().onPress { held = pressed }.takesFocus(false)", insert: "takesFocus(false)", section: "Interaction"),
        Spec("onChange(of:)", ".onChange(of: value) { actions }", [], summary: "Runs an action block once after an update in which the value changed, with newValue and oldValue; not on the first value.", example: "VStack { … }.onChange(of: statusKey(data)) { tick = 0 }", insert: "onChange(of: ) {  }", section: "Interaction"),
        Spec("onAppear", ".onAppear { actions }", [], summary: "Runs once after the update that creates the view; in a lazy list once per realised row key.", example: "Tile(it).onAppear { emit(\"load\", it.id) }", insert: "onAppear {  }", section: "Interaction"),
        Spec("onDisappear", ".onDisappear { actions }", [], summary: "Runs once after the update that removes the view; in a lazy list when the row key is dropped or removed.", example: "Tile(it).onDisappear { emit(\"unload\", it.id) }", insert: "onDisappear {  }", section: "Interaction"),
        Spec("morphRadius", ".morphRadius(radius?: number)", [p("radius", "number", optional: true)], summary: "Rounds the proxy LoomView.interactionView(id:) returns for this view, which hosts morph a sheet or viewer from: without a radius it takes the view's cornerRadius or glass radius, at most half the shorter side. Without the modifier the proxy keeps the clipped layer's radius.", example: "GlassButton(image: icon).id(\"settings\").morphRadius()", insert: "morphRadius()", section: "Interaction"),
        Spec("caretColor", ".caretColor(token: ColorToken, opacity?: number)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], summary: "Colours the text cursor of a TextField or SecureField while it is edited; follows theme changes. Without it the host's fieldCaret token or the system colour is used.", example: "SecureField(\"\", text: $code).caretColor(.text)", insert: "caretColor(.text)", section: "Controls"),
        Spec("windowPointerPress", ".windowPointerPress(on?: bool)", [p("on", "bool", defaultValue: "true", optional: true)], summary: "Judges this view's tap and long press by what the window shows under the pointer at release (the window's own hit test), not by the view's frame, so a press released over a sheet, a native view or another window above it does nothing; a window moved during the press cancels it.", example: "LanguageRow(row: row).onTap { pick(row.code) }.windowPointerPress()", insert: "windowPointerPress()", section: "Interaction"),
        Spec("longPressDelay", ".longPressDelay(seconds: number)", [p("seconds", "number")], summary: "Sets how long this view's onLongPress waits (default 0.35 s, or LoomView.longPressDelay); same as onLongPress(delay:).", example: "Tile().onLongPress { lift() }.longPressDelay(0.25)", insert: "longPressDelay(0.25)", section: "Interaction"),
        Spec("dragThreshold", ".dragThreshold(points: number)", [p("points", "number")], summary: "Sets how far the mouse must move before this view's onDrag starts, in points (default 3, or LoomView.dragThreshold); 0 starts on the first moved point. Taps on other views keep the default.", example: "Rect().onDrag { size = clamp(y0 - dy) }.dragThreshold(0)", insert: "dragThreshold(0)", section: "Interaction"),
        Spec("busy", ".busy(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Marks a control that waits for its own action: clicks, keys, VoiceOver presses and hover or press effects stop for the view and everything inside it, without the dimmed look of disabled. VoiceOver reads Loading in its value and announces Loading after 0.25 s and Done when it ends.", example: "Row { RowTitle(text: \"Revoke\"); Spacer(); if revoking { InfiniteProgress(nil) } }.onTap { revoke() }.busy(revoking)", insert: "busy(saving)", section: "Interaction"),
        Spec("focusable", ".focusable(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "With false, keeps the view and everything inside it out of the keyboard Tab order; clicks, taps and VoiceOver still reach it.", example: "Rect().onTap { pick(color) }.focusable(false)", insert: "focusable(false)", section: "Interaction"),
        Spec("hitShape", ".hitShape(shape: \"circle\"|\"rect\")", [p("shape", "\"circle\"|\"rect\"")], summary: "Takes the pointer (cursor, hover, taps, drags) only inside the circle inscribed in the view's frame; the corners reach what is below.", example: "Rect().frame(width: 80, height: 80).hitShape(\"circle\").cursor(\"openHand\")", insert: "hitShape(\"circle\")", section: "Surface"),
        Spec("hitThrough", ".hitThrough(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Makes the view and its subtree event-less: a click over them reaches the native views below.", example: "EdgeFade().hitThrough()", insert: "hitThrough()", section: "Surface"),
        Spec("snapshotSource", ".snapshotSource(ids: [string], padding?: number)", [p("ids", "[string]"), p("padding", "number", defaultValue: "0", optional: true)], summary: "Hands a native Media control a bitmap of the listed elements of the same document and its rect relative to the Media, refreshed when they change.", example: "Media(\"diamond\").snapshotSource([\"amount\", \"currency\"], padding: 2)", insert: "snapshotSource([\"\"])", section: "Media"),
        Spec("blocksPaging", ".blocksPaging(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Stops a swipe that starts over this view, drawn above a Pager, from paging the Pager under it.", example: "Segments(titles: tabs, selected: page).blocksPaging()", insert: "blocksPaging()", section: "Interaction"),
        Spec("swallowsScroll", ".swallowsScroll(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Makes the wheel and trackpad scroll stop at this view when the topmost view under the pointer is it or inside it, so nothing below scrolls. Put it on the overlay root.", example: "ZStack { Rect().onTap {}; Card { ... } }.fillWidth().fillHeight().swallowsScroll()", insert: "swallowsScroll()", section: "Interaction"),
        Spec("controlled", ".controlled(condition?: bool)", [p("condition", "bool", defaultValue: "true", optional: true)], summary: "Makes a Toggle change only when its source republishes: the switch does not move on click, so the host can confirm or refuse first.", example: "Toggle(value: data.enabled).controlled().onTap { settings.ask(!data.enabled) }", insert: "controlled()", section: "Interaction"),
        Spec("hoverColor", ".hoverColor(token: ColorToken, opacity?: number)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], summary: "Background fill shown while hovered.", example: "Button { ... }.hoverColor(.surface)", section: "Interaction"),
        Spec("ripple", ".ripple(token: ColorToken, opacity?: number)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], summary: "Grows a circle of this color from the press point to the farthest corner while pressed, clipped to the view's corners, above its background and below its children, and fades it on release.", example: "HStack { ... }.hoverColor(.highlight).ripple(.track)", section: "Interaction"),
        Spec("pressColor", ".pressColor(token: ColorToken, opacity?: number)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], summary: "Background fill shown while pressed.", example: "HStack { ... }.pressColor(.highlight)", section: "Interaction"),
        Spec("pressScale", ".pressScale(scale: number)", [p("scale", "number")], summary: "Springs scale while pressed instead of dimming.", example: "Button { ... }.pressScale(0.97)", section: "Interaction"),
        Spec("cursor", ".cursor(name: string)", [p("name", "string")], summary: "Sets the pointer cursor shape while hovering the view.", example: "Text(\"Link\").cursor(\"pointingHand\")", insert: "cursor(\"\")", section: "Interaction"),
        Spec("tooltip", ".tooltip(text: string)", [p("text", "string")], summary: "Displays a macOS help tooltip when hovering over the element.", example: "Image(\"info\").tooltip(\"More details\")", insert: "tooltip(\"\")", section: "Interaction"),
        Spec("accessibility", ".accessibility(label: string, role?: string, value?: string, help?: string)", [p("label", "string"), p("role", "string", optional: true), p("value", "string", optional: true), p("help", "string", optional: true)], summary: "Sets VoiceOver accessibility label, role, value, and help text.", example: "Image(\"close\").accessibility(\"Close\", role: \"button\")", section: "Accessibility"),
        Spec("accessibilityAction", ".accessibilityAction(name: string|[string]) { actions }", [p("name", "string|[string]")], summary: "Adds one or more VoiceOver custom actions to the element.", example: "Row(item).accessibilityAction(\"Delete\") { remove(item.id) }", section: "Accessibility"),
        Spec("accessibilityAdjustable", ".accessibilityAdjustable(increment: { actions }, decrement: { actions })", [p("increment", "action"), p("decrement", "action")], summary: "Makes any view a VoiceOver adjustable element: VoiceOver increment and decrement run the blocks and announce the new accessibility value. Without an explicit role the view reads as a slider.", example: "Rect().accessibility(\"Brush size\", value: \"\\(round(size * 100))%\").accessibilityAdjustable(increment: { size = min(1, size + 0.1) }, decrement: { size = max(0, size - 0.1) })", insert: "accessibilityAdjustable(increment: {  }, decrement: {  })", section: "Accessibility"),
        Spec("body", ".body(type: BodyKind, shape?: Shape, restitution?: number, friction?: number, drag?: bool)", physicsParameters("body", existing: [p("type", "BodyKind"), p("shape", "Shape", optional: true), p("restitution", "number", optional: true), p("friction", "number", optional: true), p("drag", "bool", optional: true)]), summary: "Attaches a rigid, sensor or deformable body inside a Physics container.", example: "Circle().frame(width: 36, height: 36).body(.dynamic, restitution: 0.6)", section: "Physics"),
        Spec("joint", ".joint(to?: string, kind: JointKind, hertz?: number, damping?: number)", physicsParameters("joint", existing: [p("to", "string", optional: true), p("kind", "JointKind"), p("hertz", "number", optional: true), p("damping", "number", optional: true)]), summary: "Connects a 2D physics body with a spring, distance, rope, revolute, weld, prismatic, or wheel joint.", example: "Circle().body(.dynamic).joint(to: \"pin\", kind: .spring)", section: "Physics"),
        Spec("letters", ".letters(hertz?: number, damping?: number, catchAfter?: number)", [p("hertz", "number", optional: true), p("damping", "number", optional: true), p("catchAfter", "number", optional: true)], summary: "Turns each glyph of a Text into a spring-attached 2D body triggered by p2d.jump.", example: "Text(\"Boing!\").letters().id(\"title\")", insert: "letters()", section: "Physics"),
        Spec("body3d", ".body3d(type: BodyKind, shape?: .box|.sphere|.capsule|.hull, density?: number)", physicsParameters("body3d", existing: [p("type", "BodyKind"), p("shape", ".box|.sphere|.capsule|.hull", optional: true), p("density", "number", optional: true)]), summary: "Attaches a 3D rigid body or a deformable Mesh inside Scene3D.", example: "Mesh(.sphere).body3d(.dynamic, restitution: 0.5)", section: "3D"),
        Spec("joint3d", ".joint3d(to?: string, kind: JointKind)", physicsParameters("joint3d", existing: [p("to", "string", optional: true), p("kind", "JointKind")]), summary: "Connects a 3D rigid body with a 3D physics joint.", example: "Mesh(.box).body3d(.dynamic).joint3d(to: \"base\", kind: .hinge)", section: "3D"),
        Spec("position", ".position(xyz: [number])", [p("xyz", "[number]")], summary: "Sets a 3D node's world position [x, y, z].", example: "Mesh(.box).position([0, 1, -2])", section: "3D"),
        Spec("size", ".size(whd: [number]|number)", [p("whd", "[number]|number")], summary: "Sets a 3D Mesh's dimensions [width, height, depth].", example: "Mesh(.plane).size([20, 1, 20])", section: "3D"),
        Spec("material", ".material(kind: .lambert(c)|.unlit(c)|.pbr(c, roughness:, metalness:)|.glyphs(c, alphabet:, scale:, fill:, ink:, grain:)|.water(c, ripples:)|.gloss(c, texture:, emissive:, emission:, metalness:, roughness:, clearcoat:, coatRoughness:, fill:))", [p("kind", "Material")], summary: "Sets the shading material of a 3D Mesh, Model or Terrain; .glyphs draws its surface as lit glyphs fixed to the object, .gloss is a coated surface with pictures for Scene3D(linear: true).", example: "Mesh(.sphere).material(.pbr(\"#3e88f7\", roughness: 0.3, metalness: 0.2))", section: "3D"),
        Spec("move", ".move(velocity: [number], wrap?: [number])", [p("velocity", "[number]"), p("wrap", "[number]", optional: true)], summary: "Moves a 3D node at constant velocity on the scene clock.", example: "Mesh(.box).move([3, 0, 0], wrap: [-12, 12])", section: "3D"),
        Spec("spin", ".spin(degreesPerSecond: [number])", [p("degreesPerSecond", "[number]")], summary: "Spins a 3D node continuously in degrees per second.", example: "Voxels(\"coin\").spin([0, 90, 0])", section: "3D"),
        Spec("sound", ".sound(name: string, loop?: bool, volume?: number, pitch?: number, pan?: number, playing?: bool, trigger?: any, spatial?: bool, range?: number, voices?: int, fade?: number)", [p("name", "string"), p("loop", "bool", defaultValue: "false", optional: true), p("volume", "number", defaultValue: "1", optional: true), p("pitch", "number", defaultValue: "1", optional: true), p("pan", "number", defaultValue: "0", optional: true), p("playing", "bool", defaultValue: "true", optional: true), p("trigger", "any", optional: true), p("spatial", "bool", defaultValue: "true", optional: true), p("range", "number", optional: true), p("voices", "int", defaultValue: "4", optional: true), p("fade", "number", defaultValue: "0.05", optional: true)], summary: "Attaches a sound to a view or 3D node (LoomAudio): a loop while playing is true, or a one-shot when the view appears or trigger changes; positioned at the view or node relative to the listener.", example: "Mesh(.box).sound(\"builtin:engine\", loop: true, pitch: 0.8 + speed / 20)", insert: "sound(\"\")", section: "Audio"),
        Spec("audio", ".audio(music?: string, musicVolume?: number, loopMusic?: bool, crossfade?: number, volume?: number, effectsVolume?: number, paused?: bool, listener?: string, range?: number, rolloff?: number, spatial?: .panning|.hrtf, voices?: int)", [p("music", "string", optional: true), p("musicVolume", "number", defaultValue: "1", optional: true), p("loopMusic", "bool", defaultValue: "true", optional: true), p("crossfade", "number", defaultValue: "1", optional: true), p("volume", "number", defaultValue: "1", optional: true), p("effectsVolume", "number", defaultValue: "1", optional: true), p("paused", "bool", defaultValue: "false", optional: true), p("listener", "string", optional: true), p("range", "number", optional: true), p("rolloff", "number", defaultValue: "1", optional: true), p("spatial", ".panning|.hrtf", defaultValue: ".panning", optional: true), p("voices", "int", optional: true)], summary: "Configures the view's audio (LoomAudio): music that crossfades when the name changes, bus volumes, pause, the listener element or node and positional range.", example: "Physics { ... }.audio(music: level == 1 ? \"builtin:music1\" : \"builtin:music2\", crossfade: 2, paused: paused, listener: \"hero\")", insert: "audio(music: \"\")", section: "Audio"),
        Spec("ascii", ".ascii(on?: bool, cell?: [number], ramp?: string, edges?: bool, palette?: [color], hueShift?: number, fog?: [number], fogColor?: color, background?: color, horizon?: color, stars?: number, glow?: number, quiet?: number, outline?: color, focus?: number, groundDim?: number, aerial?: number, crisp?: bool, levels?: number) | .ascii(.water|.grass|.glow|.plain|.hero|.standard, exposure?:, fill?:, edges?:, detail?:, tint?:, tintMix?:)", [p("on", "bool", defaultValue: "true", optional: true), p("cell", "[number]", defaultValue: "[6, 10]", optional: true), p("ramp", "string", defaultValue: "\" .:-=+*#%@\"", optional: true), p("edges", "bool", defaultValue: "true", optional: true), p("palette", "[color]", optional: true), p("hueShift", "number", defaultValue: "0", optional: true), p("fog", "[number]", optional: true), p("fogColor", "color", optional: true), p("background", "color", optional: true), p("horizon", "color", optional: true), p("stars", "number", defaultValue: "0", optional: true), p("glow", "number", defaultValue: "1", optional: true), p("quiet", "number", defaultValue: "0", optional: true), p("outline", "color", optional: true), p("focus", "number", defaultValue: "0.5", optional: true), p("groundDim", "number", defaultValue: "0", optional: true), p("aerial", "number", defaultValue: "0", optional: true)], summary: "On a Scene3D, redraws every frame as SF Mono glyphs on the GPU: luminance picks the fill glyph, depth, normal and difference-of-Gaussians edges pick | / - \\, each cell takes the scene colour on a darker background, with depth fog and an optional palette. On a 3D node, picks how its cells are drawn: water shimmers, grass sways in the wind, glow is the densest glyph with a soft halo, plain keeps the 3D pixels, hero draws brighter and denser. quiet calms flat cells, outline draws object silhouettes in a contrasting colour, groundDim dims .grass cells and aerial fades far cells.", example: "Scene3D(camera: .perspective(position: [6, 5, 8])) { Mesh(.plane).size(20).color(\"#6f9a6a\").ascii(.grass) }.ascii(cell: [6, 10], hueShift: 0.4)", insert: "ascii(cell: [6, 10])", section: "3D"),
        Spec("tag", ".tag(name: string)", [p("name", "string")], summary: "Tags a 3D node for g3d.hit collision queries.", example: "Mesh(.box).tag(\"obstacle\")", insert: "tag(\"\")", section: "3D"),
        Spec("play", ".play(clip: string, loop?: bool, blend?: number, speed?: number, time?: number)", [p("clip", "string"), p("loop", "bool", defaultValue: "true", optional: true), p("blend", "number", defaultValue: "0", optional: true), p("speed", "number", optional: true), p("time", "number", optional: true)], summary: "Plays a skeletal animation clip on a Model with optional looping and cross-fade blend duration.", example: "Model(\"hero.usdz\").play(\"run\", loop: true, blend: 0.2)", insert: "play(\"\")", section: "3D"),
        Spec("stop", ".stop(stopped?: bool)", [p("stopped", "bool", defaultValue: "true", optional: true)], summary: "Stops skeletal animation playback on a Model.", example: "Model(\"hero.usdz\").stop()", insert: "stop()", section: "3D"),
        Spec("speed", ".speed(multiplier: number)", [p("multiplier", "number")], summary: "Sets playback speed multiplier for a Model's active skeletal animation.", example: "Model(\"hero.usdz\").play(\"walk\").speed(1.5)", insert: "speed(1)", section: "3D"),
        Spec("time", ".time(seconds: number)", [p("seconds", "number")], summary: "Sets the playback sample time in seconds on a Model.", example: "Model(\"hero.usdz\").play(\"walk\").stop().time(0.5)", insert: "time(0)", section: "3D"),
        Spec("attach", ".attach(joint: string) | .attach(to: string, joint: string)", [p("joint", "string"), p("to", "string", optional: true)], summary: "Attaches a 3D Mesh, Group, Light, Model, or Panel3D to an animated joint of its parent or named Model.", example: "Mesh(.box).attach(\"rightHand\")", insert: "attach(\"\")", section: "3D"),
        Spec("materialColors", ".materialColors([material: color | [\"color\": c, \"texture\": false, \"tint\": true]])", [p("_0", "record")], summary: "Gives glTF materials of a Model their own colour by material name (\"Hood.001\" matches \"hood\"), \"prefix.*\" or \"*\": the colour replaces the material's own, texture: false drops its texture and tint: true keeps the node's .color multiplied in. Works with lit, glyph, water and ASCII looks; up to 32 entries. Plugin engine 1.9.0.", example: "Model(\"dog.glb\").materialColors([\"hood\": \"#111111\", \"trim\": [\"color\": \"#f4f1ea\", \"texture\": false]])", insert: "materialColors([\"\": \"#ffffff\"])", section: "3D"),
        Spec("meshes", ".meshes(hide: [names], show: [names])", [p("hide", "[string]", optional: true), p("show", "[string]", optional: true)], summary: "Hides glTF mesh nodes of a Model by name or \"prefix.*\" (show wins over hide) in every pass, picking and bounds, while its skeleton, clips and rig keep running: outfits and props on one character.", example: "Model(\"farmer.glb\").meshes(hide: [\"wear.*\"], show: [\"wear.legs.hakama\"])", insert: "meshes(hide: [\"\"])", section: "3D"),
        Spec("sway", ".sway(wind: true, push: [ids], radius: 1.2, stiffness: 6, damping: 0.6, amount: 1, kick: value)", [p("wind", "bool", defaultValue: "true", optional: true), p("push", "[string]", optional: true), p("radius", "number", defaultValue: "1.2", optional: true), p("stiffness", "number", defaultValue: "6", optional: true), p("damping", "number", defaultValue: "0.6", optional: true), p("amount", "number", defaultValue: "1", optional: true), p("kick", "any", optional: true)], summary: "Spring-damped tilt of a 3D node around its origin: rippling with the wind, bending away from the nodes in push and shaking when kick changes, all in the engine.", example: "Model(\"crops.glb\").part(\"crop.corn.ripe\").sway(push: [\"farmer\"], kick: harvests)", insert: "sway()", section: "3D"),
        Spec("hoverable", ".hoverable(on: bool)", [p("on", "bool")], summary: "With false, on hover3d skips this node and its children: the pointer reads through them to what is behind.", example: "Mesh(.plane).size(40).hoverable(false)", insert: "hoverable(false)", section: "3D"),
        Spec("part", ".part(name: string)", [p("name", "string")], summary: "Draws only one node or joint of a Model (with its children): the triangles bound to it, in every pass, with pick and hit on that part alone. A name the model doesn't have draws nothing and logs it.", example: "Model(\"crops.glb\").part(\"crop.tomato.ripe\")", insert: "part(\"\")", section: "3D"),
        Spec("footIK", ".footIK(feet: [string], weight?: number, maxStep?: number, align?: bool, events?: bool, tilt?: number)", [p("feet", "[string]"), p("weight", "number", defaultValue: "1", optional: true), p("maxStep", "number", defaultValue: "0.45", optional: true), p("align", "bool", defaultValue: "true", optional: true), p("events", "bool", defaultValue: "true", optional: true), p("tilt", "number", defaultValue: "35", optional: true)], summary: "Two-bone foot IK on a Model: each foot (its parent is the shin, the shin's parent the thigh) lands on the Terrain, Mesh or Voxels under it, the hips drop or rise to the lower foot, feet tilt to the surface and footsteps fire on animationEvent.", example: "Model(\"farmer.glb\").footIK([\"foot_L\", \"foot_R\"])", insert: "footIK([\"foot_L\", \"foot_R\"])", section: "3D"),
        Spec("lookAt", ".lookAt(target: [number] | string, joints?: [string], eyes?: [string], weight?: number, limits?: [number], smoothing?: number)", [p("target", "[number] | string"), p("joints", "[string]", defaultValue: "[\"head\", \"neck\"]", optional: true), p("eyes", "[string]", optional: true), p("weight", "number", defaultValue: "1", optional: true), p("limits", "[number]", defaultValue: "[70, 40]", optional: true), p("smoothing", "number", defaultValue: "0.15", optional: true)], summary: "Turns a Model's head (and the joints listed after it, down the spine) towards a world point or a node id, within yaw and pitch limits in degrees, eased over smoothing seconds; a target far behind fades the look out.", example: "Model(\"farmer.glb\").lookAt(target: \"dog\", joints: [\"head\", \"neck\", \"spine_3\"])", insert: "lookAt(target: [0, 1.5, 0])", section: "3D"),
        Spec("springBones", ".springBones(joints: [string], stiffness?: number, damping?: number, gravity?: number | [number], wind?: bool | [number])", [p("joints", "[string]"), p("stiffness", "number", defaultValue: "0.6", optional: true), p("damping", "number", defaultValue: "0.2", optional: true), p("gravity", "number | [number]", defaultValue: "0.6", optional: true), p("wind", "bool | [number]", optional: true)], summary: "Secondary motion for a joint chain on a Model (scarf, hair, tail): the chain lags behind the character's motion, springs back to the animated pose, sags with gravity and sways in wind (a vector, or true for the scene's .wind fields). Fixed 120 Hz steps, up to 4 chains of 12 joints.", example: "Model(\"farmer.glb\").springBones([\"scarf_1\", \"scarf_2\", \"scarf_3\"], wind: [1, 0, 0])", insert: "springBones([\"\", \"\"])", section: "3D"),
        Spec("locomotion", ".locomotion(walk: string, run?: string, idle?: string, speeds?: [number], lean?: number, face?: bool, turn?: number, blend?: number)", [p("walk", "string"), p("run", "string", optional: true), p("idle", "string", optional: true), p("speeds", "[number]", defaultValue: "[1.2, 2.8]", optional: true), p("lean", "number", defaultValue: "1", optional: true), p("face", "bool", defaultValue: "false", optional: true), p("turn", "number", defaultValue: "10", optional: true), p("blend", "number", defaultValue: "0.25", optional: true)], summary: "Drives a Model's walk, run and idle clips from how fast the node actually moves: speeds are the world speeds the clips were made for, so the stride matches the ground; walk and run blend in phase, idle and walk cross-fade, the body leans into acceleration and turns, and face: true turns the body towards its motion with a critically damped spring.", example: "Model(\"farmer.glb\").position([x, 0, z]).locomotion(walk: \"walk\", run: \"jog\", idle: \"idle\", speeds: [1.2, 2.8], face: true)", insert: "locomotion(walk: \"walk\", idle: \"idle\")", section: "3D"),
        Spec("mix", ".mix(clip: string, weight?: number, joint?: string, sync?: bool, loop?: bool, additive?: bool)", [p("clip", "string"), p("weight", "number", defaultValue: "1", optional: true), p("joint", "string", optional: true), p("sync", "bool", optional: true), p("loop", "bool", defaultValue: "true", optional: true), p("additive", "bool", defaultValue: "false", optional: true)], summary: "Blends a second animation clip over a Model's playing clip by weight (0...1). Without joint: it follows the base clip's phase (walk/run blends); with joint: only that joint's subtree, on its own clock (upper-body layers). additive: true adds the clip's motion relative to its first frame on top of the pose (blinks, breathing) on its own clock. Up to 4 layers; joints the clip doesn't animate keep the base pose.", example: "Model(\"robot.glb\").play(\"walk\").mix(\"run\", weight: speed).mix(\"wave\", joint: \"chest\")", insert: "mix(\"\", weight: 1)", section: "3D"),
        Spec("events", ".events(markers: [[number, string]] | [string: [[number, string]]])", [p("markers", "[[number, string]]")], summary: "Registers custom animation keyframe event markers fired via on animationEvent(name).", example: "Model(\"hero.usdz\").play(\"walk\").events([\"walk\": [[0.25, \"step\"]]])", insert: "events([])", section: "3D"),
    ]

    private static let stdlibSpecs: [Spec] = [
        Spec("count", "count(collection: list|record|string, predicate?: x => bool) -> int", [p("collection", "list|record|string"), p("predicate", "x => bool", optional: true)], returns: "int", summary: "Returns element/character count, or count of items matching a predicate.", example: "count(items)", section: "Collections"),
        Spec("len", "len(collection: list|record|string) -> int", [p("collection", "list|record|string")], returns: "int", summary: "Alias for count(): returns number of elements or characters.", example: "len(items)", section: "Collections"),
        Spec("isEmpty", "isEmpty(value: list|record|string) -> bool", [p("value", "list|record|string")], returns: "bool", summary: "Returns true when the list, record, or string is empty (or nil).", example: "isEmpty(query)", section: "Collections"),
        Spec("first", "first(list: [any], predicate?: x => bool) -> any?", [p("list", "[any]"), p("predicate", "x => bool", optional: true)], returns: "any?", summary: "Returns the first item of a list, or the first item matching a predicate.", example: "first(users, u => u.online)", section: "Collections"),
        Spec("find", "find(list: [any], predicate: x => bool) -> any?", [p("list", "[any]"), p("predicate", "x => bool")], returns: "any?", summary: "Returns the first item matching predicate, or nil.", example: "find(chats, c => c.id == selected)", section: "Collections"),
        Spec("findIndex", "findIndex(list: [any], predicate: x => bool) -> int", [p("list", "[any]"), p("predicate", "x => bool")], returns: "int", summary: "Returns the 0-based index of the first matching item, or -1.", example: "findIndex(items, x => x.id == target)", section: "Collections"),
        Spec("last", "last(list: [any]) -> any?", [p("list", "[any]")], returns: "any?", summary: "Returns the last item of a list, or nil when empty.", example: "last(messages)", section: "Collections"),
        Spec("slice", "slice(list: [any], start: int, end?: int) -> [any]", [p("list", "[any]"), p("start", "int"), p("end", "int", optional: true)], returns: "[any]", summary: "Returns a sublist from start up to exclusive end index.", example: "slice(items, 0, 5)", section: "Collections"),
        Spec("range", "range(startOrEnd: int, end?: int) -> [int]", [p("startOrEnd", "int"), p("end", "int", optional: true)], returns: "[int]", summary: "Builds a list of integers [0..<n] or [start..<end].", example: "range(5)", section: "Collections"),
        Spec("contains", "contains(container: list|string|record, value: any) -> bool", [p("container", "list|string|record"), p("value", "any")], returns: "bool", summary: "Returns true when a list contains value, a string contains substring, or a record has key.", example: "contains(text, query)", section: "Collections"),
        Spec("keys", "keys(record: record) -> [string]", [p("record", "record")], returns: "[string]", summary: "Returns the sorted list of keys in a record.", example: "keys(settings)", section: "Collections"),
        Spec("sum", "sum(list: [any], selector?: string | (x => number)) -> number", [p("list", "[any]"), p("selector", "string | (x => number)", optional: true)], returns: "number", summary: "Sums numbers in a list, optionally extracting a field or lambda value.", example: "sum(lines, l => l.price * l.qty)", section: "Collections"),
        Spec("sort", "sort(list: [any], field?: string) -> [any]", [p("list", "[any]"), p("field", "string", optional: true)], returns: "[any]", summary: "Returns a sorted copy of a list, optionally by record field.", example: "sort(names)", section: "Collections"),
        Spec("sorted", "sorted(list: [any], field?: string) -> [any]", [p("list", "[any]"), p("field", "string", optional: true)], returns: "[any]", summary: "Alias for sort(): returns a sorted copy of a list.", example: "sorted(names)", section: "Collections"),
        Spec("reverse", "reverse(list: [any]) -> [any]", [p("list", "[any]")], returns: "[any]", summary: "Returns a reversed copy of a list.", example: "reverse(history)", section: "Collections"),
        Spec("reversed", "reversed(list: [any]) -> [any]", [p("list", "[any]")], returns: "[any]", summary: "Alias for reverse(): returns a reversed copy of a list.", example: "reversed(history)", section: "Collections"),
        Spec("filterEq", "filterEq(list: [record], field: string, value: any) -> [record]", [p("list", "[record]"), p("field", "string"), p("value", "any")], returns: "[record]", summary: "Filters records whose field equals value.", example: "filterEq(peers, \"kind\", \"bot\")", section: "Collections"),
        Spec("where", "where(list: [record], field: string, value: any) -> [record]", [p("list", "[record]"), p("field", "string"), p("value", "any")], returns: "[record]", summary: "Alias for filterEq(): filters records whose field equals value.", example: "where(chats, \"isUnread\", true)", section: "Collections"),
        Spec("map", "map(list: [any], transform: (x, i?) => any | string) -> [any]", [p("list", "[any]"), p("transform", "(x, i?) => any")], returns: "[any]", summary: "Transforms each item with a lambda or field name.", example: "map(users, u => u.title)", section: "Collections"),
        Spec("filter", "filter(list: [any], predicate: (x, i?) => bool | string) -> [any]", [p("list", "[any]"), p("predicate", "(x, i?) => bool")], returns: "[any]", summary: "Keeps items where predicate is truthy.", example: "filter(chats, c => c.isUnread)", section: "Collections"),
        Spec("sortBy", "sortBy(list: [any], key: (x, i?) => any | string) -> [any]", [p("list", "[any]"), p("key", "(x, i?) => any")], returns: "[any]", summary: "Stable ascending sort by lambda or field key.", example: "sortBy(chats, c => c.title)", section: "Collections"),
        Spec("groupBy", "groupBy(list: [any], key: (x, i?) => string) -> [string: [any]]", [p("list", "[any]"), p("key", "(x, i?) => string")], returns: "[string: [any]]", summary: "Groups items into a record of lists keyed by the scalar key string.", example: "groupBy(items, x => x.section)", section: "Collections"),
        Spec("reduce", "reduce(list: [any], initial: any, combine: (acc, x, i?) => any) -> any", [p("list", "[any]"), p("initial", "any"), p("combine", "(acc, x, i?) => any")], returns: "any", summary: "Folds a list into one value starting from initial.", example: "reduce(nums, 0, (acc, n) => acc + n)", section: "Collections"),
        Spec("any", "any(list: [any], predicate: (x, i?) => bool) -> bool", [p("list", "[any]"), p("predicate", "(x, i?) => bool")], returns: "bool", summary: "Returns true if at least one item satisfies predicate.", example: "any(chats, c => c.unreadCount > 0)", section: "Collections"),
        Spec("all", "all(list: [any], predicate: (x, i?) => bool) -> bool", [p("list", "[any]"), p("predicate", "(x, i?) => bool")], returns: "bool", summary: "Returns true if every item satisfies predicate.", example: "all(fields, f => !isEmpty(f))", section: "Collections"),
        Spec("minBy", "minBy(list: [any], key: (x, i?) => any) -> any?", [p("list", "[any]"), p("key", "(x, i?) => any")], returns: "any?", summary: "Returns the item with the smallest key value.", example: "minBy(offers, o => o.price)", section: "Collections"),
        Spec("maxBy", "maxBy(list: [any], key: (x, i?) => any) -> any?", [p("list", "[any]"), p("key", "(x, i?) => any")], returns: "any?", summary: "Returns the item with the largest key value.", example: "maxBy(messages, m => m.timestamp)", section: "Collections"),
        Spec("removeAt", "removeAt(list: [any], index: int) -> [any]", [p("list", "[any]"), p("index", "int")], returns: "[any]", summary: "Returns a copy of the list without the item at index; an index out of range returns the list unchanged.", example: "removeAt(items, 0)", section: "Collections"),
        Spec("unique", "unique(list: [any]) -> [any]", [p("list", "[any]")], returns: "[any]", summary: "Deduplicates a list, preserving the first occurrence of each value.", example: "unique([3, 1, 3])", section: "Collections"),
        Spec("zip", "zip(left: [any], right: [any]) -> [[any]]", [p("left", "[any]"), p("right", "[any]")], returns: "[[any]]", summary: "Pairs elements from two lists into [a, b] tuples up to the shorter length.", example: "zip([1, 2], [\"a\", \"b\"])", section: "Collections"),
        Spec("chunk", "chunk(list: [any], size: int) -> [[any]]", [p("list", "[any]"), p("size", "int")], returns: "[[any]]", summary: "Splits a list into contiguous chunks of at most size elements.", example: "chunk(items, 3)", section: "Collections"),
        Spec("str", "str(value: any) -> string", [p("value", "any")], returns: "string", summary: "Converts any value to its string representation.", example: "str(42)", section: "Strings"),
        Spec("string", "string(value: any) -> string", [p("value", "any")], returns: "string", summary: "Alias for str(): converts any value to a string.", example: "string(42)", section: "Strings"),
        Spec("capitalize", "capitalize(text: string) -> string", [p("text", "string")], returns: "string", summary: "Foundation's String.capitalized: every word starts with its titlecase letter, the rest lower case.", example: "capitalize(\"snake_case_key\")", section: "Strings"),
        Spec("symbolAvailable", "symbolAvailable(name: string) -> bool", [p("name", "string")], returns: "bool", summary: "True when the SF Symbol exists on this Mac; false before macOS 11.", example: "symbolAvailable(\"lock.shield.fill\")", section: "Visuals"),
        Spec("imageSize", "imageSize(name: string) -> [double]?", [p("name", "string")], returns: "[double]?", summary: "[width, height] in points of the host's theme or host image at its natural size, nil when unknown.", example: "imageSize(\"icon.next\")", section: "Visuals"),
        Spec("upper", "upper(text: string) -> string", [p("text", "string")], returns: "string", summary: "Converts a string to uppercase.", example: "upper(\"hello\")", section: "Strings"),
        Spec("lower", "lower(text: string) -> string", [p("text", "string")], returns: "string", summary: "Converts a string to lowercase.", example: "lower(query)", section: "Strings"),
        Spec("trim", "trim(text: string) -> string", [p("text", "string")], returns: "string", summary: "Strips leading and trailing whitespace.", example: "trim(input)", section: "Strings"),
        Spec("join", "join(list: [any], separator: string) -> string", [p("list", "[any]"), p("separator", "string")], returns: "string", summary: "Joins list elements into a string with separator.", example: "join(tags, \", \")", section: "Strings"),
        Spec("split", "split(text: string, separator: string) -> [string]?", [p("text", "string"), p("separator", "string")], returns: "[string]?", summary: "Splits a string on literal separator occurrences.", example: "split(\"a,b,c\", \",\")", section: "Strings"),
        Spec("replace", "replace(text: string, target: string, replacement: string) -> string?", [p("text", "string"), p("target", "string"), p("replacement", "string")], returns: "string?", summary: "Replaces every literal occurrence of target with replacement.", example: "replace(text, \"old\", \"new\")", section: "Strings"),
        Spec("startsWith", "startsWith(text: string, prefix: string) -> bool?", [p("text", "string"), p("prefix", "string")], returns: "bool?", summary: "Returns true when text begins with prefix.", example: "startsWith(url, \"https://\")", section: "Strings"),
        Spec("endsWith", "endsWith(text: string, suffix: string) -> bool?", [p("text", "string"), p("suffix", "string")], returns: "bool?", summary: "Returns true when text ends with suffix.", example: "endsWith(name, \".loom\")", section: "Strings"),
        Spec("indexOf", "indexOf(text: string|list, part: any, from?: int) -> int", [p("text", "string|list"), p("part", "any"), p("from", "int", optional: true)], returns: "int", summary: "Returns the character index of the first occurrence of part in text (or of an equal item in a list) at or after from, or -1.", example: "indexOf(lower(title), lower(query))", section: "Strings"),
        Spec("substring", "substring(text: string, from: int, to?: int) -> string", [p("text", "string"), p("from", "int"), p("to", "int", optional: true)], returns: "string", summary: "Extracts characters from index from up to optional exclusive to.", example: "substring(title, 0, 12)", section: "Strings"),
        Spec("substr", "substr(text: string, from: int, to?: int) -> string", [p("text", "string"), p("from", "int"), p("to", "int", optional: true)], returns: "string", summary: "Alias for substring().", example: "substr(title, 0, 12)", section: "Strings"),
        Spec("padStart", "padStart(text: string, width: int, pad?: string) -> string", [p("text", "string"), p("width", "int"), p("pad", "string", defaultValue: "\" \"", optional: true)], returns: "string", summary: "Pads text on the left up to width characters.", example: "padStart(str(sec), 2, \"0\")", section: "Strings"),
        Spec("padEnd", "padEnd(text: string, width: int, pad?: string) -> string", [p("text", "string"), p("width", "int"), p("pad", "string", defaultValue: "\" \"", optional: true)], returns: "string", summary: "Pads text on the right up to width characters.", example: "padEnd(label, 10)", section: "Strings"),
        Spec("utf16", "utf16(text: string) -> int", [p("text", "string")], returns: "int", summary: "Returns the UTF-16 code unit count (matching NSString.length and host limits).", example: "utf16(bio)", section: "Strings"),
        Spec("splitWhitespace", "splitWhitespace(text: string) -> [string]", [p("text", "string")], returns: "[string]", summary: "Splits text at every run of whitespace characters (Unicode White_Space, as Swift Character.isWhitespace: spaces, tabs, newlines, no-break, ideographic and other Unicode spaces) and drops empty pieces; lower(join(splitWhitespace(q), \" \")) collapses a typed query.", example: "join(splitWhitespace(query), \" \")", section: "Strings"),
        Spec("codepoints", "codepoints(text: string) -> [int]", [p("text", "string")], returns: "[int]", summary: "The Unicode scalar values of text in order: codepoints(\"👍🏽\") is [128077, 127997].", example: "codepoints(emoji)[0]", section: "Strings"),
        Spec("fromCodepoints", "fromCodepoints(values: [int]) -> string?", [p("values", "[int]")], returns: "string?", summary: "The string of the Unicode scalar values, the inverse of codepoints; nil when a value is not a valid scalar.", example: "fromCodepoints(filter(codepoints(emoji), c => c != 65039))", section: "Strings"),
        Spec("emojiStripSkinTone", "emojiStripSkinTone(emoji: string) -> string", [p("emoji", "string")], returns: "string", summary: "The emoji without skin tone modifiers (U+1F3FB…U+1F3FF) and emoji presentation selectors (U+FE0F); a text presentation selector (U+FE0E) stays.", example: "emojiStripSkinTone(\"👋🏽\")", section: "Strings"),
        Spec("emojiWithSkinTone", "emojiWithSkinTone(emoji: string, modifier: string) -> string", [p("emoji", "string"), p("modifier", "string", summary: "A skin tone modifier U+1F3FB…U+1F3FF such as \"🏽\".")], returns: "string", summary: "Inserts modifier before every zero width joiner of a ZWJ sequence, or appends it when there is none; pass an emoji without a tone (emojiStripSkinTone).", example: "emojiWithSkinTone(\"👍\", \"🏽\")", section: "Strings"),
        Spec("emojiNormalize", "emojiNormalize(emoji: string) -> string", [p("emoji", "string")], returns: "string", summary: "Adds the emoji presentation selector U+FE0F after every emoji scalar that defaults to text presentation (❤ becomes ❤️) unless a variation selector or skin tone modifier already follows it.", example: "emojiNormalize(\"❤\")", section: "Strings"),
        Spec("textRuns", "textRuns(text: string, marks: [record], base: record?) -> [record]?", [p("text", "string"), p("marks", "[record]"), p("base", "record?")], returns: "[record]?", summary: "Splits text into Text(spans:) records at every mark boundary. A mark has offset and length in UTF-16 units (as host entities count) and any span fields (weight, italic, mono, color, link, emoji, ...); each run takes the base fields, then the fields of every mark covering it in list order. A string replacement substitutes the range once. Offsets refer to the original text. Boundaries inside a surrogate pair move to its start. At most 512 runs.", example: "Text(spans: textRuns(message, map(entities, e => [\"offset\": e.offset, \"length\": e.length, \"weight\": \"bold\"])))", section: "Strings"),
        Spec("length", "length(text: string) -> int", [p("text", "string")], returns: "int", summary: "Alias for utf16(): returns UTF-16 code unit length.", example: "length(bio)", section: "Strings"),
        Spec("format", "format(template: string, args...) -> string?", [p("template", "string"), p("args", "any", optional: true)], returns: "string?", summary: "Formats a template string substituting {0}, {1}, %@, %d, %1$@, and %%.", example: "format(\"{0} of {1}\", current, total)", section: "Strings"),
        Spec("regexMatches", "regexMatches(text: string, pattern: string) -> bool?", [p("text", "string"), p("pattern", "string")], returns: "bool?", summary: "Tests text against a bounded linear-time regular expression (no backtracking).", example: "regexMatches(code, \"^[A-Z0-9]+$\")", section: "Strings"),
        Spec("min", "min(a: number, b: number) -> number", [p("a", "number"), p("b", "number")], returns: "number", summary: "Returns the smaller of two values.", example: "min(a, b)", section: "Math"),
        Spec("max", "max(a: number, b: number) -> number", [p("a", "number"), p("b", "number")], returns: "number", summary: "Returns the larger of two values.", example: "max(0, remaining)", section: "Math"),
        Spec("clamp", "clamp(value: number, low: number, high: number) -> number?", [p("value", "number"), p("low", "number"), p("high", "number")], returns: "number?", summary: "Clamps value into the inclusive range [low, high].", example: "clamp(progress, 0, 1)", section: "Math"),
        Spec("abs", "abs(value: number) -> number", [p("value", "number")], returns: "number", summary: "Returns the absolute value of a number.", example: "abs(delta)", section: "Math"),
        Spec("round", "round(value: number) -> int", [p("value", "number")], returns: "int", summary: "Rounds a number to the nearest integer.", example: "round(3.6)", section: "Math"),
        Spec("floor", "floor(value: number) -> int", [p("value", "number")], returns: "int", summary: "Rounds a number down to an integer.", example: "floor(width / 3)", section: "Math"),
        Spec("ceil", "ceil(value: number) -> int", [p("value", "number")], returns: "int", summary: "Rounds a number up to an integer.", example: "ceil(count / 2)", section: "Math"),
        Spec("fixed", "fixed(value: number, digits: int) -> string", [p("value", "number"), p("digits", "int")], returns: "string", summary: "Formats a number with a fixed number of decimal digits.", example: "fixed(amount, 2)", section: "Math"),
        Spec("compact", "compact(value: number) -> string", [p("value", "number")], returns: "string", summary: "Formats a large integer compactly (e.g. 12345 -> \"12.3K\").", example: "compact(subscribers)", section: "Math"),
        Spec("hex", "hex(value: int) -> string", [p("value", "int")], returns: "string", summary: "Formats an integer as hexadecimal.", example: "hex(255)", section: "Math"),
        Spec("sin", "sin(radians: number) -> double", [p("radians", "number")], returns: "double", summary: "Sine of an angle in radians.", example: "sin(t)", section: "Math"),
        Spec("cos", "cos(radians: number) -> double", [p("radians", "number")], returns: "double", summary: "Cosine of an angle in radians.", example: "cos(t)", section: "Math"),
        Spec("tan", "tan(radians: number) -> double", [p("radians", "number")], returns: "double", summary: "Tangent of an angle in radians.", example: "tan(angle)", section: "Math"),
        Spec("atan2", "atan2(y: number, x: number) -> double", [p("y", "number"), p("x", "number")], returns: "double", summary: "Arc tangent of y / x in radians.", example: "atan2(dy, dx)", section: "Math"),
        Spec("pow", "pow(base: number, exponent: number) -> number", [p("base", "number"), p("exponent", "number")], returns: "number", summary: "Raises base to exponent.", example: "pow(2, 8)", section: "Math"),
        Spec("sqrt", "sqrt(value: number) -> double?", [p("value", "number")], returns: "double?", summary: "Square root of a non-negative number (nil below 0).", example: "sqrt(dx * dx + dy * dy)", section: "Math"),
        Spec("log", "log(value: number, base?: number) -> double?", [p("value", "number"), p("base", "number", optional: true)], returns: "double?", summary: "Natural logarithm of a positive number, or its logarithm in base (positive, not 1); nil otherwise.", example: "log(abs(dx), 25) * 25", section: "Math"),
        Spec("random", "random(seed: int, max?: int) -> number", [p("seed", "int"), p("max", "int", optional: true)], returns: "number", summary: "Deterministic pseudo-random 0…1 double, or 0…(max-1) int for a seed.", example: "random(i, 10)", section: "Math"),
        Spec("placeDisc", "placeDisc(spec: record) -> [double]?", [p("spec", "record", summary: "size [w, h], step, margin, rects [[x, y, w, h]], discs [[x, y, r]], mode \"nearest\" or \"best\" and the fields of the mode.")], returns: "[double]?", summary: "Scans a grid of points in a box with rectangle and disc obstacles: the nearest free point to a target ([x, y]) or the point with the best weighted score and the largest scale that fits there ([x, y, scale]); nil when none qualifies.", example: "placeDisc([\"size\": [360, 220], \"step\": 4, \"margin\": 40, \"mode\": \"nearest\", \"to\": [100, 60], \"inset\": 40, \"clearance\": 30, \"rects\": zones])", section: "Math"),
        Spec("sha256", "sha256(text: string) -> string?", [p("text", "string")], returns: "string?", summary: "Returns lowercase hexadecimal SHA-256 digest of text.", example: "sha256(\"abc\")", section: "Encoding"),
        Spec("uuid", "uuid(seed: string) -> string?", [p("seed", "string")], returns: "string?", summary: "Derives a deterministic version-8 UUID string from seed.", example: "uuid(\"inbox:42\")", section: "Encoding"),
        Spec("percentEncode", "percentEncode(text: string, allowed?: \"path\"|\"segment\"|\"query\"|\"fragment\"|\"host\"|\"unreserved\") -> string?", [p("text", "string"), p("allowed", "string", defaultValue: "\"path\"", optional: true)], returns: "string?", summary: "Percent-encodes the characters a URL part does not allow, as Foundation's addingPercentEncoding; nil for an unknown set.", example: "percentEncode(slug, \"segment\")", section: "Encoding"),
        Spec("base64", "base64(text: string) -> string?", [p("text", "string")], returns: "string?", summary: "Encodes UTF-8 text as Base64.", example: "base64(\"hello\")", section: "Encoding"),
        Spec("base64Decode", "base64Decode(encoded: string) -> string?", [p("encoded", "string")], returns: "string?", summary: "Decodes Base64 into UTF-8 text, returning nil if invalid.", example: "base64Decode(encoded)", section: "Encoding"),
        Spec("l10n", "l10n(key: string, args...) -> string", [p("key", "string", summary: "Localizable.strings key."), p("args", "any", optional: true)], returns: "string", summary: "Looks up a localized string key and formats positional arguments.", example: "l10n(\"Settings.Title\")", insert: "l10n(\"\")", section: "Localization"),
        Spec("tr", "tr(key: string, args...) -> string", [p("key", "string"), p("args", "any", optional: true)], returns: "string", summary: "Alias for l10n(): looks up a localized string key.", example: "tr(\"Settings.Title\")", insert: "tr(\"\")", section: "Localization"),
        Spec("plural", "plural(count: int, one: string, other: string) -> string", [p("count", "int"), p("one", "string"), p("other", "string")], returns: "string", summary: "Chooses singular or plural template replacing # with count.", example: "plural(n, \"# file\", \"# files\")", section: "Localization"),
        Spec("l10nPlural", "l10nPlural(key: string, count: int, args...) -> string?", [p("key", "string"), p("count", "int"), p("args", "any", optional: true)], returns: "string?", summary: "Resolves a pluralized localization key (_one/_other/language rules) for count.", example: "l10nPlural(\"Inbox.Messages\", count(messages))", insert: "l10nPlural(\"\", )", section: "Localization"),
        Spec("formatNumber", "formatNumber(value: number, maxDigits?: int) -> string?", [p("value", "number"), p("maxDigits", "int", optional: true)], returns: "string?", summary: "Locale-aware decimal number formatting.", example: "formatNumber(1234.5, 1)", section: "Formatting"),
        Spec("formatCurrency", "formatCurrency(value: number, code: string) -> string?", [p("value", "number"), p("code", "string", summary: "3-letter uppercase ISO currency code, e.g. \"USD\".")], returns: "string?", summary: "Locale-aware currency formatting using a 3-letter ISO currency code.", example: "formatCurrency(19.99, \"USD\")", section: "Formatting"),
        Spec("formatDate", "formatDate(timestamp: number, style?: \"short\"|\"medium\"|\"long\"|\"full\"|\"time\"|\"dateTime\"|\"shortDateTime\"|\"longDateTime\"|\"mediumDateTime\"|\"dateTimeSeconds\"|template|record, locale?: string, zone?: string) -> string?", [p("timestamp", "number"), p("style", "string", defaultValue: "\"medium\"", optional: true, summary: "A style keyword, a date template such as \"d MMM yyyy\" localized for the locale, or a record [\"pattern\": \"MMM d\", \"calendar\": \"gregorian\"] for an exact pattern or (style:) a style in a fixed calendar."), p("locale", "string", optional: true, summary: "A locale identifier such as \"ru\"; the environment's locale by default."), p("zone", "string", optional: true, summary: "An IANA time zone; the environment's time zone by default.")], returns: "string?", summary: "Formats a Unix timestamp in seconds using the environment's locale and time zone, in a style or a localized date template.", example: "formatDate(msg.timestamp, \"dateTime\")", section: "Formatting"),
        Spec("mixColors", "mixColors(from: ColorToken, to: ColorToken, fraction: number, space?: string) -> string?", [p("from", "ColorToken"), p("to", "ColorToken"), p("fraction", "number", summary: "0 gives from, 1 gives to."), p("space", "string", optional: true, summary: "\"hsb\" walks hue along the shorter arc and saturation and brightness in a straight line from the sRGB HSB of both colours, giving a Generic RGB colour like NSColor(calibratedHue:saturation:brightness:alpha:).")], returns: "string?", summary: "Blends two colours (theme tokens, hex colours, color() values) in Generic RGB like NSColor.blended(withFraction:of:), or in HSB with space \"hsb\", resolved against the live theme, so the result follows light and dark mode and palette changes; use color(c, opacity:) for alpha.", example: "mixColors(.background, .text, 0.06)", section: "Color"),
        Spec("bitAnd", "bitAnd(a: int, b: int) -> int?", [p("a", "int"), p("b", "int")], returns: "int?", summary: "Bitwise and of two 64-bit integers, as Swift a & b: bitAnd(hash, 2147483647) keeps the low 31 bits.", example: "bitAnd(hash, 2147483647)", section: "Math"),
        Spec("bitOr", "bitOr(a: int, b: int) -> int?", [p("a", "int"), p("b", "int")], returns: "int?", summary: "Bitwise or of two 64-bit integers, as Swift a | b.", example: "bitOr(flags, 4)", section: "Math"),
        Spec("bitXor", "bitXor(a: int, b: int) -> int?", [p("a", "int"), p("b", "int")], returns: "int?", summary: "Bitwise exclusive or of two 64-bit integers, as Swift a ^ b.", example: "bitXor(wrapMul(i, 2654435761), tick * 40503)", section: "Math"),
        Spec("shiftLeft", "shiftLeft(a: int, n: int) -> int?", [p("a", "int"), p("n", "int")], returns: "int?", summary: "a shifted left by n bits, as Swift a << n on Int: bits past 64 are dropped and n of 64 or more gives 0.", example: "shiftLeft(1, 5)", section: "Math"),
        Spec("shiftRight", "shiftRight(a: int, n: int) -> int?", [p("a", "int"), p("n", "int")], returns: "int?", summary: "a shifted right by n bits, as Swift a >> n on Int (the sign bit fills from the left; mask to 32 bits first for UInt32 semantics).", example: "shiftRight(x, 13)", section: "Math"),
        Spec("wrapMul", "wrapMul(a: int, b: int) -> int?", [p("a", "int"), p("b", "int")], returns: "int?", summary: "The wrapping 64-bit product, as Swift a &* b on Int; a plain * that overflows becomes a double instead.", example: "wrapMul(index, 2654435761)", section: "Math"),
        Spec("hash32", "hash32(a: int, salt: int) -> int?", [p("a", "int"), p("salt", "int")], returns: "int?", summary: "A deterministic 32-bit mix of a and salt (0...4294967295): x = UInt32(truncating: a &* 73856093 ^ salt &* 19349663), then x ^= x >> 13, x &*= 0x5bd1e995, x ^= x >> 15. hash32(i, salt) % 10000 / 10000.0 is a 0...1 noise.", example: "hash32(index, 52) % 10000 / 10000.0", section: "Math"),
        Spec("dateParts", "dateParts(timestamp: number, zone?: string) -> record?", [p("timestamp", "number"), p("zone", "string", optional: true, summary: "An IANA time zone; the environment's time zone by default.")], returns: "record?", summary: "Local-time parts of a Unix timestamp: year, month (1-12), day, hour, minute, second, weekday (1 is Sunday), dayOfYear (1-based) and tzOffset in seconds.", example: "dateParts(msg.timestamp).hour", section: "Formatting"),
        Spec("shortTime", "shortTime(hour: int, minute: int, locale?: string) -> string?", [p("hour", "int"), p("minute", "int"), p("locale", "string", optional: true)], returns: "string?", summary: "A time of day in the locale's short style, 12 or 24 hour as the locale writes it.", example: "shortTime(parts.hour, parts.minute)", section: "Formatting"),
        Spec("uses12HourClock", "uses12HourClock(locale?: string) -> bool?", [p("locale", "string", optional: true)], returns: "bool?", summary: "True when the locale writes the short time with an AM/PM marker.", example: "uses12HourClock()", section: "Formatting"),
        Spec("datePattern", "datePattern(template: string, locale?: string) -> string?", [p("template", "string", summary: "A date template such as \"MdY\"."), p("locale", "string", optional: true)], returns: "string?", summary: "The locale's date pattern for a template: datePattern(\"MdY\") is \"M/d/y\" in en_US and \"dd.MM.y\" in ru.", example: "datePattern(\"MdY\")", section: "Formatting"),
        Spec("formatDatePattern", "formatDatePattern(timestamp: number, pattern: string, locale?: string, zone?: string, calendar?: string) -> string?", [p("timestamp", "number"), p("pattern", "string", summary: "An exact date format pattern such as \"dd MMMM yyyy\", used as is."), p("locale", "string", optional: true), p("zone", "string", optional: true), p("calendar", "string", optional: true, summary: "\"locale\" (default) for the locale's calendar or \"current\" for the system calendar.")], returns: "string?", summary: "A Unix timestamp written with an exact date pattern (DateFormatter.dateFormat), unlike formatDate's localized templates. Combine with datePattern to adjust a localized pattern before formatting.", example: "formatDatePattern(ts, datePattern(\"dMMMM\", lang) ?? \"dd MMMM\", lang)", section: "Formatting"),
        Spec("formatPercent", "formatPercent(fraction: number, maxDigits?: int, locale?: string) -> string?", [p("fraction", "number"), p("maxDigits", "int", optional: true), p("locale", "string", optional: true)], returns: "string?", summary: "A fraction (0.02 is 2%) in the locale's percent style, with at most maxDigits fraction digits.", example: "formatPercent(0.0125, 2)", section: "Formatting"),
        Spec("formatCompactNumber", "formatCompactNumber(value: int, locale?: string) -> string?", [p("value", "int"), p("locale", "string", optional: true)], returns: "string?", summary: "A count abbreviated as Telegram counters show it: below 1000 as is, then one decimal at most with K, M, B or T (1234 is 1.2K, 15300 is 15.3K, 1000000 is 1M) and the locale's decimal separator. nil from 10^15.", example: "formatCompactNumber(unread)", section: "Formatting"),
        Spec("currencyName", "currencyName(code: string, locale?: string) -> string?", [p("code", "string"), p("locale", "string", optional: true)], returns: "string?", summary: "The currency's name in the locale, with the English name or the code as fallbacks.", example: "currencyName(\"EUR\")", section: "Formatting"),
        Spec("formatUnits", "formatUnits(value: int|string, decimals: int, maxDigits?: int, minDigits?: int, decimalSeparator?: string, groupingSeparator?: string) -> string?", [p("value", "int"), p("decimals", "int"), p("maxDigits", "int", optional: true), p("minDigits", "int", optional: true), p("decimalSeparator", "string", optional: true), p("groupingSeparator", "string", optional: true)], returns: "string?", summary: "Writes an integer or a string of up to 80 digits as a decimal number with its point shifted by decimals, exactly: no rounding (extra digits are cut), trailing zeros dropped down to minDigits, the integer part grouped in threes.", example: "formatUnits(balance, 9, 2)", section: "Formatting"),
        Spec("relativeDate", "relativeDate(timestamp: number, reference: number) -> string?", [p("timestamp", "number"), p("reference", "number")], returns: "string?", summary: "Formats a Unix timestamp relative to an explicit reference timestamp.", example: "relativeDate(msg.timestamp, now)", section: "Formatting"),
        Spec("formatFileSize", "formatFileSize(bytes: number) -> string?", [p("bytes", "number")], returns: "string?", summary: "Formats a byte count using locale-aware decimal storage units.", example: "formatFileSize(1536000)", section: "Formatting"),
        Spec("formatDuration", "formatDuration(seconds: number, style?: \"full\") -> string?", [p("seconds", "number"), p("style", "string", optional: true, summary: "\"full\" spells every unit out in the locale (\"1 minute, 5 seconds\"), with hours only from an hour up and zero units left out.")], returns: "string?", summary: "Formats elapsed seconds as an abbreviated localized duration, or spelled out with \"full\".", example: "formatDuration(3665)", section: "Formatting"),
        Spec("color", "color(token: ColorToken, opacity?: number) | color(light:, dark:, opacity?:)", [p("token", "ColorToken"), p("opacity", "number", optional: true)], returns: "string", summary: "Builds a colour value string from a theme token or light/dark pair.", example: "color(.accent, opacity: 0.15)", section: "Color"),
        Spec("colour", "colour(token: ColorToken, opacity?: number) -> string", [p("token", "ColorToken"), p("opacity", "number", optional: true)], returns: "string", summary: "Alias for color().", example: "colour(.accent, opacity: 0.15)", section: "Color"),
        Spec("hsl", "hsl(hue: number, saturation: number, lightness: number, alpha?: number) -> string", [p("hue", "number"), p("saturation", "number"), p("lightness", "number"), p("alpha", "number", defaultValue: "1", optional: true)], returns: "string", summary: "Builds a colour value from HSL degrees/percentages and optional alpha.", example: "hsl(210, 60, 45)", section: "Color"),
        Spec("darker", "darker(color: color, amount?: number) -> string?", [p("color", "color"), p("amount", "number", defaultValue: "0.15", optional: true)], returns: "string?", summary: "Darkens a colour value or theme token by scaling its HSB brightness by 1 - amount; a token follows the theme. darker(.red) matches \"red.darker\".", example: "darker(.accent, 0.2)", section: "Color"),
        Spec("lighter", "lighter(color: color, amount?: number) -> string?", [p("color", "color"), p("amount", "number", defaultValue: "0.15", optional: true)], returns: "string?", summary: "Lightens a colour value or theme token by scaling its HSB brightness by 1 + amount (capped at full brightness); a token follows the theme.", example: "lighter(.card, 0.1)", section: "Color"),
        Spec("mix", "mix(a: color, b: color, amount?: number) -> string?", [p("a", "color"), p("b", "color"), p("amount", "number", defaultValue: "0.5", optional: true)], returns: "string?", summary: "Blends two colour values or theme tokens in sRGB with premultiplied alpha: amount 0 is a, 1 is b. Tokens follow the theme; .clear blends towards transparent.", example: "mix(.accent, .white, 0.3)", section: "Color"),
        Spec("oklch", "oklch(color: [number]) -> [double]?", [p("color", "[number]")], returns: "[double]?", summary: "Converts an sRGB colour [r, g, b] with components 0…1 to OKLCH [lightness, chroma, hue in radians].", example: "oklch([0.2, 0.5, 1])", section: "Color"),
        Spec("luma", "luma(color: color) -> double?", [p("color", "color")], returns: "double?", summary: "The Rec. 709 luma 0.2126 r + 0.7152 g + 0.0722 b, 0…1, of a literal colour \"#rrggbb\" or an sRGB list [r, g, b]; nil for a token or a value that isn't a colour. It picks dark or light ink for a fill.", example: "luma(fill) > 0.8 ? \"black\" : \"white\"", section: "Color"),
        Spec("oklchToRGB", "oklchToRGB(lch: [number], steps?: int, factor?: number) -> [double]?", [p("lch", "[number]"), p("steps", "int", defaultValue: "40", optional: true), p("factor", "number", defaultValue: "0.95", optional: true)], returns: "[double]?", summary: "Converts OKLCH [lightness, chroma, hue in radians] to sRGB [r, g, b] 0…1, multiplying the chroma by factor up to steps times until the colour fits in sRGB.", example: "oklchToRGB([0.7, 0.15, 4.4])", section: "Color"),
        Spec("hsla", "hsla(hue: number, saturation: number, lightness: number, alpha: number) -> string", [p("hue", "number"), p("saturation", "number"), p("lightness", "number"), p("alpha", "number")], returns: "string", summary: "Alias for hsl() with alpha.", example: "hsla(210, 60, 45, 0.8)", section: "Color"),
        Spec("cubicBezier", "cubicBezier(x1: number, y1: number, x2: number, y2: number) -> string", [p("x1", "number"), p("y1", "number"), p("x2", "number"), p("y2", "number")], returns: "string", summary: "Builds a custom cubic-bezier timing curve for .animation() and .keyframes().", example: "cubicBezier(0.25, 0, 0.2, 1)", section: "Motion"),
    ]

    static func parsePages(_ pages: [(topic: String, markdown: String)]) -> PageDocs {
        var docs = PageDocs()
        let views = Set(LoomSyntax.views)
        for (topic, markdown) in pages {
            for section in LoomDocs.sections(topic, markdown: markdown) where section.level == 3 {
                for name in section.names {
                    if views.contains(name) {
                        guard docs.views[name] == nil else { continue }
                        docs.views[name] = hoverText(section.lines, dropSignature: true)
                        docs.locations[name] = (topic, section.heading)
                    } else if name.first?.isLowercase == true, docs.modifiers[name] == nil {
                        docs.modifiers[name] = hoverText(section.lines, dropSignature: false)
                        docs.locations["." + name] = (topic, section.heading)
                    }
                }
            }
            var heading = ""
            for line in LoomDocText.markdownLines(markdown) {
                if line.hasPrefix("#") { heading = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) }
                guard line.hasPrefix("- `") else { continue }
                let body = String(line.dropFirst(2))
                for name in extractLeadingModifierNames(body) where docs.modifiers[name] == nil {
                    docs.modifiers[name] = body
                    docs.locations["." + name] = (topic, heading)
                }
            }
        }
        return docs
    }

    static func hoverText(_ lines: [String], dropSignature: Bool) -> String {
        var paragraphs: [String] = []
        var current: [String] = []
        func flush() { if !current.isEmpty { paragraphs.append(current.joined(separator: " ")); current = [] } }
        var fence = false
        for line in lines {
            if line.hasPrefix("```") { fence.toggle(); flush(); continue }
            if fence || line.hasPrefix("    ") { continue }
            if line.trimmingCharacters(in: .whitespaces).isEmpty { flush(); continue }
            if line.hasPrefix("- ") || line.hasPrefix("|") { flush() }
            current.append(line.trimmingCharacters(in: .whitespaces))
        }
        flush()
        if dropSignature, let first = paragraphs.first, first.hasPrefix("`") { paragraphs.removeFirst() }
        if dropSignature { paragraphs.removeAll { $0.hasPrefix("Also written ") } }
        return paragraphs.joined(separator: "\n")
    }

    static func parsePreludeTable(_ markdown: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in LoomDocText.markdownLines(markdown) where line.hasPrefix("| `") {
            let cols = splitTableRow(line)
            guard cols.count >= 3 else { continue }
            let names = extractBacktickIdentifiers(cols[1])
            let desc = cols[2].replacingOccurrences(of: "<br>", with: "\n")
            for name in names where result[name] == nil {
                result[name] = desc
            }
        }
        return result
    }

    static func splitTableRow(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var i = line.startIndex
        var codeTicks = 0
        while i < line.endIndex {
            let ch = line[i]
            if ch == "`" {
                var j = i
                var ticks = 0
                while j < line.endIndex && line[j] == "`" {
                    ticks += 1
                    j = line.index(after: j)
                }
                if codeTicks == 0 {
                    var scan = j
                    var hasClose = false
                    while scan < line.endIndex {
                        if line[scan] == "`" {
                            var end = scan
                            var count = 0
                            while end < line.endIndex && line[end] == "`" {
                                count += 1
                                end = line.index(after: end)
                            }
                            if count == ticks { hasClose = true; break }
                            scan = end
                        } else {
                            scan = line.index(after: scan)
                        }
                    }
                    if hasClose { codeTicks = ticks }
                } else if ticks == codeTicks {
                    codeTicks = 0
                }
                current.append(contentsOf: line[i..<j])
                i = j
                continue
            }
            if codeTicks == 0 && ch == "\\" {
                let next = line.index(after: i)
                if next < line.endIndex && line[next] == "|" {
                    current.append("|")
                    i = line.index(after: next)
                    continue
                }
            }
            if codeTicks == 0 && ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current.removeAll(keepingCapacity: true)
                i = line.index(after: i)
                continue
            }
            current.append(ch)
            i = line.index(after: i)
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func extractBacktickIdentifiers(_ cell: String) -> [String] {
        var out: [String] = []
        var i = cell.startIndex
        while i < cell.endIndex {
            if cell[i] == "`" {
                let start = cell.index(after: i)
                if let end = cell[start...].firstIndex(of: "`") {
                    let inner = String(cell[start..<end])
                    let ident = String(inner.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                    if !ident.isEmpty { out.append(ident) }
                    i = cell.index(after: end)
                    continue
                }
            }
            i = cell.index(after: i)
        }
        return out
    }

    private static func extractLeadingModifierNames(_ bullet: String) -> [String] {
        var out: [String] = []
        let head = String(bullet.prefix(120))
        var i = head.startIndex
        var count = 0
        while i < head.endIndex && count < 4 {
            if head[i] == "`" {
                let start = head.index(after: i)
                if let end = head[start...].firstIndex(of: "`") {
                    var inner = String(head[start..<end])
                    if inner.hasPrefix(".") { inner.removeFirst() }
                    let ident = String(inner.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                    if !ident.isEmpty, ident.first?.isLowercase == true {
                        out.append(ident)
                        count += 1
                    }
                    i = head.index(after: end)
                    continue
                }
            }
            if head[i] == ":" && !out.isEmpty { break }
            i = head.index(after: i)
        }
        return out
    }
}
