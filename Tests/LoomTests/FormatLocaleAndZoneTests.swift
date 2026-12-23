import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class FormatLocaleAndZoneTests: XCTestCase {
    private final class FixedEnvironment: LoomEnvironment {
        let loomLocale: Locale
        let loomTimeZone: TimeZone

        init(locale: String, zone: String) {
            loomLocale = Locale(identifier: locale)
            loomTimeZone = TimeZone(identifier: zone) ?? .current
        }

        func localized(_ key: String) -> String { key }
    }

    private func eval(_ expression: String, locale: String = "en_US", zone: String = "UTC") throws -> Value {
        let doc = try LoomCompiler.compile("state out = nil\non run { out = \(expression) }\nText(\"\")")
        let runtime = LoomRuntime(document: doc, environment: FixedEnvironment(locale: locale, zone: zone))
        _ = runtime.handle("run")
        return runtime.value(of: "out") ?? .null
    }

    func testLocalesThatNameTheirDigitsFormatInsteadOfEndingTheProcess() throws {
        XCTAssertEqual(try eval(#"formatPercent(0.5, 0, "hi-IN-u-nu-deva")"#), try eval(#"formatPercent(0.5, 0, "hi_IN@numbers=deva")"#))
        XCTAssertEqual(try eval(#"formatPercent(0.5, 0, "en-US-u-nu-latn")"#), .string("50%"))
        XCTAssertEqual(try eval(#"formatPercent(0.5, 0, "de-DE-u-co-phonebk-nu-latn")"#), try eval(#"formatPercent(0.5, 0, "de_DE")"#))
        XCTAssertEqual(try eval(#"formatPercent(0.5, 0, "en-US-u-nu-thai")"#), .string("\u{E55}\u{E50}%"))
        XCTAssertEqual(try eval(#"formatDate(1700000000, "medium", "en-US-u-nu-latn", "UTC")"#), try eval(#"formatDate(1700000000, "medium", "en_US", "UTC")"#))
        XCTAssertEqual(try eval(#"shortTime(13, 5, "th-TH-u-nu-thai")"#), try eval(#"shortTime(13, 5, "th_TH@numbers=thai")"#))
        XCTAssertEqual(try eval(#"formatDatePattern(0, "y", "ar-SA-u-nu-arab", "UTC")"#), try eval(#"formatDatePattern(0, "y", "ar_SA@numbers=arab", "UTC")"#))
        XCTAssertEqual(try eval(#"formatPercent(0.5, 0, "hi@numbers=native")"#), try eval(#"formatPercent(0.5, 0, "hi_IN@numbers=deva")"#))
        #if !canImport(Darwin)
        for unknown in ["en@numbers=xxxx", "ar@numbers=latin", "en-u-nu-xxxx"] {
            XCTAssertEqual(try eval("formatPercent(0.5, 0, \"\(unknown)\")"), .null, unknown)
            XCTAssertEqual(try eval("formatDatePattern(0, \"y\", \"\(unknown)\", \"UTC\")"), .null, unknown)
        }
        #endif
    }
}
