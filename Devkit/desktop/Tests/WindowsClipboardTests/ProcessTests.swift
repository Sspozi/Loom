#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class ProcessTests: XCTestCase {
    private let shell = HostProcessShell()

    private func open(style: Int32, extended: Int32 = 0) throws -> HWND {
        let name = Array("STATIC".utf16) + [0]
        let window = CreateWindowExW(DWORD(extended | WS_EX_NOACTIVATE), name, name, DWORD(bitPattern: style), -4000, -4000, 80, 80, nil, nil, nil, nil)
        let opened = try XCTUnwrap(window)
        addTeardownBlock { DestroyWindow(opened) }
        return opened
    }

    private func record(_ window: HWND) throws -> WindowsWindowRecord {
        let handle = UInt(bitPattern: window)
        return try XCTUnwrap(shell.windows(of: shell.currentProcessIdentifier).first { $0.handle == handle })
    }

    func testTheCurrentProcessIsRunning() throws {
        let workspace = WindowsPlatform(FakeOwner()).workspace
        let current = try XCTUnwrap(workspace.runningApplication(processIdentifier: shell.currentProcessIdentifier))
        XCTAssertTrue(current.isCurrent)
        XCTAssertFalse(current.isTerminated)
        XCTAssertFalse(try XCTUnwrap(current.localizedName).isEmpty)
        for missing in [Int32(-1), 0, .max] { XCTAssertNil(workspace.runningApplication(processIdentifier: missing)) }
    }

    func testAWindowIsDescribedAsItIs() throws {
        let plain = try open(style: Int32(bitPattern: UInt32(WS_POPUP)))
        XCTAssertFalse(try record(plain).isVisible)
        ShowWindow(plain, SW_SHOWNOACTIVATE)
        let shown = try record(plain)
        XCTAssertTrue(shown.isVisible && shown.isEnabled && shown.isTopLevel && shown.isLastActive)
        XCTAssertFalse(shown.isToolWindow || shown.isMinimized || shown.isCloaked)
        XCTAssertNil(shown.displayName)
        EnableWindow(plain, false)
        XCTAssertFalse(try record(plain).isEnabled)
        ShowWindow(plain, SW_SHOWMINNOACTIVE)
        XCTAssertTrue(try record(plain).isMinimized)
        XCTAssertTrue(shell.restore(UInt(bitPattern: plain)))
        WindowsPlatform.drain()
        XCTAssertFalse(try record(plain).isMinimized)
        XCTAssertTrue(try record(open(style: Int32(bitPattern: UInt32(WS_POPUP)), extended: WS_EX_TOOLWINDOW)).isToolWindow)
    }

    func testAClosedWindowIsNeitherRestoredNorFocused() throws {
        let window = try open(style: Int32(bitPattern: UInt32(WS_POPUP)))
        let handle = UInt(bitPattern: window)
        DestroyWindow(window)
        XCTAssertFalse(shell.restore(handle) || shell.focus(handle))
        XCTAssertFalse(shell.windows(of: shell.currentProcessIdentifier).contains { $0.handle == handle })
    }

    func testTheForegroundWindowBelongsToARunningProgram() throws {
        guard let window = shell.foregroundWindow() else { throw XCTSkip("Nothing is in front") }
        XCTAssertNotNil(shell.process(window.processIdentifier))
        XCTAssertTrue(window.isTopLevel)
    }
}
#endif
