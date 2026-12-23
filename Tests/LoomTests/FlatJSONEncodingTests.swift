import Foundation
import XCTest
import LoomCompiler
import LoomCore

final class FlatJSONEncodingTests: XCTestCase {
    private func export(_ items: [Value]) throws -> Value? {
        let source = #"""
        state payload = ""
        on run(items) { payload = jsonEncode(items) }
        Text("x")
        """#
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
        XCTAssertTrue(runtime.handle("run", [.list(items)]))
        return runtime.value(of: "payload")
    }

    private func foundationBytes(_ items: [Any]) throws -> Data {
        let wrapped = try JSONSerialization.data(withJSONObject: [items], options: [.sortedKeys])
        return Data(wrapped.dropFirst().dropLast())
    }

    func testFlatScalarEncodingMatchesFoundationBytesAtNativeIntBounds() throws {
        var numbers = [Int.min, Int.max, 9_007_199_254_740_993, -1, 0]
        var power = 10
        while true {
            numbers.append(contentsOf: [power - 1, power, power + 1, 1 - power, -power, -power - 1])
            guard power <= Int.max / 10 else { break }
            power *= 10
        }
        let items = numbers.map(Value.int) + [.bool(false), .bool(true), .null]
        let reference = numbers.map { $0 as Any } + [false, true, NSNull()]
        let actual = try XCTUnwrap(try export(items)?.asString)
        XCTAssertEqual(Data(actual.utf8), try foundationBytes(reference))
        XCTAssertEqual(LoomJSON.decodeUTF8(Data(actual.utf8), maxBytes: 65_536, maxNodes: 8_192), .list(items))
    }

    func testFlatScalarEncodingPreservesNodeAndByteLimits() throws {
        let maximumNodes = [Value](repeating: .int(0), count: 8_191)
        XCTAssertEqual(try export(maximumNodes)?.asString?.utf8.count, 16_383)
        XCTAssertEqual(try export(maximumNodes + [.null]), .null)

        var maximumBytes = [Value](repeating: .int(999_999_999_999_999), count: 4_000)
        for index in 0..<1_535 { maximumBytes[index] = .int(9_999_999_999_999_999) }
        XCTAssertEqual(try export(maximumBytes)?.asString?.utf8.count, 65_536)
        maximumBytes[1_535] = .int(9_999_999_999_999_999)
        XCTAssertEqual(try export(maximumBytes), .null)
    }

    func testPlainStringsAndEscapedFallbackMatchFoundation() throws {
        let printable = String((UInt8(32)...126).filter { ![34, 47, 92].contains($0) }.map { Character(UnicodeScalar($0)) })
        let labels = Array(repeating: "row-42", count: 28) + [printable, ""]
        let prefix = labels.map(Value.string) + [.int(-1), .bool(true), .null]
        let reference = labels.map { $0 as Any } + [-1, true, NSNull()]
        let controls = String((UInt8(0)...31).map { Character(UnicodeScalar($0)) })
        for suffix in ["plain", controls, "\\", "/", "\"", "é", "e\u{301}", "👩🏽‍💻"] {
            let items = prefix + [.string(suffix)]
            let bytes = Data(try XCTUnwrap(try export(items)?.asString).utf8)
            XCTAssertEqual(bytes, try foundationBytes(reference + [suffix]))
            XCTAssertEqual(LoomJSON.decodeUTF8(bytes, maxBytes: 65_536, maxNodes: 8_192), .list(items))
        }
    }

    func testFlatStringsCountQuotesAndSeparatorsAtTheByteLimit() throws {
        let empty = Array(repeating: Value.string(""), count: 31)
        let text = String(repeating: "x", count: 65_536 - 97)
        XCTAssertEqual(try export(empty + [.string(text)])?.asString?.utf8.count, 65_536)
        XCTAssertEqual(try export(empty + [.string(text + "x")]), .null)
        XCTAssertEqual(try export(empty + [.string(String(text.dropLast()) + "/")]), .null)
    }

    func testStringColumnsKeepAllEntriesAndCountTheRootNode() throws {
        let paths = Array(repeating: "a/b", count: 8_191)
        let items = paths.map(Value.string)
        let bytes = Data(try XCTUnwrap(try export(items)?.asString).utf8)
        XCTAssertEqual(bytes, try foundationBytes(paths))
        XCTAssertEqual(try export(items + [.string("")]), .null)
        let prefix = Array(paths.prefix(32))
        let mixed = prefix.map(Value.string) + [.int(3), .list([.bool(false)])]
        let actual = Data(try XCTUnwrap(try export(mixed)?.asString).utf8)
        XCTAssertEqual(actual, try foundationBytes(prefix.map { $0 as Any } + [3, [false]]))
    }

    func testMixedArraysKeepFloatingPointRecordAndUnicodeEncoding() throws {
        let prefix: [Value] = (0..<64).map(Value.int)
        let mixed = prefix + [.double(1.25), .record(["z": "é", "a": "e\u{301}"]), .list([.bool(false)])]
        let reference = Array(0..<64).map { $0 as Any } + [1.25, ["z": "é", "a": "e\u{301}"], [false]]
        let actual = try XCTUnwrap(try export(mixed)?.asString)
        XCTAssertEqual(Data(actual.utf8), try foundationBytes(reference))
        XCTAssertEqual(try export(prefix + [.double(.infinity)]), .null)
    }

    func testFractionsKeepTheirShortestDecimalText() throws {
        let numbers = [19.99, 0.1, -2.675, 1e-7, 0.30000000000000004]
        let text = try XCTUnwrap(try export([.record(["price": .double(19.99)])] + numbers.map(Value.double))?.asString)
        XCTAssertTrue(text.hasPrefix(#"[{"price":19.99},19.99,0.1,-2.675,"#), text)
        XCTAssertEqual(text.dropFirst().dropLast().split(separator: ",").dropFirst().map { Double($0) }, numbers)
        let tiny = try XCTUnwrap(try export([.double(1.5e-300)])?.asString)
        XCTAssertEqual(Double(tiny.dropFirst().dropLast()), 1.5e-300)
    }
}
