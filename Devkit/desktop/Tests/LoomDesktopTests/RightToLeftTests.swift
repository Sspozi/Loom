@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class RightToLeftTests: XCTestCase {
    private var type: Typesetter!

    override func setUpWithError() throws {
        prepareDesktopText()
        type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: Images(icons: nil, media: nil))
    }

    private func text(_ source: String) throws -> Element {
        let session = LoomLayoutSession(document: try LoomCompiler.compile("VStack(alignment: .leading) { \(source) }"), measurer: type)
        func find(_ e: Element) -> Element? { e.kind == .text ? e : e.children.lazy.compactMap(find).first }
        return try XCTUnwrap(find(session.layout(in: CGSize(width: 400, height: 200))))
    }

    func testLinksOfAHebrewLineReadFromRightToLeft() throws {
        let line = try text("Text(spans: [[\"text\": \"אחד \", \"link\": \"1\"], [\"text\": \"שתיים\", \"size\": 17, \"link\": \"2\"], [\"text\": \" שלוש\", \"link\": \"3\"]])")
        let frames = type.links(line).map(\.frame)
        guard frames.count == 3 else { return XCTFail("\(frames)") }
        XCTAssertGreaterThan(frames[0].minX, frames[1].maxX - 1)
        XCTAssertGreaterThan(frames[1].minX, frames[2].maxX - 1)
    }

    func testAPictureAndASpoilerFollowTheDisplayedWords() throws {
        let line = try text(#"Text(spans: [["text": "ראשון ", "link": "open"], ["text": "*", "image": "check"], ["text": " שני", "spoiler": true]])"#)
        let placed = type.placed(line), marks = placed.content.marks
        let hidden = try XCTUnwrap(marks.first { $0.spoiler })
        let spoiler = try XCTUnwrap(placed.rects(hidden.start..<hidden.end).first)
        let link = try XCTUnwrap(type.links(line).first).frame
        var picture = CGRect.null
        placed.block.forEachImageRect(marks, origin: { _ in placed.origin }) { name, rect, _, _ in
            if name == "check" { picture = rect }
        }
        XCTAssertFalse(picture.isEmpty)
        XCTAssertLessThanOrEqual(spoiler.maxX, picture.minX + 0.01)
        XCTAssertLessThanOrEqual(picture.maxX, link.minX + 0.01)
        XCTAssertTrue(type.marks(line, at: CGPoint(x: spoiler.midX, y: spoiler.midY)).contains { $0.spoiler })
        XCTAssertFalse(type.marks(line, at: CGPoint(x: link.midX, y: link.midY)).contains { $0.spoiler })
    }

    func testFramesAgreeWithNaturalAlignmentForAMixedLine() throws {
        let element = try text(#"Text("abc שלום").textAlign(.natural)"#)
        let block = type.block(element, width: 400)
        let frames = TextQueries(type).frames(["abc שלום", 13, 400])
        XCTAssertTrue(block.isRightToLeft(0))
        XCTAssertEqual(frames.asList?.first?.fields?["rtl"], .bool(true))
    }

    func testASelectionAcrossBothDirectionsHasSeparateBoxes() throws {
        let block = type.block(try text("Text(\"one שלום two\")"), width: 400)
        let from = "one ".utf8.count + 4, to = "one שלום tw".utf8.count
        XCTAssertEqual(block.rects(from, to).count, 2)
        XCTAssertEqual(type.block(try text("Text(\"one two\")"), width: 400).rects(1, 5).count, 1)
    }
}
