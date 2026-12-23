import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class AttributedTextDocumentTests: XCTestCase {
    func testTheDocumentHasTheSlotsItsViewWrites() {
        XCTAssertEqual(LoomAttributedTextDocument.document.state.map(\.name), ["content", "smooth", "role"])
    }

    func testAnEventNamesALinkOfTheText() {
        func link(_ event: String, _ arguments: [Value]) -> Int? { LoomAttributedTextDocument.link(event: event, arguments: arguments, count: 2) }
        XCTAssertEqual(link("attributedTextLink", [.string("1")]), 1)
        XCTAssertNil(link("attributedTextLink", [.string("2")]))
        XCTAssertNil(link("attributedTextLink", [.string("-1")]))
        XCTAssertNil(link("attributedTextLink", [.string("x")]))
        XCTAssertNil(link("attributedTextLink", []))
        XCTAssertNil(link("other", [.string("1")]))
    }

    func testOnlyHandledLinksGiveTheTextARole() {
        XCTAssertTrue(LoomAttributedTextDocument.hasLinks(isHandled: true, count: 1))
        XCTAssertFalse(LoomAttributedTextDocument.hasLinks(isHandled: false, count: 1))
        XCTAssertFalse(LoomAttributedTextDocument.hasLinks(isHandled: true, count: 0))
        XCTAssertEqual(LoomAttributedTextDocument.role(hasLinks: true), .string(""))
        XCTAssertEqual(LoomAttributedTextDocument.role(hasLinks: false), .string("none"))
    }

    func testTheInkHasRoomAndFontsAreSmoothedAtOnePixelPerPoint() {
        XCTAssertEqual(LoomAttributedTextDocument.frame(in: CGRect(x: 0, y: 0, width: 50, height: 20)), CGRect(x: -2, y: -3, width: 54, height: 26))
        XCTAssertEqual(LoomAttributedTextDocument.smoothing(scale: 1), .bool(true))
        XCTAssertEqual(LoomAttributedTextDocument.smoothing(scale: 2), .bool(false))
    }
}
