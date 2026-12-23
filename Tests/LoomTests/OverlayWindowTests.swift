import Foundation
import LoomCore
import XCTest

final class OverlayWindowTests: XCTestCase {
    private final class Window: OverlayWindowHost {
        var contentView: View? {
            didSet {
                oldValue?.window = nil
                contentView?.window = self
            }
        }
        var events: [String] = []
        weak var target: Window?

        func disableScreenUpdatesUntilFlush() { events.append("defer") }
        func orderFrontRegardless() { events.append("front") }
        func orderOverlay(above window: Window) {
            target = window
            events.append("above")
        }
        func takeOverlayKey() { events.append("key") }
    }

    private final class View: LoomHost {
        var bounds = CGRect.zero
        var isHidden = false
        var childHosts: [LoomHost] { subviews }
        var frame = CGRect.zero
        weak var window: Window?
        weak var superview: View?
        var subviews: [View] = []

        func overlayPlaceholder() -> View {
            let view = View()
            view.frame = frame
            return view
        }

        func removeFromSuperview() {
            superview?.subviews.removeAll { $0 === self }
            superview = nil
        }

        func attachToOverlay(_ view: View) {
            view.removeFromSuperview()
            subviews.append(view)
            view.superview = self
        }

        func restoreFromOverlay(_ view: View, above sibling: View?) {
            view.removeFromSuperview()
            let index = sibling.flatMap { sibling in subviews.firstIndex { $0 === sibling } }
            subviews.insert(view, at: index.map { $0 + 1 } ?? 0)
            view.superview = self
        }
    }

    private let overlay = OverlayPresentation(
        content: View(), window: Window(),
        parent: \.superview, children: \.subviews, owner: \.window,
        placeholder: { $0.overlayPlaceholder() },
        attach: { view, host in host.attachToOverlay(view) },
        restore: { view, home, sibling in home.restoreFromOverlay(view, above: sibling) }
    )
    private let frame = CGRect(x: 2, y: 6, width: 10, height: 20)

    func testOrderingAndTakingKeyAreIndependent() {
        let target = Window()
        overlay.show(above: nil, takesKey: false)
        XCTAssertEqual(overlay.window.events, ["defer", "front"])
        overlay.window.events = []
        overlay.show(above: target, takesKey: false)
        XCTAssertEqual(overlay.window.events, ["defer", "above"])
        overlay.window.events = []
        overlay.show(above: nil, takesKey: true)
        XCTAssertEqual(overlay.window.events, ["defer", "front", "key"])
        overlay.window.events = []
        overlay.show(above: target, takesKey: true)
        XCTAssertTrue(overlay.window.target === target)
        XCTAssertEqual(overlay.window.events, ["defer", "above", "key"])
    }

    func testWindowContentLeavesOnePlaceholderUntilReturned() throws {
        let window = Window(), view = View()
        view.frame = frame
        window.contentView = view
        overlay.borrow(view, at: .zero)
        let placeholder = try XCTUnwrap(window.contentView)
        XCTAssertFalse(placeholder === view)
        XCTAssertEqual(placeholder.frame, frame)
        overlay.borrow(view, at: frame)
        XCTAssertTrue(window.contentView === placeholder)
        XCTAssertEqual(overlay.content.subviews.count, 1)
        overlay.giveBack(view)
        XCTAssertTrue(window.contentView === view)
        XCTAssertTrue(overlay.content.subviews.isEmpty)
        XCTAssertEqual(window.events, ["defer"])
    }

    func testChildRestoresOriginalFrameAndOrderWithoutReplacingWindowContent() {
        let window = Window(), home = View(), first = View(), child = View()
        window.contentView = home
        home.attachToOverlay(first)
        home.attachToOverlay(child)
        child.window = window
        child.frame = frame
        overlay.borrow(child, at: .zero)
        XCTAssertTrue(window.contentView === home)
        XCTAssertEqual(child.frame, .zero)
        overlay.borrow(child, at: CGRect(x: 5, y: 8, width: 23, height: 34))
        overlay.borrow(first, at: .zero)
        overlay.borrow(child, at: .zero)
        XCTAssertTrue(overlay.content.subviews.first === child)
        XCTAssertTrue(overlay.lastFirst.first === first)
        for view in overlay.lastFirst { overlay.giveBack(view) }
        XCTAssertTrue(home.subviews.first === first)
        XCTAssertTrue(home.subviews.last === child)
        XCTAssertEqual(child.frame, frame)
        XCTAssertTrue(window.events.isEmpty)
    }

    func testReleaseAndReturningAnOrphanOnlyDetachOutstandingLoans() {
        let home = View(), view = View()
        overlay.borrow(view, at: frame)
        overlay.giveBack(view)
        XCTAssertNil(view.superview)
        home.attachToOverlay(view)
        overlay.borrow(view, at: .zero)
        overlay.release(view)
        XCTAssertNil(view.superview)
        home.attachToOverlay(view)
        overlay.giveBack(view)
        overlay.release(view)
        XCTAssertTrue(view.superview === home)
        XCTAssertEqual(view.frame, .zero)
    }
}
