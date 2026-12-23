import Foundation

extension Builtin {
    var isFormatBuiltin: Bool {
        switch self {
        case .dateParts, .shortTime, .uses12HourClock, .datePattern, .formatPercent, .currencyName, .formatUnits, .formatCompactNumber, .formatDatePattern: return true
        default: return false
        }
    }
}

public enum LoomLocaleFormatters {
    private static let lock = NSLock()
    private static let capacity = 64

    #if canImport(ObjectiveC)
    private static let currentUsesFahrenheit = usesFahrenheit(Locale.current)
    #endif

    static func usesFahrenheit(_ locale: Locale) -> Bool {
        #if canImport(ObjectiveC)
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        return formatter.string(from: Measurement(value: 0, unit: UnitTemperature.fahrenheit)).contains("F")
        #else
        switch NSLocale.components(fromLocaleIdentifier: locale.identifier)["mu"]?.lowercased() {
        case "celsius": return false
        case "fahrenhe": return true
        default: break
        }
        switch Locale.Components(identifier: locale.identifier).measurementSystem {
        case .us: return true
        case .metric: return false
        default:
            let region = locale.region ?? Locale.Language(identifier: locale.language.maximalIdentifier).region
            return region == .unitedStates
        }
        #endif
    }

    public static func temperature(_ celsius: Double) -> String {
        #if canImport(ObjectiveC)
        return temperature(celsius, locale: Locale.current, fahrenheit: currentUsesFahrenheit)
        #else
        let locale = LoomEnvironmentDefaults.locale
        return temperature(celsius, locale: locale, fahrenheit: usesFahrenheit(locale))
        #endif
    }

    static func temperature(_ celsius: Double, locale: Locale, fahrenheit: Bool) -> String {
        let degrees = (fahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded(.toNearestOrEven) + 0
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.maximumFractionDigits = 0
        let number = formatter.string(from: NSNumber(value: degrees)) ?? String(format: "%.0f", degrees)
        return number + (fahrenheit ? "°F" : "°C")
    }

    private struct ZoneLocaleKey: Hashable {
        let locale: Locale
        let timeZone: TimeZone
        let pattern: String
    }

    private struct PatternKey: Hashable {
        let locale: Locale
        let timeZone: TimeZone
        let pattern: String
        let currentCalendar: Bool
    }

    private struct PercentKey: Hashable {
        let locale: Locale
        let maxFractionDigits: Int?
    }

    private struct Separators {
        let decimal: String
        let grouping: String
    }

    private static var templateFormatters: [ZoneLocaleKey: DateFormatter] = [:]
    private static var shortTimeFormatters: [Locale: DateFormatter] = [:]
    private static var patternFormatters: [PatternKey: DateFormatter] = [:]
    private static var patterns: [ZoneLocaleKey: String] = [:]
    private static var clocks: [Locale: Bool] = [:]
    private static var percentFormatters: [PercentKey: NumberFormatter] = [:]
    private static var separators: [Locale: Separators] = [:]
    private static var calendars: [TimeZone: Calendar] = [:]
    #if os(Linux)
    private static var zoneFiles: [String: Bool] = [:]
    #endif

    private static func cached<Key: Hashable, Entry>(_ table: inout [Key: Entry], _ key: Key, _ make: () -> Entry) -> Entry {
        if let existing = table[key] { return existing }
        if table.count >= capacity { table.removeAll(keepingCapacity: true) }
        let created = make()
        table[key] = created
        return created
    }

    static func locale(_ value: Value?, fallback: Locale) -> Locale? {
        guard let value, !value.isNull else { return fallback }
        guard let name = value.asString, !name.isEmpty, name.utf8.count <= 40,
              name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 61, 64, 95].contains($0) }) else { return nil }
        #if canImport(Darwin)
        let components = NSLocale.components(fromLocaleIdentifier: name)
        guard components["numbers"] != nil else { return Locale(identifier: name) }
        return Locale(identifier: NSLocale.localeIdentifier(fromComponents: components))
        #else
        guard let numbers = Locale.Components(identifier: name).numberingSystem?.identifier else { return Locale(identifier: name) }
        guard numberingSystems.contains(numbers) else { return nil }
        return Locale(identifier: Locale.identifier(.icu, from: name))
        #endif
    }

    #if !canImport(Darwin)
    private static let numberingSystems = Set(Locale.NumberingSystem.availableNumberingSystems.map(\.identifier)).union(["native", "traditional", "finance"])
    #endif

    static func timeZone(_ value: Value?, fallback: TimeZone) -> TimeZone? {
        guard let value, !value.isNull else { return fallback }
        return LoomDate.zone(value)
    }

    static func formatterZone(_ zone: TimeZone, at date: Date) -> TimeZone {
        #if os(Windows)
        return TimeZone(secondsFromGMT: zone.secondsFromGMT(for: date)) ?? LoomDate.utc
        #elseif os(Linux)
        return hasFile(zone) ? zone : TimeZone(secondsFromGMT: zone.secondsFromGMT(for: date)) ?? LoomDate.utc
        #else
        return zone
        #endif
    }

    #if os(Linux)
    private static func hasFile(_ zone: TimeZone) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cached(&zoneFiles, zone.identifier) { FileManager.default.fileExists(atPath: "/usr/share/zoneinfo/" + zone.identifier) }
    }
    #endif

    static func calendar(in zone: TimeZone) -> Calendar {
        var calendar = Calendar.current
        calendar.timeZone = zone
        return calendar
    }

    private static let templateLetters = Set("GyYuUQqMLwWdDFgEecabBhHKkjJmsSAzZOvVXx ',-./:".utf8)

    static func isTemplate(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 48 && text.utf8.allSatisfy { templateLetters.contains($0) }
    }

    static func templatePattern(_ template: String, locale: Locale) -> String {
        lock.lock()
        defer { lock.unlock() }
        let key = ZoneLocaleKey(locale: locale, timeZone: .current, pattern: template)
        return cached(&patterns, key) {
            localizedPattern(template, locale: locale)
        }
    }

    private static func localizedPattern(_ template: String, locale: Locale) -> String {
        let template = template.contains("w") ? template : template.replacingOccurrences(of: "Y", with: "y")
        return DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: locale) ?? template
    }

    static func formatTemplate(_ date: Date, template: String, locale: Locale, timeZone: TimeZone) -> String {
        let timeZone = formatterZone(timeZone, at: date)
        lock.lock()
        defer { lock.unlock() }
        let key = ZoneLocaleKey(locale: locale, timeZone: timeZone, pattern: template)
        let formatter = cached(&templateFormatters, key) {
            let f = DateFormatter()
            f.locale = locale
            f.timeZone = timeZone
            f.dateFormat = localizedPattern(template, locale: locale)
            return f
        }
        return formatter.string(from: date)
    }

    static func formatPattern(_ date: Date, pattern: String, locale: Locale, timeZone: TimeZone, currentCalendar: Bool) -> String {
        let timeZone = formatterZone(timeZone, at: date)
        lock.lock()
        defer { lock.unlock() }
        let key = PatternKey(locale: locale, timeZone: timeZone, pattern: pattern, currentCalendar: currentCalendar)
        let formatter = cached(&patternFormatters, key) {
            let f = DateFormatter()
            f.locale = locale
            if currentCalendar { f.calendar = calendar(in: timeZone) }
            f.timeZone = timeZone
            f.dateFormat = pattern
            return f
        }
        return formatter.string(from: date)
    }

    static func shortTime(hour: Int, minute: Int, locale: Locale) -> String {
        lock.lock()
        defer { lock.unlock() }
        let formatter = cached(&shortTimeFormatters, locale) {
            let f = DateFormatter()
            f.locale = locale
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateStyle = .none
            f.timeStyle = .short
            return f
        }
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(hour * 3600 + minute * 60)))
    }

    static func uses12HourClock(locale: Locale) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cached(&clocks, locale) {
            let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "H"
            var quoted = false
            for character in pattern {
                if character == "'" { quoted.toggle() }
                else if !quoted, character == "a" || character == "h" || character == "K" { return true }
            }
            return false
        }
    }

    static func compactNumberInput(_ value: Value) -> Int64? {
        if case let .int(integer) = value { return Int64(integer) }
        guard case let .double(number) = value, number.isFinite, number.rounded() == number, number.magnitude < 9.2e18 else { return nil }
        return Int64(number)
    }

    static func compactNumber(_ value: Int64, locale: Locale) -> String? {
        if value.magnitude < 1000 { return "\(value)" }
        return compactNumber(value, iteration: 0).map { $0.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".") }
    }

    private static func compactNumber(_ value: Int64, iteration: Int) -> String? {
        let suffixes = ["K", "M", "B", "T"]
        guard iteration < suffixes.count else { return nil }
        let scaled = Double(value / 100) / 10.0
        guard scaled.magnitude < 1000 else { return compactNumber(Int64(scaled), iteration: iteration + 1) }
        if scaled == 1 { return "\(Int(scaled))\(suffixes[iteration])" }
        var result = "\(scaled * 10 / 10)"
        if result.hasSuffix(".0") { result = String(result.prefix(result.count - 2)) }
        return result + suffixes[iteration]
    }

    static func percent(_ fraction: Double, maxFractionDigits: Int?, locale: Locale) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let formatter = cached(&percentFormatters, PercentKey(locale: locale, maxFractionDigits: maxFractionDigits)) {
            let f = NumberFormatter()
            f.locale = locale
            f.numberStyle = .percent
            if let maxFractionDigits { f.maximumFractionDigits = maxFractionDigits }
            applyGrouping(to: f, locale: locale)
            return f
        }
        return formatter.string(from: NSNumber(value: fraction))
    }

    static func applyGrouping(to formatter: NumberFormatter, locale: Locale) {
        #if !canImport(ObjectiveC)
        let sample: String
        switch formatter.numberStyle {
        case .percent: sample = 1_000_000.formatted(.percent.locale(locale))
        case .currency: sample = 1_000_000.formatted(.currency(code: formatter.currencyCode ?? "USD").precision(.fractionLength(0)).locale(locale))
        default: sample = 1_000_000.formatted(.number.locale(locale))
        }
        let groups = sample.split { !$0.isNumber }
        if groups.count > 2, groups[groups.count - 2].count != 3 { formatter.secondaryGroupingSize = groups[groups.count - 2].count }
        #endif
    }

    static func currencyName(_ code: String, locale: Locale) -> String {
        if let name = locale.localizedString(forCurrencyCode: code)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
           name.caseInsensitiveCompare(code) != .orderedSame {
            return name
        }
        return Locale(identifier: "en").localizedString(forCurrencyCode: code) ?? code
    }

    static func numberSeparators(locale: Locale) -> (decimal: String, grouping: String) {
        lock.lock()
        defer { lock.unlock() }
        let found = cached(&separators, locale) {
            let f = NumberFormatter()
            f.locale = locale
            f.numberStyle = .decimal
            return Separators(decimal: f.decimalSeparator ?? ".", grouping: f.groupingSeparator ?? ",")
        }
        return (found.decimal, found.grouping)
    }

    static func parts(of date: Date, timeZone: TimeZone) -> Value {
        lock.lock()
        let calendar = cached(&calendars, timeZone) {
            var made = Calendar(identifier: .gregorian)
            made.timeZone = timeZone
            return made
        }
        lock.unlock()
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
        let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        return .record([
            "year": .int(c.year ?? 1970),
            "month": .int(c.month ?? 1),
            "day": .int(c.day ?? 1),
            "hour": .int(c.hour ?? 0),
            "minute": .int(c.minute ?? 0),
            "second": .int(c.second ?? 0),
            "weekday": .int(c.weekday ?? 1),
            "dayOfYear": .int(dayOfYear),
            "tzOffset": .int(timeZone.secondsFromGMT(for: date)),
        ])
    }

    static let unitsDigitLimit = 80

    static func unitsDigits(_ value: Value) -> (negative: Bool, digits: [UInt8])? {
        var negative = false
        var source: [UInt8]
        switch value {
        case let .int(integer):
            negative = integer < 0
            source = Array(String(integer.magnitude).utf8)
        case let .double(number):
            guard number.isFinite, number == number.rounded(), number.magnitude < 9_007_199_254_740_992 else { return nil }
            negative = number < 0
            source = Array(String(UInt64(number.magnitude)).utf8)
        case let .string(text):
            var bytes = Array(text.utf8)
            guard bytes.count <= unitsDigitLimit + 1, !bytes.isEmpty else { return nil }
            if bytes[0] == 45 || bytes[0] == 43 {
                negative = bytes[0] == 45
                bytes.removeFirst()
            }
            guard !bytes.isEmpty, bytes.count <= unitsDigitLimit, bytes.allSatisfy({ (48...57).contains($0) }) else { return nil }
            source = bytes
        default: return nil
        }
        var start = 0
        while start < source.count - 1, source[start] == 48 { start += 1 }
        let digits = Array(source[start...])
        if digits == [48] { negative = false }
        return (negative, digits)
    }

    static func formatUnits(negative: Bool, digits: [UInt8], decimals: Int, maxFraction: Int, minFraction: Int, decimalSeparator: String, groupingSeparator: String) -> String {
        var padded = digits
        if padded.count <= decimals { padded = [UInt8](repeating: 48, count: decimals + 1 - padded.count) + padded }
        let split = padded.count - decimals
        let integerDigits = Array(padded[..<split])
        var fraction = Array(padded[split...].prefix(maxFraction))
        while fraction.count > minFraction, fraction.last == 48 { fraction.removeLast() }
        while fraction.count < minFraction { fraction.append(48) }
        var out = ""
        if negative { out += "-" }
        let groupBytes = groupingSeparator.isEmpty ? 0 : 3
        for (index, digit) in integerDigits.enumerated() {
            if groupBytes > 0, index > 0, (integerDigits.count - index) % groupBytes == 0 { out += groupingSeparator }
            out.unicodeScalars.append(Unicode.Scalar(digit))
        }
        if !fraction.isEmpty {
            out += decimalSeparator
            out += String(decoding: fraction, as: UTF8.self)
        }
        return out
    }
}

extension VM {
    static func formatBuiltin(_ fn: Builtin, _ args: ValueBuffer, _ env: LoomEnvironment?) -> Value {
        let environmentLocale = env?.loomLocale ?? LoomEnvironmentDefaults.locale
        let environmentZone = env?.loomTimeZone ?? LoomEnvironmentDefaults.timeZone
        func argument(_ index: Int) -> Value? { index < args.count ? args[index] : nil }
        switch fn {
        case .dateParts:
            guard let seconds = argument(0)?.asDouble, seconds.isFinite, seconds.magnitude <= 253_402_300_799,
                  let zone = LoomLocaleFormatters.timeZone(argument(1), fallback: environmentZone) else { return .null }
            return LoomLocaleFormatters.parts(of: Date(timeIntervalSince1970: seconds), timeZone: zone)
        case .shortTime:
            guard let hour = argument(0)?.asInt, let minute = argument(1)?.asInt, (0...23).contains(hour), (0...59).contains(minute),
                  let locale = LoomLocaleFormatters.locale(argument(2), fallback: environmentLocale) else { return .null }
            return string(LoomLocaleFormatters.shortTime(hour: hour, minute: minute, locale: locale))
        case .uses12HourClock:
            guard let locale = LoomLocaleFormatters.locale(argument(0), fallback: environmentLocale) else { return .null }
            return .bool(LoomLocaleFormatters.uses12HourClock(locale: locale))
        case .datePattern:
            guard let template = argument(0)?.asString, LoomLocaleFormatters.isTemplate(template),
                  let locale = LoomLocaleFormatters.locale(argument(1), fallback: environmentLocale) else { return .null }
            return string(LoomLocaleFormatters.templatePattern(template, locale: locale))
        case .formatPercent:
            guard let fraction = argument(0)?.asDouble, fraction.isFinite,
                  let locale = LoomLocaleFormatters.locale(argument(2), fallback: environmentLocale) else { return .null }
            let digits: Int?
            if let option = argument(1), !option.isNull {
                guard let count = option.asInt else { return .null }
                digits = max(0, min(count, 12))
            } else {
                digits = nil
            }
            return LoomLocaleFormatters.percent(fraction, maxFractionDigits: digits, locale: locale).map(string) ?? .null
        case .currencyName:
            guard let code = argument(0)?.asString, code.utf8.count == 3, code.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }),
                  let locale = LoomLocaleFormatters.locale(argument(1), fallback: environmentLocale) else { return .null }
            return string(LoomLocaleFormatters.currencyName(code.uppercased(), locale: locale))
        case .formatDatePattern:
            guard let seconds = argument(0)?.asDouble, seconds.isFinite, seconds.magnitude <= 253_402_300_799,
                  let pattern = argument(1)?.asString, !pattern.isEmpty, pattern.utf8.count <= 64,
                  let locale = LoomLocaleFormatters.locale(argument(2), fallback: environmentLocale),
                  let zone = LoomLocaleFormatters.timeZone(argument(3), fallback: environmentZone) else { return .null }
            let calendar = argument(4)
            guard calendar == nil || calendar == .null || calendar?.asString == "current" || calendar?.asString == "locale" else { return .null }
            return string(LoomLocaleFormatters.formatPattern(Date(timeIntervalSince1970: seconds), pattern: pattern, locale: locale, timeZone: zone, currentCalendar: calendar?.asString == "current"))
        case .formatCompactNumber:
            guard let value = argument(0), let number = LoomLocaleFormatters.compactNumberInput(value),
                  let locale = LoomLocaleFormatters.locale(argument(1), fallback: environmentLocale) else { return .null }
            return LoomLocaleFormatters.compactNumber(number, locale: locale).map(string) ?? .null
        case .formatUnits:
            guard let value = argument(0), let parsed = LoomLocaleFormatters.unitsDigits(value),
                  let decimals = argument(1)?.asInt, (0...30).contains(decimals) else { return .null }
            var maxFraction = decimals
            if let option = argument(2), !option.isNull {
                guard let count = option.asInt else { return .null }
                maxFraction = max(0, min(count, decimals))
            }
            var minFraction = 0
            if let option = argument(3), !option.isNull {
                guard let count = option.asInt else { return .null }
                minFraction = max(0, min(count, maxFraction))
            }
            let defaults = LoomLocaleFormatters.numberSeparators(locale: environmentLocale)
            var decimalSeparator = defaults.decimal
            var groupingSeparator = defaults.grouping
            if let option = argument(4), !option.isNull {
                guard let text = option.asString, text.utf8.count <= 8 else { return .null }
                decimalSeparator = text
            }
            if let option = argument(5), !option.isNull {
                guard let text = option.asString, text.utf8.count <= 8 else { return .null }
                groupingSeparator = text
            }
            return string(LoomLocaleFormatters.formatUnits(negative: parsed.negative, digits: parsed.digits, decimals: decimals, maxFraction: maxFraction, minFraction: minFraction, decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator))
        default:
            return .null
        }
    }
}
