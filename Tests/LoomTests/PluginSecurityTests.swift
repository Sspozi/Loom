import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class PluginSecurityTests: XCTestCase {
    private func runtime(_ source: String, trust: LoomTrust = .user) throws -> LoomRuntime {
        LoomRuntime(document: try Document(data: LoomCompiler.compile(source, trust: trust).encoded()), trust: trust)
    }

    func testStateMemoryLimitStopsTheActionWithoutCrashing() throws {
        let runtime = try runtime("""
        state blocks = []
        state finished = false
        on grow() {
            for i in range(64) { blocks = blocks + [padStart("", 900000, "x")] }
            finished = true
        }
        Text(count(blocks))
        """)
        runtime.handle("grow")
        XCTAssertEqual(runtime.value(of: "finished"), .bool(false))
        XCTAssertNotNil(runtime.lastActionError)
        let stored = try XCTUnwrap(runtime.value(of: "blocks"))
        XCTAssertNotNil(LoomRuntimeLimits.externalSize(stored))
    }

    func testStringsStayUnderTheStringLimit() throws {
        let runtime = try runtime("""
        state text = "x"
        on grow() { for i in range(40) { text = text + text } }
        Text(count(text))
        """)
        runtime.handle("grow")
        XCTAssertLessThanOrEqual(runtime.value(of: "text")?.asString?.utf8.count ?? 0, LoomRuntimeLimits.stringBytes)
    }

    func testAShortenedJournalEntryKeepsWholeCharacters() throws {
        let scope = LoomDocumentScope()
        let libraries = scope.libraries()
        let document = try LoomCompiler.compile("""
        import journal
        on log(value) { journal.print(value) }
        Text("")
        """, libraries: libraries, trust: .user)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .user)
        runtime.handle("log", [.string(String(repeating: "\u{20AC}", count: 700))])
        XCTAssertEqual(scope.journalEntries, [String(repeating: "\u{20AC}", count: 682)])
    }

    func testTimerLimitStopsTheAction() throws {
        let runtime = try runtime("""
        state scheduled = 0
        on start() {
            for i in range(100) {
                after(60) { scheduled = 0 }
                scheduled += 1
            }
        }
        Text(scheduled)
        """)
        runtime.handle("start")
        XCTAssertEqual(runtime.lastActionError, "timer limit")
        XCTAssertEqual(runtime.value(of: "scheduled"), .int(32))
    }

    func testRunawayRecursionEndsAsNil() throws {
        let runtime = try runtime("""
        func down(n) = down(n + 1)
        state result = 1
        on run() { result = down(0) }
        Text(result)
        """)
        runtime.handle("run")
        XCTAssertEqual(runtime.value(of: "result"), .null)
    }

    func testRestrictedFrameWorkIsBounded() throws {
        let view = try runtime("""
        state n = 200000
        VStack { Text(sum(map(range(n), x => x * 2))) }
        """)
        _ = view.flush()
        XCTAssertTrue(view.exceeded == nil || view.exceeded?.contains("limit") == true)
    }

    func testRegexWorkBudgetNeverReturnsACutOffMatch() {
        let input = String(repeating: "a", count: 3000)
        let pattern = String(repeating: "a*", count: 8)
        XCTAssertEqual(LoomRegex.extract(input, pattern: pattern), input)
        XCTAssertEqual(LoomRegex.findAll(input, pattern: pattern), [input, ""])
        XCTAssertEqual(LoomRegex.extract("aaaa", pattern: pattern), "aaaa")

        let found = LoomRegex.findAll(String(repeating: "x<", count: 1500), pattern: "<.*>|x", limit: 64)
        XCTAssertEqual(found.map(Set.init), ["x"])
        XCTAssertLessThan(found?.count ?? 64, 64)
    }

    func testRegexWorstCasesAreLinear() {
        let input = String(repeating: "a", count: 4000) + "!"
        let started = Date()
        for pattern in ["^(a+)+$", "^(a|a)*$", "(a*)*b", "^(a|aa)+$", "^((a?)*)*$"] {
            XCTAssertEqual(LoomRegex.matches(input, pattern: pattern), false, pattern)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        XCTAssertNil(LoomRegex.matches(input, pattern: String(repeating: "(", count: 200)))
        XCTAssertNil(LoomRegex.matches(String(repeating: "a", count: 5000), pattern: "a"))
        let startedExtract = Date()
        XCTAssertNil(LoomRegex.extract(input, pattern: "(a+)+b"))
        XCTAssertEqual(LoomRegex.findAll(input, pattern: "(a+)+b", limit: 16), [])
        XCTAssertLessThan(Date().timeIntervalSince(startedExtract), 1)
        XCTAssertNil(LoomRegex.findAll(String(repeating: "a", count: 5000), pattern: "a", limit: 64))
    }

    func testJSONAndDateParsersRejectHostileInput() {
        let started = Date()
        XCTAssertNil(LoomJSON.parse(String(repeating: "[", count: 60_000)))
        XCTAssertNil(LoomJSON.parse(String(repeating: "{\"a\":", count: 30) + "1" + String(repeating: "}", count: 30)))
        XCTAssertNil(LoomJSON.parse("[" + Array(repeating: "0", count: 9000).joined(separator: ",") + "]"))
        XCTAssertNil(LoomJSON.parse(String(repeating: " ", count: 70_000)))
        XCTAssertNil(LoomJSON.parse("\"\\ud800\""))
        XCTAssertNil(LoomJSON.encode(.string(String(repeating: "x", count: 70_000))))
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        for text in ["", "2026-02-30T00:00:00Z", "2026-01-01T00:00:00.1234Z", "9999-12-31T23:59:59-23:59", "0000-01-01T00:00:00Z",
                     "2026-01-01T00:00:00+24:00", "2026-01-01T24:00:00Z", "2026-01-01T00:00:00.Z", String(repeating: "9", count: 29)] {
            XCTAssertTrue(LoomDate.parse(text).isNull, text)
        }
        XCTAssertNil(LoomDate.zone(.string("../../etc/localtime")))
        XCTAssertNil(LoomDate.zone(.string(String(repeating: "A", count: 65))))
    }

    func testRestrictedSourceSizeAndCustomMetalAreRejected() {
        XCTAssertThrowsError(try LoomCompiler.compile(String(repeating: " ", count: LoomRuntimeLimits.sourceBytes + 1) + "Text(\"a\")", trust: .user))
        XCTAssertThrowsError(try LoomCompiler.compile("""
        shader glow \"\"\"
        LOOM_COLOR_EFFECT(glow) { return color; }
        \"\"\"
        Text("a")
        """, trust: .user))
        XCTAssertThrowsError(try LoomCompiler.compile("Svg(\"icons/logo.svg\")", trust: .user))
    }

    func testClosuresCannotEscapeIntoStateEventsOrHostCalls() {
        let sources = [
            "state callback = x => x\nText(\"\")",
            "state c = 0\non go() { let f = x => x\n c = f }\nText(\"\")",
            "import events\non go() { let f = x => x\n events.send(\"t\", f) }\nText(\"\")",
            "func make() = x => x\nText(\"\")",
            "on go() { var f = x => x }\nText(\"\")",
        ]
        for source in sources {
            XCTAssertThrowsError(try LoomCompiler.compile(source, trust: .user), source)
        }
    }

    func testRestrictedLibrariesBindOnlyGrantedNames() {
        let scope = LoomDocumentScope()
        let libraries = scope.libraries(from: .standard, grants: ["time.sleep"])
        XCTAssertNotNil(libraries.function("time.sleep", kind: .async))
        XCTAssertNil(libraries.function("time.cancelAwaits", kind: .action))
        XCTAssertNotNil(libraries.function("events.send", kind: .action))
        XCTAssertNotNil(libraries.function("journal.print", kind: .action))
    }

    func testStateMemoryLimitCountsTheAttributesOfRichText() throws {
        var run = LoomRun(location: 0, length: 1)
        run.link = String(repeating: "x", count: 100_000)
        var quote = LoomQuote(id: "", color: .token("accent"))
        quote.header = String(repeating: "h", count: 50_000)
        run.quote = quote
        let value = Value.spans(LoomParsedSpans(LoomRichText(string: "a", runs: [run])))
        XCTAssertGreaterThan(try XCTUnwrap(LoomRuntimeLimits.externalSize(value)), 150_000)
        XCTAssertNil(LoomRuntimeLimits.externalSize(value, byteLimit: 100_000))
        XCTAssertNil(LoomRuntimeLimits.externalSize(.list(Array(repeating: value, count: 200))))
    }
}
