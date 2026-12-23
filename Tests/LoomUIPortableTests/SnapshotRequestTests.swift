import Foundation
import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class SnapshotRequestTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func element(_ id: String, in session: LoomLayoutSession) throws -> Element {
        var match = session.runtime.root.style.id == id ? session.runtime.root : nil
        session.runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return try XCTUnwrap(match)
    }

    func testARequestReadsAnIdAListOrARecord() {
        func read(_ value: Value) -> [String]? { LoomSnapshotRequest(value)?.ids }
        XCTAssertEqual(read(.string("a")), ["a"])
        XCTAssertEqual(read(.list([.string("a"), .null, .string("b")])), ["a", "b"])
        XCTAssertEqual(read(.record(["ids": .string("a")])), ["a"])
        XCTAssertNil(read(.list([])))
        XCTAssertNil(read(.record(["padding": .double(2)])))
        XCTAssertNil(read(.null))
        XCTAssertEqual(LoomSnapshotRequest(.record(["ids": .list([.string("a")]), "padding": .double(4)]))?.padding, 4)
        XCTAssertEqual(LoomSnapshotRequest(.record(["ids": .string("a"), "padding": .double(-4)]))?.padding, 0)
    }

    func testTheAreaCoversEveryFrameWithItsPadding() throws {
        let request = try XCTUnwrap(LoomSnapshotRequest(.record(["ids": .string("a"), "padding": .double(5)])))
        XCTAssertEqual(request.area(covering: [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 20, y: 5, width: 10, height: 20)]),
                       CGRect(x: -5, y: -5, width: 40, height: 35))
    }

    func testProtectedHiddenAndOwnContentIsNotCaptured() throws {
        let session = LoomLayoutSession(document: try LoomCompiler.compile("""
        VStack {
            Rect().frame(width: 10, height: 10).id("plain")
            VStack { Rect().frame(width: 10, height: 10).preventsCapture() }.id("holdsSecret")
            VStack { Rect().frame(width: 10, height: 10).id("inSecret") }.preventsCapture()
            VStack { Rect().frame(width: 10, height: 10).id("inHidden") }.hidden(true)
            VStack { Rect().frame(width: 10, height: 10).id("media") }.id("holdsMedia")
        }.id("root")
        """), measurer: Measurer())
        _ = session.layout(in: CGSize(width: 200, height: 200))
        let media = try element("media", in: session)
        for (id, allowed) in [("plain", true), ("holdsSecret", false), ("inSecret", false), ("inHidden", false), ("media", false), ("holdsMedia", false)] {
            XCTAssertEqual(LoomSnapshotRequest.allows(try element(id, in: session), for: media), allowed, id)
        }
    }
}
