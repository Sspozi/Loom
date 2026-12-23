@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class SecretTextTests: XCTestCase {
    private let size = CGSize(width: 400, height: 200)

    override func setUp() { prepareDesktopText() }

    private func open(_ source: String = """
    VStack(alignment: .leading) {
        Text("ignored").secretText("phrase.0").id("word")
        Text("plain").id("plain")
    }
    """) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func element(_ screen: Screen, _ id: String) throws -> Element {
        var found: Element?
        screen.runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func drawn(_ screen: Screen, _ id: String) throws -> String {
        let e = try element(screen, id)
        return screen.painter.look(e).text(e, screen.type, width: e.frame.width).content.spans.map(\.text).joined().replacingOccurrences(of: "\u{200b}", with: "")
    }

    private func holds(_ screen: Screen, _ text: String) -> Bool {
        let paragraphs = screen.type.shaper.paragraphs
        return screen.type.blocks.keys.contains { $0.spans.contains { $0.text == text } }
            || paragraphs.known.keys.contains { $0.text == text }
            || paragraphs.kept.keys.contains { $0.text == text }
    }

    private func set(_ screen: Screen, _ text: String?) {
        screen.setSecretText(text, for: "phrase.0")
        screen.frame(size, scale: 1, time: 0)
    }

    func testTheHostTextReplacesTheTextOfTheDocument() throws {
        let screen = try open()
        XCTAssertEqual(try drawn(screen, "word"), "")
        let empty = try element(screen, "word").frame.width
        set(screen, "abandon")
        XCTAssertEqual(try drawn(screen, "word"), "abandon")
        XCTAssertGreaterThan(try element(screen, "word").frame.width, empty)
        set(screen, "ability")
        XCTAssertEqual(try drawn(screen, "word"), "ability")
        set(screen, nil)
        XCTAssertEqual(try drawn(screen, "word"), "")
        XCTAssertEqual(try element(screen, "word").frame.width, empty)
        XCTAssertEqual(try drawn(screen, "plain"), "plain")
    }

    func testAFormatDrawsTextOfTheDocumentAroundTheSecret() throws {
        let screen = try open("""
        state position = 2
        VStack { Text("").secretText("phrase.0", format: str(position) + ". %@ %@").id("word") }
        """)
        XCTAssertEqual(try drawn(screen, "word"), "")
        set(screen, "abandon")
        XCTAssertEqual(try drawn(screen, "word"), "2. abandon %@")
    }

    func testTheTextStaysOutOfStateAndTheAccessibilityTree() throws {
        let screen = try open()
        set(screen, "abandon")
        XCTAssertFalse("\(screen.accessNodes())".contains("abandon"))
        XCTAssertFalse("\(screen.accessNodes())".contains("ignored"))
        XCTAssertNil(screen.runtime.document.encoded().range(of: Data("abandon".utf8)))
    }

    func testTheTextIsNotCopied() throws {
        let screen = try open(#"VStack(alignment: .leading) { Text("").secretText("phrase.0").onLink { emit("link") }.id("word") }"#)
        set(screen, "abandon")
        let frame = try element(screen, "word").frame, point = CGPoint(x: frame.midX, y: frame.midY)
        screen.down(point, button: 1, clicks: 1, modifiers: 0)
        screen.up(point, button: 1, clicks: 1, modifiers: 0)
        XCTAssertNil(screen.painter.menu)
    }

    func testNoCacheKeepsTheText() throws {
        let screen = try open()
        weak var block: TextBlock?
        set(screen, "abandon")
        block = try element(screen, "word").textLayout as? TextBlock
        XCTAssertNotNil(block)
        XCTAssertFalse(holds(screen, "abandon"))
        XCTAssertTrue(holds(screen, "plain"))
        set(screen, nil)
        XCTAssertNil(block)
    }

    func testACounterKeepsItsSecretDigitsOutOfTheCaches() throws {
        let screen = try open(#"VStack { Text("").secretText("phrase.0").counter().id("word") }"#)
        for (index, code) in ["1234", "1734"].enumerated() {
            screen.setSecretText(code, for: "phrase.0")
            screen.frame(size, scale: 1, time: Double(index))
        }
        screen.frame(size, scale: 1, time: 1.05)
        XCTAssertFalse(holds(screen, "7"))
        XCTAssertFalse(holds(screen, "1734"))
    }
}
