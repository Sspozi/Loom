#if os(Windows) && LOOM_PLATFORM_SERVICES
import PlatformServices
import WinSDK
import XCTest
@testable import WindowsClipboard

final class CursorTests: XCTestCase {
    private var level: Int32 {
        _ = ShowCursor(true)
        return ShowCursor(false)
    }

    func testTheCursorIsHiddenOnceUntilTheLastUnhide() {
        let visible = level
        let cursor = WindowsPlatform(FakeOwner()).cursor
        cursor.unhide()
        XCTAssertEqual(level, visible)
        cursor.hide()
        XCTAssertEqual(level, visible - 1)
        cursor.hide()
        cursor.set(.pointingHand)
        cursor.push(.crosshair)
        cursor.pop()
        cursor.unhide()
        XCTAssertEqual(level, visible - 1)
        cursor.unhide()
        XCTAssertEqual(level, visible)
    }

    func testAHiddenCursorComesBackWithItsPlatform() {
        let visible = level
        do {
            let cursor = WindowsPlatform(FakeOwner()).cursor
            cursor.hide()
            XCTAssertEqual(level, visible - 1)
        }
        XCTAssertEqual(level, visible)
    }
}
#endif
