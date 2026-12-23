import CLoomHost
import XCTest
@testable import LoomDesktop

final class CursorNameTests: XCTestCase {
    func testEveryNameOfTheLanguageHasACursorOfItsOwn() {
        let names = ["arrow", "pointingHand", "iBeam", "iBeamVertical", "crosshair", "openHand", "closedHand", "resizeLeftRight", "resizeUpDown", "resizeLeft",
                     "resizeRight", "resizeUp", "resizeDown", "operationNotAllowed", "dragCopy", "dragLink", "contextualMenu"]
        XCTAssertEqual(Set(names.map(CursorName.kind)).count, names.count)
    }

    func testAnUnknownNameIsTheArrow() {
        XCTAssertEqual(CursorName.kind("telepathy"), UInt32(LOOM_CURSOR_ARROW))
        XCTAssertEqual(CursorName.kind(""), UInt32(LOOM_CURSOR_ARROW))
    }

    func testShortNamesStillWork() {
        XCTAssertEqual(CursorName.kind("hand"), CursorName.kind("pointingHand"))
        XCTAssertEqual(CursorName.kind("text"), CursorName.kind("iBeam"))
        XCTAssertEqual(CursorName.kind("ew"), CursorName.kind("resizeLeftRight"))
    }
}
