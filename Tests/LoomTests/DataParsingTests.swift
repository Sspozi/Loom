import Foundation
import LoomCompiler
import XCTest
@testable import LoomCore

final class DataParsingTests: XCTestCase {
    private func seconds(_ value: Value) -> Double? {
        LoomDate.instant(value)?.timeIntervalSince1970
    }

    func testParseValidDatesOffsetsFractionsAndLeapYears() {
        XCTAssertEqual(seconds(LoomDate.parse("1970-01-01T00:00:00Z")), 0)
        XCTAssertEqual(seconds(LoomDate.parse("1969-12-31T23:59:59Z")), -1)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30Z")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.5Z")), 1_710_498_030.5)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.25Z")), 1_710_498_030.25)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.125Z")), 1_710_498_030.125)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.000Z")), 1_710_498_030)

        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T19:20:30+09:00")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T04:50:30-05:30")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30+00:00")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30-00:00")), 1_710_498_030)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.75+02:15")), 1_710_498_030.75 - 8_100)
        XCTAssertEqual(seconds(LoomDate.parse("2024-03-15T10:20:30.75-02:15")), 1_710_498_030.75 + 8_100)

        XCTAssertNotNil(seconds(LoomDate.parse("2000-02-29T00:00:00Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("2024-02-29T23:59:59.999Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("1600-02-29T12:00:00Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("2400-02-29T12:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("1900-02-29T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2100-02-29T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2025-02-29T00:00:00Z")))

        XCTAssertNotNil(seconds(LoomDate.parse("2024-04-30T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2024-04-31T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2024-06-31T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2024-09-31T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("2024-11-31T00:00:00Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("2024-01-31T00:00:00Z")))
        XCTAssertNotNil(seconds(LoomDate.parse("2024-12-31T23:59:59Z")))

        XCTAssertEqual(seconds(LoomDate.parse("9999-12-31T23:59:59.999Z")), LoomDate.lastSecond)
        XCTAssertTrue(LoomDate.parse("9999-12-31T23:59:59-01:00").isNull)
        XCTAssertTrue(LoomDate.parse("0001-01-01T00:00:00Z").isNull)
        XCTAssertEqual(seconds(LoomDate.parse("0001-01-15T12:34:56.25Z")), -62_134_514_703.75)
        XCTAssertEqual(seconds(LoomDate.parse("1582-10-04T12:00:00Z")), -12_219_336_000)
        XCTAssertEqual(seconds(LoomDate.parse("1582-10-15T12:00:00Z")), -12_219_249_600)
    }

    func testParsedSecondsAcrossGregorianYearsAndCenturyBoundaries() {
        XCTAssertNil(seconds(LoomDate.parse("1500-04-31T00:00:00Z")))
        XCTAssertNil(seconds(LoomDate.parse("1582-10-10T12:00:00Z")))
        XCTAssertEqual(seconds(LoomDate.parse("1582-12-31T23:59:59Z")), -12_212_553_601)
        XCTAssertEqual(seconds(LoomDate.parse("1583-01-01T00:00:00Z")), -12_212_553_600)
        XCTAssertEqual(seconds(LoomDate.parse("1600-02-29T00:00:00Z")), -11_670_998_400)
        XCTAssertEqual(seconds(LoomDate.parse("1900-03-01T00:00:00Z")), -2_203_891_200)
        XCTAssertEqual(seconds(LoomDate.parse("1970-01-01T00:00:00+00:01")), -60)
        XCTAssertEqual(seconds(LoomDate.parse("2000-02-29T23:59:59.125Z")), 951_868_799.125)
        XCTAssertEqual(seconds(LoomDate.parse("2100-03-01T00:00:00Z")), 4_107_542_400)
        XCTAssertEqual(seconds(LoomDate.parse("2400-02-29T23:30:00-00:30")), 13_574_649_600)
    }

    func testParseRejectsMalformedInputs() {
        let invalid = [
            "",
            "2024-03-15",
            "2024-03-15T10:20:30",
            "2024-03-15t10:20:30Z",
            "2024-03-15T10:20:30z",
            "2024/03/15T10:20:30Z",
            "2024-03-15 10:20:30Z",
            "2024-00-15T10:20:30Z",
            "2024-13-15T10:20:30Z",
            "2024-03-00T10:20:30Z",
            "2024-03-32T10:20:30Z",
            "2024-03-15T24:00:00Z",
            "2024-03-15T10:60:00Z",
            "2024-03-15T10:20:60Z",
            "2024-03-15T10:20:30.Z",
            "2024-03-15T10:20:30.1",
            "2024-03-15T10:20:30.12",
            "2024-03-15T10:20:30.123",
            "2024-03-15T10:20:30.1234Z",
            "2024-03-15T10:20:30+24:00",
            "2024-03-15T10:20:30+01:60",
            "2024-03-15T10:20:30+0100",
            "2024-03-15T10:20:30*01:00",
            "2024-03-15T10:20:30Z ",
            "0000-01-01T00:00:00Z",
            "2024-03-15T10:20:30.123+00:000",
            "2024-03-15T10:20:30é",
        ]
        for text in invalid {
            XCTAssertTrue(LoomDate.parse(text).isNull, text)
        }
    }

    func testInstantValueZoneAndDayRange() throws {
        XCTAssertEqual(LoomDate.instant(.record(["seconds": .int(100)]))?.timeIntervalSince1970, 100)
        XCTAssertEqual(LoomDate.instant(.record(["seconds": .double(100.5)]))?.timeIntervalSince1970, 100.5)
        XCTAssertNil(LoomDate.instant(.record(["seconds": .string("100")])))
        XCTAssertNil(LoomDate.instant(.record(["seconds": .int(100), "extra": .int(1)])))
        XCTAssertNil(LoomDate.instant(.record(["seconds": .double(LoomDate.firstSecond - 1)])))
        XCTAssertNil(LoomDate.instant(.record(["seconds": .double(LoomDate.lastSecond + 1)])))
        XCTAssertTrue(LoomDate.value(Date(timeIntervalSince1970: LoomDate.firstSecond - 1)).isNull)
        XCTAssertTrue(LoomDate.value(Date(timeIntervalSince1970: LoomDate.lastSecond + 1)).isNull)

        XCTAssertEqual(LoomDate.zone(.null)?.secondsFromGMT(), 0)
        XCTAssertEqual(LoomDate.zone(.string("UTC"))?.secondsFromGMT(), 0)
        XCTAssertEqual(LoomDate.zone(.string("Asia/Tokyo"))?.secondsFromGMT(), 9 * 3600)
        XCTAssertNotNil(LoomDate.zone(.string("America/New_York")))
        XCTAssertNotNil(LoomDate.zone(.string("Etc/GMT+5")))
        XCTAssertNotNil(LoomDate.zone(.string("Etc/GMT-5")))
        XCTAssertNotNil(LoomDate.zone(.string("America/Argentina/Buenos_Aires")))
        XCTAssertNil(LoomDate.zone(.int(0)))
        XCTAssertNil(LoomDate.zone(.string("America/New York")))
        XCTAssertNil(LoomDate.zone(.string("No/SuchZone")))
        XCTAssertNil(LoomDate.zone(.string(String(repeating: "A", count: 65))))

        let ny = try XCTUnwrap(LoomDate.zone(.string("America/New_York")))
        let springDate = try XCTUnwrap(LoomDate.instant(LoomDate.parse("2024-03-10T12:00:00Z")))
        let spring = try XCTUnwrap(LoomDate.dayRange(springDate, in: ny).asList)
        let springStart = try XCTUnwrap(LoomDate.instant(spring[0])).timeIntervalSince1970
        let springEnd = try XCTUnwrap(LoomDate.instant(spring[1])).timeIntervalSince1970
        XCTAssertEqual(springEnd - springStart, 23 * 3600)

        let fallDate = try XCTUnwrap(LoomDate.instant(LoomDate.parse("2024-11-03T12:00:00Z")))
        let fall = try XCTUnwrap(LoomDate.dayRange(fallDate, in: ny).asList)
        let fallStart = try XCTUnwrap(LoomDate.instant(fall[0])).timeIntervalSince1970
        let fallEnd = try XCTUnwrap(LoomDate.instant(fall[1])).timeIntervalSince1970
        XCTAssertEqual(fallEnd - fallStart, 25 * 3600)

        let utcDate = try XCTUnwrap(LoomDate.instant(LoomDate.parse("2024-03-15T10:20:30Z")))
        let utcRange = try XCTUnwrap(LoomDate.dayRange(utcDate, in: LoomDate.utc).asList)
        let utcStart = try XCTUnwrap(LoomDate.instant(utcRange[0])).timeIntervalSince1970
        let utcEnd = try XCTUnwrap(LoomDate.instant(utcRange[1])).timeIntervalSince1970
        XCTAssertEqual(utcEnd - utcStart, 86_400)
    }

    func testDateHelpersAreThreadSafeUnderConcurrentCalls() throws {
        let ny = try XCTUnwrap(LoomDate.zone(.string("America/New_York")))
        let tokyo = try XCTUnwrap(LoomDate.zone(.string("Asia/Tokyo")))
        let expected = LoomDate.parse("2024-03-15T10:20:30.25Z")
        let expectedDate = try XCTUnwrap(LoomDate.instant(expected))
        let expectedNYRange = LoomDate.dayRange(expectedDate, in: ny)
        let expectedTokyoRange = LoomDate.dayRange(expectedDate, in: tokyo)
        let lock = NSLock()
        var failures: [String] = []
        func fail(_ message: String) {
            lock.lock()
            failures.append(message)
            lock.unlock()
        }
        DispatchQueue.concurrentPerform(iterations: 6) { worker in
            for _ in 0..<60 {
                if LoomDate.parse("2024-03-15T10:20:30.25Z") != expected {
                    fail("parse \(worker)")
                }
                if LoomDate.parse("1582-10-04T12:00:00Z") != .record(["seconds": .double(-12_219_336_000)]) {
                    fail("julian \(worker)")
                }
                if LoomDate.dayRange(expectedDate, in: ny) != expectedNYRange {
                    fail("ny \(worker)")
                }
                if LoomDate.dayRange(expectedDate, in: tokyo) != expectedTokyoRange {
                    fail("tokyo \(worker)")
                }
            }
        }
        XCTAssertEqual(failures, [])
    }

    func testJSONEncodingRespectsParserContainerDepth() throws {
        let containers: [(empty: Value, wrap: (Value) -> Value)] = [
            (.list([]), { .list([$0]) }),
            (.record([:]), { .record(["child": $0]) }),
        ]
        for (empty, wrap) in containers {
            let emptyAtLimit = (1..<LoomJSON.depthLimit).reduce(empty) { value, _ in wrap(value) }
            for value in [Value.int(7), .bool(true), .string("leaf"), .null] {
                let atLimit = (0..<LoomJSON.depthLimit).reduce(value) { value, _ in wrap(value) }
                XCTAssertEqual(LoomJSON.parse(try XCTUnwrap(LoomJSON.encode(atLimit))), atLimit)
            }
            XCTAssertEqual(LoomJSON.parse(try XCTUnwrap(LoomJSON.encode(emptyAtLimit))), emptyAtLimit)
            XCTAssertNil(LoomJSON.encode(wrap(emptyAtLimit)))
        }
    }

    func testJSONEncodingWritesTheShortestDoubleThatReadsBack() throws {
        let cases: [(Double, String)] = [
            (19.99, "19.99"), (0.1, "0.1"), (-0.3, "-0.3"), (1234.5678, "1234.5678"), (0.0001, "0.0001"), (2, "2"), (-0.0, "-0"),
            (1e-5, "1e-05"), (-2.5e-8, "-2.5e-08"), (1e300, "1e+300"), (5e-324, "5e-324"),
        ]
        for (number, text) in cases {
            XCTAssertEqual(LoomJSON.encode(.double(number)), text)
        }
        let record = Value.record([
            "price": .double(19.99), "rates": .list([.double(0.1), .int(-12), .int(3)]),
            "0.10000000000000001": .string(#"say "0.10000000000000001" -1.5000000000000000"#),
        ])
        XCTAssertEqual(LoomJSON.encode(record), #"{"0.10000000000000001":"say \"0.10000000000000001\" -1.5000000000000000","price":19.99,"rates":[0.1,-12,3]}"#)
        XCTAssertEqual(LoomJSON.boundedObject(.double(19.99)) as? Double, 19.99)
        for number in [0.1 + 0.2, 1e-7, 5e-324, 9_999_999_999_999.998, 1.7976931348623157e308, -1.23456789e105] {
            let encoded = try XCTUnwrap(LoomJSON.encode(.double(number)))
            XCTAssertEqual(LoomJSON.parse(encoded), .double(number), encoded)
        }
    }

    func testJSONSchemaMatching() {
        XCTAssertTrue(LoomJSON.matches(.int(5), schema: .string("int")))
        XCTAssertTrue(LoomJSON.matches(.int(5), schema: .string("double")))
        XCTAssertTrue(LoomJSON.matches(.double(5.5), schema: .string("number")))
        XCTAssertFalse(LoomJSON.matches(.double(5.5), schema: .string("int")))
        XCTAssertTrue(LoomJSON.matches(LoomDate.parse("2024-03-15T10:20:30Z"), schema: .string("date")))
        XCTAssertFalse(LoomJSON.matches(.record(["seconds": .string("bad")]), schema: .string("date")))

        let optionalInt: Value = .list([.string("optional"), .string("int")])
        XCTAssertTrue(LoomJSON.matches(.null, schema: optionalInt))
        XCTAssertTrue(LoomJSON.matches(.int(1), schema: optionalInt))
        XCTAssertFalse(LoomJSON.matches(.string("x"), schema: optionalInt))

        let recordSchema: Value = .list([.string("record"), .record(["id": .string("int"), "note": optionalInt])])
        XCTAssertTrue(LoomJSON.matches(.record(["id": .int(1)]), schema: recordSchema))
        XCTAssertTrue(LoomJSON.matches(.record(["id": .int(1), "note": .int(2)]), schema: recordSchema))
        XCTAssertFalse(LoomJSON.matches(.record(["id": .int(1), "unknown": .int(2)]), schema: recordSchema))

        let enumSchema: Value = .list([.string("enum"), .record([
            "name": .string("Status"),
            "bare": .list([.string("open")]),
            "payloads": .record(["closed": .string("string")]),
        ])])
        XCTAssertTrue(LoomJSON.matches(.string("open"), schema: enumSchema))
        XCTAssertFalse(LoomJSON.matches(.string("other"), schema: enumSchema))
        XCTAssertTrue(LoomJSON.matches(.record(["$enum": .string("Status"), "$case": .string("closed"), "$payload": .string("done")]), schema: enumSchema))
        XCTAssertFalse(LoomJSON.matches(.record(["$enum": .string("Status"), "$case": .string("closed"), "$payload": .int(1)]), schema: enumSchema))
    }

    func testTypedJSONDecodingUsesTheDocumentModuleTypeScope() throws {
        let schema = "type Ticket { title: string }"
        let sample = #"""
        Text(jsonDecode("{\"title\":\"Ready\"}", Ticket)?.title ?? "Invalid")
        """#
        let control = try LoomCompiler.compile(schema + "\n" + sample)
        XCTAssertEqual(LoomRuntime(document: control).root.style.text, "Ready")
        let resolver: LoomModuleResolver = { path, _ in
            LoomModuleSource(id: path, text: path == "./schema.loom" ? schema : #"""
            import "./schema.loom"
            func title(payload) = jsonDecode(payload, Ticket)?.title ?? "Invalid"
            """#)
        }
        let cases = [
            #"import "./schema.loom""# + "\n" + sample,
            #"import schema from "./schema.loom""# + "\n" + sample.replacingOccurrences(of: "Ticket", with: "schema.Ticket"),
            #"import tools from "./tools.loom"; Text(tools.title("{\"title\":\"Ready\"}"))"#,
        ]
        for source in cases {
            do {
                let document = try LoomCompiler.compile(source, modules: resolver)
                XCTAssertEqual(LoomRuntime(document: document).root.style.text, "Ready", source)
            } catch {
                XCTFail("\(source) failed with \(error)")
            }
        }
    }

    func testRootAnnotationsMatchPayloadEnumsImportedFromModules() throws {
        let resolver: LoomModuleResolver = { path, _ in
            LoomModuleSource(id: path, text: "export enum Status { idle, done(string) }")
        }
        let sources = [
            """
            state status: Status = Status.done("ok")
            Text(match(status, Status.done, value => value, "fallback"))
            """,
            """
            func label(status: Status) -> string = match(status, Status.done, value => value, "fallback")
            Text(label(Status.done("ok")))
            """,
            """
            type Job { status: Status }
            state job: Job = ["status": Status.done("ok")]
            Text(match(job.status, Status.done, value => value, "fallback"))
            """,
        ]
        for source in sources {
            for (declaration, name) in [("import \"./ui.loom\"", "Status"), ("import ui from \"./ui.loom\"", "ui.Status")] {
                let screen = declaration + "\n" + source.replacingOccurrences(of: "Status", with: name)
                do {
                    let document = try LoomCompiler.compile(screen, modules: resolver)
                    XCTAssertEqual(LoomRuntime(document: document).root.style.text, "ok", screen)
                } catch {
                    XCTFail("\(screen) failed with \(error)")
                }
            }
        }
    }

    func testTypedJSONDecodingAcceptsPayloadEnumsImportedFromModules() throws {
        let source = """
        import "./ui.loom"
        type Job { status: Status }
        state job: Job = ["status": Status.done("ok")]
        Text(jsonDecode(jsonEncode(job) ?? "", Job) == job ? "decoded" : "rejected")
        """
        let document = try LoomCompiler.compile(source, modules: { path, _ in
            LoomModuleSource(id: path, text: "export enum Status { idle, done(string) }")
        })
        XCTAssertEqual(LoomRuntime(document: document).root.style.text, "decoded")
    }

    func testJSONRecordValidationAcrossShapesAndDepths() {
        let keys = ["id", "title"]
        let shape = LoomShape.detached(sorted: keys)
        let fields = LoomRecord(shape: shape, values: [.string("int"), .string("string")])
        let schema = Value.list([.string("record"), .record(fields)])
        let items: [Value] = [.int(3), .string("Item")]
        let row = Value.record(LoomRecord(shape: shape, values: items))
        XCTAssertTrue(LoomJSON.matches(row, schema: schema, depth: 1))
        XCTAssertFalse(LoomJSON.matches(row, schema: schema, depth: 0))
        XCTAssertFalse(LoomJSON.matches(.record(LoomRecord(shape: shape, values: [.int(3), .bool(true)])), schema: schema))

        let sameKeys = LoomShape.detached(sorted: keys)
        let otherKeys = LoomShape.detached(sorted: ["id", "label"])
        XCTAssertTrue(LoomJSON.matches(.record(LoomRecord(shape: sameKeys, values: items)), schema: schema))
        XCTAssertFalse(LoomJSON.matches(.record(LoomRecord(shape: otherKeys, values: items)), schema: schema))
    }

    func testJSONRecordDecodingChecksEveryRowAfterBinaryRoundTrip() throws {
        let source = """
        type Item { id: int, title: string, note: string? }
        type Page { rows: [Item] }
        state rows = []
        on receive(payload) {
            let page = jsonDecode(payload, Page)
            rows = page?.rows ?? []
        }
        Text(count(rows))
        """
        let runtime = LoomRuntime(document: try Document(data: LoomCompiler.compile(source).encoded()))
        let first = #"{"title":"A","note":null,"id":1}"#
        func check(_ last: String, _ count: Int) {
            XCTAssertTrue(runtime.handle("receive", [.string(#"{"rows":[\#(first),\#(last)]}"#)]))
            XCTAssertEqual(runtime.value(of: "rows")?.asList?.count, count, last)
        }
        check(#"{"id":2,"title":"B","note":"ok"}"#, 2)
        check(#"{"id":2,"title":false,"note":"ok"}"#, 0)
        check(#"{"title":"B","id":2}"#, 2)
        check(#"{"id":2,"title":"B","other":"ok"}"#, 0)
    }
}
