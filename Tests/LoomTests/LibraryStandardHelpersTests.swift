import Foundation
import XCTest
@testable import LoomCore

final class LibraryStandardHelpersTests: XCTestCase {
    private let libs = LoomLibraries.standard

    func testRepeatedLibraryMergesKeepIndependentImplementations() {
        let common = LoomLibraries([LoomLibrary(name: "base", summary: "", functions: [LoomFunction("value", summary: "")])])
        common.implement("base.value") { _ in .int(7) }
        let library = LoomLibrary(name: "host", summary: "", functions: [LoomFunction("value", summary: "")])
        func merged(_ n: Int) -> LoomLibraries {
            let host = LoomLibraries([library])
            host.implement("host.value") { _ in .int(n) }
            return common.merged(with: host)
        }
        let a = merged(1), b = merged(2)
        XCTAssertEqual(a.callPure("base.value", []), .int(7))
        XCTAssertEqual(a.callPure("host.value", []), .int(1))
        XCTAssertEqual(b.callPure("host.value", []), .int(2))
        b.declare(LoomLibrary(name: "host", summary: "", functions: [LoomFunction("other", summary: "")]))
        XCTAssertNil(b.function("host.value"))
        XCTAssertNotNil(a.function("host.value"))
        XCTAssertNotNil(merged(3).function("host.value"))
    }

    func testSameLibraryNamesCheckTheCompleteDeclarationBeforeReusingTables() {
        let plain = LoomLibrary(name: "catalog", summary: "", functions: [LoomFunction("fetch", summary: "")])
        let changed = LoomLibrary(name: "catalog", summary: "", functions: [LoomFunction("fetch", kind: .async, summary: "")])
        let first = LoomLibraries([plain])
        let second = LoomLibraries([changed])
        XCTAssertNil(first.function("catalog.fetch", kind: .async))
        XCTAssertNotNil(second.function("catalog.fetch", kind: .async))
        XCTAssertNil(second.function("catalog.fetch", kind: .pure))
        XCTAssertNotNil(LoomLibraries([plain]).function("catalog.fetch", kind: .pure))
        let replaced = LoomLibraries([changed, plain])
        XCTAssertNil(replaced.function("catalog.fetch", kind: .async))
        XCTAssertNotNil(replaced.function("catalog.fetch", kind: .pure))
    }

    func testStandardLibraryDeclarationsMatchTheirLookups() {
        for library in libs.libraries.values {
            var names = Set<String>()
            for function in library.functions {
                let signature = "\(function.kind) \(function.name)"
                XCTAssertTrue(names.insert(signature).inserted, signature)
                XCTAssertEqual(libs.function(function.name, kind: function.kind), function, signature)
            }
        }
    }

    func testFormatCurrencyCoversAllCurrenciesAndEdgeCases() {
        func fmt(_ amount: Int, _ code: String) -> Value {
            libs.callPure("format.currency", [.int(amount), .string(code)])
        }

        XCTAssertEqual(fmt(0, "USD"), .string("$0.00"))
        XCTAssertEqual(fmt(1, "USD"), .string("$0.01"))
        XCTAssertEqual(fmt(100, "USD"), .string("$1.00"))
        XCTAssertEqual(fmt(-5, "USD"), .string("-$0.05"))
        XCTAssertEqual(fmt(123_456_789, "USD"), .string("$1,234,567.89"))
        XCTAssertEqual(fmt(-123_456_789, "USD"), .string("-$1,234,567.89"))
        XCTAssertEqual(fmt(Int.min, "USD"), .string("-$92,233,720,368,547,758.08"))

        XCTAssertEqual(fmt(123_456, "EUR"), .string("1\u{00A0}234,56 €"))
        XCTAssertEqual(fmt(123_456, "eur"), .string("1\u{00A0}234,56 €"))
        XCTAssertEqual(fmt(999, "GBP"), .string("£9.99"))
        XCTAssertEqual(fmt(1_000_050, "RUB"), .string("10\u{00A0}000,50 ₽"))
        XCTAssertEqual(fmt(1_000_050, "UAH"), .string("10\u{00A0}000,50₴"))
        XCTAssertEqual(fmt(250_000, "INR"), .string("₹2,500.00"))
        XCTAssertEqual(fmt(10_099, "CNY"), .string("¥100.99"))
        XCTAssertEqual(fmt(12_345, "JPY"), .string("¥12,345"))
        XCTAssertEqual(fmt(-12_345, "KRW"), .string("-₩12,345"))
        XCTAssertEqual(fmt(123_456, "BRL"), .string("R$ 1.234,56"))
        XCTAssertEqual(fmt(123_456, "TRY"), .string("1.234,56 TL"))
        XCTAssertEqual(fmt(123_456, "CHF"), .string("1'234.56 CHF"))
        XCTAssertEqual(fmt(123_456, "IDR"), .string("Rp1.234,56"))
        XCTAssertEqual(fmt(5_000, "XTR"), .string("5,000"))
        XCTAssertEqual(fmt(1_000_000_005, "TON"), .string("1.000000005"))
        XCTAssertEqual(fmt(-5, "ton"), .string("-0.000000005"))
        XCTAssertEqual(fmt(1_234_567, "AED"), .string("د.إ.\u{200F} 12,345.67"))
        XCTAssertEqual(fmt(1_234_567, "kwd"), .string("د.ك.\u{200F} 1,234.567"))
        XCTAssertEqual(fmt(1_234_567, "VND"), .string("1.234.567 ₫"))
        XCTAssertEqual(fmt(123_456, "ZZZ"), .string("$1,234.56"))
        XCTAssertEqual(fmt(123_456, ""), .string("$1,234.56"))

        XCTAssertEqual(libs.callPure("format.currency", [.int(100)]), .null)
        XCTAssertEqual(libs.callPure("format.currency", [.double(100.5), .string("USD")]), .string("$1.00"))
        XCTAssertEqual(libs.callPure("format.currency", [.string("100"), .string("USD")]), .string("$1.00"))
        XCTAssertEqual(libs.callPure("format.currency", [.string("abc"), .string("USD")]), .null)
        XCTAssertEqual(libs.callPure("format.currency", [.int(100), .string("USD"), .bool(true), .bool(true)]), .null)
    }

    func testFormatCurrencyTrimsZeroDecimals() {
        func trimmed(_ amount: Int, _ code: String) -> Value {
            libs.callPure("format.currency", [.int(amount), .string(code), .bool(true)])
        }

        XCTAssertEqual(trimmed(1_200, "USD"), .string("$12"))
        XCTAssertEqual(trimmed(1_230, "USD"), .string("$12.3"))
        XCTAssertEqual(trimmed(1_234, "USD"), .string("$12.34"))
        XCTAssertEqual(trimmed(-1_200, "USD"), .string("-$12"))
        XCTAssertEqual(trimmed(0, "USD"), .string("$0"))
        XCTAssertEqual(trimmed(123_400, "EUR"), .string("1\u{00A0}234 €"))
        XCTAssertEqual(trimmed(1_234_000, "kwd"), .string("د.ك.\u{200F} 1,234"))
        XCTAssertEqual(trimmed(12_345, "JPY"), .string("¥12,345"))
        XCTAssertEqual(trimmed(1_000_000_000, "TON"), .string("1"))
        XCTAssertEqual(libs.callPure("format.currency", [.int(1_200), .string("USD"), .bool(false)]), .string("$12.00"))
    }

    func testFormatBytesDurationPercentAndNumber() {
        XCTAssertEqual(libs.callPure("format.bytes", [.int(0)]), .string("0 B"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(-50)]), .string("0 B"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(1023.9)]), .string("1023 B"))
        XCTAssertEqual(libs.callPure("format.bytes", [.int(1024)]), .string("1 KB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.int(1536)]), .string("1.5 KB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(1024 * 1.05)]), .string("1.1 KB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(1024 * 1023.99)]), .string("1024 KB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.int(1_048_576)]), .string("1 MB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(2.25 * 1_073_741_824)]), .string("2.3 GB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(3.5 * 1_099_511_627_776)]), .string("3.5 TB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(2048.0 * 1_099_511_627_776)]), .string("2048 TB"))
        XCTAssertEqual(libs.callPure("format.bytes", [.double(1e16 * 1_099_511_627_776)]), .string("10000000000000000 TB"))
        for huge in [1e31, 1e300, Double.greatestFiniteMagnitude] {
            guard case let .string(text) = libs.callPure("format.bytes", [.double(huge)]) else { return XCTFail("format.bytes(\(huge)) is not a string") }
            XCTAssertTrue(text.hasSuffix(" TB"), text)
        }
        XCTAssertEqual(libs.callPure("format.bytes", [.double(.nan)]), .null)
        XCTAssertEqual(libs.callPure("format.bytes", [.double(.infinity)]), .null)
        XCTAssertEqual(libs.callPure("format.bytes", [.string("x")]), .null)

        XCTAssertEqual(libs.callPure("format.duration", [.int(0)]), .string("0:00"))
        XCTAssertEqual(libs.callPure("format.duration", [.double(-10)]), .string("0:00"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(9)]), .string("0:09"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(59)]), .string("0:59"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(65)]), .string("1:05"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(3599)]), .string("59:59"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(3600)]), .string("1:00:00"))
        XCTAssertEqual(libs.callPure("format.duration", [.int(3723)]), .string("1:02:03"))
        XCTAssertEqual(libs.callPure("format.duration", [.double(2e9)]), .string("277777:46:40"))
        XCTAssertEqual(libs.callPure("format.duration", [.double(.nan)]), .null)
        XCTAssertEqual(libs.callPure("format.duration", [.null]), .null)

        XCTAssertEqual(libs.callPure("format.percent", [.double(0)]), .string("0%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(-0.0)]), .string("-0%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.256)]), .string("26%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.255)]), .string("26%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.245)]), .string("24%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.256), .int(1)]), .string("25.6%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.256), .int(2)]), .string("25.60%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(-0.12345), .int(3)]), .string("-12.345%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.5), .int(9)]), .string("50.0000%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(0.5), .int(-3)]), .string("50%"))
        XCTAssertEqual(libs.callPure("format.percent", [.double(.nan)]), .null)
        XCTAssertEqual(libs.callPure("format.percent", [.double(.infinity)]), .null)

        let expectedGrouping = NumberFormatter()
        expectedGrouping.locale = Locale.current
        expectedGrouping.numberStyle = .decimal
        for sample in [0.0, -1_234_567.0, 42.4, 42.5, -42.5, 987_654_321_012.0] {
            let expected = expectedGrouping.string(from: NSNumber(value: Int64(sample.rounded()))) ?? String(Int64(sample.rounded()))
            XCTAssertEqual(libs.callPure("format.number", [.double(sample)]), .string(expected))
        }
        XCTAssertEqual(libs.callPure("format.number", [.double(1e18)]), .null)
        XCTAssertEqual(libs.callPure("format.number", [.double(-1e18)]), .null)
        XCTAssertEqual(libs.callPure("format.number", [.double(.nan)]), .null)
    }

    func testSpringSettleIsZeroWhenTheDistanceStaysWithinTolerance() {
        func settle(_ distance: Double, _ tolerance: Double, rate: Double, limit: Double) -> Value {
            libs.callPure("motion.springSettle", [.double(distance), .double(tolerance), .double(21), .double(0.84), .double(rate), .double(limit)])
        }
        for (rate, limit) in [(120.0, 2.0), (100.0, 2.0), (60.0, 1.0), (30.0, 1.0), (120.0, 0.5)] {
            for distance in [0, 0.1, -0.1, 0.2] {
                XCTAssertEqual(settle(distance, 0.2, rate: rate, limit: limit), .double(0), "\(distance) \(rate) \(limit)")
            }
            let moving = settle(300, 0.2, rate: rate, limit: limit).asDouble ?? 0
            XCTAssertGreaterThan(moving, 0.3, "\(rate) \(limit)")
        }
    }

    func testFormatLanguageRegionAndScriptNamesFollowTheSystem() {
        let english = Locale(identifier: "en")
        let french = Locale(identifier: "fr")
        XCTAssertEqual(libs.callPure("format.languageName", [.string("de"), .string("en")]), english.localizedString(forLanguageCode: "de").map(Value.string) ?? .null)
        XCTAssertEqual(libs.callPure("format.languageName", [.string("de"), .string("fr")]), french.localizedString(forLanguageCode: "de").map(Value.string) ?? .null)
        XCTAssertEqual(libs.callPure("format.languageName", [.string("de")]), LoomEnvironmentDefaults.locale.localizedString(forLanguageCode: "de").map(Value.string) ?? .null)
        XCTAssertEqual(libs.callPure("format.regionName", [.string("US"), .string("en")]), .string("United States"))
        XCTAssertEqual(libs.callPure("format.regionName", [.string("419"), .string("en")]), english.localizedString(forRegionCode: "419").map(Value.string) ?? .null)
        XCTAssertEqual(libs.callPure("format.scriptName", [.string("Cyrl"), .string("en")]), .string("Cyrillic"))
        XCTAssertEqual(libs.callPure("format.scriptName", [.string("Latn"), .string("fr")]), french.localizedString(forScriptCode: "Latn").map(Value.string) ?? .null)
        XCTAssertEqual(libs.callPure("format.languageName", [.string("")]), .null)
        XCTAssertEqual(libs.callPure("format.languageName", [.int(1)]), .null)
        XCTAssertEqual(libs.callPure("format.languageName", [.string("de"), .int(1)]), .null)
        XCTAssertEqual(libs.callPure("format.languageName", [.string("de"), .string("")]), .null)
        XCTAssertEqual(libs.callPure("format.languageName", [.string(String(repeating: "a", count: 33))]), .null)
        XCTAssertEqual(libs.callPure("format.scriptName", [.string("Zzzx"), .string("en")]), english.localizedString(forScriptCode: "Zzzx").map(Value.string) ?? .null)
    }

    func testTextHelpersDigitsNumberAndWithoutEmoji() {
        XCTAssertEqual(libs.callPure("text.digits", [.string("")]), .string(""))
        XCTAssertEqual(libs.callPure("text.digits", [.string("1,2a3 4-5")]), .string("12345"))
        XCTAssertEqual(libs.callPure("text.digits", [.string("١٢٣45")]), .string("45"))
        XCTAssertEqual(libs.callPure("text.digits", [.string("5\u{0301}6")]), .string("6"))
        XCTAssertEqual(libs.callPure("text.digits", [.string("1\u{FE0F}\u{20E3}9")]), .string("9"))
        XCTAssertEqual(libs.callPure("text.digits", [.null]), .string(""))

        XCTAssertEqual(libs.callPure("text.number", [.string("abc")]), .null)
        XCTAssertEqual(libs.callPure("text.number", [.string("")]), .null)
        XCTAssertEqual(libs.callPure("text.number", [.string("1,234")]), .int(1234))
        XCTAssertEqual(libs.callPure("text.number", [.string("00042")]), .int(42))
        XCTAssertEqual(libs.callPure("text.number", [.string("12345678901234567899")]), .int(123_456_789_012_345_678))
        XCTAssertEqual(libs.callPure("text.number", [.string("5\u{0301}78")]), .int(78))
        XCTAssertEqual(libs.callPure("text.number", [.string("١٢٣")]), .null)

        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("Hello 123 #tag *star*")]), .string("Hello 123 #tag *star*"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("Hi 😀🚀 world")]), .string("Hi  world"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("A❤️B👨‍👩‍👧‍👦C🇺🇸D")]), .string("ABCD"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("1️⃣2#️⃣3©️4©5")]), .string("234©5"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("Привет 🌍")]), .string("Привет "))
    }

    func testWithoutEmojiRemovesTonedEmojiThatDefaultToText() {
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("A\u{261D}\u{1F3FD}B\u{270C}\u{1F3FB}C\u{270D}\u{1F3FF}D")]), .string("ABCD"))
        XCTAssertEqual(libs.callPure("text.withoutEmoji", [.string("1\u{1F3FD}")]), .string("1\u{1F3FD}"))
    }

    func testTimeAndDateFormattingHelpersAndThreadSafety() {
        let ts = 1_700_000_000.0
        let utcParts = libs.callPure("time.dateParts", [.double(ts), .bool(true)])
        XCTAssertEqual(utcParts, .record([
            "year": .int(2023),
            "month": .int(11),
            "day": .int(14),
            "hour": .int(22),
            "minute": .int(13),
            "second": .int(20),
            "weekday": .int(3),
            "tzOffset": .int(0),
        ]))
        XCTAssertEqual(libs.callPure("time.dateParts", [.double(1e12), .bool(true)]), .null)
        XCTAssertEqual(libs.callPure("time.dateParts", [.double(.nan), .bool(true)]), .null)
        XCTAssertEqual(libs.callPure("time.tzOffset", [.double(ts)]), .int(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: ts))))
        let calendar: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar
        }()
        for (year, month, day) in [(2024, 2, 29), (2026, 3, 29), (1900, 1, 1), (4, 1, 1)] {
            let expected = calendar.date(from: DateComponents(year: year, month: month, day: day)).map { Value.int(Int(calendar.startOfDay(for: $0).timeIntervalSince1970)) }
            XCTAssertNotNil(expected)
            XCTAssertEqual(libs.callPure("time.dayStart", [.int(year), .int(month), .int(day)]), expected)
        }
        XCTAssertEqual(libs.callPure("time.dayStart", [.int(2026), .int(2), .int(29)]), .null)
        XCTAssertEqual(libs.callPure("time.dayStart", [.int(2026), .int(13), .int(1)]), .null)
        XCTAssertEqual(libs.callPure("time.dayStart", [.int(2026), .int(1)]), .null)

        let expectedDateTime = {
            let f = DateFormatter()
            f.locale = .autoupdatingCurrent
            f.timeZone = .autoupdatingCurrent
            f.doesRelativeDateFormatting = true
            f.dateStyle = .medium
            f.timeStyle = .short
            return f.string(from: Date(timeIntervalSince1970: ts))
        }()
        let expectedTime = {
            let f = DateFormatter()
            f.locale = .autoupdatingCurrent
            f.timeZone = .autoupdatingCurrent
            f.dateStyle = .none
            f.timeStyle = .short
            return f.string(from: Date(timeIntervalSince1970: ts))
        }()
        XCTAssertEqual(libs.callPure("format.dateTime", [.double(ts)]), .string(expectedDateTime))
        XCTAssertEqual(libs.callPure("format.time", [.double(ts)]), .string(expectedTime))
        XCTAssertEqual(libs.callPure("format.dateTime", [.double(1e12)]), .null)
        XCTAssertEqual(libs.callPure("format.time", [.null]), .null)

        let lock = NSLock()
        var mismatches = 0
        DispatchQueue.concurrentPerform(iterations: 6) { worker in
            for i in 0..<150 {
                let dt = self.libs.callPure("format.dateTime", [.double(ts)])
                let tm = self.libs.callPure("format.time", [.double(ts)])
                let num = self.libs.callPure("format.number", [.int(1000 + worker * 1000 + i)])
                let parts = self.libs.callPure("time.dateParts", [.double(ts), .bool(true)])
                if dt != .string(expectedDateTime) || tm != .string(expectedTime) || num.asString == nil || parts != utcParts {
                    lock.lock()
                    mismatches += 1
                    lock.unlock()
                }
            }
        }
        XCTAssertEqual(mismatches, 0)
    }

    #if !canImport(Darwin)
    func testDateTimeNamesTheDaysAroundToday() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = Date(timeIntervalSince1970: 1_793_520_000)
        for (locale, expected) in [
            ("en_GB", ["30 Oct 2026 at 00:00", "Yesterday at 00:00", "Today at 00:00", "Tomorrow at 00:00", "3 Nov 2026 at 00:00"]),
            ("de_DE", ["Vorgestern, 00:00", "Gestern, 00:00", "Heute, 00:00", "Morgen, 00:00", "Übermorgen, 00:00"]),
            ("ja_JP", ["一昨日 0:00", "昨日 0:00", "今日 0:00", "明日 0:00", "明後日 0:00"]),
        ] {
            func formatter(_ time: DateFormatter.Style) -> DateFormatter {
                let f = DateFormatter()
                f.locale = Locale(identifier: locale)
                f.timeZone = zone
                f.dateStyle = .medium
                f.timeStyle = time
                return f
            }
            let full = formatter(.short), day = formatter(.none)
            let shown = [1_793_332_800, 1_793_419_200, 1_793_505_600, 1_793_595_600, 1_793_682_000].map { seconds -> String in
                let date = Date(timeIntervalSince1970: seconds)
                return LoomStandardLibrary.namingNearDay(date, writtenAs: day.string(from: date), in: full.string(from: date), now: now, locale: full.locale, timeZone: zone)
            }
            XCTAssertEqual(shown, expected, locale)
        }
        let day = LoomStandardLibrary.clockFormatter(includeDate: true)
        day.timeStyle = .none
        for (offset, isNamed) in [(0.0, true), (-86_400 * 10, false)] {
            let seconds = Date().timeIntervalSince1970 + offset
            let text = try XCTUnwrap(libs.callPure("format.dateTime", [.double(seconds)]).asString)
            XCTAssertEqual(text.contains(day.string(from: Date(timeIntervalSince1970: seconds))), !isNamed, text)
        }
    }

    func testDateTimeNamesTheDaysAroundAClockChangeThatSkipsMidnight() throws {
        for (name, month, day) in [("America/Nuuk", 3, 29), ("Africa/Cairo", 4, 24), ("Asia/Beirut", 3, 29), ("America/Havana", 3, 8), ("America/Santiago", 9, 6), ("Atlantic/Azores", 3, 29), ("Europe/Berlin", 3, 29)] {
            let zone = try XCTUnwrap(TimeZone(identifier: name))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            func formatter(_ time: DateFormatter.Style) -> DateFormatter {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US")
                f.timeZone = zone
                f.dateStyle = .medium
                f.timeStyle = time
                return f
            }
            let full = formatter(.short), written = formatter(.none)
            func shown(_ offset: Int, now: Int) throws -> String {
                let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day + offset, hour: 15)))
                let clock = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day + now, hour: 18)))
                return LoomStandardLibrary.namingNearDay(date, writtenAs: written.string(from: date), in: full.string(from: date), now: clock, locale: full.locale, timeZone: zone)
            }
            XCTAssertTrue(try shown(0, now: 0).hasPrefix("Today"), name)
            XCTAssertTrue(try shown(1, now: 0).hasPrefix("Tomorrow"), name)
            XCTAssertTrue(try shown(-1, now: 0).hasPrefix("Yesterday"), name)
            XCTAssertTrue(try shown(0, now: 1).hasPrefix("Yesterday"), name)
            XCTAssertTrue(try shown(1, now: 1).hasPrefix("Today"), name)
            XCTAssertFalse(try shown(3, now: 0).contains("day"), name)
        }
    }
    #endif
}
