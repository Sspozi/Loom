import XCTest
@testable import LoomUI

final class ModalOverlayLifecycleTests: XCTestCase {
    private typealias Lifecycle = ModalOverlayLifecycle<Int>

    func testOwnedOverlayAttachesBeforeObservingAndRoutesWindowEvents() {
        let frameChanges = expectation(description: "Initial frame, resize and move")
        frameChanges.expectedFulfillmentCount = 3
        let dismissals = expectation(description: "Main and source closing")
        dismissals.expectedFulfillmentCount = 2
        var attached = false
        var events: [Lifecycle.Event] = []
        var windows: [String] = []
        var handlers: [@Sendable () -> Void] = []

        _ = Lifecycle.startOwned(
            main: "main",
            source: "source",
            updateFrame: { frameChanges.fulfill() },
            attach: { attached = true },
            dismiss: { dismissals.fulfill() },
            observe: { event, window, handler in
                XCTAssertTrue(attached)
                events.append(event)
                windows.append(window)
                handlers.append(handler)
                return handlers.count
            }
        )

        XCTAssertEqual(events, [.resize, .move, .close, .close])
        XCTAssertEqual(windows, ["main", "main", "main", "source"])
        handlers.prefix(2).forEach { $0() }
        wait(for: [frameChanges], timeout: 0)
        handlers.dropFirst(2).forEach { $0() }
        wait(for: [dismissals], timeout: 0)
    }

    func testOwnedOverlayUpdatesFrameBeforeAttachForMatchingWindowRoles() {
        let initialFrame = expectation(description: "Initial frame")
        var closingWindows: [Int] = []

        _ = Lifecycle.startOwned(
            main: 1,
            source: 1,
            updateFrame: { initialFrame.fulfill() },
            attach: { wait(for: [initialFrame], timeout: 0) },
            dismiss: { XCTFail("Starting the overlay should not dismiss it") },
            observe: { event, window, _ in
                if event == .close { closingWindows.append(window) }
                return window
            }
        )

        XCTAssertEqual(closingWindows, [1, 1])
    }

    func testOwnedOverlaySamplesKeyBeforeDetachingAndRestoresSourceAfterCleanup() {
        let lifecycle = Lifecycle.owned([1, 2])
        var steps: [String] = []

        lifecycle.finish(
            isKey: {
                steps.append("key")
                return true
            },
            detach: { steps.append("detach") },
            hide: { steps.append("hide") },
            removeObserver: { steps.append("remove \($0)") },
            source: {
                steps.append("source")
                return 42
            },
            isVisible: {
                steps.append("visible \($0)")
                return true
            },
            makeKey: { steps.append("restore \($0)") }
        )

        XCTAssertEqual(steps, ["key", "detach", "hide", "remove 1", "remove 2", "source", "visible 42", "restore 42"])
    }

    func testOwnedOverlaySkipsFocusForNonKeyMissingOrHiddenSource() {
        let lifecycle = Lifecycle.owned([])

        for (isKey, source) in [(false, 1 as Int?), (true, nil), (true, 2)] {
            lifecycle.finish(
                isKey: { isKey },
                detach: {},
                hide: {},
                removeObserver: { _ in XCTFail("There are no observers") },
                source: {
                    XCTAssertTrue(isKey)
                    return source
                },
                isVisible: {
                    XCTAssertEqual($0, 2)
                    return false
                },
                makeKey: { _ in XCTFail("The source cannot take focus") }
            )
        }
    }

    func testHostedOverlayOnlyRemovesHostObserver() {
        var removals = 0
        let lifecycle = Lifecycle.hosted { removals += 1 }

        lifecycle.finish(
            isKey: {
                XCTFail("Hosted overlays leave key-window status to the host")
                return false
            },
            detach: { XCTFail("The host owns attachment") },
            hide: { XCTFail("The host owns visibility") },
            removeObserver: { _ in XCTFail("The host owns observers") },
            source: {
                XCTFail("The host owns focus")
                return nil as Int?
            },
            isVisible: { _ in
                XCTFail("The host owns visibility")
                return false
            },
            makeKey: { _ in XCTFail("The host owns focus") }
        )

        XCTAssertEqual(removals, 1)
    }
}
