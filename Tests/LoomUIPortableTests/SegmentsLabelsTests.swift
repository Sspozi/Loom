import Foundation
import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class SegmentsLabelsTests: XCTestCase {
    private let themed = LoomCompactSegmentStyle(height: 20, fontSize: 11, minimumSlotWidth: 30, titleInset: 4, selectionInset: 2, springDuration: 0.2,
                                                 track: .token("card"), selection: .token("accent"), inactiveText: .token("text"))

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func labels(_ options: String = "", titles: String = "[\"A\", \"B\"]", modifier: String = "") throws -> LoomSegmentsLabels {
        let source = "VStack { Segments(titles: \(titles), selected: 0\(options))\(modifier).frame(width: 100, height: 30) }"
        let session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: Measurer())
        _ = session.layout(in: CGSize(width: 200, height: 200))
        var segments: Element?
        session.runtime.root.forEachDescendant { if $0.kind == .segments { segments = $0 } }
        return LoomSegmentsLabels(try XCTUnwrap(segments), themed: themed)
    }

    func testTheThemedStyleIsForPlainCompactSegmentsOnly() throws {
        XCTAssertNil(try labels().compactStyle)
        XCTAssertEqual(try labels(", compact: true").compactStyle, themed)
        XCTAssertNil(try labels(", compact: true, overlapping: true").compactStyle)
        XCTAssertNil(try labels(", compact: true", modifier: ".glass(tint: \"accent\", tintAlpha: 0.5)").compactStyle)
        let icons = "[[\"id\": \"a\", \"title\": \"A\", \"icon\": \"star\"]]"
        XCTAssertNil(try labels(", compact: true", titles: icons).compactStyle)
        XCTAssertEqual(try labels(titles: icons).icons, [["star"]])
    }

    func testEqualLabelsKeepTheirBox() throws {
        XCTAssertEqual(try labels(), try labels())
        XCTAssertEqual(try labels().titles, ["A", "B"])
        XCTAssertNotEqual(try labels(), try labels(titles: "[\"A\", \"C\"]"))
        XCTAssertNotEqual(try labels(), try labels(", compact: true"))
    }

    func testLabelsUseTheirOwnSizeAndWeight() throws {
        var base = FontSpec()
        base.size = 30
        base.weight = "bold"
        base.monospaced = true
        XCTAssertEqual(try labels().font(base).size, 14)
        XCTAssertEqual(try labels(", compact: true").font(base).size, 11)
        XCTAssertEqual(try labels(", compact: true, overlapping: true").font(base).size, 13)
        XCTAssertEqual(try labels().font(base).weight, "medium")
        XCTAssertNil(try labels().font(base).monospaced)
    }
}
