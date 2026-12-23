import XCTest
@testable import LoomTools

final class EditorBrowserModelTests: XCTestCase {
    private struct Item: EditorBrowserEntry {
        let title: String
        let subtitle: String
        let section: String
    }

    func testFilteringKeepsMatchingRowsAndRestoresCollapsedGroups() {
        var model = EditorBrowserModel(items: [
            Item(title: "Alpha", subtitle: "", section: "Tools"),
            Item(title: "Beta", subtitle: "First", section: "Tools")
        ])
        let all = model.applySearchFilter("tools")
        XCTAssertEqual(all.count, "2/2")
        XCTAssertFalse(all.reload)
        XCTAssertFalse(model.applySearchFilter("").reload)
        model.toggle("Tools")
        XCTAssertEqual(model.rows, [.header("Tools", 2)])
        XCTAssertTrue(model.applySearchFilter("TOOLS").reload)
        XCTAssertEqual(model.row(of: 1), 2)
        XCTAssertEqual(model.applySearchFilter("AL").count, "1/2")
        XCTAssertEqual(model.rows, [.header("Tools", 1), .item(0)])
        XCTAssertFalse(model.applySearchFilter("Alp").reload)
        XCTAssertFalse(model.applySearchFilter("ALP").reload)
        XCTAssertEqual(model.filterQuery, "ALP")
        XCTAssertTrue(model.applySearchFilter("first").reload)
        XCTAssertEqual(model.rows, [.header("Tools", 1), .item(1)])
        XCTAssertEqual(model.applySearchFilter("first ").count, "0/2")
        XCTAssertTrue(model.showsEmptySearch)
        XCTAssertEqual(model.applySearchFilter("").count, "2")
        XCTAssertEqual(model.rows, [.header("Tools", 2)])
        XCTAssertNil(model.row(of: 0))
    }

    func testACollapsedSectionIsOpenWhileAFilterShowsItsItems() {
        var model = EditorBrowserModel(items: [Item(title: "Alpha", subtitle: "", section: "Tools")])
        XCTAssertTrue(model.clickHeader("Tools"))
        XCTAssertTrue(model.isCollapsed("Tools"))
        _ = model.applySearchFilter("al")
        XCTAssertEqual(model.rows, [.header("Tools", 1), .item(0)])
        XCTAssertFalse(model.isCollapsed("Tools"))
        XCTAssertFalse(model.clickHeader("Tools"))
        _ = model.applySearchFilter("")
        XCTAssertTrue(model.isCollapsed("Tools"))
        XCTAssertEqual(model.rows, [.header("Tools", 1)])
    }
}
