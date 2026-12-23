import XCTest
import LoomCore
@testable import LoomUI

final class ModalClosingTests: XCTestCase {
    private final class Window {}
    private final class Overlay {}

    private final class Sheet: ModalDismissing {
        weak var window: Window?
        var isClosing = false
        var blocksInput: Bool { !isClosing && !passive }
        var dimAlpha: CGFloat? { nil }
        let key: String?
        let isClosable: Bool
        let overlayPresentation: Overlay?
        let passive: Bool
        var onClose: () -> Void = {}

        init(_ window: Window?, key: String? = nil, closable: Bool = true, overlay: Overlay? = nil, passive: Bool = false) {
            self.window = window
            self.key = key
            isClosable = closable
            overlayPresentation = overlay
            self.passive = passive
        }

        func isPresented(in window: Window) -> Bool { self.window === window }

        func close() {
            isClosing = true
            window = nil
            onClose()
        }
    }

    private let window = Window()
    private let other = Window()

    private func stack(_ sheets: [Sheet]) -> ModalStack<Sheet> {
        var stack = ModalStack<Sheet>()
        sheets.forEach { stack.push($0) }
        return stack
    }

    private func same(_ found: some Sequence<Sheet>, _ expected: [Sheet], line: UInt = #line) {
        XCTAssertEqual(found.map(ObjectIdentifier.init), expected.map(ObjectIdentifier.init), line: line)
    }

    func testAKeyReplacesOnlyItsOwnModalsOfTheSameWindow() {
        let overlay = Overlay()
        let sheets = [Sheet(window, key: "a"), Sheet(window, key: "b"), Sheet(other, key: "a"), Sheet(window, key: "a", overlay: overlay), Sheet(window), Sheet(window, key: "a")]
        let stack = stack(sheets)
        same(stack.replaced(by: "a", in: window, overlay: nil), [sheets[0], sheets[5]])
        same(stack.replaced(by: "a", in: window, overlay: overlay), [])
        same(stack.replaced(by: nil, in: window, overlay: nil), [])
        same(stack.replaced(by: "c", in: window, overlay: nil), [])
    }

    func testClosingAllSkipsLockedModalsAndOtherWindows() {
        let sheets = [Sheet(window), Sheet(window, closable: false), Sheet(other)]
        let stack = stack(sheets)
        same(stack.closable(in: window), [sheets[0]])
        same(stack.closable(in: nil), [sheets[0], sheets[2]])
    }

    func testAModalThatLeavesWhileOthersCloseIsNotClosedAgain() {
        let first = Sheet(window), second = Sheet(window)
        let stack = stack([first, second])
        first.onClose = { second.window = nil }
        var closed: [ObjectIdentifier] = []
        for sheet in stack.closable(in: window) {
            closed.append(ObjectIdentifier(sheet))
            sheet.close()
        }
        XCTAssertEqual(closed, [ObjectIdentifier(first)])
    }

    func testAnOverlayFindsItsModalsAndOnlyActiveOnesBlockInput() {
        let overlay = Overlay()
        let sheets = [Sheet(window, overlay: overlay), Sheet(window), Sheet(other, overlay: Overlay()), Sheet(other, passive: true)]
        let stack = stack(sheets)
        same(stack.presented(over: overlay), [sheets[0]])
        XCTAssertTrue(stack.blocksInput(in: window))
        XCTAssertTrue(stack.blocksInput(in: other))
        sheets[2].isClosing = true
        XCTAssertFalse(stack.blocksInput(in: other))
    }

    func testEachWayToCloseEndsInItsOwnStep() {
        let target = CGRect(x: 1, y: 2, width: 3, height: 4)
        XCTAssertEqual(ModalClosing(.after(0), hasLayer: true), .now)
        XCTAssertEqual(ModalClosing(.after(0.3), hasLayer: false), .later(0.3))
        XCTAssertEqual(ModalClosing(.common, hasLayer: true), .fade(flight: nil))
        XCTAssertEqual(ModalClosing(.withoutMorph, hasLayer: true), .fade(flight: nil))
        XCTAssertEqual(ModalClosing(.flight(to: target), hasLayer: true), .fade(flight: target))
        for request in [ModalClosing.Request.common, .withoutMorph, .flight(to: target)] {
            XCTAssertEqual(ModalClosing(request, hasLayer: false), .now)
        }
    }

    func testContentLeavesOnlyBorrowedContainers() {
        XCTAssertTrue(ModalClosing.dropsContent(anchored: true, preservesFocus: false, isInside: true))
        XCTAssertTrue(ModalClosing.dropsContent(anchored: false, preservesFocus: true, isInside: true))
        XCTAssertFalse(ModalClosing.dropsContent(anchored: false, preservesFocus: false, isInside: true))
        XCTAssertFalse(ModalClosing.dropsContent(anchored: true, preservesFocus: true, isInside: false))
    }

    func testALiveLandingNeitherDimsNorFades() {
        let live = ModalMorphClosing(landsLive: true), still = ModalMorphClosing(landsLive: false)
        XCTAssertNil(live.dimDuration)
        XCTAssertNil(live.fadeDuration)
        XCTAssertTrue(live.startsWhereOpeningIs)
        XCTAssertEqual(still.dimDuration, 0.4)
        XCTAssertEqual(still.fadeDuration, 0.15)
        XCTAssertFalse(still.startsWhereOpeningIs)
    }

    private let bounds = CGSize(width: 400, height: 300)

    private func resize(_ place: ModalResize.Place, bordered: Bool = false) -> ModalResize {
        ModalResize(content: CGSize(width: 100, height: 50), bordered: bordered, footerHeight: 10, place: place)
    }

    func testResizingMovesToTheCentreAndKeepsAnEqualFrame() {
        let centre = CGRect(x: 150, y: 125, width: 100, height: 50)
        let layout = ModalContainerLayout(container: centre, bordered: false, footerHeight: 10)
        let resize = resize(.centered)
        XCTAssertEqual(resize.outcome(from: .zero, in: bounds, animated: true, morphing: false, anchor: { _ in nil }), .move(layout, duration: 0.2))
        XCTAssertEqual(resize.outcome(from: .zero, in: bounds, animated: true, morphing: true, anchor: { _ in nil }), .move(layout, duration: nil))
        XCTAssertEqual(resize.outcome(from: .zero, in: bounds, animated: false, morphing: false, anchor: { _ in nil }), .move(layout, duration: nil))
        XCTAssertEqual(resize.outcome(from: centre, in: bounds, animated: true, morphing: false, anchor: { _ in nil }), .keep)
    }

    func testAnAnchorIsAskedForTheOuterSizeAndClosesWhenItIsGone() {
        var asked: [CGSize] = []
        let frame = CGRect(x: 5, y: 6, width: 102, height: 52)
        let resize = resize(.anchored, bordered: true)
        XCTAssertEqual(resize.outcome(from: .zero, in: bounds, animated: false, morphing: false) { asked.append($0); return frame },
                       .move(ModalContainerLayout(container: frame, bordered: true, footerHeight: 10), duration: nil))
        XCTAssertEqual(asked, [CGSize(width: 102, height: 52)])
        XCTAssertEqual(resize.outcome(from: frame, in: bounds, animated: true, morphing: false, anchor: { _ in nil }), .dismiss)
    }

    func testASheetSticksToItsEdge() {
        let sheet = ModalContainerLayout.sheet(CGSize(width: 100, height: 50), in: bounds, edge: "bottom")
        XCTAssertNotEqual(sheet, ModalContainerLayout.centered(CGSize(width: 100, height: 50), in: bounds))
        XCTAssertEqual(resize(.sheet(edge: "bottom")).outcome(from: .zero, in: bounds, animated: false, morphing: false, anchor: { _ in XCTFail(); return nil }),
                       .move(ModalContainerLayout(container: sheet, bordered: false, footerHeight: 10), duration: nil))
    }
}
