import XCTest
@testable import LoomUI

final class ModalWindowRouteTests: XCTestCase {
    private typealias Route = ModalWindowRoute<Int, String, Int>

    func testPreservingFocusDoesNotResolveOrActivateAnotherWindow() {
        let route = Route(1, preserveFocus: true, inset: 2,
            custom: { _ in XCTFail(); return nil }, redirect: { _ in XCTFail(); return nil },
            resolveOverlay: { _ in XCTFail(); return nil }, overlayWindow: { _ in XCTFail(); return 0 },
            redirectParent: { _ in XCTFail(); return nil }, content: { "content\($0)" })
        XCTAssertEqual(route?.parent, "content1")
        XCTAssertNil(route?.overlay)
        XCTAssertEqual(route?.activate, false)
    }

    func testCustomTargetTakesPrecedenceIncludingItsInsetAndParent() {
        let route = Route(1, preserveFocus: false, inset: 2,
            custom: { _ in (4, "panel", 7, 8) }, redirect: { _ in XCTFail(); return nil },
            resolveOverlay: { _ in XCTFail(); return nil }, overlayWindow: { _ in XCTFail(); return 0 },
            redirectParent: { _ in XCTFail(); return nil }, content: { _ in XCTFail(); return nil })
        XCTAssertEqual(route?.window, 4)
        XCTAssertEqual(route?.parent, "panel")
        XCTAssertEqual(route?.inset, 7)
        XCTAssertEqual(route?.overlay, 8)
        XCTAssertEqual(route?.activate, true)
    }

    func testOverlayIsResolvedAfterRedirectAndSuppliesTheDestination() {
        let route = Route(1, preserveFocus: false, inset: 2,
            custom: { _ in nil }, redirect: { $0 + 10 }, resolveOverlay: { $0 + 100 },
            overlayWindow: { $0 + 1000 }, redirectParent: { "parent\($0)" }, content: { _ in XCTFail(); return nil })
        XCTAssertEqual(route?.window, 1111)
        XCTAssertEqual(route?.parent, "parent1111")
        XCTAssertEqual(route?.overlay, 111)
        XCTAssertEqual(route?.inset, 2)
    }

    func testNoParentRequiresTheSelectedWindowsContent() {
        func route(_ content: String?) -> Route? {
            Route(1, preserveFocus: false, inset: 0,
                custom: { _ in (2, nil, 3, nil) }, redirect: { _ in nil }, resolveOverlay: { _ in nil },
                overlayWindow: { $0 }, redirectParent: { _ in nil }, content: { $0 == 2 ? content : nil })
        }
        XCTAssertNil(route(nil))
        XCTAssertEqual(route("root")?.parent, "root")
    }
}
