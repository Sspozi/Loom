import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SearchPredicateTests: XCTestCase {
    func testSimilarPredicatesKeepTheirOwnSemantics() throws {
        let station = row(1, "station gate", unread: true)
        let other = row(2, "elsewhere")
        let extra = row(3, "distant")
        let rows = [station, other, extra] + (4...7).map { row($0, "offline") }
        let cases: [(predicate: String, empty: [Value], station: [Value])] = [
            ("matches(r.text, q) && r.unread", [station], [station]),
            ("matches(r.text, q) || r.id == 3", rows, [station, extra]),
            ("!matches(r.text, q)", [], Array(rows.dropFirst())),
            ("excludes(r.text, q)", [], Array(rows.dropFirst())),
            ("matches(r.text, \"elsewhere\")", [other], [other]),
            ("matches(q, r.text)", [], []),
        ]

        for (predicate, empty, matching) in cases {
            let runtime = try makeRuntime(rows, action: """
            let q = lower(query)
            hits = filter(rows, r => \(predicate))
            """)
            search(runtime, "", expecting: empty, context: predicate)
            search(runtime, "station", expecting: matching, context: predicate)
        }
    }

    func testPredicateUsesTheCapturedQueryAfterAnotherLocal() throws {
        let station = row(1, "station entrance")
        let rows = [station, row(2, "coffee shop")]
        let runtime = try makeRuntime(rows, action: """
        let first = lower(alternate)
        let q = lower(query)
        hits = filter(rows, r => matches(r.text, q))
        otherHits = filter(rows, r => matches(r.text, first))
        """)

        search(runtime, "STATION", expecting: [station])
        XCTAssertEqual(runtime.value(of: "otherHits"), .list(rows))
    }

    func testChangingSearchFieldsKeepsAllMatches() throws {
        let both = row(1, "alpha harbor", author: "Alpine")
        let authorOnly = row(2, "subway", author: "Alpha")
        let runtime = try makeRuntime([both, authorOnly, row(3, "station"), row(4, "crossing")])

        search(runtime, "al", expecting: [both])
        search(runtime, "alp", expecting: [both, authorOnly], event: "byAuthor")
        search(runtime, "alp", expecting: [both])
        search(runtime, "alp", expecting: [both, authorOnly], event: "byAuthor")
    }

    func testQueryExtensionCanIntroduceNewGraphemeMatches() throws {
        let plain = row(1, "Cafe menu")
        let accented = row(2, "Cafe\u{301} menu")
        let cr = row(3, "Alpha\rOmega")
        let crlf = row(4, "Alpha\r\nOmega")
        let rows = [plain, accented, cr, crlf]
        let runtime = try makeRuntime(rows)

        search(runtime, "cafe", expecting: [plain])
        search(runtime, "cafe\u{301}", expecting: [accented])
        search(runtime, "alpha\r", expecting: "alpha\r\nomega".contains("alpha\r") ? [cr, crlf] : [cr])
        search(runtime, "alpha\r\n", expecting: [crlf])
    }

    func testRepeatedSearchUsesCurrentContentAndRowOrder() throws {
        let first = row(1, "Docks west")
        let second = row(2, "Docks east")
        let other = row(3, "Market")
        let fillers = (4...7).map { row($0, "Harbor") }
        let runtime = try makeRuntime([first, other, second] + fillers)

        search(runtime, "doc", expecting: [first, second])
        runtime.set("rows", .list([second, other, first] + fillers))
        search(runtime, "doc", expecting: [second, first])

        let updated = row(3, "Docks central")
        let moved = row(1, "Market")
        runtime.set("rows", .list([updated, second, moved] + fillers))
        search(runtime, "docks", expecting: [updated, second])
    }

    func testSpecializedFiltersMatchInterpreterResultsAndWork() throws {
        let document = try LoomCompiler.compile(SearchTypingTests.source)
        let long = String(repeating: "a", count: 70)
        let values = [row(1, long), row(2, "İstanbul"), row(3, "Привет")]
        let slots = document.state.map { state -> Value in
            switch state.name {
            case "messages": return .list(values)
            case "chats": return .list(values.map { value in
                .record(["title": VM.field(value, "text"), "text": .string(long)])
            })
            default: return state.initial
            }
        }
        var search = LoomSearch()
        var tested = 0
        for (index, expr) in document.exprs.enumerated() {
            guard case .each(.filter, _, _)? = expr.code.last else { continue }
            tested += 1
            for q in ["", "при", "i", long, "missing", long] {
                let locals: [Value] = [.string(q)]
                var work = 0, expectedWork = 0
                let expected = VM.eval(expr, slots: slots, locals: locals, env: nil, program: document.exprs, work: &expectedWork)
                let actual = search.eval(index, slots: slots, locals: ValueBuffer(locals), program: document.exprs, work: &work)
                XCTAssertEqual(actual, expected)
                XCTAssertEqual(work, expectedWork)
            }
        }
        XCTAssertEqual(tested, 2)
    }

    func testEquivalentLiteralsWithDifferentByteCostsUseTheInterpreter() throws {
        let composed = String(repeating: "é", count: 12)
        let decomposed = String(repeating: "e\u{301}", count: 12)
        let document = try LoomCompiler.compile("""
        state rows = []
        func matches(text, q) = q == "" || contains(lower(text), q)
        VStack {
            let hits = filter(rows, r => matches(r.text, "\(composed)") || matches(r.author, "\(decomposed)"))
            Text(count(hits))
        }
        """)
        let index = try XCTUnwrap(document.exprs.firstIndex { expr in
            if case .each(.filter, _, _)? = expr.code.last { return true }
            return false
        })
        let slots: [Value] = [.list([row(1, "")])]
        var search = LoomSearch()
        var work = 0
        XCTAssertNil(search.eval(index, slots: slots, locals: .empty, program: document.exprs, work: &work))
        XCTAssertEqual(work, 0)
    }

    func testInlineSlotQueryFilterMatchesInterpreterResultsAndWork() throws {
        let document = try LoomCompiler.compile("""
        state items = []
        state query = ""
        VStack {
            let direct = filter(items, it => query == "" || contains(it.tags, query))
            let lowered = filter(items, it => query == "" || contains(lower(it.tags), query))
            Text(count(direct) + count(lowered))
        }
        """)
        let long = String(repeating: "smile ", count: 14)
        let values: [Value] = [
            .record(["id": .int(1), "tags": .string("happy smile joy")]),
            .record(["id": .int(2), "tags": .string("Heart Love Fire")]),
            .record(["id": .int(3), "tags": .string(long)]),
        ]
        var search = LoomSearch()
        var tested = 0
        for (index, expr) in document.exprs.enumerated() {
            guard case .each(.filter, _, _)? = expr.code.last else { continue }
            tested += 1
            for q in ["", "s", "sm", "smile", "heart", "missing", long, "sm"] {
                let slots: [Value] = [.list(values), .string(q)]
                var work = 0, expectedWork = 0
                let expected = VM.eval(expr, slots: slots, locals: [], env: nil, program: document.exprs, work: &expectedWork)
                let actual = search.eval(index, slots: slots, locals: .empty, program: document.exprs, work: &work)
                XCTAssertEqual(actual, expected, "query=\(q)")
                XCTAssertEqual(work, expectedWork, "work mismatch for query=\(q)")
            }
        }
        XCTAssertEqual(tested, 2)
    }

    func testCachedByteMissesAcrossQueriesAndSourceChanges() throws {
        let document = try LoomCompiler.compile("""
        state rows = []
        state query = ""
        func matches(text, q) = q == "" || contains(lower(text), q)
        VStack {
            let a = filter(rows, r => matches(r.text, query) || matches(r.author, query))
            let b = filter(rows, r => query == "" || contains(r.text, query))
            Text(count(a) + count(b))
        }
        """)
        let rows = [
            row(1, "station cat", author: "Alice"),
            row(2, "cat", author: "station"),
            row(3, "cafe\u{301} menu"),
            row(4, "alpha\r\nomega"),
            row(5, "Привет"),
            row(6, "и\u{306}")
        ] + (7...140).map { id in
            row(id, id % 3 == 0 ? "station gate" : "another place", author: id % 5 == 0 ? "station" : "other")
        }
        let reordered = Array(rows.reversed())
        let updated = [row(1, "station"), row(2, "station cat")] + Array(rows.dropFirst(2))
        let queries = ["", "s", "st", "sta", "station", "station c", "s", "cat", "cafe",
                       "cafe\u{301}", "alpha\r", "alpha\r\n", "п", "пр", "при",
                       "и", "и\u{306}", "station", "st", "", "station"]
        var search = LoomSearch()
        var tested = 0
        for (index, expr) in document.exprs.enumerated() {
            guard case .each(.filter, _, _)? = expr.code.last else { continue }
            tested += 1
            for source in [rows, reordered, updated, [], rows] {
                for q in queries {
                    let slots: [Value] = [.list(source), .string(q)]
                    var work = 0, expectedWork = 0
                    let expected = VM.eval(expr, slots: slots, locals: [], env: nil, program: document.exprs, work: &expectedWork)
                    let actual = search.eval(index, slots: slots, locals: .empty, program: document.exprs, work: &work)
                    XCTAssertEqual(actual, expected, "query=\(q.debugDescription)")
                    XCTAssertEqual(work, expectedWork, "work mismatch for query=\(q.debugDescription)")
                }
            }
        }
        XCTAssertEqual(tested, 2)
    }

    private func makeRuntime(
        _ rows: [Value],
        action: String = """
        let q = lower(query)
        hits = filter(rows, r => matches(r.text, q))
        """
    ) throws -> LoomRuntime {
        let document = try LoomCompiler.compile("""
        state rows = []
        state query = ""
        state alternate = ""
        state hits = []
        state otherHits = []
        func matches(text, q) = q == "" || contains(lower(text), q)
        func excludes(text, q) = q != "" && !contains(lower(text), q)
        on run() {
            \(action)
        }
        on byAuthor() {
            let q = lower(query)
            hits = filter(rows, r => matches(r.author, q))
        }
        Text("x")
        """)
        return LoomRuntime(document: document, initialState: ["rows": .list(rows)], trust: .app)
    }

    private func row(_ id: Int, _ text: String, author: String = "", unread: Bool = false) -> Value {
        .record(["id": .int(id), "text": .string(text), "author": .string(author), "unread": .bool(unread)])
    }

    private func search(
        _ runtime: LoomRuntime,
        _ query: String,
        expecting rows: [Value],
        event: String = "run",
        context: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        runtime.set("query", .string(query))
        XCTAssertTrue(runtime.handle(event), file: file, line: line)
        XCTAssertEqual(runtime.value(of: "hits"), .list(rows), "\(context) \(query.debugDescription)", file: file, line: line)
    }
}
