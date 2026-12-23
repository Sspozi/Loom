import XCTest
@testable import LoomCompiler

final class DocsExampleTests: XCTestCase {
    func testHostingPagesResolveByExactName() throws {
        let hosting = try XCTUnwrap(LoomDocs.page("hosting"))
        XCTAssertNotEqual(hosting, try XCTUnwrap(LoomDocs.page("hosting-windows")))
        XCTAssertNil(LoomDocs.page("../Docs/hosting"))
    }

    func testStateGuideClockExampleUsesUnixSeconds() throws {
        let page = try XCTUnwrap(LoomDocs.page("state"))
        XCTAssertTrue(page.contains("Text(formatDate(now, \"time\"))"))
        XCTAssertFalse(page.contains("formatDate(now / 1000"))
    }
}
