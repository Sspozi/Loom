import LoomCore
@testable import LoomUI
import XCTest

final class MediaScrollStackTests: XCTestCase {
    private final class View {
        let name: String
        let isRaised: Bool
        let isAbove: Bool

        init(_ name: String, isRaised: Bool = false, isAbove: Bool = false) {
            self.name = name
            self.isRaised = isRaised
            self.isAbove = isAbove
        }
    }

    private final class Document: LoomMediaStackHost {
        let stack = LoomMediaScrollStack()
        var stackedItems: [View] = []
        var raisedItem: View?
        var overlayItem: View?
        private(set) var placements = 0

        var names: [String] { stackedItems.map(\.name) }

        func holds(_ item: View) -> Bool { stackedItems.contains { $0 === item } }
        func isRaised(_ item: View) -> Bool { item.isRaised }
        func isAbove(_ item: View) -> Bool { item.isAbove }

        func place(_ item: View, below ceiling: View?) {
            placements += 1
            let isNew = !holds(item)
            stackedItems.removeAll { $0 === item }
            let index = stackedItems.firstIndex { $0 === ceiling } ?? stackedItems.count
            stackedItems.insert(item, at: index)
            if isNew { stack.added(item, to: self) }
        }

        func add(_ item: View) { place(item, below: nil) }
        func add(media name: String) { stack.add(media: View(name), to: self) }
    }

    func testMediaIsAddedUnderTheRaisedContentAndTheOverlay() {
        let document = Document()
        document.add(media: "first")
        XCTAssertEqual(document.names, ["first"])

        let overlay = View("overlay")
        document.overlayItem = overlay
        document.add(media: "early")
        XCTAssertEqual(document.names, ["first", "early"])
        document.add(overlay)
        document.add(media: "second")
        XCTAssertEqual(document.names, ["first", "early", "second", "overlay"])

        let raised = View("raised", isRaised: true)
        document.raisedItem = raised
        document.stack.raise(raised, in: document)
        document.add(media: "third")
        XCTAssertEqual(document.names, ["first", "early", "second", "third", "raised", "overlay"])
    }

    func testRaisedContentGoesUnderTheOverlayAndTheViewsAbove() {
        let document = Document()
        document.add(media: "media")
        document.add(View("above", isRaised: true, isAbove: true))
        let raised = View("raised", isRaised: true)
        document.raisedItem = raised
        document.stack.raise(raised, in: document)
        XCTAssertEqual(document.names, ["media", "raised", "above"])

        let bare = Document()
        bare.add(media: "media")
        bare.raisedItem = raised
        bare.stack.raise(raised, in: bare)
        XCTAssertEqual(bare.names, ["media", "raised"])
    }

    func testAViewAddedByOthersEndsUpUnderTheRaisedContent() {
        let document = Document()
        let raised = View("raised", isRaised: true), overlay = View("overlay")
        document.overlayItem = overlay
        document.add(overlay)
        document.raisedItem = raised
        document.stack.raise(raised, in: document)
        document.add(View("stranger"))
        XCTAssertEqual(document.names, ["stranger", "raised", "overlay"])
    }

    func testAnOverlayAddedOverAViewAboveMovesUnderIt() {
        let document = Document()
        document.add(View("above", isRaised: true, isAbove: true))
        let raised = View("raised", isRaised: true), overlay = View("overlay")
        document.raisedItem = raised
        document.stack.raise(raised, in: document)
        document.overlayItem = overlay
        document.add(overlay)
        XCTAssertEqual(document.names, ["raised", "overlay", "above"])
        document.add(View("stranger"))
        XCTAssertEqual(document.names, ["raised", "overlay", "above", "stranger"])
    }

    func testNothingMovesWithoutAnOverlayOrRaisedContent() {
        let document = Document()
        document.add(View("above", isRaised: true, isAbove: true))
        document.add(View("stranger"))
        XCTAssertEqual(document.names, ["above", "stranger"])
        XCTAssertEqual(document.placements, 2)
    }

    func testAddingMediaPlacesItOnce() {
        let document = Document()
        let overlay = View("overlay")
        document.overlayItem = overlay
        document.add(overlay)
        let before = document.placements
        document.add(media: "media")
        XCTAssertEqual(document.placements, before + 1)
    }
}
