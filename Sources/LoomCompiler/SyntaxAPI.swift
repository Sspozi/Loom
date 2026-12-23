import Foundation
import LoomCore

public struct LoomToken: Equatable {
    public enum Kind: Equatable {
        case keyword, view, identifier, number, string, symbol, comment, enumCase, binding, interpolation
    }
    public let kind: Kind
    public let range: NSRange
}

public struct LoomDiagnostic: Equatable {
    public let message: String
    public let line: Int
    public let column: Int
    public let range: NSRange
}

public struct LoomComponentInfo: Equatable {
    public let name: String
    public let parameters: [String]
}

public enum LoomSyntax {
    public static let keywords: Set<String> = ["import", "state", "let", "var", "func", "return", "component", "shader", "if", "else", "for", "in", "key", "id", "title", "content", "true", "false", "nil", "emit", "withAnimation", "animate", "voxels", "pixels", "tilemap", "spritesheet", "type", "enum", "slot", "from", "after", "every", "debounce", "throttle", "async", "await", "try", "catch", "exclusive", "meta", "requires"]

    static func lexed(_ source: String) -> (tokens: [Token], comments: [(Int, Int)]) {
        var lexer = Lexer(source, skipsInvalidCharacters: true)
        var raw: [Token] = []
        var recoveredComments: [(Int, Int)] = []
        do {
            raw = try lexer.tokens()
        } catch {
            raw = lexer.produced
            let offset = max(raw.last?.end ?? 0, lexer.comments.last?.1 ?? 0)
            let start = String.Index(utf16Offset: offset, in: source)
            let line = 1 + source[..<start].utf8.filter { $0 == UInt8(ascii: "\n") }.count
            raw += lexerPartial(source[start...], offset: offset, line: line) { recoveredComments += $0 }
        }
        return (raw, lexer.comments + recoveredComments)
    }

    public static func tokens(_ source: String) -> [LoomToken] {
        let (raw, comments) = lexed(source)
        var out: [LoomToken] = []
        var previousDot = false
        var previousDollar = false
        for t in raw {
            let range = NSRange(location: t.loc.offset, length: max(0, t.end - t.loc.offset))
            switch t.kind {
            case .eof:
                continue
            case let .ident(name):
                let kind: LoomToken.Kind
                if previousDollar { kind = .binding } else if previousDot { kind = .enumCase } else if keywords.contains(name) { kind = .keyword } else if name.first?.isUppercase == true { kind = .view } else { kind = .identifier }
                out.append(LoomToken(kind: kind, range: range))
            case .number:
                out.append(LoomToken(kind: .number, range: range))
            case let .string(s):
                out.append(LoomToken(kind: s.utf8.contains(UInt8(ascii: "\u{1}")) ? .interpolation : .string, range: range))
            case .symbol:
                out.append(LoomToken(kind: .symbol, range: range))
            }
            if case let .symbol(sym) = t.kind {
                previousDot = sym == "."
                previousDollar = sym == "$"
            } else {
                previousDot = false
                previousDollar = false
            }
        }
        for (a, b) in comments { out.append(LoomToken(kind: .comment, range: NSRange(location: a, length: b - a))) }
        return out.sorted { $0.range.location < $1.range.location }
    }

    static func lexerPartial(_ source: some StringProtocol, offset: Int = 0, line: Int = 1, comments: (([(Int, Int)]) -> Void)? = nil) -> [Token] {
        var result: [Token] = []
        var lineStart = source.startIndex
        var consumed = offset
        var line = line
        while lineStart < source.endIndex {
            let ending = source[lineStart...].firstIndex { $0 == "\n" || $0 == "\r\n" }
            let lineEnd = ending ?? source.endIndex
            let nextStart = ending.map { source.index(after: $0) } ?? source.endIndex
            var lexer = Lexer(source[lineStart..<lineEnd], offsetBase: consumed, line: line)
            let tokens = (try? lexer.tokens()) ?? lexer.produced
            let count = tokens.last?.kind == .eof ? tokens.count - 1 : tokens.count
            result.append(contentsOf: tokens.prefix(count))
            comments?(lexer.comments)
            consumed += source[lineStart..<nextStart].utf16.count
            lineStart = nextStart
            line += 1
        }
        return result
    }

    public static func diagnose(_ source: String, prelude: String?, libraries: LoomLibraries? = nil, trust: LoomTrust = .app) -> LoomDiagnostic? {
        do {
            _ = try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: trust)
            return nil
        } catch let e as CompileError {
            return LoomDiagnostic(message: e.message, line: e.line, column: e.column, range: range(source, line: e.line, column: e.column))
        } catch {
            return LoomDiagnostic(message: "\(error)", line: 0, column: 0, range: NSRange(location: 0, length: 0))
        }
    }

    public static func range(_ source: String, line: Int, column: Int) -> NSRange {
        guard line > 0 else { return NSRange(location: 0, length: 0) }
        let utf8 = source.utf8
        var lineStart = utf8.startIndex
        for _ in 1..<line {
            guard let newline = utf8[lineStart...].firstIndex(of: 10) else {
                return NSRange(location: source.utf16.count, length: 1)
            }
            lineStart = utf8.index(after: newline)
        }
        return diagnosticRange(source[lineStart...], offset: lineStart.utf16Offset(in: source), column: column)
    }

    package static func diagnosticRanges(_ source: String, locations: [(line: Int, column: Int)]) -> [NSRange] {
        if locations.count <= 1 { return locations.map { range(source, line: $0.line, column: $0.column) } }
        let utf8 = source.utf8
        let textLength = source.utf16.count
        var lineStarts = [(index: utf8.startIndex, offset: 0)]
        var reachedEnd = false
        return locations.map { location in
            guard location.line > 0 else { return NSRange(location: 0, length: 0) }
            while lineStarts.count < location.line && !reachedEnd {
                guard let last = lineStarts.last, let newline = utf8[last.index...].firstIndex(of: 10) else {
                    reachedEnd = true
                    break
                }
                let start = utf8.index(after: newline)
                lineStarts.append((start, last.offset + source[last.index..<start].utf16.count))
            }
            guard location.line <= lineStarts.count else { return NSRange(location: textLength, length: 1) }
            let start = lineStarts[location.line - 1]
            return diagnosticRange(source[start.index...], offset: start.offset, column: location.column)
        }
    }

    private static func diagnosticRange(_ suffix: Substring, offset startOffset: Int, column: Int) -> NSRange {
        var offset = startOffset
        var start = suffix.startIndex
        var currentColumn = 1
        while start < suffix.endIndex {
            let character = suffix[start]
            if currentColumn >= column || character == "\n" || character == "\r\n" { break }
            offset += character.utf16.count
            currentColumn += Lexer.columnCharacters(character).count
            suffix.formIndex(after: &start)
        }
        guard start < suffix.endIndex, suffix[start] != "\n", suffix[start] != "\r\n" else {
            return NSRange(location: offset, length: 1)
        }
        let character = suffix[start]
        let length = Lexer.isIdentifierPart(character)
            ? suffix[start...].prefix(while: Lexer.isIdentifierPart).utf16.count
            : character.utf16.count
        return NSRange(location: offset, length: length)
    }

    private static let componentKeyword: [UInt8] = Array("component".utf8)
    private static let stateKeyword: [UInt8] = Array("state".utf8)
    private static let letKeyword: [UInt8] = Array("let".utf8)
    private static let varKeyword: [UInt8] = Array("var".utf8)

    public static func components(_ source: String) -> [LoomComponentInfo] {
        let utf8 = source.utf8
        let end = utf8.endIndex
        var result: [LoomComponentInfo] = []
        var i = utf8.startIndex
        lazy var hidden = commentAndStringRanges(source)
        while i < end {
            if utf8[i] != 0x63 {
                i = utf8.index(after: i)
                continue
            }
            guard let afterKeyword = matchASCII(utf8, at: i, literal: componentKeyword) else {
                i = utf8.index(after: i)
                continue
            }
            let offset = i.utf16Offset(in: source)
            if hidden.contains(where: { $0.contains(offset) }) {
                i = afterKeyword
                continue
            }
            let nameStart = skipWhitespace(source, from: afterKeyword)
            guard nameStart > afterKeyword && nameStart < end && isASCIIWordStart(utf8[nameStart]) else {
                i = afterKeyword
                continue
            }
            let nameEnd = skipWordChars(source, from: utf8.index(after: nameStart))
            let name = String(source[nameStart ..< nameEnd])
            let afterNameSpaces = skipWhitespace(source, from: nameEnd)
            if afterNameSpaces < end && utf8[afterNameSpaces] == 0x28 {
                let paramStart = utf8.index(after: afterNameSpaces)
                var close = paramStart
                while close < end && utf8[close] != 0x29 {
                    close = utf8.index(after: close)
                }
                if close < end {
                    let params = parseComponentParameters(source, start: paramStart, end: close)
                    result.append(LoomComponentInfo(name: name, parameters: params))
                    i = utf8.index(after: close)
                    continue
                }
            }
            result.append(LoomComponentInfo(name: name, parameters: []))
            i = afterNameSpaces
        }
        return result
    }

    private static func commentAndStringRanges(_ source: String) -> [Range<Int>] {
        let (tokens, comments) = lexed(source)
        let strings = tokens.compactMap { token -> Range<Int>? in
            guard case .string = token.kind else { return nil }
            return token.loc.offset..<token.end
        }
        return strings + comments.map { $0.0..<$0.1 }
    }

    public static func stateSlots(_ source: String) -> [String] {
        let utf8 = source.utf8
        let end = utf8.endIndex
        var slots: [String] = []
        var i = utf8.startIndex
        while i < end {
            let kwStart = skipWhitespace(source, from: i)
            guard kwStart < end else { break }
            let afterKeyword: String.UTF8View.Index?
            switch utf8[kwStart] {
            case 0x73:
                afterKeyword = matchASCII(utf8, at: kwStart, literal: stateKeyword)
            case 0x6C:
                afterKeyword = matchASCII(utf8, at: kwStart, literal: letKeyword)
            case 0x76:
                afterKeyword = matchASCII(utf8, at: kwStart, literal: varKeyword)
            default:
                afterKeyword = nil
            }
            if let afterKeyword {
                let nameStart = skipWhitespace(source, from: afterKeyword)
                if nameStart > afterKeyword && nameStart < end && isASCIIWordStart(utf8[nameStart]) {
                    let nameEnd = skipWordChars(source, from: utf8.index(after: nameStart))
                    slots.append(String(source[nameStart ..< nameEnd]))
                    i = advanceToNextLineStart(source, from: nameEnd)
                    continue
                }
            }
            i = advanceToNextLineStart(source, from: kwStart)
        }
        return slots
    }

    private static func matchASCII(_ utf8: String.UTF8View, at index: String.UTF8View.Index, literal: [UInt8]) -> String.UTF8View.Index? {
        var i = index
        let end = utf8.endIndex
        for byte in literal {
            guard i < end, utf8[i] == byte else { return nil }
            i = utf8.index(after: i)
        }
        return i
    }

    private static func isASCIIWordStart(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
    }

    private static func isASCIIWordChar(_ byte: UInt8) -> Bool {
        isASCIIWordStart(byte) || (byte >= 0x30 && byte <= 0x39)
    }

    private static func isUnicodeWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isAlphabetic { return true }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .connectorPunctuation:
            return true
        default:
            return scalar.value == 0x200C || scalar.value == 0x200D
        }
    }

    private static func skipWhitespace(_ source: String, from index: String.UTF8View.Index) -> String.UTF8View.Index {
        let utf8 = source.utf8
        let end = utf8.endIndex
        var i = index
        while i < end {
            let b = utf8[i]
            if b < 0x80 {
                if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    i = utf8.index(after: i)
                } else {
                    break
                }
            } else if let scalarIndex = i.samePosition(in: source.unicodeScalars) {
                let scalar = source.unicodeScalars[scalarIndex]
                if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    i = source.unicodeScalars.index(after: scalarIndex)
                } else {
                    break
                }
            } else {
                break
            }
        }
        return i
    }

    private static func skipWordChars(_ source: String, from index: String.UTF8View.Index) -> String.UTF8View.Index {
        let utf8 = source.utf8
        let end = utf8.endIndex
        var i = index
        while i < end {
            let b = utf8[i]
            if b < 0x80 {
                if isASCIIWordChar(b) {
                    i = utf8.index(after: i)
                } else {
                    break
                }
            } else if let scalarIndex = i.samePosition(in: source.unicodeScalars) {
                let scalar = source.unicodeScalars[scalarIndex]
                if isUnicodeWordScalar(scalar) {
                    i = source.unicodeScalars.index(after: scalarIndex)
                } else {
                    break
                }
            } else {
                break
            }
        }
        return i
    }

    private static func advanceToNextLineStart(_ source: String, from index: String.UTF8View.Index) -> String.UTF8View.Index {
        let utf8 = source.utf8
        let end = utf8.endIndex
        var i = index
        while i < end {
            let b = utf8[i]
            if b == 0x0A || b == 0x0B || b == 0x0C {
                return utf8.index(after: i)
            }
            if b == 0x0D {
                let next = utf8.index(after: i)
                if next < end && utf8[next] == 0x0A {
                    return utf8.index(after: next)
                }
                return next
            }
            if b >= 0x80, let scalarIndex = i.samePosition(in: source.unicodeScalars) {
                let scalar = source.unicodeScalars[scalarIndex]
                let next = source.unicodeScalars.index(after: scalarIndex)
                if scalar.value == 0x85 || scalar.value == 0x2028 || scalar.value == 0x2029 {
                    return next
                }
                i = next
                continue
            }
            i = utf8.index(after: i)
        }
        return end
    }

    private static func parseComponentParameters(_ source: String, start: String.UTF8View.Index, end: String.UTF8View.Index) -> [String] {
        let utf8 = source.utf8
        var params: [String] = []
        var cursor = start
        while cursor < end {
            var comma = cursor
            while comma < end && utf8[comma] != 0x2C {
                comma = utf8.index(after: comma)
            }
            var tokenStart = cursor
            while tokenStart < comma && (utf8[tokenStart] == 0x3D || utf8[tokenStart] == 0x3A) {
                tokenStart = utf8.index(after: tokenStart)
            }
            var tokenEnd = tokenStart
            while tokenEnd < comma && utf8[tokenEnd] != 0x3D && utf8[tokenEnd] != 0x3A {
                tokenEnd = utf8.index(after: tokenEnd)
            }
            if tokenEnd > tokenStart {
                let trimmed = trimHorizontalWhitespace(source, start: tokenStart, end: tokenEnd)
                if !trimmed.isEmpty {
                    params.append(trimmed)
                }
            }
            if comma == end { break }
            cursor = utf8.index(after: comma)
        }
        return params
    }

    private static func trimHorizontalWhitespace(_ source: String, start: String.UTF8View.Index, end: String.UTF8View.Index) -> String {
        let utf8 = source.utf8
        var s = start
        while s < end && (utf8[s] == 0x20 || utf8[s] == 0x09) {
            s = utf8.index(after: s)
        }
        var e = end
        while e > s {
            let prev = utf8.index(before: e)
            let b = utf8[prev]
            if b == 0x20 || b == 0x09 {
                e = prev
            } else {
                break
            }
        }
        guard s < e else { return "" }
        if utf8[s] >= 0x80 || utf8[utf8.index(before: e)] >= 0x80 {
            return String(source[s ..< e]).trimmingCharacters(in: .whitespaces)
        }
        return String(source[s ..< e])
    }

    public static let views: [String] = ["VStack", "HStack", "ZStack", "Text", "Image", "Spacer", "Divider", "Button", "Toggle", "TextField", "SearchField", "TokenField", "Slider", "Progress", "ScrollView", "Pager", "List", "LazyGrid", "Grid", "Rect", "Circle", "Path", "MetalView", "Group", "Wrap", "Spinner", "StepSlider", "Media", "Scene3D", "Particles", "Segments", "ViewThatFits", "RadialProgress", "InfiniteProgress", "VoiceBlob", "PieChart", "Chart", "ChartPreview", "ChartLegend", "Svg", "Span", "Physics", "Mesh", "Light", "Voxels", "Terrain", "Model", "GlyphGrass", "Particles3D", "Emitter3D", "NavGrid", "Panel3D", "FireTimer", "TimePicker", "ColorPicker", "CodeField", "KeyEntry", "StoryRing", "GlassWave"]

    public static let modifiers: [String] = {
        var names = Set(PropKey.allCases.map { String(describing: $0) })
        names.formUnion(["padding", "frame", "font", "bold", "color", "fill", "border", "offset", "onTap", "onChange", "fillWidth", "fillHeight", "grow", "shadow", "cornerRadius", "opacity", "animation", "transition", "lineLimit", "lineBreak", "textAlign", "monospaced", "strikethrough", "underline", "hidden", "clip", "scale", "rotation", "accessibility", "priority", "disabled", "pressColor", "justify", "background", "foreground", "tint", "aspect", "glass", "letters", "body3d", "joint3d", "position", "size", "material", "castShadow", "receiveShadow", "visible", "move", "spin", "tag", "play", "stop", "speed", "time", "attach", "events", "mix", "ascii", "footIK", "lookAt", "springBones", "locomotion", "part", "hoverable", "sway", "meshes", "materialColors"])
        names.subtract(["binding", "condition", "items", "key", "onTap", "physics", "scene3d", "node3d", "panel3d", "maskContent"])
        names.insert("onTap")
        return names.sorted()
    }()

    public static let builtins: [String] = Builtin.allCases.filter { !$0.isInternal }.map { String(describing: $0) } + ["len", "tr", "where", "cubicBezier"] + lambdaFunctions.filter { Builtin.named($0) == nil }

    public static let lambdaFunctions: [String] = EachOp.allCases.map { $0 == .find ? "first" : String(describing: $0) } + ["find"]
}
