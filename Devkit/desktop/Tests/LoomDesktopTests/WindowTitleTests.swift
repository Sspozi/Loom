import LoomCompiler
import LoomCore
import XCTest
@testable import LoomDesktop

final class WindowTitleTests: XCTestCase {
    func testTheWindowTakesTheTitleOfTheScreenThatIsShown() throws {
        let retitle = Desktop.retitle
        defer { (Desktop.screen, Desktop.retitle) = (nil, retitle) }
        Desktop.screen = nil
        var titles: [String] = []
        Desktop.retitle = { titles.append($0) }
        func screen(_ title: String) throws -> Screen {
            try Screen(document: LoomCompiler.compile("Text(\"\")"), title: title, size: CGSize(width: 100, height: 100), state: [:])
        }
        let list = try screen("List"), page = try screen("Page")
        Desktop.screen = list
        XCTAssertEqual(titles, [])
        Desktop.screen = page
        Desktop.screen = page
        Desktop.screen = list
        XCTAssertEqual(titles, ["Page", "List"])
    }
}
