@testable import LoomDesktop
import LoomCore
import XCTest

final class ConfirmDialogTests: XCTestCase {
    private let size = CGSize(width: 400, height: 300)
    private var events: [String] = []
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "".write(to: folder.appendingPathComponent("prelude.loom"), atomically: true, encoding: .utf8)
        try """
        [{"name": "ui", "summary": "Host", "functions": [
          {"name": "confirm", "summary": "Ask", "kind": "action", "access": "user", "parameters": ["event", "title", "text", "ok", "destructive", "cancel"], "parameterTypes": ["string", "string?", "string", "string", "bool", "string"], "optional": 3},
          {"name": "confirm", "summary": "Ask", "kind": "async", "access": "user", "parameters": ["title", "text", "ok", "destructive", "cancel"], "parameterTypes": ["string?", "string", "string", "bool", "string"], "optional": 3, "returnType": "bool"}
        ]}]
        """.write(to: folder.appendingPathComponent("TelegramLibraries.json"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func open(_ call: String) throws -> Screen {
        let page = folder.appendingPathComponent(UUID().uuidString + ".loom")
        try """
        import ui
        on agreed() { emit("agreed") }
        Rect().fillWidth().fillHeight().onTap { \(call) }
        """.write(to: page, atomically: true, encoding: .utf8)
        let screen = try Screen(Options([page.path, "--prelude", folder.appendingPathComponent("prelude.loom").path]))
        screen.clock.uptime = { 0 }
        events = []
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        click(screen, CGPoint(x: 40, y: 30))
        return screen
    }

    private func click(_ screen: Screen, _ p: CGPoint) {
        screen.move(p, held: false)
        screen.down(p, button: 0, clicks: 1, modifiers: 0)
        screen.up(p, button: 0, clicks: 1, modifiers: 0)
    }

    private func press(_ screen: Screen, confirms: Bool) throws {
        let frame = try XCTUnwrap(screen.confirmation?.buttons.first { $0.confirms == confirms }).frame
        click(screen, CGPoint(x: frame.midX, y: frame.midY))
    }

    private func delivered() -> [String] {
        for _ in 0..<3 {
            let turn = expectation(description: "main queue")
            DispatchQueue.main.async { turn.fulfill() }
            wait(for: [turn], timeout: 10)
        }
        return events
    }

    private let action = #"ui.confirm("agreed", "Log out", "Are you sure?", "Log Out", true)"#
    private let question = #"let agreed = await ui.confirm("Delete", "Delete 3 files?"); emit("answer", agreed)"#

    func testTheButtonRunsTheHandlerAndCancelDoesNot() throws {
        var screen = try open(action)
        XCTAssertEqual(screen.confirmation?.wording.ok, "Log Out")
        XCTAssertEqual(screen.confirmation?.wording.cancel, "Cancel")
        XCTAssertEqual(screen.confirmation?.wording.destructive, true)
        try press(screen, confirms: true)
        XCTAssertNil(screen.confirmation)
        XCTAssertEqual(delivered(), ["agreed"])
        screen = try open(action)
        try press(screen, confirms: false)
        XCTAssertNil(screen.confirmation)
        XCTAssertEqual(delivered(), [])
    }

    func testTheAnswerComesBackToTheDocument() throws {
        for confirms in [true, false] {
            let screen = try open(question)
            XCTAssertEqual(delivered(), [])
            try press(screen, confirms: confirms)
            XCTAssertEqual(delivered(), ["answer \(confirms)"])
        }
    }

    func testTheKeyboardAnswers() throws {
        for (key, answer) in [("enter", "answer true"), ("escape", "answer false")] {
            let screen = try open(question)
            XCTAssertTrue(screen.takes(key, modifiers: 0))
            XCTAssertNil(screen.confirmation)
            XCTAssertEqual(delivered(), [answer])
        }
    }

    func testAHeldReturnKeyDoesNotAnswerTheQuestionItOpened() throws {
        let screen = try open(question)
        XCTAssertTrue(screen.takes("enter", modifiers: 32))
        XCTAssertNotNil(screen.confirmation)
        XCTAssertEqual(delivered(), [])
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertEqual(delivered(), ["answer true"])
    }

    func testNothingBelowIsReachedAndAClickOutsideKeepsTheQuestion() throws {
        let screen = try open(action), dialog = try XCTUnwrap(screen.confirmation)
        click(screen, CGPoint(x: 5, y: 5))
        screen.type("a")
        XCTAssertTrue(screen.confirmation === dialog)
        XCTAssertEqual(delivered(), [])
        let ok = try XCTUnwrap(dialog.buttons.first { $0.confirms }).frame
        screen.down(CGPoint(x: ok.midX, y: ok.midY), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 5, y: 5), button: 0, clicks: 1, modifiers: 0)
        XCTAssertTrue(screen.confirmation === dialog)
        XCTAssertEqual(delivered(), [])
    }

    func testTheQuestionStaysInTheMiddleOfAResizedWindow() throws {
        let screen = try open(action)
        for (width, height) in [(400.0, 300.0), (640, 300), (180, 300), (400, 120), (400, 90)] {
            let window = CGRect(x: 0, y: 0, width: width, height: height)
            screen.frame(window.size, scale: 1, time: 1)
            let dialog = try XCTUnwrap(screen.confirmation)
            XCTAssertEqual(dialog.frame.midX, window.midX, accuracy: 1)
            XCTAssertEqual(dialog.frame.midY, window.midY, accuracy: 1)
            XCTAssertTrue(window.contains(dialog.frame))
            for button in dialog.buttons { XCTAssertTrue(dialog.frame.contains(button.frame)) }
        }
    }

    func testALongQuestionEndsAboveTheButtons() throws {
        let long = Array(repeating: "You will not receive new messages.", count: 6).joined(separator: " ")
        let screen = try open(#"ui.confirm("agreed", "Leave the group?", "\#(long)", "Leave the group", false, "Stay a while longer")"#)
        for height in [400.0, 240] {
            screen.frame(CGSize(width: 400, height: height), scale: 1, time: 1)
            let dialog = try XCTUnwrap(screen.confirmation), text = try XCTUnwrap(dialog.texts.last)
            let texts = dialog.texts.reduce(0) { $0 + Double($1.size.height) } + ConfirmDialog.gap
            XCTAssertGreaterThan(text.lines, 1)
            XCTAssertEqual(text.truncated, height < 300)
            XCTAssertEqual(Double(dialog.buttons[0].frame.minY), Double(dialog.frame.minY) + ConfirmDialog.inset * 2 + texts, accuracy: 1)
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 400, height: height).contains(dialog.frame))
        }
    }

    func testAMissingTitleIsTheNameOfTheWindow() throws {
        let screen = try open(#"ui.confirm("agreed", null, "Are you sure?")"#)
        XCTAssertEqual(screen.confirmation?.wording.title, screen.title)
        XCTAssertEqual(screen.confirmation?.wording.ok, "OK")
    }
}
