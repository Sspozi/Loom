#if canImport(AppKit)
import AppKit
#endif
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class HostDependentBuiltinTests: XCTestCase {
    private final class FixedEnvironment: LoomEnvironment {
        let loomLocale: Locale
        let loomTimeZone: TimeZone

        init(locale: String, zone: String) {
            loomLocale = Locale(identifier: locale)
            loomTimeZone = TimeZone(identifier: zone) ?? .current
        }

        func localized(_ key: String) -> String { key }
    }

    private func run(_ expression: String, _ argument: Value = .null, locale: String = "en_US", zone: String = "UTC", imageSizes: ((String) -> CGSize?)? = nil) throws -> Value {
        let doc = try LoomCompiler.compile("state out = nil\non run(arg) { out = \(expression) }\nText(\"\")")
        let runtime = LoomRuntime(document: doc, environment: FixedEnvironment(locale: locale, zone: zone), imageSizes: imageSizes)
        _ = runtime.handle("run", [argument])
        return runtime.value(of: "out") ?? .null
    }

    func testCapitalizeEqualsFoundationCapitalizedForEveryScalarProbe() throws {
        var probes: [String] = []
        for code in 0x21...0x2FFFF {
            guard let scalar = Unicode.Scalar(code) else { continue }
            probes.append("a" + String(Character(scalar)) + "a")
        }
        let samples = ["2nd place", "don't stop", "snake_case_key", "camelCase", "ΣΑΣ", "ß", "ǆemal", "ﬁsh", "ŉ", "hello\u{00AD}world", "rock'n'roll", "x·y", "שלום world", "", "already Title Case"]
        let inputs = probes + samples
        let expected = inputs.map { Value.string($0.capitalized) }
        var values: [Value] = []
        for start in stride(from: 0, to: inputs.count, by: 1000) {
            let chunk = inputs[start ..< min(start + 1000, inputs.count)]
            let actual = try run("map(arg, s => capitalize(s))", .list(chunk.map { .string($0) }))
            guard case let .list(part) = actual else { return XCTFail("capitalize returned \(actual) at \(start)") }
            values += part
        }
        XCTAssertEqual(values.count, expected.count)
        var mismatches = 0
        for (i, value) in values.enumerated() where value != expected[i] { mismatches += 1 }
        XCTAssertEqual(mismatches, 0)
        XCTAssertEqual(try run("capitalize(arg)", "2nd place"), .string("2Nd Place"))
        XCTAssertEqual(try run("capitalize(arg)", "don't stop"), .string("Don't Stop"))
        XCTAssertEqual(try run("capitalize(arg)", "snake_case_key"), .string("Snake_Case_Key"))
        XCTAssertEqual(try run("capitalize(arg)", "camelCase"), .string("Camelcase"))
        XCTAssertEqual(try run("capitalize(arg)", "ΣΑΣ"), .string("Σασ"))
        XCTAssertEqual(try run("capitalize(arg)", "ß"), .string("Ss"))
    }

    func testMediumDateTimeEqualsDateFormatterMediumMedium() throws {
        let locales = ["en_US", "en_GB", "ru_RU", "de_DE", "fr_FR", "ja_JP", "ar", "ko_KR", "pt_BR"]
        let zones = ["America/New_York", "Asia/Dubai", "Pacific/Auckland"]
        var seconds = 1_704_067_200
        for locale in locales {
            for zone in zones {
                let reference = DateFormatter()
                reference.locale = Locale(identifier: locale)
                reference.timeZone = TimeZone(identifier: zone)
                reference.dateStyle = .medium
                reference.timeStyle = .medium
                reference.doesRelativeDateFormatting = false
                for _ in 0 ..< 12 {
                    seconds += 2_629_800 + 3_607
                    let expected = reference.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
                    let short = DateFormatter()
                    short.locale = reference.locale
                    short.timeZone = reference.timeZone
                    short.dateStyle = .medium
                    short.timeStyle = .short
                    XCTAssertEqual(try run("formatDate(arg, \"dateTime\")", .int(seconds), locale: locale, zone: zone), .string(short.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))), "\(locale) \(zone)")
                    for (style, dateStyle) in [("shortDateTime", DateFormatter.Style.short), ("longDateTime", .long)] {
                        short.dateStyle = dateStyle
                        XCTAssertEqual(try run("formatDate(arg, \"\(style)\")", .int(seconds), locale: locale, zone: zone), .string(short.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))), "\(style) \(locale) \(zone)")
                    }
                    short.dateStyle = .medium
                    XCTAssertEqual(try run("formatDate(arg, \"mediumDateTime\")", .int(seconds), locale: locale, zone: zone), .string(expected), "\(locale) \(zone)")
                    XCTAssertEqual(try run("formatDate(arg, \"mediumDateTime\", \"\(locale)\", \"\(zone)\")", .int(seconds), locale: "fr", zone: "UTC"), .string(expected), "\(locale) \(zone)")
                }
            }
        }
    }

    func testAFixedPatternAndAGregorianStyleEqualDateFormatterForEveryDayOf2024() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let days = (0 ..< 366).map { 1_704_067_200 + $0 * 86_400 }
        for locale in ["en", "ru", "ar_SA", "fa", "ja", "th_TH"] {
            for (format, pattern) in [("[\"pattern\": \"MMM d\", \"calendar\": \"gregorian\"]", "MMM d"), ("[\"style\": \"medium\", \"calendar\": \"gregorian\"]", nil)] as [(String, String?)] {
                let reference = DateFormatter()
                reference.locale = Locale(identifier: locale)
                reference.calendar = calendar
                reference.timeZone = zone
                if let pattern {
                    reference.dateFormat = pattern
                } else {
                    reference.dateStyle = .medium
                    reference.timeStyle = .none
                }
                let expected = days.map { Value.string(reference.string(from: Date(timeIntervalSince1970: TimeInterval($0)))) }
                XCTAssertEqual(try run("map(arg, d => formatDate(d, \(format), \"\(locale)\", \"UTC\"))", .list(days.map { .int($0) })), .list(expected), "\(locale) \(format)")
            }
        }
        for bad in ["[\"pattern\": \"d\", \"style\": \"short\"]", "[\"style\": \"huge\"]", "[\"calendar\": \"mayan\"]", "[\"format\": \"d\"]", "[\"pattern\": \"\"]"] {
            XCTAssertEqual(try run("formatDate(0, \(bad))"), .null, bad)
        }
    }

    func testPercentEncodeEqualsFoundation() throws {
        var segment = CharacterSet.urlPathAllowed
        segment.remove(charactersIn: "/?#%")
        let sets: [(String, CharacterSet)] = [("\"path\"", .urlPathAllowed), ("\"segment\"", segment), ("\"query\"", .urlQueryAllowed), ("\"fragment\"", .urlFragmentAllowed), ("\"host\"", .urlHostAllowed)]
        var samples = ["EQDx_-9/ab+c=", "a b/c?d#e%20", "Привет мир", "日本語/テスト", "🎁 gift", "مرحبا", "e\u{301}", "", ";:@&=+$,!'()*~"]
        samples += (0x20 ... 0x2FF).compactMap { Unicode.Scalar($0).map { String(Character($0)) } }
        for (name, allowed) in sets {
            XCTAssertEqual(try run("map(arg, s => percentEncode(s, \(name)))", .list(samples.map { .string($0) })), .list(samples.map { .string($0.addingPercentEncoding(withAllowedCharacters: allowed)!) }), name)
        }
        XCTAssertEqual(try run("percentEncode(arg)", "a b/c"), .string("a%20b/c"))
        XCTAssertEqual(try run("percentEncode(arg, \"unreserved\")", "a&b=c d~"), .string("a%26b%3Dc%20d~"))
        XCTAssertEqual(try run("percentEncode(arg, \"other\")", "a"), .null)
        XCTAssertThrowsError(try LoomCompiler.compile("Text(percentEncode())"))
    }

    func testSymbolCacheValidatesNamesAndRemembersMisses() {
        var requests: [String] = []
        let supported = String(repeating: "a", count: 128)
        let cache = LoomSymbolCache { name in
            requests.append(name)
            return name == supported
        }
        for _ in 0..<2 {
            XCTAssertFalse(cache.isAvailable(""))
            XCTAssertFalse(cache.isAvailable(supported + "a"))
            XCTAssertTrue(cache.isAvailable(supported))
            XCTAssertFalse(cache.isAvailable("unknown"))
        }
        XCTAssertEqual(requests, [supported, "unknown"])
    }

    private final class SymbolHost: LoomEnvironment {
        var asked: [String] = []
        func localized(_ key: String) -> String { key }
        func drawsSymbol(_ name: String) -> Bool? {
            asked.append(name)
            return name == "star" ? true : name == "gone" ? false : nil
        }
    }

    func testAHostWithItsOwnSymbolsAnswersBeforeTheSystem() {
        let host = SymbolHost(), long = String(repeating: "a", count: 129)
        XCTAssertTrue(LoomSymbolAvailability.isAvailable("star", host: host))
        XCTAssertFalse(LoomSymbolAvailability.isAvailable("gone", host: host))
        XCTAssertFalse(LoomSymbolAvailability.isAvailable("", host: host))
        XCTAssertFalse(LoomSymbolAvailability.isAvailable(long, host: host))
        XCTAssertEqual(host.asked, ["star", "gone"])
        XCTAssertEqual(LoomSymbolAvailability.isAvailable("lock", host: host), LoomSymbolAvailability.isAvailable("lock"))
        XCTAssertTrue(HostEnvironment(inner: host, pure: []).drawsSymbol("star") == true)
        XCTAssertNil(HostEnvironment(inner: nil, pure: []).drawsSymbol("star"))
    }

    func testSymbolAvailableFollowsTheSystemAndIsNeverFolded() throws {
        var system = false
        #if canImport(AppKit)
        if #available(macOS 11.0, *) { system = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil) != nil }
        #endif
        XCTAssertEqual(try run("symbolAvailable(arg)", "lock.shield.fill"), .bool(system))
        XCTAssertEqual(try run("symbolAvailable(arg)", "loom.no.such.symbol"), .bool(false))
        XCTAssertEqual(try run("symbolAvailable(\"lock.shield.fill\")"), .bool(system))
        let doc = try LoomCompiler.compile("Text(symbolAvailable(\"lock.shield.fill\") ? \"shield\" : \"On\")")
        XCTAssertTrue(doc.exprs.contains { $0.code.contains { if case .call(.symbolAvailable, _) = $0 { return true } else { return false } } })
    }

    func testImageSizeAsksTheHostAndIsNilWithoutOne() throws {
        let sizes: (String) -> CGSize? = { $0 == "icon.next" ? CGSize(width: 7, height: 12.5) : nil }
        XCTAssertEqual(try run("imageSize(\"icon.next\")", imageSizes: sizes), .list([.int(7), .double(12.5)]))
        XCTAssertEqual(try run("imageSize(arg)", "icon.unknown", imageSizes: sizes), .null)
        XCTAssertEqual(try run("imageSize(\"icon.next\")"), .null)
        let doc = try Document(data: LoomCompiler.compile("Text(\"\\(imageSize(\"icon.next\")[1] ?? 0)\")").encoded())
        let runtime = LoomRuntime(document: doc, imageSizes: sizes)
        XCTAssertEqual(runtime.root.style.text, "12.5")
    }
}
