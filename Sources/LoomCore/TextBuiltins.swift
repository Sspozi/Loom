import Foundation

public enum LoomText {
    public static func isValidEmail(_ email: String) -> Bool {
        if let url = URL(string: email), url.host != nil || url.scheme != nil { return false }
        return email.range(of: #"\A[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,64}\z"#, options: .regularExpression) != nil
    }

    static func changeCase(_ fn: Builtin, _ value: Value) -> Value {
        fn == .lower ? lower(value) : upper(value)
    }

    static func lower(_ value: Value) -> Value {
        guard case let .string(text) = value else { return VM.string(value.text.lowercased()) }
        if keeps(text, from: 65) { return same(value, text) }
        if isASCII(text) {
            guard text.utf8.count <= VM.stringLimit else { return .null }
            var bytes = Array(text.utf8)
            for i in bytes.indices {
                let byte = bytes[i]
                if byte &- 65 < 26 { bytes[i] = byte | 0x20 }
            }
            return .string(String(decoding: bytes, as: UTF8.self))
        }
        if #available(macOS 26, *), keepsLowerScripts(text) { return same(value, text) }
        guard let (lowered, changed) = lowerScriptsResult(text) else { return VM.string(text.lowercased()) }
        return changed ? VM.string(lowered) : same(value, text)
    }

    @available(macOS 26, *)
    static func keepsLowerScripts(_ text: String) -> Bool {
        let utf8 = text.utf8
        let bytes = utf8.span
        var i = 0
        while i < bytes.count {
            let lead = bytes[i]
            if lead < 0x80 {
                if lead &- 65 < 26 { return false }
                i += 1
                continue
            }
            let width = unchangedWidth(lead, bytes[i + 1])
            guard width > 0 else { return false }
            i += width
        }
        return true
    }

    private static func latinCapital(_ next: UInt8) -> Bool {
        (0x80 ... 0x96).contains(next) || (0x98 ... 0x9E).contains(next)
    }

    private static func unchangedWidth(_ lead: UInt8, _ next: UInt8) -> Int {
        switch lead {
        case 0xC2:
            return 2
        case 0xC3:
            return latinCapital(next) ? 0 : 2
        case 0xD0 where next >= 0xB0:
            return 2
        case 0xD1 where next < 0xA0, 0xD8 ... 0xDB:
            return 2
        case 0xE2 where next < 0x84 || (0x98 ... 0x9F).contains(next):
            return 3
        case 0xE3 ... 0xE9:
            return 3
        case 0xEF where next == 0xB8:
            return 3
        case 0xF0 where next == 0x9F:
            return 4
        default:
            return 0
        }
    }

    static func lowerScripts(_ text: String) -> String? {
        lowerScriptsResult(text)?.0
    }

    private static func lowerScriptsResult(_ text: String) -> (String, Bool)? {
        var bytes = Array(text.utf8)
        var changed = false
        var i = 0
        while i < bytes.count {
            let lead = bytes[i]
            if lead < 0x80 {
                if lead &- 65 < 26 {
                    bytes[i] = lead + 32
                    changed = true
                }
                i += 1
                continue
            }
            let next = i + 1 < bytes.count ? bytes[i + 1] : 0
            switch lead {
            case 0xD0:
                if next < 0x90 {
                    bytes[i] = 0xD1
                    bytes[i + 1] = next + 0x10
                    changed = true
                } else if next < 0xA0 {
                    bytes[i + 1] = next + 0x20
                    changed = true
                } else if next < 0xB0 {
                    bytes[i] = 0xD1
                    bytes[i + 1] = next - 0x20
                    changed = true
                }
                i += 2
            case 0xC2:
                guard next >= 0x80, next < 0xC0 else { return nil }
                i += 2
            case 0xC3:
                guard next >= 0x80, next < 0xC0 else { return nil }
                if latinCapital(next) {
                    bytes[i + 1] = next + 0x20
                    changed = true
                }
                i += 2
            default:
                let width = unchangedWidth(lead, next)
                guard width > 0 else { return nil }
                i += width
            }
        }
        return (String(decoding: bytes, as: UTF8.self), changed)
    }

    static func upper(_ value: Value) -> Value {
        guard case let .string(text) = value else { return VM.string(value.text.uppercased()) }
        return keeps(text, from: 97) ? same(value, text) : VM.string(text.uppercased())
    }

    @inline(__always)
    static func same(_ value: Value, _ text: String) -> Value {
        text.utf8.count <= VM.stringLimit ? value : .null
    }

    static func keeps(_ text: String, from: UInt8) -> Bool {
        if #available(macOS 26, *) { return keeps(text.utf8.span, from: from) }
        return keeps(text.utf8, from: from)
    }

    static func keeps(_ bytes: String.UTF8View, from: UInt8) -> Bool {
        for byte in bytes where byte >= 0x80 || byte &- from < 26 { return false }
        return true
    }

    @available(macOS 26, *)
    static func keeps(_ bytes: Span<UInt8>, from: UInt8) -> Bool {
        for i in bytes.indices {
            let byte = bytes[i]
            if byte >= 0x80 || byte &- from < 26 { return false }
        }
        return true
    }

    static func isPlain(_ text: String) -> Bool {
        if #available(macOS 26, *) { return isPlain(text.utf8.span) }
        return isPlain(text.utf8)
    }

    static func isPlain(_ bytes: String.UTF8View) -> Bool {
        for byte in bytes where byte >= 0x80 || byte == 13 { return false }
        return true
    }

    @available(macOS 26, *)
    static func isPlain(_ bytes: Span<UInt8>) -> Bool {
        var flags: UInt8 = 0
        for i in bytes.indices {
            let byte = bytes[i]
            flags |= byte | (byte == 13 ? 0x80 : 0)
        }
        return flags < 0x80
    }

    static func isASCII(_ text: String) -> Bool {
        if #available(macOS 26, *) { return isASCII(text.utf8.span) }
        return text.utf8.allSatisfy { $0 < 0x80 }
    }

    @available(macOS 26, *)
    static func isASCII(_ bytes: Span<UInt8>) -> Bool {
        for i in bytes.indices where bytes[i] >= 0x80 { return false }
        return true
    }

    static func identical(_ a: String, _ b: String) -> Bool {
        guard a.utf8.count == b.utf8.count else { return false }
        if #available(macOS 26, *) { return identical(a.utf8.span, b.utf8.span) }
        return a.utf8.elementsEqual(b.utf8)
    }

    @available(macOS 26, *)
    static func identical(_ x: Span<UInt8>, _ y: Span<UInt8>) -> Bool {
        if x.isIdentical(to: y) { return true }
        guard x.count == y.count else { return false }
        for i in x.indices where x[i] != y[i] { return false }
        return true
    }

    static func contains(_ text: String, _ part: String) -> Bool {
        if part.isEmpty { return true }
        if #available(macOS 26, *) {
            #if compiler(>=6.3)
            let query = part.utf8Span
            let input = text.utf8Span
            let needle = query.span
            let bytes = input.span
            if query.isKnownASCII, input.isKnownASCII, needle[0] != 10, needle[needle.count - 1] != 13 {
                return search(bytes, needle)
            }
            #else
            let needle = part.utf8.span
            let bytes = text.utf8.span
            #endif
            if hasOneSpelling(needle) {
                guard let at = find(bytes, needle) else { return false }
                if isBoundary(bytes, before: at), isBoundary(bytes, after: at + needle.count) { return true }
            } else if isPlain(needle), isPlain(bytes) {
                return search(bytes, needle)
            }
        } else {
            let bytes = text.utf8
            let needle = part.utf8
            if isPlain(needle), isPlain(bytes) { return search(bytes, needle) }
            if hasOneSpelling(needle) {
                guard let at = find(bytes, needle) else { return false }
                if wholeMatch(in: text, at: at, length: needle.count) { return true }
            }
        }
        #if os(Linux) || os(Windows)
        if part.utf8.contains(0) { return text.firstRange(of: part) != nil }
        #endif
        return text.contains(part)
    }

    static func wholeMatch(in text: String, at index: String.Index, length: Int) -> Bool {
        let end = text.utf8.index(index, offsetBy: length)
        return String.Index(index, within: text) != nil && String.Index(end, within: text) != nil
    }

    static func hasOneSpelling(_ bytes: String.UTF8View) -> Bool {
        var iterator = bytes.makeIterator()
        return hasOneSpelling { iterator.next() }
    }

    @available(macOS 26, *)
    static func hasOneSpelling(_ bytes: Span<UInt8>) -> Bool {
        var i = 0
        return hasOneSpelling {
            guard i < bytes.count else { return nil }
            defer { i += 1 }
            return bytes[i]
        }
    }

    @inline(__always)
    private static func hasOneSpelling(nextByte: () -> UInt8?) -> Bool {
        while let lead = nextByte() {
            if lead < 0x80 {
                if lead == 10 || lead == 13 || lead == 59 || lead == 75 || lead == 96 { return false }
                continue
            }
            guard lead == 0xD0 || lead == 0xD1, let next = nextByte() else { return false }
            if lead == 0xD0 ? next < 0x90 || next == 0x99 || next == 0xB9 : next > 0x8F { return false }
        }
        return true
    }

    @available(macOS 26, *)
    static func isBoundary(_ bytes: Span<UInt8>, before i: Int) -> Bool {
        if i == 0 || bytes[i - 1] < 0x80 { return true }
        return i >= 2 && startsUnjoined(bytes[i - 2])
    }

    @available(macOS 26, *)
    static func isBoundary(_ bytes: Span<UInt8>, after i: Int) -> Bool {
        i == bytes.count || bytes[i] < 0x80 || startsUnjoined(bytes[i])
    }

    static func startsUnjoined(_ lead: UInt8) -> Bool { (0xC2 ... 0xCB).contains(lead) || lead == 0xD0 || lead == 0xD1 }

    static func search(_ text: String, _ part: String) -> Bool {
        if #available(macOS 26, *) { return search(text.utf8.span, part.utf8.span) }
        return search(text.utf8, part.utf8)
    }

    @available(macOS 26, *)
    private static func kmpSearch(_ text: Span<UInt8>, _ part: Span<UInt8>, from start: Int) -> Int? {
        let length = part.count
        var failure = [Int](repeating: 0, count: length)
        var k = 0
        for j in 1 ..< length {
            while k > 0, part[j] != part[k] { k = failure[k - 1] }
            if part[j] == part[k] { k += 1 }
            failure[j] = k
        }
        var matched = 0
        var i = start
        let total = text.count
        while i < total {
            let byte = text[i]
            while matched > 0, byte != part[matched] { matched = failure[matched - 1] }
            if byte == part[matched] { matched += 1 }
            if matched == length { return i + 1 - length }
            i += 1
        }
        return nil
    }

    @available(macOS 26, *)
    static func search(_ text: Span<UInt8>, _ part: Span<UInt8>) -> Bool { find(text, part) != nil }

    @available(macOS 26, *)
    static func find(_ text: Span<UInt8>, _ part: Span<UInt8>, from start: Int = 0) -> Int? {
        let length = part.count
        guard start >= 0, start <= text.count, length <= text.count - start else { return nil }
        guard length > 0 else { return start }
        let first = part[0]
        var i = start
        let last = text.count - length
        let spanCount = text.count - start
        var remaining = spanCount <= Int.max / 2 ? max(spanCount * 2, 256) : Int.max
        while i <= last {
            if text[i] == first {
                var k = 1
                while k < length, text[i + k] == part[k] { k += 1 }
                if k == length { return i }
                remaining -= k
                if remaining < 0 { return i < last ? kmpSearch(text, part, from: i + 1) : nil }
            }
            i += 1
        }
        return nil
    }

    static func substring(_ text: String, from: Int, to: Int?) -> String {
        let from = Swift.max(0, from)
        let bytes = text.utf8
        if from == 0, to == 1 {
            var iterator = bytes.makeIterator()
            if let first = iterator.next(), first < 0x80, first != 13 {
                if let second = iterator.next() {
                    if second < 0x80 { return String(UnicodeScalar(first)) }
                } else {
                    return text
                }
            }
        }
        if isPlain(text) {
            let count = bytes.count
            guard from < count else { return "" }
            let stop = to.map { Swift.min(count, Swift.max(from, $0)) } ?? count
            if stop == from { return "" }
            if from == 0, stop == count { return text }
            let start = bytes.index(bytes.startIndex, offsetBy: from)
            let end = bytes.index(start, offsetBy: stop - from)
            return String(text[start..<end])
        }
        guard let start = text.index(text.startIndex, offsetBy: from, limitedBy: text.endIndex) else {
            return ""
        }
        guard let to else {
            return String(text[start...])
        }
        let length = Swift.max(from, to) - from
        let end = text.index(start, offsetBy: length, limitedBy: text.endIndex) ?? text.endIndex
        return String(text[start..<end])
    }

    static func search(_ text: String.UTF8View, _ part: String.UTF8View) -> Bool {
        find(text, part) != nil
    }

    static func find(_ text: String.UTF8View, _ part: String.UTF8View) -> String.Index? {
        let length = part.count
        let total = text.count
        guard length <= total, let first = part.first else { return length == 0 ? text.startIndex : nil }
        let rest = part.index(after: part.startIndex)
        var left = total - length
        var i = text.startIndex
        var remaining = total <= Int.max / 2 ? max(total * 2, 256) : Int.max
        while true {
            if text[i] == first {
                var a = text.index(after: i)
                var b = rest
                var matched = 1
                while b != part.endIndex, text[a] == part[b] {
                    a = text.index(after: a)
                    b = part.index(after: b)
                    matched += 1
                }
                if b == part.endIndex { return i }
                remaining -= matched
                if remaining < 0 {
                    guard left > 0 else { return nil }
                    let next = text.index(after: i)
                    let offset = VM.patternIndex(of: Array(part), in: text[next...], from: 0)
                    return offset < 0 ? nil : text.index(next, offsetBy: offset)
                }
            }
            if left == 0 { return nil }
            left -= 1
            i = text.index(after: i)
        }
    }

    @inline(__always)
    static func space(_ byte: UInt8) -> Bool { byte == 32 || (byte >= 9 && byte <= 13) }

    static func whitespaceTrimmed(_ text: String) -> String {
        var slice = text[...]
        while slice.first?.isWhitespace == true { slice = slice.dropFirst() }
        while slice.last?.isWhitespace == true { slice = slice.dropLast() }
        return String(slice)
    }

    static func trim(_ value: Value) -> Value {
        guard case let .string(text) = value else { return VM.string(whitespaceTrimmed(value.text)) }
        let bytes = text.utf8
        guard let first = bytes.first, let last = bytes.last else { return value }
        if first > 32, first < 0x7F, last > 32, last < 0x7F { return same(value, text) }
        guard isASCII(text) else { return VM.string(whitespaceTrimmed(text)) }
        var lo = bytes.startIndex
        var hi = bytes.endIndex
        while lo != hi, space(bytes[lo]) { lo = bytes.index(after: lo) }
        while hi != lo {
            let before = bytes.index(before: hi)
            guard space(bytes[before]) else { break }
            hi = before
        }
        if lo == bytes.startIndex, hi == bytes.endIndex { return same(value, text) }
        return VM.string(String(text[lo..<hi]))
    }
}

private enum LoomLinkDetector {
    #if canImport(ObjectiveC)
    static let dataDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    #endif
    static let tonRegex = try? NSRegularExpression(pattern: #"\b[a-zA-Z0-9.-]+\.(?i:ton)\b"#)
    static let tonConnectRegex = try? NSRegularExpression(pattern: #"\b(?i:tg|tc)://\?[^\s]*[^\s.,;:!?)\]"'>]"#)
    static let allowedSchemes: Set<String> = ["http", "https", "ftp", "tg", "mailto"]
    static let alphanumeric = CharacterSet.alphanumerics

    static func isMark(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    static func rawRanges(in text: String, mentions: Bool, hashtags: Bool, commands: Bool, dotInMention: Bool) -> [NSRange] {
        let utf16 = Array(text.utf16)
        let length = utf16.count
        var containsSomething = false
        var digitsInRow = 0
        var schemeSequence = 0
        var dotSequence = 0
        var lastChar: UInt16 = 0
        for c in utf16 {
            if mentions && c == 64 { containsSomething = true; break }
            if hashtags && c == 35 { containsSomething = true; break }
            if c >= 48 && c <= 57 {
                digitsInRow += 1
                if digitsInRow >= 6 { containsSomething = true; break }
                schemeSequence = 0
                dotSequence = 0
            } else if !(c != 32 && digitsInRow > 0) {
                digitsInRow = 0
            }
            if c == 58 {
                schemeSequence = 1
            } else if c == 47 {
                if commands || schemeSequence == 2 { containsSomething = true; break }
                schemeSequence = schemeSequence == 1 ? 2 : 0
            } else if c == 46 {
                dotSequence = (dotSequence == 0 && lastChar != 32) ? 1 : 0
            } else if c != 32 && lastChar == 46 && dotSequence == 1 {
                containsSomething = true; break
            } else {
                dotSequence = 0
            }
            lastChar = c
        }
        guard containsSomething else { return [] }
        var results: [NSRange] = []
        let full = NSRange(location: 0, length: length)
        #if canImport(ObjectiveC)
        dataDetector?.enumerateMatches(in: text, options: [], range: full) { match, _, _ in
            guard let match else { return }
            let scheme = match.url?.scheme?.lowercased()
            if (match.resultType == .link || match.resultType == .phoneNumber),
               scheme == nil || allowedSchemes.contains(scheme!) {
                results.append(match.range)
            }
        }
        #else
        results.append(contentsOf: LoomLinkScanner.ranges(in: utf16))
        #endif
        let connectRanges = tonConnectRegex?.matches(in: text, options: [], range: full).map(\.range) ?? []
        var connectCoverage = IndexSet()
        if !connectRanges.isEmpty {
            let detectedCoverage = results.reduce(into: IndexSet()) { coverage, range in
                coverage.insert(integersIn: range.location ..< range.upperBound)
            }
            for range in connectRanges {
                let span = range.location ..< range.upperBound
                if !detectedCoverage.intersects(integersIn: span), LoomLinkScanner.hasCompleteLinkTail(utf16, in: span) {
                    connectCoverage.insert(integersIn: span)
                }
            }
        }
        tonRegex?.enumerateMatches(in: text, options: [], range: full) { match, _, _ in
            if let range = match?.range, !connectCoverage.contains(integersIn: range.location ..< range.upperBound) {
                results.append(range)
            }
        }
        results.append(contentsOf: connectRanges)
        if mentions || hashtags || commands {
            var mentionStart = -1
            var hashtagStart = -1
            var commandStart = -1
            var previous: UInt32 = 0
            var i = 0
            for scalar in text.unicodeScalars {
                let c = scalar.value
                if (mentions || hashtags) && commandStart == -1 {
                    if mentionStart != -1 {
                        let ok = (c >= 48 && c <= 57) || (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95 || (dotInMention && c == 46)
                        if !ok {
                            if i > mentionStart + 1 {
                                let startChar = utf16[mentionStart + 1]
                                if i - mentionStart > 1 && !(startChar >= 48 && startChar <= 57) {
                                    results.append(NSRange(location: mentionStart, length: i - mentionStart))
                                }
                            }
                            mentionStart = -1
                        }
                    } else if hashtagStart != -1 {
                        let startsWithMark = i == hashtagStart + 1 && isMark(scalar)
                        if c == 32 || startsWithMark || (!alphanumeric.contains(scalar) && c != 95) {
                            if i > hashtagStart + 1 {
                                results.append(NSRange(location: hashtagStart, length: i - hashtagStart))
                            }
                            hashtagStart = -1
                        }
                    }
                    if mentions && c == 64 { mentionStart = i }
                    else if hashtags && c == 35 { hashtagStart = i }
                }
                if commands && mentionStart == -1 && hashtagStart == -1 {
                    if commandStart != -1 && !alphanumeric.contains(scalar) && c != 64 && c != 95 {
                        if i - commandStart > 1 {
                            results.append(NSRange(location: commandStart, length: i - commandStart))
                        }
                        commandStart = -1
                    } else if c == 47 && (previous == 0 || previous == 32 || previous == 10 || previous == 9) {
                        commandStart = i
                    }
                }
                previous = c
                i += UTF16.width(scalar)
            }
            if mentionStart != -1 && mentionStart + 1 < length {
                let startChar = utf16[mentionStart + 1]
                if length - mentionStart > 1 && !(startChar >= 48 && startChar <= 57) {
                    results.append(NSRange(location: mentionStart, length: length - mentionStart))
                }
            }
            if hashtagStart != -1 && hashtagStart + 1 < length {
                results.append(NSRange(location: hashtagStart, length: length - hashtagStart))
            }
            if commandStart != -1 && commandStart + 1 < length {
                results.append(NSRange(location: commandStart, length: length - commandStart))
            }
        }
        return results
    }
}

public func detectedTextLinks(in text: String, mentions: Bool = false, hashtags: Bool = false, commands: Bool = false, dotInMention: Bool = false) -> [(text: String, range: NSRange)] {
    let raw = LoomLinkDetector.rawRanges(in: text, mentions: mentions, hashtags: hashtags, commands: commands, dotInMention: dotInMention)
    guard !raw.isEmpty else { return [] }
    let nsText = text as NSString
    var accepted = IndexSet()
    return raw.compactMap { range in
        guard range.location >= 0, range.length >= 0,
              range.location <= nsText.length, range.length <= nsText.length - range.location else { return nil }
        if range.length > 0 {
            let span = range.location ..< range.upperBound
            guard !accepted.intersects(integersIn: span) else { return nil }
            accepted.insert(integersIn: span)
        }
        return (nsText.substring(with: range), range)
    }
}

public func textLinkRuns(in text: String) -> [(text: String, linked: Bool)] {
    let source = text as NSString
    var runs: [(String, Bool)] = []
    var start = 0
    for link in detectedTextLinks(in: text).sorted(by: { $0.range.location < $1.range.location }) where link.range.length > 0 {
        if start < link.range.location {
            runs.append((source.substring(with: NSRange(location: start, length: link.range.location - start)), false))
        }
        runs.append((link.text, true))
        start = NSMaxRange(link.range)
    }
    if start < source.length {
        runs.append((source.substring(from: start), false))
    }
    return runs
}
