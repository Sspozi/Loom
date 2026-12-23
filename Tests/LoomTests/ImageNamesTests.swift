@testable import LoomCompiler
@testable import LoomCore
import XCTest

final class ImageNamesTests: XCTestCase {
    func testADocumentNamesThePicturesOfEveryBranchOnce() throws {
        let document = try LoomCompiler.compile("""
        state open = false
        state icon = "dynamic"
        VStack {
            Image("second")
            if open { Image("hidden") }
            Image(icon)
            Image("first").checkmark("tick")
            Image("second")
            Image("")
        }
        """)
        XCTAssertEqual(Set(document.constantImageNames), ["second", "hidden", "first", "tick"])
        XCTAssertEqual(document.constantImageNames.count, 4)
        XCTAssertEqual(document.constantImageNames.first, "second")
    }

    func testADocumentWithoutPicturesNamesNone() throws {
        XCTAssertEqual(try LoomCompiler.compile("Text(\"image\")").constantImageNames, [])
    }
}
