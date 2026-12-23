@testable import LoomCompiler
@testable import LoomCore
import XCTest

final class IconCatalogFileTests: XCTestCase {
    private func file(_ bytes: [UInt8]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".lvt")
        try Data(bytes).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func icon() throws -> LoomVector { try LoomSVG.compile(#"<svg width="9" height="7"><path d="M0 0H9V7Z"/></svg>"#).vector }

    func testAPackedSetIsReadFromAFile() throws {
        let set = try LoomIconCatalog(file: file(LoomVectorTable.encode([("gear", try icon()), ("bell", try icon())])))
        XCTAssertEqual(set.names, ["bell", "gear"])
        XCTAssertEqual(set.vector(named: "gear")?.size, CGSize(width: 9, height: 7))
        XCTAssertNil(set.vector(named: "theme:gear"))
    }

    func testAFileThatIsNoSetOrTooLargeIsRefused() throws {
        XCTAssertThrowsError(try LoomIconCatalog(file: file([]))) { XCTAssertTrue($0 is LoomVectorTable.FormatError) }
        XCTAssertThrowsError(try LoomIconCatalog(file: file(Array("<svg/>".utf8)))) { XCTAssertTrue($0 is LoomVectorTable.FormatError) }
        XCTAssertThrowsError(try LoomIconCatalog(file: file([UInt8](repeating: 0, count: LoomVectorTable.maxIconSetBytes + 9)))) {
            XCTAssertTrue($0 is LoomIconCatalog.FormatError)
        }
        XCTAssertThrowsError(try LoomIconCatalog(file: URL(fileURLWithPath: "/nowhere/icons.lvt")))
    }

    func testEverySetHasItsOwnIdentity() throws {
        let url = try file(LoomVectorTable.encode([("gear", try icon())]))
        XCTAssertNotEqual(try LoomIconCatalog(file: url).identity, try LoomIconCatalog(file: url).identity)
    }
}
