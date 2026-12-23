@testable import LoomDesktop
import LoomCompiler
import XCTest

final class ClickTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100), point = CGPoint(x: 100, y: 50), beside = CGPoint(x: 5, y: 5)
    private var events: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        screen.emitted = { [unowned self] name, args in
            events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        events = []
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func down(_ screen: Screen, _ p: CGPoint) { screen.down(p, button: 0, clicks: 1, modifiers: 0) }
    private func up(_ screen: Screen, _ p: CGPoint) { screen.up(p, button: 0, clicks: 1, modifiers: 0) }

    func testSegmentsDisabledDuringAPressKeepTheirSelection() throws {
        let screen = try open("""
        state locked = false
        state tab = 0
        Segments(titles: ["First", "Second"], binding: $tab).frame(width: 200, height: 100).disabled(locked).onChange { emit("tab", newValue) }
        """), second = CGPoint(x: 150, y: 50)
        down(screen, second)
        screen.change(0) { $0.set("locked", .bool(true)) }
        screen.frame(size, scale: 1, time: 1)
        up(screen, second)
        XCTAssertEqual(events, [])
        screen.change(0) { $0.set("locked", .bool(false)) }
        screen.frame(size, scale: 1, time: 2)
        down(screen, second)
        up(screen, second)
        XCTAssertEqual(events, ["tab 1"])
    }

    func testAClickOnSelectableTextDoesNotTapItsRow() throws {
        prepareDesktopText()
        for modifier in ["", ".tapOnPress()"] {
            let screen = try open("""
            HStack { Text("Readable text").selectable() }.frame(width: 200, height: 100).onTap { emit("tap") }.onLongPress { emit("hold") }\(modifier)
            """)
            XCTAssertNotNil(screen.hit(point) { $0.kind == .text })
            down(screen, point)
            up(screen, point)
            down(screen, point)
            screen.frame(size, scale: 1, time: 1)
            up(screen, point)
            XCTAssertEqual(events, [], modifier)
            down(screen, point)
            screen.move(beside, held: false)
            down(screen, beside)
            up(screen, beside)
            XCTAssertEqual(events, ["tap"], modifier)
        }
        let screen = try open("HStack { Text(\"Readable text\").selectable().onTap { emit(\"text\") } }.frame(width: 200, height: 100).onTap { emit(\"row\") }")
        down(screen, point)
        up(screen, point)
        XCTAssertEqual(events, ["text"])
    }
}
