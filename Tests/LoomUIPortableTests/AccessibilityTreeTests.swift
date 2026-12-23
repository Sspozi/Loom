import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class AccessibilityTreeTests: XCTestCase {
    private func part(_ view: String, _ prepare: (AccessibilityHostStub) -> Void = { _ in }, isOffered: Bool = true) throws -> LoomAccessibilityPart {
        let host = try AccessibilityHostStub("VStack { \(view).id(\"view\") }")
        prepare(host)
        return host.accessibilityPart(of: try host.element()) { isOffered }
    }

    func testAViewIsReadAsOneItemOrThroughItsChildren() throws {
        XCTAssertEqual(try part("Text(\"Hi\")"), .item(.staticText, holdsChildren: false))
        XCTAssertEqual(try part("Button(\"Send\") {}"), .item(.button, holdsChildren: false))
        XCTAssertEqual(try part("HStack { Text(\"Hi\") }"), .children)
        XCTAssertEqual(try part("HStack { Text(\"Hi\") }.accessibility(\"Row\", role: \"group\")"), .item(.group, holdsChildren: false))
        XCTAssertEqual(try part("HStack { Text(\"Hi\") }.accessibility(\"Row\", role: \"groupWithChildren\")"), .item(.group, holdsChildren: true))
        XCTAssertEqual(try part("HStack { Text(\"Hi\") }.accessibility(\"Row\", role: \"buttonWithChildren\")"), .item(.button, holdsChildren: true))
    }

    func testHiddenViewsAndRowsThatAreNotOfferedAreLeftOut() throws {
        XCTAssertEqual(try part("Text(\"Hi\").hidden(true)"), .nothing)
        XCTAssertEqual(try part("Text(\"Hi\").accessibility(\"\", role: \"none\")"), .nothing)
        XCTAssertEqual(try part("Text(\"Hi\")", isOffered: false), .nothing)
        XCTAssertEqual(try part("TextField(\"Name\", text: $name)", { $0.natives = ["view"] }, isOffered: false), .nothing)
    }

    func testASensitiveViewIsOnlyThereForAScreenReader() throws {
        let view = "Text(\"4 5 6\").accessibility(\"\", role: \"sensitive\")"
        XCTAssertEqual(try part(view), .nothing)
        XCTAssertEqual(try part(view) { $0.readsSensitive = true }, .item(.staticText, holdsChildren: false))
    }

    func testAControlWithItsOwnPartsComesBeforeItsNativeView() throws {
        let field = "TextField(\"Name\", text: $name)", segments = "Segments(titles: [\"One\", \"Two\"], binding: $pick)"
        XCTAssertEqual(try part(field), .item(.textField, holdsChildren: false))
        XCTAssertEqual(try part(field) { $0.natives = ["view"] }, .native)
        XCTAssertEqual(try part(field) { $0.natives = ["view"]; $0.ownParts = ["view"] }, .ownParts)
        XCTAssertEqual(try part(field, { $0.ownParts = ["view"] }, isOffered: false), .nothing)
        XCTAssertEqual(try part(segments), .item(.radioGroup, holdsChildren: false))
        XCTAssertEqual(try part(segments, { $0.ownParts = ["view"] }, isOffered: false), .ownParts)
        XCTAssertEqual(try part(segments + ".hidden(true)") { $0.ownParts = ["view"] }, .nothing)
    }

    func testOnlyAScrollViewThatCanMoveIsAScrollArea() throws {
        func list(_ axis: String, _ size: String, _ rest: String = "") throws -> LoomAccessibilityPart {
            try part("ScrollView(\(axis)) { Rect().frame(\(size)) }.frame(width: 100, height: 100)\(rest)")
        }
        XCTAssertEqual(try list("", "width: 10, height: 101"), .scrollArea)
        XCTAssertEqual(try list("", "width: 10, height: 100"), .children)
        XCTAssertEqual(try list(".horizontal", "width: 101, height: 10"), .scrollArea)
        XCTAssertEqual(try list(".horizontal", "width: 100, height: 10"), .children)
        XCTAssertEqual(try list("", "width: 10, height: 101", ".accessibility(\"Chats\", role: \"group\")"), .item(.group, holdsChildren: false))
        XCTAssertEqual(try part("Pager(selection: $pick) { Text(\"One\") Text(\"Two\") Text(\"Three\") }.frame(width: 100, height: 100)"), .pages)
    }

    private func moves(_ view: String, everywhere: Bool, isAttached: () -> Bool = { true }) throws -> [String: [CGFloat]] {
        let host = try AccessibilityHostStub("VStack { \(view) }"), row = try host.element("row")
        var moves: [String: [CGFloat]] = [:]
        LoomAccessibilityReveal.scroll(to: row, everywhere: everywhere, isAttached: isAttached) { scroll, distance in
            moves[scroll.style.id, default: []].append(distance)
            if scroll.kind == .hscroll { scroll.scrollOffset.x += distance } else { scroll.scrollOffset.y += distance }
        }
        return moves
    }

    private func row(above: Int, height: Int = 20, left: Int = 0, width: Int = 20) -> String {
        """
        ScrollView {
            VStack(spacing: 0, alignment: .leading) {
                Rect().frame(width: 10, height: 300)
                ScrollView {
                    VStack(spacing: 0, alignment: .leading) {
                        Rect().frame(width: 10, height: \(above))
                        ScrollView(.horizontal) {
                            HStack(spacing: 0) {
                                Rect().frame(width: \(left), height: 10)
                                Rect().frame(width: \(width), height: \(height)).id("row")
                                Rect().frame(width: 500, height: 10)
                            }
                        }.frame(width: 100, height: \(height)).id("strip")
                        Rect().frame(width: 10, height: 500)
                    }
                }.frame(width: 100, height: 100).id("list")
                Rect().frame(width: 10, height: 500)
            }
        }.frame(width: 100, height: 200).id("page")
        """
    }

    func testRevealStopsAtTheNearestList() throws {
        XCTAssertEqual(try moves(row(above: 90, left: 90), everywhere: false), ["strip": [10], "list": [10]])
        XCTAssertEqual(try moves(row(above: 90, left: 90), everywhere: true), ["strip": [10], "list": [10], "page": [200]])
        XCTAssertEqual(try moves(row(above: 40, left: 40), everywhere: false), [:])
        XCTAssertEqual(try moves(row(above: 40, left: 40), everywhere: true), ["page": [160]])
    }

    func testAViewLargerThanTheListShowsItsStart() throws {
        XCTAssertEqual(try moves(row(above: 30, height: 150, left: 40, width: 250), everywhere: false), ["strip": [40], "list": [30]])
        XCTAssertEqual(try moves(row(above: 0, height: 150), everywhere: false), ["list": [0]])
    }

    func testRevealEndsWhenTheRowIsGone() throws {
        var checks = 0
        XCTAssertEqual(try moves(row(above: 90, left: 90), everywhere: true) { checks += 1; return checks < 4 }, ["strip": [10]])
        XCTAssertEqual(try moves(row(above: 90, left: 90), everywhere: false) { false }, ["strip": [10], "list": [10]])
    }
}
