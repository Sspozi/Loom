import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class DemoArtifactsPortableTests: XCTestCase {
    func testPixelComparisonAcrossBlocksAndFinalPartialBlock() throws {
        let count = 4_097 * 5
        var original = [UInt8](repeating: 0, count: count * 4)
        for pixel in 0..<count { original[pixel * 4 + 3] = 255 }
        var modified = original
        modified[4_095 * 4] = 17
        modified[4_096 * 4 + 1] = 200
        modified[(count - 1) * 4] = 1
        modified[(count - 1) * 4 + 2] = 9
        modified[(count - 2) * 4 + 3] = 191

        let golden = Data(original)
        let current = Data(modified)
        let expected = DemoArtifacts.PixelDifference(count: 4, total: count, maximum: 200)
        XCTAssertEqual(try DemoArtifacts.comparePixels(golden, golden: golden), .init(count: 0, total: count, maximum: 0))
        XCTAssertEqual(try DemoArtifacts.comparePixels(current, golden: golden), expected)
        XCTAssertEqual(try DemoArtifacts.comparePixels(golden, golden: current), expected)
        XCTAssertEqual(expected.text, "4 / 20485 pixels differ · max channel delta 200/255")
    }

    func testPixelComparisonValidatesPayloadAndSupportsSlicedData() throws {
        let golden = Data([99, 0, 50, 20, 255, 0, 0, 0, 255])[1...]
        let current = Data([0, 0, 0, 128, 0, 0, 255, 1, 2, 3, 4])[3...]
        XCTAssertEqual(try DemoArtifacts.comparePixels(current, golden: golden),
                       .init(count: 2, total: 2, maximum: 251))
        XCTAssertThrowsError(try DemoArtifacts.comparePixels(Data(), golden: Data()))
        XCTAssertThrowsError(try DemoArtifacts.comparePixels(Data([0, 1, 2]), golden: Data([0, 1, 2])))
        XCTAssertThrowsError(try DemoArtifacts.comparePixels(Data([0, 1, 2, 3]), golden: Data(repeating: 0, count: 8))) {
            XCTAssertEqual(String(describing: $0), "Unable to read snapshot pixels")
        }
    }

    func testDisassemblyUsesCompiledDocumentAndLimitsOutput() throws {
        let document = try LoomCompiler.compile("state v = \"preview\"\nText(v)")
        let bytes = document.encoded()
        let version = UInt16(bytes[4]) | UInt16(bytes[5]) << 8
        let listing = DemoArtifacts.disassembly(document, bytes: bytes)
        XCTAssertTrue(listing.hasPrefix("LOOM v\(version) · \(bytes.count) bytes\n"))
        XCTAssertTrue(listing.contains("\(document.nodes.count) nodes · \(document.exprs.count) expressions · \(document.actions.count) actions"))
        XCTAssertFalse(document.exprs.isEmpty)
        XCTAssertTrue(listing.contains("expression #0"))

        let large = Document(exprs: (0..<151).map { _ in Expr(code: [.push(.null)]) },
                             actions: (0..<101).map { _ in Action(ops: []) })
        let trimmed = DemoArtifacts.disassembly(large, bytes: Data())
        XCTAssertTrue(trimmed.contains("expression #149\n"))
        XCTAssertFalse(trimmed.contains("expression #150\n"))
        XCTAssertTrue(trimmed.contains("action #99\n"))
        XCTAssertFalse(trimmed.contains("action #100\n"))
        XCTAssertTrue(trimmed.contains("Showing the first 150 expressions and 100 actions"))
    }

    func testDisassemblySupportsSlicedData() throws {
        let document = try LoomCompiler.compile("Text(\"a\")")
        let raw = document.encoded()
        let expected = DemoArtifacts.disassembly(document, bytes: raw)
        let offsetTwo = Data([0, 0] + raw)[2...]
        let offsetSix = Data([0, 0, 0, 0, 0, 0] + raw)[6...]
        XCTAssertEqual(DemoArtifacts.disassembly(document, bytes: offsetTwo), expected)
        XCTAssertEqual(DemoArtifacts.disassembly(document, bytes: offsetSix), expected)
    }

    func testFixtureJSONUsesRealDecoderAndRejectsInvalidOrOversizedValues() throws {
        XCTAssertEqual(try DemoArtifacts.value("{\"a\":1,\"b\":[true,null]}"), .record(["a": .int(1), "b": .list([.bool(true), .null])]))
        XCTAssertThrowsError(try DemoArtifacts.value("{\"a\":")) {
            XCTAssertEqual(String(describing: $0), "Invalid fixture JSON")
        }
        XCTAssertThrowsError(try DemoArtifacts.value("\"" + String(repeating: "x", count: 1 << 20) + "\""))
    }
}
