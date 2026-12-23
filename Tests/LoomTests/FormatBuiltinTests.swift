import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class FormatBuiltinTests: XCTestCase {
    private final class FixedEnvironment: LoomEnvironment {
        let loomLocale: Locale
        let loomTimeZone: TimeZone

        init(locale: String, zone: String) {
            loomLocale = Locale(identifier: locale)
            loomTimeZone = TimeZone(identifier: zone) ?? .current
        }

        func localized(_ key: String) -> String { key }
    }

    private func eval(_ expression: String, locale: String = "en_US", zone: String = "UTC", state: [String: Value] = [:]) throws -> Value {
        let doc = try LoomCompiler.compile("state out = nil\non run { out = \(expression) }\nText(\"\")")
        let runtime = LoomRuntime(document: doc, environment: FixedEnvironment(locale: locale, zone: zone), initialState: state)
        _ = runtime.handle("run")
        return runtime.value(of: "out") ?? .null
    }

    private struct Generator {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    func testDateFunctionsFormatInZonesMissingFromWindows() throws {
        let zones = [("Asia/Kolkata", "05:30", "+05:30"), ("Asia/Kathmandu", "05:45", "+05:45"), ("Asia/Samarkand", "05:00", "+05:00"),
                     ("Asia/Ho_Chi_Minh", "07:00", "+07:00"), ("Australia/Melbourne", "11:00", "+11:00"),
                     ("Europe/Kyiv", "02:00", "+02:00"), ("America/Detroit", "19:00", "-05:00"), ("America/Argentina/Buenos_Aires", "21:00", "-03:00")]
        for (zone, clock, offset) in zones {
            let day = offset.hasPrefix("-") ? "2023-12-31" : "2024-01-01"
            XCTAssertEqual(try eval("formatDatePattern(1704067200, \"HH:mm\", \"en_US\", \"\(zone)\")"), .string(clock))
            XCTAssertEqual(try eval("formatDatePattern(1704067200, \"HH:mm\")", zone: zone), .string(clock))
            XCTAssertEqual(try eval("formatDate(1704067200, [\"pattern\": \"yyyy-MM-dd\"], \"en_US\", \"\(zone)\")"), .string(day))
            XCTAssertEqual(try eval("formatDate(1704067200, \"Hmm\", \"en_GB\", \"\(zone)\")"), .string(clock))
            XCTAssertEqual(try eval("formatDate(1704067200, \"medium\", \"en_US\", \"\(zone)\")"), .string(offset.hasPrefix("-") ? "Dec 31, 2023" : "Jan 1, 2024"))
            XCTAssertEqual(try eval("dateFormat([\"seconds\": 1704067200], \"\(zone)\")"), .string("\(day)T\(clock):00\(offset)"))
        }
        for zone in ["America/New_York", "America/Detroit"] {
            XCTAssertEqual(try eval("formatDatePattern(1704067200, \"HH:mm\", \"en_US\", \"\(zone)\")"), .string("19:00"))
            XCTAssertEqual(try eval("formatDatePattern(1719792000, \"HH:mm\", \"en_US\", \"\(zone)\")"), .string("20:00"))
        }
    }

    func testEveryKnownZoneFormatsItsOwnClock() throws {
        let midnight = Date(timeIntervalSince1970: 1_704_067_200)
        for name in TimeZone.knownTimeZoneIdentifiers {
            let zone = try XCTUnwrap(TimeZone(identifier: name))
            let minutes = (zone.secondsFromGMT(for: midnight) / 60 + 1_440) % 1_440
            let clock = String(format: "%02d:%02d", minutes / 60, minutes % 60)
            XCTAssertEqual(try eval("formatDatePattern(1704067200, \"HH:mm\", \"en_US\", \"\(name)\")"), .string(clock), name)
        }
    }

    func testDateTemplatesFollowTheEnvironmentLocaleAndZoneOrExplicitArguments() throws {
        var generator = Generator(state: 7)
        for locale in ["en", "ru", "de", "ja"] {
            let zone = TimeZone(identifier: "Asia/Dubai")!
            let reference = DateFormatter()
            reference.locale = Locale(identifier: locale)
            reference.timeZone = zone
            reference.setLocalizedDateFormatFromTemplate("d MMM yyyy")
            for _ in 0 ..< 250 {
                let seconds = 946_684_800 + generator.next(1_100_000_000)
                let expected = reference.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
                XCTAssertEqual(try eval("formatDate(\(seconds), \"d MMM yyyy\")", locale: locale, zone: "Asia/Dubai"), .string(expected))
                XCTAssertEqual(try eval("formatDate(\(seconds), \"d MMM yyyy\", \"\(locale)\", \"Asia/Dubai\")", locale: "fr", zone: "UTC"), .string(expected))
            }
        }
        XCTAssertEqual(try eval("formatDate(1710498030, \"d MMM yyyy\")", locale: "en_GB"), .string("15 Mar 2024"))
        XCTAssertEqual(try eval("formatDate(1710498030, \"time\", \"en_US\", \"Asia/Tokyo\")"), .string(try XCTUnwrap(
            { () -> String in
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US")
                f.timeZone = TimeZone(identifier: "Asia/Tokyo")
                f.timeStyle = .short
                return f.string(from: Date(timeIntervalSince1970: 1_710_498_030))
            }())))
        XCTAssertEqual(try eval("formatDate(1710498030, \"full\", \"en_US\", \"Asia/Tokyo\")"), .string(try XCTUnwrap(
            { () -> String in
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US")
                f.timeZone = TimeZone(identifier: "Asia/Tokyo")
                f.dateStyle = .full
                return f.string(from: Date(timeIntervalSince1970: 1_710_498_030))
            }())))
        XCTAssertEqual(try eval("formatDate(1710498030, \"d MMM yyyy\", \"en\", \"No/SuchZone\")"), .null)
        XCTAssertEqual(try eval("formatDate(1710498030, \"d;MMM\")"), .null)
        XCTAssertNotEqual(try eval("formatDate(1710498030)"), .null)
    }

    func testTheYearOfADateTemplateIsTheCalendarYear() throws {
        for locale in ["en_US", "en_GB", "de_DE", "ru_RU", "ja_JP"] {
            for day in [1_672_531_200, 1_735_516_800, 1_798_675_200] {
                for (template, plain) in [("MdY", "yMd"), ("dMMMY", "yMMMd"), ("d MMMM YYYY", "d MMMM yyyy")] {
                    XCTAssertEqual(try eval("formatDate(\(day), \"\(template)\")", locale: locale), try eval("formatDate(\(day), \"\(plain)\")", locale: locale), "\(locale) \(template)")
                }
            }
        }
        XCTAssertEqual(try eval("formatDate(1735516800, \"MdY\")"), .string("12/30/2024"))
        XCTAssertEqual(try eval("datePattern(\"MdY\")"), .string("M/d/y"))
        XCTAssertEqual(try eval("datePattern(\"MdY\", \"ru\")"), .string("dd.MM.y"))
        XCTAssertEqual(try eval("datePattern(\"Yw\")"), .string(DateFormatter.dateFormat(fromTemplate: "Yw", options: 0, locale: Locale(identifier: "en_US")) ?? ""))
    }

    func testDatePartsAreLocalTimeWithWeekdayAndDayOfYear() throws {
        func part(_ name: String, _ call: String = "dateParts(1710498030)", zone: String = "UTC") throws -> Value {
            try eval("\(call).\(name)", zone: zone)
        }
        for (name, value) in [("year", 2024), ("month", 3), ("day", 15), ("hour", 10), ("minute", 20), ("second", 30), ("weekday", 6), ("dayOfYear", 75), ("tzOffset", 0)] {
            XCTAssertEqual(try part(name), .int(value), name)
        }
        XCTAssertEqual(try part("hour", zone: "Asia/Tokyo"), .int(19))
        XCTAssertEqual(try part("tzOffset", zone: "Asia/Tokyo"), .int(32_400))
        XCTAssertEqual(try part("hour", "dateParts(1710498030, \"America/New_York\")"), .int(6))
        XCTAssertEqual(try part("tzOffset", "dateParts(1710498030, \"America/New_York\")"), .int(-14_400))
        XCTAssertEqual(try part("dayOfYear", "dateParts(1704067199, \"UTC\")"), .int(365))
        XCTAssertEqual(try part("year", "dateParts(1704067200, \"UTC\")"), .int(2024))
        XCTAssertEqual(try eval("dateParts(nil)"), .null)
        XCTAssertEqual(try eval("dateParts(1, \"No/SuchZone\")"), .null)
    }

    func testShortTimeAndTheClockFollowTheLocale() throws {
        for locale in ["en_US", "de", "ru", "ja", "fr", "ar", "en_GB"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: locale)
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            for hour in 0 ..< 24 {
                for minute in [0, 5, 59] {
                    let expected = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(hour * 3600 + minute * 60)))
                    XCTAssertEqual(try eval("shortTime(\(hour), \(minute))", locale: locale), .string(expected), "\(locale) \(hour):\(minute)")
                    XCTAssertEqual(try eval("shortTime(\(hour), \(minute), \"\(locale)\")", locale: "xx"), .string(expected))
                }
            }
        }
        XCTAssertEqual(try eval("shortTime(24, 0)"), .null)
        XCTAssertEqual(try eval("shortTime(1, 60)"), .null)
        XCTAssertEqual(try eval("uses12HourClock()", locale: "en_US"), .bool(true))
        XCTAssertEqual(try eval("uses12HourClock()", locale: "ru"), .bool(false))
        XCTAssertEqual(try eval("uses12HourClock()", locale: "de"), .bool(false))
        XCTAssertEqual(try eval("uses12HourClock(\"en_US\")", locale: "ru"), .bool(true))
        XCTAssertEqual(try eval("datePattern(\"MdY\")", locale: "en_US"), .string(DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: Locale(identifier: "en_US")) ?? ""))
        XCTAssertEqual(try eval("datePattern(\"MdY\", \"ru\")", locale: "en_US"), .string(DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: Locale(identifier: "ru")) ?? ""))
        XCTAssertTrue(try XCTUnwrap(try eval("datePattern(\"MdY\")", locale: "en_US").asString).hasPrefix("M/d"))
        XCTAssertEqual(try eval("datePattern(\"M;d\")"), .null)
    }

    private struct MessageListReference {
        let locale: Locale
        let zone: TimeZone

        func string(_ seconds: Int, now: Int) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            func parts(_ s: Int) -> (year: Int, month: Int, day: Int, hour: Int, minute: Int, weekday: Int, yday: Int) {
                let date = Date(timeIntervalSince1970: TimeInterval(s))
                let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
                return (c.year!, c.month!, c.day!, c.hour!, c.minute!, c.weekday! - 1, calendar.ordinality(of: .day, in: .year, for: date)! - 1)
            }
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = zone
            formatter.dateStyle = .none
            formatter.timeStyle = .medium
            let sample = formatter.string(from: Date())
            let has12h = sample.range(of: formatter.amSymbol) != nil || sample.range(of: formatter.pmSymbol) != nil
            let pattern = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: locale) ?? ""
            var separator = "."
            if pattern.contains(".") { separator = "." } else if pattern.contains("/") { separator = "/" } else if pattern.contains("-") { separator = "-" }
            let monthFirst = pattern.contains("M\(separator)d")
            let t = parts(seconds)
            let n = parts(now)
            func numeric() -> String {
                let yy = String(format: "%02d", t.year - 2000)
                if monthFirst { return "\(t.month)\(separator)\(t.day)\(separator)\(yy)" }
                return "\(t.day)\(separator)\(String(format: "%02d", t.month))\(separator)\(yy)"
            }
            if t.year != n.year { return numeric() }
            let diff = t.yday - n.yday
            if diff == 0 {
                if has12h {
                    return t.hour < 12
                        ? "\(t.hour == 0 ? 12 : t.hour):\(String(format: "%02d", t.minute)) AM"
                        : "\(t.hour - 12 == 0 ? 12 : t.hour - 12):\(String(format: "%02d", t.minute)) PM"
                }
                return String(format: "%02d:%02d", t.hour, t.minute)
            }
            if diff > -7 && diff <= -1 { return "weekday\(t.weekday)" }
            return numeric()
        }
    }

    func testMessageListDateRuleCanBeWrittenInADocument() throws {
        let source = """
        state out = nil
        state ts = 0
        state now = 0
        on run {
            let p = dateParts(ts)
            let n = dateParts(now)
            let pattern = datePattern("MdY")
            let sep = contains(pattern, ".") ? "." : (contains(pattern, "/") ? "/" : (contains(pattern, "-") ? "-" : "."))
            let monthFirst = contains(pattern, "M" + sep + "d")
            let yy = padStart(str(p.year % 100), 2, "0")
            let numeric = monthFirst ? str(p.month) + sep + str(p.day) + sep + yy : str(p.day) + sep + padStart(str(p.month), 2, "0") + sep + yy
            let diff = p.dayOfYear - n.dayOfYear
            let clock = p.hour % 12 == 0 ? 12 : p.hour % 12
            let minutes = padStart(str(p.minute), 2, "0")
            let time = uses12HourClock() ? str(clock) + ":" + minutes + (p.hour < 12 ? " AM" : " PM") : padStart(str(p.hour), 2, "0") + ":" + minutes
            out = p.year != n.year ? numeric : (diff == 0 ? time : (diff < 0 && diff > -7 ? "weekday" + str(p.weekday - 1) : numeric))
        }
        Text("")
        """
        let doc = try LoomCompiler.compile(source)
        var generator = Generator(state: 99)
        var checked = 0
        for (locale, zone) in [("en_US", "America/New_York"), ("ru", "Europe/Moscow"), ("ar", "Asia/Dubai"), ("de", "Europe/Berlin"), ("ja", "Asia/Tokyo")] {
            let reference = MessageListReference(locale: Locale(identifier: locale), zone: TimeZone(identifier: zone)!)
            let environment = FixedEnvironment(locale: locale, zone: zone)
            for _ in 0 ..< 60 {
                let now = 1_700_000_000 + generator.next(60_000_000)
                let offsets = [0, 3_600, 86_400, 2 * 86_400, 5 * 86_400, 6 * 86_400, 7 * 86_400, 40 * 86_400, 400 * 86_400, -86_400, -30 * 86_400]
                let seconds = now - offsets[generator.next(offsets.count)] - generator.next(80_000)
                let runtime = LoomRuntime(document: doc, environment: environment, initialState: ["ts": .int(seconds), "now": .int(now)])
                _ = runtime.handle("run")
                XCTAssertEqual(runtime.value(of: "out"), .string(reference.string(seconds, now: now)), "\(locale) \(seconds) \(now)")
                checked += 1
            }
        }
        XCTAssertEqual(checked, 300)
    }

    func testPercentAndCurrencyNamesMatchFoundationInTheLocale() throws {
        for locale in ["en", "ru", "fr", "tr"] {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: locale)
            formatter.numberStyle = .percent
            formatter.maximumFractionDigits = 2
            for basisPoints in stride(from: 0, through: 10_000, by: 7) {
                let fraction = Double(basisPoints) / 10_000
                XCTAssertEqual(try eval("formatPercent(\(fraction), 2)", locale: locale), .string(formatter.string(from: NSNumber(value: fraction)) ?? ""), "\(locale) \(basisPoints)")
            }
            XCTAssertEqual(try eval("formatPercent(0.0125, 2, \"\(locale)\")", locale: "xx"), .string(formatter.string(from: NSNumber(value: 0.0125)) ?? ""))
            for code in ["USD", "EUR", "RUB", "TRY", "JPY", "GBP", "XTR", "TON", "CHF"] {
                var expected = Locale(identifier: locale).localizedString(forCurrencyCode: code)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if expected?.isEmpty != false || expected?.caseInsensitiveCompare(code) == .orderedSame {
                    expected = Locale(identifier: "en").localizedString(forCurrencyCode: code) ?? code
                }
                XCTAssertEqual(try eval("currencyName(\"\(code)\")", locale: locale), .string(expected ?? code), "\(locale) \(code)")
            }
        }
        XCTAssertEqual(try eval("formatPercent(0.5)", locale: "en"), .string("50%"))
        XCTAssertEqual(try eval("formatPercent(nil)"), .null)
        XCTAssertEqual(try eval("currencyName(\"US\")"), .null)
        XCTAssertEqual(try eval("currencyName(1)"), .null)
    }

    func testNumbersFollowTheGroupSizesOfTheLocale() throws {
        for locale in ["hi_IN", "en_IN", "ta_IN"] {
            XCTAssertEqual(try eval("formatNumber(1234567.5, 2)", locale: locale), .string("12,34,567.5"), locale)
            XCTAssertEqual(try eval("formatPercent(-12345.67, 0)", locale: locale), .string("-12,34,567%"), locale)
            let price = try XCTUnwrap(try eval("formatCurrency(1234567.5, \"INR\")", locale: locale).asString)
            XCTAssertTrue(price.hasSuffix("12,34,567.50"), price)
        }
        XCTAssertEqual(try eval("formatNumber(1234567.5, 2)", locale: "ne_NP"), .string("१२,३४,५६७.५"))
        XCTAssertEqual(try eval("formatNumber(1234567.5, 2)", locale: "en_US"), .string("1,234,567.5"))
        XCTAssertEqual(try eval("formatPercent(12345.67, 0)", locale: "en_US"), .string("1,234,567%"))
        XCTAssertEqual(try eval("formatCurrency(1234567.5, \"USD\")", locale: "en_US"), .string("$1,234,567.50"))
    }

    private func reference(_ value: Int64, decimal: String, grouping: String, maxFraction: Int) -> String {
        let magnitude = value.magnitude
        let integerPart = magnitude / 1_000_000_000
        let fractionalPart = magnitude % 1_000_000_000
        let digits = String(fractionalPart)
        let full = String(repeating: "0", count: 9 - digits.count) + digits
        var fraction = String(full.prefix(maxFraction))
        if integerPart == 0 && magnitude != 0 && fraction.allSatisfy({ $0 == "0" }) { fraction = full }
        while fraction.hasSuffix("0") { fraction.removeLast() }
        var text = String(integerPart)
        if !grouping.isEmpty {
            var offset = text.count - 3
            while offset > 0 {
                text.insert(contentsOf: grouping, at: text.index(text.startIndex, offsetBy: offset))
                offset -= 3
            }
        }
        if !fraction.isEmpty { text += decimal + fraction }
        if value < 0 { text.insert("-", at: text.startIndex) }
        return text
    }

    func testFormatUnitsCountsLeadingZerosButNotTheSign() throws {
        let digits = String(repeating: "0", count: 79) + "7"
        for sign in ["", "+", "-"] {
            XCTAssertEqual(try eval("formatUnits(\"\(sign)\(digits)\", 0)"), .string(sign == "-" ? "-7" : "7"))
            XCTAssertEqual(try eval("formatUnits(\"\(sign)0\(digits)\", 0)"), .null)
        }
    }

    func testFormatUnitsShiftsTheDecimalPointExactly() throws {
        var generator = Generator(state: 5)
        for _ in 0 ..< 400 {
            let magnitude = Int64(generator.next(1 << 30)) << Int64(generator.next(32)) | Int64(generator.next(1000))
            let value = generator.next(2) == 0 ? magnitude : -magnitude
            let places = generator.next(10)
            let expected = reference(value, decimal: ".", grouping: ",", maxFraction: places)
            let shown = integerIsDust(value, places) ? 9 : places
            XCTAssertEqual(try eval("formatUnits(parseInt(\"\(value)\"), 9, \(shown))", locale: "en_US").asString, expected, "\(value) \(places)")
            XCTAssertEqual(try eval("formatUnits(\"\(value)\", 9, \(shown), 0, \".\", \",\")").asString, expected, "\(value) \(places)")
        }
        XCTAssertEqual(try eval("formatUnits(parseInt(\"1234567890123456789\"), 9, 2)", locale: "en_US"), .string("1,234,567,890.12"))
        XCTAssertEqual(try eval("formatUnits(parseInt(\"9223372036854775807\"), 9)", locale: "en_US"), .string("9,223,372,036.854775807"))
        XCTAssertEqual(try eval("formatUnits(\"123456789012345678901234567890\", 9, 3)", locale: "en_US"), .string("123,456,789,012,345,678,901.234"))
        XCTAssertEqual(try eval("formatUnits(1500000000, 9, 9, 2)", locale: "en_US"), .string("1.50"))
        XCTAssertEqual(try eval("formatUnits(1234567890, 9, 2, 9)", locale: "en_US"), .string("1.23"))
        XCTAssertEqual(try eval("formatUnits(1500000000, 9, 2, 9)", locale: "en_US"), .string("1.50"))
        XCTAssertEqual(try eval("formatUnits(1500000000, 9, 9, 0, \",\", \" \")", locale: "en_US"), .string("1,5"))
        XCTAssertEqual(try eval("formatUnits(1234567890, 9, 2)", locale: "de"), .string("1,23"))
        XCTAssertEqual(try eval("formatUnits(1234567890000, 9, 2)", locale: "de"), .string("1.234,56"))
        XCTAssertEqual(try eval("formatUnits(5, 9, 3)", locale: "en_US"), .string("0"))
        XCTAssertEqual(try eval("formatUnits(-5, 9, 3)", locale: "en_US"), .string("-0"))
        XCTAssertEqual(try eval("formatUnits(5, 0)", locale: "en_US"), .string("5"))
        XCTAssertEqual(try eval("formatUnits(\"12a\", 2)"), .null)
        XCTAssertEqual(try eval("formatUnits(\"\", 2)"), .null)
        XCTAssertEqual(try eval("formatUnits(nil, 2)"), .null)
        XCTAssertEqual(try eval("formatUnits(1, 31)"), .null)
        XCTAssertEqual(try eval("formatUnits(1.5, 2)"), .null)
        XCTAssertEqual(try eval("str(parseInt(\"1234567890123456789\"))"), .string("1234567890123456789"))
        XCTAssertEqual(try eval("(parseInt(\"1234567890123456789\") % 1000000000)"), .int(123_456_789))
    }

    private func integerIsDust(_ value: Int64, _ places: Int) -> Bool {
        let magnitude = value.magnitude
        guard magnitude / 1_000_000_000 == 0, magnitude != 0 else { return false }
        let digits = String(magnitude % 1_000_000_000)
        let full = String(repeating: "0", count: 9 - digits.count) + digits
        return String(full.prefix(places)).allSatisfy { $0 == "0" }
    }

    func testProcessEnvironmentVariablesSetTheDefaultLocaleAndZone() throws {
        setenv("LOOM_LOCALE", "ru", 1)
        setenv("LOOM_TIMEZONE", "Asia/Tokyo", 1)
        defer {
            unsetenv("LOOM_LOCALE")
            unsetenv("LOOM_TIMEZONE")
        }
        let doc = try LoomCompiler.compile("state out = nil\nstate hour = nil\non run { out = formatPercent(0.5)\nhour = dateParts(1710498030).hour }\nText(\"\")")
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment())
        _ = runtime.handle("run")
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ru")
        formatter.numberStyle = .percent
        XCTAssertEqual(runtime.value(of: "out"), .string(formatter.string(from: 0.5) ?? ""))
        XCTAssertEqual(runtime.value(of: "hour"), .int(19))
    }

    func testProcessEnvironmentVariablesApplyWithoutAnEnvironmentObject() throws {
        setenv("LOOM_LOCALE", "de", 1)
        setenv("LOOM_TIMEZONE", "Asia/Tokyo", 1)
        defer {
            unsetenv("LOOM_LOCALE")
            unsetenv("LOOM_TIMEZONE")
        }
        let doc = try LoomCompiler.compile("state out = nil\nstate hour = nil\non run { out = formatUnits(1234567, 3)\nhour = dateParts(1710498030).hour }\nText(\"\")")
        let runtime = LoomRuntime(document: doc)
        _ = runtime.handle("run")
        XCTAssertEqual(runtime.value(of: "out"), .string("1.234,567"))
        XCTAssertEqual(runtime.value(of: "hour"), .int(19))
    }

    func testSystemClockAndChartDatesFollowASystemZoneWithAFormerName() {
        let previous = ProcessInfo.processInfo.environment["TZ"]
        func use(_ zone: String?) {
            if let zone { setenv("TZ", zone, 1) } else { unsetenv("TZ") }
            NSTimeZone.resetSystemTimeZone()
        }
        defer { use(previous) }
        let now = Date().timeIntervalSince1970
        func outputs(_ zone: String) -> [String] {
            use(zone)
            XCTAssertEqual(TimeZone.current.identifier, zone)
            return [1_704_067_200.0, 1_719_792_000, now].flatMap { seconds in
                let clocks = ["format.time", "format.dateTime"].map { LoomLibraries.standard.callPure($0, [.double(seconds)]).asString ?? "" }
                let pattern = (try? eval("formatDatePattern(\(Int(seconds)), \"HH:mm\", \"en_US\", \"Asia/Tokyo\", \"current\")"))?.asString ?? ""
                return clocks + [pattern] + [ChartMath.formatXLabel(seconds, format: .hour), ChartMath.formatXLabel(seconds, format: .auto),
                                 ChartMath.formatDetailDate(seconds), ChartMath.formatDayTitle(seconds)]
            }
        }
        for (former, current) in [("Asia/Calcutta", "Asia/Kolkata"), ("US/Pacific", "America/Los_Angeles"), ("Europe/Kiev", "Europe/Kyiv")] {
            XCTAssertEqual(outputs(former), outputs(current), former)
        }
        XCTAssertEqual(outputs("Asia/Kolkata")[2...3], ["09:00", "05:30"])
        XCTAssertEqual(outputs("US/Pacific")[2...3], ["09:00", "16:00"])
        XCTAssertEqual(outputs("US/Pacific")[10], "17:00")
    }

    func testFixedOffsetZonesReachFourteenHours() throws {
        for (zone, clock) in [("GMT+0300", "03:00"), ("GMT-0330", "20:30"), ("GMT+1400", "14:00"), ("GMT-1400", "10:00"), ("GMT+1459", "14:59")] {
            XCTAssertEqual(try eval("formatDatePattern(1704067200, \"HH:mm\", \"en_US\", \"\(zone)\")"), .string(clock), zone)
        }
        for zone in ["GMT+1500", "GMT-1500", "GMT+1800", "GMT-1800"] {
            for call in ["formatDatePattern(0, \"HH:mm\", \"en_US\", \"\(zone)\")", "formatDate(0, \"medium\", \"en_US\", \"\(zone)\")",
                         "dateFormat([\"seconds\": 0], \"\(zone)\")", "dateParts(0, \"\(zone)\")"] {
                XCTAssertEqual(try eval(call), .null, call)
            }
        }
    }

    func testSystemClockLocaleIsIndependentOfTheDocumentLocale() {
        for includeDate in [true, false] {
            let clock = LoomStandardLibrary.clockFormatter(includeDate: includeDate, environment: ["LOOM_CLOCK_LOCALE": "en_AU", "LOOM_LOCALE": "en_US"])
            XCTAssertEqual(clock.locale.identifier, "en_AU")
            XCTAssertEqual(clock.dateStyle, includeDate ? .medium : .none)
            XCTAssertEqual(clock.timeStyle, .short)
            let system = LoomStandardLibrary.clockFormatter(includeDate: includeDate, environment: [:])
            XCTAssertEqual(system.locale.identifier, Locale.current.identifier)
        }
    }

    func testCompilerChecksTheArgumentCountsOfTheNewBuiltins() {
        for source in ["dateParts()", "dateParts(1, \"UTC\", 3)", "shortTime(1)", "uses12HourClock(\"en\", 1)", "datePattern()", "formatPercent()", "currencyName()", "formatUnits(1)", "formatUnits(1, 2, 3, 4, 5, 6, 7)", "formatDate()"] {
            XCTAssertThrowsError(try LoomCompiler.compile("Text(str(\(source)))"), source)
        }
        XCTAssertNoThrow(try LoomCompiler.compile("func formatUnits(a) = a\nText(str(formatUnits(1)))"))
    }

    func testFormatCompactNumberMatchesTelegramCounters() throws {
        let cases: [(Int64, String, String)] = [
            (-1_000_000, "-1M", "-1M"), (-15_300, "-15.3K", "-15,3K"), (-1234, "-1.2K", "-1,2K"), (-999, "-999", "-999"),
            (-12, "-12", "-12"), (0, "0", "0"), (999, "999", "999"), (1000, "1K", "1K"), (1049, "1K", "1K"), (1099, "1K", "1K"),
            (1100, "1.1K", "1,1K"), (1234, "1.2K", "1,2K"), (9999, "9.9K", "9,9K"), (10_000, "10K", "10K"), (15_300, "15.3K", "15,3K"),
            (99_999, "99.9K", "99,9K"), (100_000, "100K", "100K"), (999_999, "999.9K", "999,9K"), (1_000_000, "1M", "1M"),
            (1_250_000, "1.2M", "1,2M"), (123_456_789, "123.4M", "123,4M"), (1_000_000_000, "1B", "1B"),
            (4_200_000_000_000, "4.2T", "4,2T"), (999_999_999_999_999, "999.9T", "999,9T"),
        ]
        for (value, english, german) in cases {
            XCTAssertEqual(try eval("formatCompactNumber(\(value))"), .string(english), "\(value)")
            XCTAssertEqual(try eval("formatCompactNumber(\(value))", locale: "de_DE"), .string(german), "\(value)")
        }
        XCTAssertEqual(try eval("formatCompactNumber(1234, \"de_DE\")"), .string("1,2K"))
        XCTAssertEqual(try eval("formatCompactNumber(1250.0)"), .string("1.2K"))
        XCTAssertEqual(try eval("formatCompactNumber(1000000000000000)"), .null)
        XCTAssertEqual(try eval("formatCompactNumber(-1000000000000000)"), .null)
        XCTAssertEqual(try eval("formatCompactNumber(1.5)"), .null)
        XCTAssertEqual(try eval("formatCompactNumber(\"12\")"), .null)
        XCTAssertThrowsError(try LoomCompiler.compile("Text(str(formatCompactNumber()))"))
    }

    #if !canImport(ObjectiveC)
    func testTemperatureUsesTheLoomLocale() {
        let previous = ProcessInfo.processInfo.environment["LOOM_LOCALE"]
        defer {
            if let previous {
                setenv("LOOM_LOCALE", previous, 1)
            } else {
                unsetenv("LOOM_LOCALE")
            }
        }

        let cases = [
            ("en_US", "68°F"), ("en_GB", "20°C"), ("es_US", "68°F"), ("en", "68°F"),
            ("en_US@measure=metric", "20°C"), ("en-GB-u-ms-ussystem", "68°F"),
            ("en-US-u-ms-uksystem", "68°F"), ("en-GB-u-ms-uksystem", "20°C"),
            ("en-GB-u-rg-uszzzz", "68°F"), ("en_LR", "20°C"), ("en_BS", "20°C"),
            ("en-US-u-mu-celsius", "20°C"), ("en-GB-u-mu-fahrenhe", "68°F"),
            ("en-GB-u-ms-metric-mu-fahrenhe", "68°F"), ("en-US-u-ms-ussystem-mu-celsius", "20°C"),
            ("en-US-u-mu-unknown", "68°F"), ("en-US-x-mu-celsius", "68°F"),
            ("fa_IR", "\u{6F2}\u{6F0}°C"),
        ]
        for (identifier, expected) in cases {
            XCTAssertEqual(setenv("LOOM_LOCALE", identifier, 1), 0)
            XCTAssertEqual(LoomLocaleFormatters.temperature(20), expected, identifier)
        }
        XCTAssertFalse(LoomLocaleFormatters.usesFahrenheit(Locale(identifier: "")))
    }
    #endif

    func testTemperatureConvertsAndKeepsTheLocaleSign() {
        let cases: [(String, Bool, Double, String)] = [
            ("en_US", true, 20, "68°F"),
            ("en_US", true, -25, "-13°F"),
            ("en_US", true, -40, "-40°F"),
            ("en_GB", false, -25, "-25°C"),
            ("ru_RU", false, 21.6, "22°C"),
            ("de_DE", false, -0.4, "0°C"),
            ("sv_SE", false, -25, "\u{2212}25°C"),
            ("fi_FI", false, -25, "\u{2212}25°C"),
            ("fa_IR", false, 25, "\u{6F2}\u{6F5}°C"),
        ]
        for (locale, fahrenheit, celsius, expected) in cases {
            XCTAssertEqual(LoomLocaleFormatters.temperature(celsius, locale: Locale(identifier: locale), fahrenheit: fahrenheit), expected, "\(locale) \(celsius)")
        }
        #if canImport(ObjectiveC)
        XCTAssertTrue(LoomLocaleFormatters.usesFahrenheit(Locale(identifier: "en_US")))
        for locale in ["en_US@measure=metric", "en_GB", "sv_SE"] {
            XCTAssertFalse(LoomLocaleFormatters.usesFahrenheit(Locale(identifier: locale)), locale)
        }
        #endif
    }
}
