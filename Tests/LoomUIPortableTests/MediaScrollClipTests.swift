import LoomCore
@testable import LoomUI
import XCTest

final class MediaScrollClipTests: XCTestCase {
    private final class Layer {
        let clips: CGRect?
        let parent: Layer?

        init(clips: CGRect? = nil, in parent: Layer? = nil) {
            self.clips = clips
            self.parent = parent
        }
    }

    private let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)

    private func mask(of scroll: Layer, upTo root: Layer?) -> CGRect? {
        LoomMediaScrollGeometry(above: scroll, upTo: root, parent: { $0.parent }, clips: { $0.clips }).visibleClipMask(in: bounds)
    }

    func testEveryClippingAncestorBelowTheRootNarrowsTheMask() {
        let window = Layer(clips: CGRect(x: 0, y: 0, width: 1, height: 1))
        let root = Layer(clips: CGRect(x: 0, y: 0, width: 150, height: 300), in: window)
        let plain = Layer(in: root)
        let card = Layer(clips: CGRect(x: 20, y: 30, width: 400, height: 40), in: plain)
        XCTAssertEqual(mask(of: Layer(in: card), upTo: window), CGRect(x: 20, y: 30, width: 130, height: 40))
        XCTAssertEqual(mask(of: Layer(in: card), upTo: root), CGRect(x: 20, y: 30, width: 400, height: 40))
        XCTAssertEqual(mask(of: Layer(in: card), upTo: nil), .zero, "without a root the walk reaches the window")
    }

    func testTheScrollItselfAndCoveringAncestorsNeedNoMask() {
        let root = Layer()
        XCTAssertNil(mask(of: Layer(clips: CGRect(x: 0, y: 0, width: 5, height: 5), in: root), upTo: root))
        XCTAssertNil(mask(of: Layer(in: Layer(clips: bounds, in: root)), upTo: root))
        XCTAssertNil(mask(of: Layer(in: Layer(clips: bounds.insetBy(dx: -10, dy: -10), in: root)), upTo: root))
        XCTAssertNil(mask(of: Layer(), upTo: root), "a scroll without a parent is not clipped")
    }

    func testAContainerOutsideEveryAncestorIsHidden() {
        let root = Layer()
        let left = Layer(clips: CGRect(x: 0, y: 0, width: 50, height: 100), in: root)
        let right = Layer(clips: CGRect(x: 60, y: 0, width: 50, height: 100), in: left)
        XCTAssertEqual(mask(of: Layer(in: right), upTo: root), .zero)
    }
}
