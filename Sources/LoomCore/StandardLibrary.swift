import Foundation
import LoomWireBytes

extension Builtin {
    static let standardNames = Dictionary(uniqueKeysWithValues: allCases
        .filter { $0.rawValue >= Builtin.unique.rawValue && !$0.isInternal }
        .map { (String(describing: $0), $0) })

    public var requiresEnvironment: Bool {
        switch self {
        case .l10n, .l10nPlural, .formatNumber, .formatCurrency, .formatDate, .relativeDate, .formatFileSize, .formatDuration, .symbolAvailable, .imageSize: return true
        default: return isFormatBuiltin
        }
    }

    var requiresVersion7: Bool { rawValue >= Builtin.unique.rawValue }
    var requiresVersion8: Bool { rawValue >= Builtin.jsonParse.rawValue }
}

extension VM {
    static func standardCall(_ fn: Builtin, _ args: ValueBuffer, _ env: LoomEnvironment?) -> Value {
        let first = args.first ?? .null
        let second = args.count > 1 ? args[1] : .null
        switch fn {
        case .jsonParse:
            return first.asString.flatMap(LoomJSON.parse) ?? .null
        case .jsonEncode:
            return LoomJSON.encode(first).map(Value.string) ?? .null
        case .jsonDecode:
            guard let text = first.asString, let value = LoomJSON.parse(text), LoomJSON.matches(value, schema: second) else { return .null }
            return value
        case .dateParse:
            return first.asString.map(LoomDate.parse) ?? .null
        case .dateFormat, .dateDayRange:
            guard let instant = LoomDate.instant(first), let zone = LoomDate.zone(second) else { return .null }
            return fn == .dateFormat ? LoomDate.format(instant, in: zone) : LoomDate.dayRange(instant, in: zone)
        case .unique:
            guard let items = first.asList, LoomRuntimeLimits.admits(first) else { return .null }
            var seen = Set<Value>()
            return .list(items.filter { item in
                if case let .double(number) = item, let integer = Int(exactly: number) {
                    return seen.insert(.int(integer)).inserted
                }
                return seen.insert(item).inserted
            })
        case .zip:
            guard let left = first.asList, let right = second.asList,
                  left.count <= collectionLimit, right.count <= collectionLimit else { return .null }
            return admitted(.list(Swift.zip(left, right).map { .list([$0, $1]) }))
        case .chunk:
            guard let items = first.asList, items.count <= collectionLimit, let size = second.asInt, size > 0 else { return .null }
            return admitted(.list(stride(from: 0, to: items.count, by: min(size, collectionLimit)).map { start in
                .list(Array(items[start..<(start + min(size, items.count - start))]))
            }))
        case .split:
            guard let text = first.asString, let separator = second.asString, !separator.isEmpty,
                  text.utf8.count <= stringLimit, separator.utf8.count <= stringLimit else { return .null }
            if separator.utf8.count == 1, let delimiter = separator.utf8.first {
                let bytes = text.utf8
                var parts: [Value] = []
                var start = bytes.startIndex
                if #available(macOS 26, *) {
                    let span = bytes.span
                    var count = 0
                    for i in span.indices where span[i] == delimiter {
                        count += 1
                        if count >= collectionLimit { return .null }
                    }
                    if count == 0 { return .list([first]) }
                    parts.reserveCapacity(count + 1)
                    for offset in span.indices where span[offset] == delimiter {
                        let index = bytes.index(bytes.startIndex, offsetBy: offset)
                        parts.append(.string(start == index ? "" : String(decoding: bytes[start..<index], as: UTF8.self)))
                        start = bytes.index(after: index)
                    }
                } else {
                    for index in bytes.indices where bytes[index] == delimiter {
                        guard parts.count < collectionLimit - 1 else { return .null }
                        parts.append(.string(String(decoding: bytes[start..<index], as: UTF8.self)))
                        start = bytes.index(after: index)
                    }
                }
                if start == bytes.startIndex { return .list([first]) }
                parts.append(.string(String(decoding: bytes[start...], as: UTF8.self)))
                return .list(parts)
            }
            if separator == "\r\n" {
                let bytes = text.utf8
                var parts: [Value] = []
                var start = bytes.startIndex
                var search = start
                while let newline = bytes[search...].firstIndex(of: 10) {
                    search = bytes.index(after: newline)
                    guard newline > start else { continue }
                    let carriageReturn = bytes.index(before: newline)
                    guard bytes[carriageReturn] == 13 else { continue }
                    guard parts.count < collectionLimit - 1 else { return .null }
                    parts.append(.string(String(decoding: bytes[start..<carriageReturn], as: UTF8.self)))
                    start = search
                }
                if parts.isEmpty { return .list([first]) }
                parts.append(.string(String(decoding: bytes[start...], as: UTF8.self)))
                return .list(parts)
            }
            var parts: [Value] = []
            var start = text.startIndex
            while let match = text.range(of: separator, options: .literal, range: start..<text.endIndex) {
                guard parts.count < collectionLimit - 1 else { return .null }
                parts.append(.string(String(text[start..<match.lowerBound])))
                start = match.upperBound
            }
            parts.append(.string(String(text[start...])))
            return .list(parts)
        case .replace:
            guard let text = first.asString, let needle = second.asString, let replacement = args.count == 3 ? args[2].asString : nil,
                  text.utf8.count <= stringLimit, needle.utf8.count <= stringLimit, replacement.utf8.count <= stringLimit else { return .null }
            guard !needle.isEmpty, let firstMatch = text.range(of: needle, options: .literal) else { return first }
            if text.utf8.count >= 128, needle.utf8.count == 1, let delimiter = needle.utf8.first,
               (32...126).contains(delimiter), let result = replaceASCII(text, delimiter: delimiter, replacement: replacement) {
                return result
            }
            var out = ""
            var size = 0
            var start = text.startIndex
            var next: Range<String.Index>? = firstMatch
            while let match = next {
                let prefix = text[start..<match.lowerBound]
                size += prefix.utf8.count + replacement.utf8.count
                guard size <= stringLimit else { return .null }
                out.append(contentsOf: prefix)
                out.append(replacement)
                start = match.upperBound
                next = text.range(of: needle, options: .literal, range: start..<text.endIndex)
            }
            let tail = text[start...]
            guard size + tail.utf8.count <= stringLimit else { return .null }
            out.append(contentsOf: tail)
            return .string(out)
        case .startsWith, .endsWith:
            guard let text = first.asString, let part = second.asString else { return .null }
            return .bool(fn == .startsWith ? text.hasPrefix(part) : text.hasSuffix(part))
        case .format:
            guard let template = first.asString, let result = fill(template, args.dropFirst().map(\.text)) else { return .null }
            return .string(result)
        case .clamp:
            guard args.count == 3, let low = compare(first, second), let high = compare(first, args[2]),
                  let bounds = compare(second, args[2]), bounds <= 0 else { return .null }
            return low < 0 ? second : high > 0 ? args[2] : first
        case .regexMatches:
            guard let text = first.asString, let pattern = second.asString,
                  let result = LoomRegex.matches(text, pattern: pattern, cache: (env as? HostEnvironment)?.regexPrograms) else { return .null }
            return .bool(result)
        case .regexExtract:
            guard let text = first.asString, let pattern = second.asString else { return .null }
            let group = args.count > 2 ? (args[2].asInt ?? 0) : 0
            return LoomRegex.extract(text, pattern: pattern, group: group, cache: (env as? HostEnvironment)?.regexPrograms).map(Value.string) ?? .null
        case .regexFindAll:
            guard let text = first.asString, let pattern = second.asString else { return .null }
            let limit = args.count > 2 ? (args[2].asInt ?? 32) : 32
            let group = args.count > 3 ? (args[3].asInt ?? 0) : 0
            guard let items = LoomRegex.findAll(text, pattern: pattern, limit: limit, group: group, cache: (env as? HostEnvironment)?.regexPrograms) else { return .null }
            return .list(items.map(Value.string))
        case .parseInt:
            switch first {
            case let .int(n): return .int(n)
            case let .double(d): return Int(exactly: d.rounded(.towardZero)).map(Value.int) ?? .null
            case let .string(s):
                guard let text = numericText(s, limit: 32), let n = Int(text) else { return .null }
                return .int(n)
            default: return .null
            }
        case .parseDouble:
            switch first {
            case let .int(n): return .double(Double(n))
            case let .double(d): return d.isFinite ? .double(d) : .null
            case let .string(s):
                guard let text = numericText(s, limit: 64), let d = Double(text), d.isFinite else { return .null }
                return .double(d)
            default: return .null
            }
        case .oklch:
            guard let rgb = colorComponents(first) else { return .null }
            return .list(oklch(rgb).map(Value.double))
        case .oklchToRGB:
            guard let lch = colorComponents(first) else { return .null }
            let steps = args.count > 1 ? Swift.min(Swift.max(args[1].asInt ?? -1, -1), 64) : 40
            let factor = args.count > 2 ? args[2].asDouble ?? -1 : 0.95
            guard steps >= 0, factor > 0, factor < 1 else { return .null }
            return .list(oklchToSRGB(lch, steps: steps, factor: factor).map(Value.double))
        case .darker, .lighter:
            let amount = args.count > 1 ? second.asDouble : ColorRef.shadeAmount
            guard let base = ColorRef.operand(first), let amount,
                  let made = ColorRef.shaded(base, fn == .darker ? 1 - amount : 1 + amount) else { return .null }
            return colorString(made)
        case .mix:
            let amount = args.count > 2 ? args[2].asDouble : 0.5
            guard let a = ColorRef.operand(first), let b = ColorRef.operand(second), let amount,
                  let made = ColorRef.mixed(a, b, amount) else { return .null }
            return colorString(made)
        case .luma:
            if let rgb = colorComponents(first) { return luma(rgb) }
            guard case let .rgba(packed)? = ColorRef.operand(first) else { return .null }
            return luma(ColorRef.components(packed))
        case .log:
            guard let value = first.asDouble, value > 0 else { return .null }
            guard args.count > 1 else { return .double(Foundation.log(value)) }
            guard let base = second.asDouble, base > 0, base != 1 else { return .null }
            let result: Double
            switch base {
            case 2: result = Foundation.log2(value)
            case 10: result = Foundation.log10(value)
            default: result = Foundation.log(value) / Foundation.log(base)
            }
            return result.isFinite ? .double(result) : .null
        case .indexOf:
            let start = args.count > 2 ? Swift.max(0, args[2].asInt ?? 0) : 0
            switch first {
            case let .list(items):
                guard start < items.count else { return .int(-1) }
                for i in start..<items.count where equal(items[i], second) { return .int(i) }
                return .int(-1)
            case let .string(text):
                guard let part = second.asString, text.utf8.count <= stringLimit, part.utf8.count <= stringLimit else { return .null }
                return .int(characterIndex(of: part, in: text, from: start))
            default: return .null
            }
        case .textRuns:
            guard let text = first.asString, text.utf8.count <= stringLimit, let marks = second.asList else { return .null }
            let base: LoomRecord?
            switch args.count > 2 ? args[2] : .null {
            case .null: base = nil
            case let .record(r): base = r
            default: return .null
            }
            return admitted(textRuns(text, marks: marks, base: base))
        case .removeAt:
            guard case var .list(items) = first, let i = second.asInt, i >= 0, i < items.count else { return first }
            items.remove(at: i)
            return .list(items)
        case .entries:
            return VM.entries(first)
        case .mergeRecord:
            let fieldLimit = 256
            if args.count == 2, case let .record(base) = first, case let .record(patch) = second,
               base.count <= fieldLimit {
                if base.shape === patch.shape { return admitted(second) }
                if patch.count == 1, let index = base.shape.index(of: patch.shape.keys[0]) {
                    var values = base.values
                    values[index] = patch.values[0]
                    return admitted(.record(LoomRecord(shape: base.shape, values: values)))
                }
                if patch.count <= base.count {
                    var indices: [Int] = []
                    indices.reserveCapacity(patch.count)
                    for key in patch.shape.keys {
                        guard let index = base.shape.index(of: key) else { break }
                        indices.append(index)
                    }
                    if indices.count == patch.count {
                        var values = base.values
                        for (index, replacement) in zip(indices, patch.values) { values[index] = replacement }
                        return admitted(.record(LoomRecord(shape: base.shape, values: values)))
                    }
                }
            }
            var merged: [String: Value] = [:]
            for arg in args {
                switch arg {
                case .null: continue
                case let .record(r):
                    for (k, v) in r {
                        guard merged[k] != nil || merged.count < fieldLimit else { return .null }
                        merged[k] = v
                    }
                default: return .null
                }
            }
            return admitted(.record(merged))
        case .sha256, .uuid:
            guard let text = first.asString, text.utf8.count <= stringLimit else { return .null }
            var digest = sha256(text)
            if fn == .sha256 { return .string(hexadecimal(digest)) }
            digest[6] = (digest[6] & 0x0f) | 0x80
            digest[8] = (digest[8] & 0x3f) | 0x80
            return .string(formattedUUID(digest))
        case .base64:
            guard let text = first.asString, text.utf8.count <= (stringLimit / 4) * 3 else { return .null }
            return .string(Data(text.utf8).base64EncodedString())
        case .base64Decode:
            guard let text = first.asString, text.utf8.count <= stringLimit, let bytes = LoomBase64.decode(text),
                  let decoded = String(data: bytes, encoding: .utf8) else { return .null }
            return .string(decoded)
        case .l10nPlural:
            guard let key = first.asString, let count = second.asInt else { return .null }
            let pluralKey = key.hasSuffix("_other") ? key : key + "_other"
            let values = [.int(count)] + Array(args.dropFirst(2))
            if let translated = env?.formatted(pluralKey, values) { return string(translated) }
            let singularKey = String(pluralKey.dropLast(6)) + "_one"
            let fallback = count.magnitude == 1 ? singularKey : pluralKey
            var template = env?.localized(fallback) ?? fallback
            if template == fallback, fallback != pluralKey { template = env?.localized(pluralKey) ?? pluralKey }
            return fill(template, values.map(\.text)).map(Value.string) ?? .null
        case .formatNumber, .formatCurrency, .formatDate, .relativeDate, .formatFileSize, .formatDuration:
            return localizedFormat(fn, args, env)
        case .capitalize:
            return string(first.text.capitalized)
        case .percentEncode:
            guard let allowed = percentAllowed(second), let encoded = first.text.addingPercentEncoding(withAllowedCharacters: allowed) else { return .null }
            return string(encoded)
        case .placeDisc:
            return LoomDiscPlacement.call(first)
        case .symbolAvailable:
            guard let name = first.asString else { return .bool(false) }
            return .bool(LoomSymbolAvailability.isAvailable(name, host: env))
        case .imageSize:
            guard let name = first.asString, !name.isEmpty else { return .null }
            return imageSizeValue(env?.imageSize(name))
        case .mixColors:
            guard args.count == 3 || args.count == 4, let from = ColorRef.operand(first), let to = ColorRef.operand(second), let fraction = args[2].asDouble, fraction.isFinite else { return .null }
            let hsb = args.count == 4 && args[3] == .string("hsb")
            let text = ColorRef.mixedGenericRGB(from, to, fraction, hsb: hsb).string
            return text.utf8.count <= ColorRef.maxMixedLength ? .string(text) : .null
        case .dateParts, .shortTime, .uses12HourClock, .datePattern, .formatPercent, .currencyName, .formatUnits, .formatCompactNumber, .formatDatePattern:
            return formatBuiltin(fn, args, env)
        case .bitAnd, .bitOr, .bitXor, .shiftLeft, .shiftRight, .wrapMul, .hash32:
            return integerBits(fn, args)
        case .splitWhitespace, .codepoints, .fromCodepoints, .emojiStripSkinTone, .emojiWithSkinTone, .emojiNormalize:
            return LoomUnicode.call(fn, args)
        default: return .null
        }
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    private static let pathSegment = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))

    static func percentAllowed(_ name: Value) -> CharacterSet? {
        switch name {
        case .null, .string("path"): return .urlPathAllowed
        case .string("segment"): return pathSegment
        case .string("query"): return .urlQueryAllowed
        case .string("fragment"): return .urlFragmentAllowed
        case .string("host"): return .urlHostAllowed
        case .string("unreserved"): return unreserved
        default: return nil
        }
    }

    static func imageSizeValue(_ size: CGSize?) -> Value {
        guard let size, size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0 else { return .null }
        func number(_ x: CGFloat) -> Value { x.rounded() == x && x < 1e9 ? .int(Int(x)) : .double(Double(x)) }
        return .list([number(size.width), number(size.height)])
    }

    static func exactInt(_ value: Value) -> Int? {
        switch value {
        case let .int(i): return i
        case let .double(d): return Int(exactly: d)
        default: return nil
        }
    }

    static func hash32(_ a: Int, _ salt: Int) -> UInt32 {
        var x = UInt32(truncatingIfNeeded: (a &* 73_856_093) ^ (salt &* 19_349_663))
        x ^= x >> 13
        x = x &* 0x5bd1_e995
        x ^= x >> 15
        return x
    }

    static func integerBits(_ fn: Builtin, _ args: ValueBuffer) -> Value {
        guard args.count == 2, let a = exactInt(args[0]), let b = exactInt(args[1]) else { return .null }
        switch fn {
        case .bitAnd: return .int(a & b)
        case .bitOr: return .int(a | b)
        case .bitXor: return .int(a ^ b)
        case .shiftLeft: return .int(a << b)
        case .shiftRight: return .int(a >> b)
        case .wrapMul: return .int(a &* b)
        case .hash32: return .int(Int(hash32(a, b)))
        default: return .null
        }
    }

    private static func replaceASCII(_ text: String, delimiter: UInt8, replacement: String) -> Value? {
        let input = text.utf8
        var matches = 0
        for byte in input {
            guard byte < 128 else { return nil }
            if byte == delimiter { matches += 1 }
        }
        let kept = input.count - matches
        let inserted = replacement.utf8.count
        guard inserted == 0 || matches <= (stringLimit - kept) / inserted else { return .null }
        let replacementBytes = Array(replacement.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(kept + matches * inserted)
        for byte in input {
            if byte == delimiter { output.append(contentsOf: replacementBytes) }
            else { output.append(byte) }
        }
        return .string(String(decoding: output, as: UTF8.self))
    }

    private static func numericText(_ text: String, limit: Int) -> String? {
        let bytes = text.utf8
        if let first = bytes.first, (33...126).contains(first),
           let last = bytes.last, (33...126).contains(last) {
            return bytes.count <= limit ? text : nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.utf8.count <= limit ? trimmed : nil
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    static func characterIndex(of part: String, in text: String, from start: Int) -> Int {
        guard start >= 0 else { return -1 }
        if #available(macOS 26, *) {
            #if compiler(>=6.3)
            let query = part.utf8Span
            let input = text.utf8Span
            let needle = query.span
            let bytes = input.span
            #else
            let needle = part.utf8.span
            let bytes = text.utf8.span
            #endif
            if LoomText.isPlain(needle), LoomText.isPlain(bytes) {
                return LoomText.find(bytes, needle, from: start) ?? -1
            }
            if start == 0, LoomText.hasOneSpelling(needle) {
                guard let offset = LoomText.find(bytes, needle) else { return -1 }
                if LoomText.isBoundary(bytes, before: offset), LoomText.isBoundary(bytes, after: offset + needle.count) {
                    let at = text.utf8.index(text.utf8.startIndex, offsetBy: offset)
                    if LoomText.wholeMatch(in: text, at: at, length: needle.count) {
                        return text.distance(from: text.startIndex, to: at)
                    }
                }
            }
        } else {
            let isIndependentASCII: (UInt8) -> Bool = { $0 < 128 && $0 != UInt8(ascii: "\r") }
            let bytes = text.utf8
            let pattern = part.utf8
            if start == 0, LoomText.hasOneSpelling(pattern) {
                guard let at = LoomText.find(bytes, pattern) else { return -1 }
                if LoomText.wholeMatch(in: text, at: at, length: pattern.count) {
                    return text.distance(from: text.startIndex, to: at)
                }
            }
            if pattern.allSatisfy(isIndependentASCII), bytes.allSatisfy(isIndependentASCII) {
                guard start <= bytes.count else { return -1 }
                return patternIndex(of: Array(pattern), in: bytes.dropFirst(start), from: start)
            }
        }
        guard let startIndex = text.index(text.startIndex, offsetBy: start, limitedBy: text.endIndex) else { return -1 }
        return patternIndex(of: Array(part), in: text[startIndex...], from: start)
    }

    static func patternIndex<Text: Sequence>(of needle: [Text.Element], in text: Text, from start: Int) -> Int where Text.Element: Equatable {
        guard !needle.isEmpty else { return start }
        var failure = [Int](repeating: 0, count: needle.count)
        var k = 0
        for i in 1..<needle.count {
            while k > 0 && needle[i] != needle[k] { k = failure[k - 1] }
            if needle[i] == needle[k] { k += 1 }
            failure[i] = k
        }
        var matched = 0
        var index = start
        for element in text {
            while matched > 0 && element != needle[matched] { matched = failure[matched - 1] }
            if element == needle[matched] { matched += 1 }
            if matched == needle.count { return index - needle.count + 1 }
            index += 1
        }
        return -1
    }

    private static func colorString(_ c: ColorRef) -> Value {
        let text = c.string
        return text.utf8.count <= ColorRef.maxLength ? .string(text) : .null
    }

    private static func colorComponents(_ value: Value) -> [Double]? {
        guard let items = value.asList, items.count == 3 else { return nil }
        let numbers = items.compactMap(\.asDouble)
        guard numbers.count == 3, numbers.allSatisfy(\.isFinite) else { return nil }
        return numbers
    }

    private static func luma(_ rgb: [Double]) -> Value {
        let c = rgb.map { Swift.min(Swift.max($0, 0), 1) }
        return .double(0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2])
    }

    private static func oklch(_ rgb: [Double]) -> [Double] {
        let linear = rgb.map { value -> Double in
            let c = Swift.min(Swift.max(value, 0), 1)
            return c <= 0.04045 ? c / 12.92 : Foundation.pow((c + 0.055) / 1.055, 2.4)
        }
        let l = cbrt(0.4122214708 * linear[0] + 0.5363325363 * linear[1] + 0.0514459929 * linear[2])
        let m = cbrt(0.2119034982 * linear[0] + 0.6806995451 * linear[1] + 0.1073969566 * linear[2])
        let s = cbrt(0.0883024619 * linear[0] + 0.2817188376 * linear[1] + 0.6299787005 * linear[2])
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return [0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, hypot(a, b), atan2(b, a)]
    }

    private static func oklabLinear(_ lightness: Double, _ chroma: Double, _ hue: Double) -> [Double] {
        let a = chroma * cos(hue), b = chroma * sin(hue)
        let l = lightness + 0.3963377774 * a + 0.2158037573 * b
        let m = lightness - 0.1055613458 * a - 0.0638541728 * b
        let s = lightness - 0.0894841775 * a - 1.2914855480 * b
        let l3 = l * l * l, m3 = m * m * m, s3 = s * s * s
        return [4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
                -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
                -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3]
    }

    private static func oklchToSRGB(_ lch: [Double], steps: Int, factor: Double) -> [Double] {
        var chroma = lch[1]
        var linear = oklabLinear(lch[0], chroma, lch[2])
        var tries = 0
        while linear.contains(where: { $0 < -0.001 || $0 > 1.001 }), tries < steps {
            chroma *= factor
            linear = oklabLinear(lch[0], chroma, lch[2])
            tries += 1
        }
        return linear.map { value -> Double in
            let y = Swift.min(Swift.max(value, 0), 1)
            return y <= 0.0031308 ? 12.92 * y : 1.055 * Foundation.pow(y, 1 / 2.4) - 0.055
        }
    }

    private static func sha256(_ text: String) -> [UInt8] {
        LoomSHA256.digest(Array(text.utf8))
    }

    private static func hexadecimal(_ bytes: [UInt8]) -> String {
        var out = [UInt8](repeating: 0, count: bytes.count * 2)
        for index in bytes.indices {
            let byte = bytes[index]
            out[index * 2] = hexDigits[Int(byte >> 4)]
            out[index * 2 + 1] = hexDigits[Int(byte & 0x0f)]
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func formattedUUID(_ digest: [UInt8]) -> String {
        var out = [UInt8](repeating: 45, count: 36)
        var cursor = 0
        for index in 0 ..< 16 {
            if index == 4 || index == 6 || index == 8 || index == 10 { cursor += 1 }
            let byte = digest[index]
            out[cursor] = hexDigits[Int(byte >> 4)]
            out[cursor + 1] = hexDigits[Int(byte & 0x0f)]
            cursor += 2
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func localizedFormat(_ fn: Builtin, _ args: ValueBuffer, _ env: LoomEnvironment?) -> Value {
        guard let input = args.first, let value = input.asDouble, value.isFinite else { return .null }
        let option = args.count > 1 ? args[1] : .null
        let locale = env?.loomLocale ?? LoomEnvironmentDefaults.locale
        let timeZone = env?.loomTimeZone ?? LoomEnvironmentDefaults.timeZone
        switch fn {
        case .formatNumber, .formatCurrency:
            let currencyCode: String?
            let maxFractionDigits: Int?
            if fn == .formatCurrency {
                guard let code = option.asString, code.utf8.count == 3,
                      code.utf8.allSatisfy({ (65...90).contains($0) }) else { return .null }
                currencyCode = code
                maxFractionDigits = nil
            } else {
                currencyCode = nil
                maxFractionDigits = option.asInt.map { max(0, min($0, 12)) }
            }
            let number: NSNumber
            if case let .int(integer) = input { number = LoomFormatters.exactNumber(Int64(integer)) } else { number = NSNumber(value: value) }
            return LoomFormatters.formatNumber(number, locale: locale, currencyCode: currencyCode, maxFractionDigits: maxFractionDigits).map(string) ?? .null
        case .formatDate:
            guard value.magnitude <= 253_402_300_799,
                  let zoned = LoomLocaleFormatters.locale(args.count > 2 ? args[2] : nil, fallback: locale),
                  let zone = LoomLocaleFormatters.timeZone(args.count > 3 ? args[3] : nil, fallback: timeZone) else { return .null }
            if case let .record(format) = option {
                guard let fixed = LoomFormatters.FixedDate(format) else { return .null }
                return string(LoomFormatters.formatDate(Date(timeIntervalSince1970: value), locale: zoned, timeZone: zone, fixed: fixed))
            }
            let name = option.isNull ? "medium" : option.asString ?? ""
            if let style = LoomFormatters.DateStyle(name) {
                return string(LoomFormatters.formatDate(Date(timeIntervalSince1970: value), locale: zoned, timeZone: zone, style: style))
            }
            guard LoomLocaleFormatters.isTemplate(name) else { return .null }
            return string(LoomLocaleFormatters.formatTemplate(Date(timeIntervalSince1970: value), template: name, locale: zoned, timeZone: zone))
        case .relativeDate:
            guard let reference = option.asDouble, reference.isFinite,
                  reference.magnitude <= 253_402_300_799, value.magnitude <= 253_402_300_799 else { return .null }
            #if canImport(Darwin)
            if #available(macOS 10.15, *) {
                return string(LoomFormatters.formatRelativeDate(Date(timeIntervalSince1970: value), relativeTo: Date(timeIntervalSince1970: reference), locale: locale, timeZone: timeZone))
            }
            return duration(abs(value - reference), locale: locale)
            #else
            return string(LoomFormatters.formatRelativeDate(Date(timeIntervalSince1970: value), relativeTo: Date(timeIntervalSince1970: reference), locale: locale, timeZone: timeZone))
            #endif
        case .formatFileSize:
            guard value >= 0 else { return .null }
            #if canImport(Darwin)
            if #available(macOS 10.15, *) {
                return string(LoomFormatters.formatFileSize(value, locale: locale))
            }
            return string(ByteCountFormatter.string(fromByteCount: input.asInt.map(Int64.init) ?? Int64.max, countStyle: .file))
            #else
            return LoomFormatters.formatFileSize(value, locale: locale).map(string) ?? .null
            #endif
        case .formatDuration:
            if option.asString == "full" {
                guard value >= 0, value <= 253_402_300_799 else { return .null }
                return LoomFormatters.formatFullDuration(value, locale: locale).map(string) ?? .null
            }
            return duration(value, locale: locale)
        default: return .null
        }
    }

    private static func duration(_ seconds: Double, locale: Locale) -> Value {
        guard seconds >= 0, seconds <= 253_402_300_799 else { return .null }
        return LoomFormatters.formatDuration(seconds, locale: locale).map(string) ?? .null
    }
}

enum LoomFormatters {
    enum DateStyle: Hashable {
        case short, medium, long, full, time, dateTime, shortDateTime, longDateTime, mediumDateTime, dateTimeSeconds

        init?(_ raw: String) {
            switch raw {
            case "short": self = .short
            case "medium": self = .medium
            case "long": self = .long
            case "full": self = .full
            case "time": self = .time
            case "dateTime": self = .dateTime
            case "shortDateTime": self = .shortDateTime
            case "longDateTime": self = .longDateTime
            case "mediumDateTime": self = .mediumDateTime
            case "dateTimeSeconds": self = .dateTimeSeconds
            default: return nil
            }
        }
    }

    struct FixedDate: Hashable {
        let pattern: String?
        let style: DateStyle
        let gregorian: Bool

        init?(_ record: LoomRecord) {
            guard record.allSatisfy({ ["pattern", "style", "calendar"].contains($0.0) }) else { return nil }
            switch record["calendar"] ?? .null {
            case .null: gregorian = false
            case .string("gregorian"): gregorian = true
            default: return nil
            }
            switch (record["pattern"] ?? .null, record["style"] ?? .null) {
            case let (.string(text), .null) where !text.isEmpty && text.utf8.count <= 64:
                pattern = text
                style = .medium
            case (.null, .null):
                pattern = nil
                style = .medium
            case let (.null, .string(name)):
                guard let named = DateStyle(name) else { return nil }
                pattern = nil
                style = named
            default: return nil
            }
        }
    }

    private struct FixedDateKey: Hashable {
        let locale: Locale
        let timeZone: TimeZone
        let format: FixedDate
    }

    private struct BoundedCache<Key: Hashable, Entry> {
        private var entries: [Key: Entry] = [:]
        private let limit: Int

        init(limit: Int = 64) {
            self.limit = limit
        }

        mutating func value(for key: Key, make: () -> Entry) -> Entry {
            if let existing = entries[key] { return existing }
            if entries.count >= limit { entries.removeAll(keepingCapacity: true) }
            let created = make()
            entries[key] = created
            return created
        }
    }

    private struct NumberKey: Hashable {
        let locale: Locale
        let currencyCode: String?
        let maxFractionDigits: Int?
    }

    private struct DateKey: Hashable {
        let locale: Locale
        let timeZone: TimeZone
        let style: DateStyle
    }

    private struct LocaleZoneKey: Hashable {
        let locale: Locale
        let timeZone: TimeZone
    }

    private struct ISOKey: Hashable {
        let timeZone: TimeZone
        let fractionalSeconds: Bool
    }

    private static let lock = NSLock()
    private static var numberCache = BoundedCache<NumberKey, NumberFormatter>()
    private static var dateCache = BoundedCache<DateKey, DateFormatter>()
    private static var fixedDateCache = BoundedCache<FixedDateKey, DateFormatter>()
    #if canImport(Darwin)
    private static var durationCache = BoundedCache<Locale, DateComponentsFormatter>()
    #endif
    private static var isoCache = BoundedCache<ISOKey, ISO8601DateFormatter>()

    #if canImport(Darwin)
    @available(macOS 10.15, *)
    private enum Modern {
        static let units: [UnitInformationStorage] = [.bytes, .kilobytes, .megabytes, .gigabytes, .terabytes, .petabytes]
        static var relativeCache = BoundedCache<LocaleZoneKey, RelativeDateTimeFormatter>()
        static var fileSizeCache = BoundedCache<Locale, MeasurementFormatter>()
    }
    #endif

    static func exactNumber(_ value: Int64) -> NSNumber {
        #if canImport(Darwin)
        if value.magnitude > 1 << 53 { return NSDecimalNumber(value: value) }
        #endif
        return NSNumber(value: value)
    }

    static func formatNumber(_ number: NSNumber, locale: Locale, currencyCode: String?, maxFractionDigits: Int?) -> String? {
        let key = NumberKey(locale: locale, currencyCode: currencyCode, maxFractionDigits: maxFractionDigits)
        lock.lock()
        defer { lock.unlock() }
        let formatter = numberCache.value(for: key) {
            let f = NumberFormatter()
            f.locale = locale
            if let currencyCode {
                f.numberStyle = .currency
                f.currencyCode = currencyCode
            } else {
                f.numberStyle = .decimal
                if let maxFractionDigits { f.maximumFractionDigits = maxFractionDigits }
            }
            LoomLocaleFormatters.applyGrouping(to: f, locale: locale)
            return f
        }
        return formatter.string(from: number)
    }

    static func formatDate(_ date: Date, locale: Locale, timeZone: TimeZone, style: DateStyle) -> String {
        let timeZone = LoomLocaleFormatters.formatterZone(timeZone, at: date)
        let key = DateKey(locale: locale, timeZone: timeZone, style: style)
        lock.lock()
        defer { lock.unlock() }
        let formatter = dateCache.value(for: key) {
            let f = DateFormatter()
            f.locale = locale
            f.timeZone = timeZone
            set(style, on: f)
            return f
        }
        return formatter.string(from: date)
    }

    private static func set(_ style: DateStyle, on f: DateFormatter) {
        switch style {
        case .short: f.dateStyle = .short
        case .medium: f.dateStyle = .medium
        case .long: f.dateStyle = .long
        case .full: f.dateStyle = .full
        case .time: f.timeStyle = .short
        case .dateTime: f.dateStyle = .medium; f.timeStyle = .short
        case .shortDateTime: f.dateStyle = .short; f.timeStyle = .short
        case .longDateTime: f.dateStyle = .long; f.timeStyle = .short
        case .mediumDateTime, .dateTimeSeconds: f.dateStyle = .medium; f.timeStyle = .medium
        }
    }

    static func formatDate(_ date: Date, locale: Locale, timeZone: TimeZone, fixed: FixedDate) -> String {
        let timeZone = LoomLocaleFormatters.formatterZone(timeZone, at: date)
        let key = FixedDateKey(locale: locale, timeZone: timeZone, format: fixed)
        lock.lock()
        defer { lock.unlock() }
        let formatter = fixedDateCache.value(for: key) {
            let f = DateFormatter()
            f.locale = locale
            if fixed.gregorian {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = timeZone
                f.calendar = calendar
            }
            f.timeZone = timeZone
            if let pattern = fixed.pattern { f.dateFormat = pattern } else { set(fixed.style, on: f) }
            return f
        }
        return formatter.string(from: date)
    }

    private static let fileSizePowers: [Int64] = [1, 1_000, 1_000_000, 1_000_000_000, 1_000_000_000_000, 1_000_000_000_000_000]

    private static func scaledFileSize(_ value: Double) -> (count: Double, exponent: Int) {
        let largest = fileSizePowers.count - 1
        var exponent = value >= 1 ? min(largest, Int(log10(value) / 3)) : 0
        if exponent < largest, (value / Double(fileSizePowers[exponent]) * 10).rounded(.toNearestOrEven) >= 10_000 { exponent += 1 }
        return (value / Double(fileSizePowers[exponent]), exponent)
    }

    #if canImport(Darwin)
    @available(macOS 10.15, *)
    static func formatRelativeDate(_ date: Date, relativeTo reference: Date, locale: Locale, timeZone: TimeZone) -> String {
        let key = LocaleZoneKey(locale: locale, timeZone: timeZone)
        lock.lock()
        defer { lock.unlock() }
        let formatter = Modern.relativeCache.value(for: key) {
            let f = RelativeDateTimeFormatter()
            f.locale = locale
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            f.calendar = calendar
            return f
        }
        return formatter.localizedString(for: date, relativeTo: reference)
    }

    @available(macOS 10.15, *)
    static func formatFileSize(_ value: Double, locale: Locale) -> String {
        let scaled = scaledFileSize(value)
        let measurement = Measurement(value: scaled.count, unit: Modern.units[scaled.exponent])
        lock.lock()
        defer { lock.unlock() }
        let formatter = Modern.fileSizeCache.value(for: locale) {
            let f = MeasurementFormatter()
            f.locale = locale
            f.unitOptions = .providedUnit
            f.numberFormatter.maximumFractionDigits = 1
            return f
        }
        formatter.unitStyle = scaled.exponent == 0 ? .long : .medium
        return formatter.string(from: measurement)
    }

    static func formatDuration(_ seconds: Double, locale: Locale) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let formatter = durationCache.value(for: locale) {
            let f = DateComponentsFormatter()
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = locale
            f.calendar = calendar
            f.allowedUnits = [.day, .hour, .minute, .second]
            f.unitsStyle = .abbreviated
            f.maximumUnitCount = 2
            return f
        }
        return formatter.string(from: seconds)
    }

    private struct FullDurationKey: Hashable {
        let locale: Locale
        let hours: Bool
    }

    private static var fullDurationCache = BoundedCache<FullDurationKey, DateComponentsFormatter>()

    static func formatFullDuration(_ seconds: Double, locale: Locale) -> String? {
        let key = FullDurationKey(locale: locale, hours: seconds >= 3_600)
        lock.lock()
        defer { lock.unlock() }
        let formatter = fullDurationCache.value(for: key) {
            let f = DateComponentsFormatter()
            var calendar = Calendar.current
            calendar.locale = locale
            f.calendar = calendar
            f.allowedUnits = key.hours ? [.hour, .minute, .second] : [.minute, .second]
            f.unitsStyle = .full
            return f
        }
        return formatter.string(from: seconds)
    }
    #else
    static func formatRelativeDate(_ date: Date, relativeTo reference: Date, locale: Locale, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let elapsed = calendar.dateComponents([.year, .month, .weekOfMonth, .day, .hour, .minute, .second], from: reference, to: date)
        let units: [(component: Calendar.Component, field: Date.RelativeFormatStyle.Field)] = [
            (.year, .year), (.month, .month), (.weekOfMonth, .week), (.day, .day), (.hour, .hour), (.minute, .minute), (.second, .second),
        ]
        let largest = units.first { (elapsed.value(for: $0.component) ?? 0) != 0 } ?? (.second, .second)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        calendar.timeZone = LoomDate.utc
        let whole = calendar.date(byAdding: largest.component, value: elapsed.value(for: largest.component) ?? 0, to: start) ?? start
        return Date.AnchoredRelativeFormatStyle(anchor: whole, allowedFields: [largest.field], presentation: .numeric, unitsStyle: .wide, locale: locale, calendar: calendar).format(start)
    }

    static func formatFileSize(_ value: Double, locale: Locale) -> String? {
        let units: [ByteCountFormatStyle.Units] = [.bytes, .kb, .mb, .gb, .tb, .pb]
        let scaled = scaledFileSize(value)
        let sampleCount = Int64(min(scaled.count.rounded(), 999))
        let style = ByteCountFormatStyle(style: .decimal, allowedUnits: units[scaled.exponent], spellsOutZero: false, includesActualByteCount: false, locale: locale)
        let sample = style.format(sampleCount * fileSizePowers[scaled.exponent])
        guard let sampleNumber = formatNumber(NSNumber(value: sampleCount), locale: locale, currencyCode: nil, maxFractionDigits: 1),
              let number = formatNumber(NSNumber(value: scaled.count), locale: locale, currencyCode: nil, maxFractionDigits: 1),
              let range = sample.range(of: sampleNumber) else { return nil }
        return sample.replacingCharacters(in: range, with: number)
    }

    static func formatFullDuration(_ seconds: Double, locale: Locale) -> String? {
        Duration.seconds(Int64(seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
    }

    static func formatDuration(_ seconds: Double, locale: Locale) -> String? {
        let total = Int64(seconds)
        var rest = total
        let shown = [86_400, 3_600, 60, 1].filter { (length: Int64) in
            defer { rest %= length }
            return rest >= length
        }
        let smallest = shown.prefix(2).last ?? 1
        let rounded = (total + smallest / 2) / smallest * smallest
        return Duration.seconds(rounded).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow).locale(locale))
    }
    #endif

    static func formatISO8601(_ date: Date, in zone: TimeZone, fractionalSeconds: Bool) -> String {
        let zone = LoomLocaleFormatters.formatterZone(zone, at: date)
        let key = ISOKey(timeZone: zone, fractionalSeconds: fractionalSeconds)
        lock.lock()
        defer { lock.unlock() }
        let formatter = isoCache.value(for: key) {
            let f = ISO8601DateFormatter()
            f.timeZone = zone
            f.formatOptions = fractionalSeconds ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
            return f
        }
        return formatter.string(from: date)
    }
}
