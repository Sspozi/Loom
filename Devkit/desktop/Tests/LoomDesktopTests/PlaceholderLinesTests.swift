@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PlaceholderLinesTests: XCTestCase {
    private let size = CGSize(width: 160, height: 300)

    override func setUp() { prepareDesktopText() }

    private func open(_ modifiers: String, text: String = "") throws -> (screen: Screen, field: Element) {
        let source = """
        state text = "\(text)"
        on fill(value) { text = value }
        VStack(alignment: .leading) {
            TextField("Tell the people who join what this group is about, who runs it and how to behave", text: $text).fillWidth()\(modifiers)
        }
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        var field: Element?
        screen.runtime.root.forEachDescendant { if $0.kind == .textField { field = $0 } }
        return (screen, try XCTUnwrap(field))
    }

    private func block(_ screen: Screen, _ field: Element) -> TextBlock {
        FieldLayout(field, screen.type, field: nil, texts: screen.painter.texts).block
    }

    func testThePlaceholderWrapsOntoTheGivenLines() throws {
        let (plain, one) = try open("")
        XCTAssertEqual(block(plain, one).lines, 1)
        let (screen, two) = try open(".placeholderLines(2)")
        XCTAssertEqual(block(screen, two).lines, 2)
        XCTAssertTrue(block(screen, two).truncated)
        XCTAssertGreaterThan(two.frame.height, one.frame.height)
    }

    func testZeroTakesAsManyLinesAsThePlaceholderNeeds() throws {
        let (screen, field) = try open(".placeholderLines(0)")
        XCTAssertGreaterThan(block(screen, field).lines, 2)
        XCTAssertFalse(block(screen, field).truncated)
        XCTAssertGreaterThanOrEqual(field.frame.height, block(screen, field).size.height)
    }

    func testTheHeightStaysWithTextOnOneLine() throws {
        let (screen, field) = try open(".placeholderLines(0)")
        let height = field.frame.height
        _ = screen.runtime.handle("fill", [.string("A group for everyone who likes long walks and short talks")])
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(block(screen, field).lines, 1)
        XCTAssertEqual(field.frame.height, height)
    }

    func testAFieldOfSeveralLinesKeepsRoomForItsPlaceholder() throws {
        let (screen, field) = try open(".lineLimit(2).placeholderLines(0)")
        let height = field.frame.height
        XCTAssertGreaterThan(block(screen, field).lines, 2)
        _ = screen.runtime.handle("fill", [.string("Walks")])
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(field.frame.height, height)
    }
}
