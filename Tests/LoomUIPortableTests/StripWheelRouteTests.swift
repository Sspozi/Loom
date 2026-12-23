import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class StripWheelRouteTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private var wheel = LoomStripWheel<InputEventStub>()
    private var released: [InputEventStub] = []

    private func page(_ source: String, rightToLeft: Bool = false) throws -> Element {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source)), engine = LayoutEngine(measurer: Measurer())
        engine.rightToLeft = rightToLeft
        engine.layout(runtime.root, in: CGSize(width: 200, height: 200))
        return runtime.root
    }

    private func strip(_ options: String = ", wheel: \"horizontal\"") throws -> Element {
        let root = try page("ScrollView(.horizontal\(options)) { for i in range(12) key i { Rect().frame(width: 90, height: 40) } }")
        var found: Element?
        root.forEachDescendant { if $0.kind == .hscroll { found = $0 } }
        let strip = try XCTUnwrap(found ?? (root.kind == .hscroll ? root : nil))
        strip.rendered = true
        return strip
    }

    private func send(_ event: InputEventStub, to strip: Element?) -> Element? {
        wheel.target(of: event, releasing: &released) { strip }
    }

    func testAWheelWithoutPhasesIsDecidedEventByEvent() throws {
        let strip = try strip(), plain = try self.strip("")
        XCTAssertTrue(strip.style.stripWheel)
        XCTAssertFalse(plain.style.stripWheel)
        XCTAssertTrue(send(InputEventStub(dx: -5, dy: 4), to: strip) === strip)
        XCTAssertNil(send(InputEventStub(dx: 4, dy: -4), to: strip))
        XCTAssertNil(send(InputEventStub(dy: -4), to: strip))
        XCTAssertTrue(send(InputEventStub(dy: -4), to: plain) === plain)
        XCTAssertNil(send(InputEventStub(dx: 4), to: nil))
        XCTAssertTrue(wheel.buffered.isEmpty)
    }

    func testAGestureStaysWithTheStripThatItsFirstMovingEventChose() throws {
        let strip = try strip()
        XCTAssertTrue(send(InputEventStub(phase: .began), to: strip) === strip)
        XCTAssertEqual(wheel.buffered.count, 1)
        XCTAssertTrue(send(InputEventStub(dx: 9, dy: 2, phase: .changed), to: nil) === strip)
        XCTAssertTrue(wheel.buffered.isEmpty)
        XCTAssertTrue(send(InputEventStub(dy: 40, phase: .changed), to: nil) === strip)
        XCTAssertTrue(send(InputEventStub(phase: .ended), to: nil) === strip)
        XCTAssertTrue(send(InputEventStub(dy: 8, momentum: .changed), to: nil) === strip)
        XCTAssertTrue(send(InputEventStub(momentum: .ended), to: nil) === strip)
        XCTAssertNil(send(InputEventStub(dy: 8, momentum: .changed), to: strip))
        XCTAssertTrue(send(InputEventStub(dx: 8, momentum: .changed), to: strip) === strip)
        XCTAssertTrue(released.isEmpty)
    }

    func testAVerticalGestureGivesTheHeldEventsBackInOrder() throws {
        let strip = try strip()
        let first = InputEventStub(phase: .mayBegin), second = InputEventStub(phase: .began)
        XCTAssertTrue(send(first, to: strip) === strip)
        XCTAssertTrue(send(second, to: strip) === strip)
        XCTAssertNil(send(InputEventStub(dx: 3, dy: 3, phase: .changed), to: strip))
        XCTAssertTrue(released.count == 2 && released[0] === first && released[1] === second)
        XCTAssertTrue(wheel.buffered.isEmpty)
        XCTAssertNil(send(InputEventStub(dx: 30, phase: .changed), to: strip))
        XCTAssertNil(send(InputEventStub(dx: 30, momentum: .changed), to: strip))
        XCTAssertEqual(released.count, 2)
        XCTAssertTrue(send(InputEventStub(dx: 30, phase: .began), to: strip) === strip)
        XCTAssertTrue(released.isEmpty)
    }

    func testATouchThatRestsStartsOverAndABeginContinuesIt() throws {
        let strip = try strip()
        _ = send(InputEventStub(phase: .began), to: strip)
        _ = send(InputEventStub(phase: .began), to: strip)
        XCTAssertEqual(wheel.buffered.count, 2)
        _ = send(InputEventStub(phase: .mayBegin), to: strip)
        XCTAssertEqual(wheel.buffered.count, 1)
        _ = send(InputEventStub(phase: .began), to: try self.strip(""))
        XCTAssertTrue(wheel.buffered.isEmpty)
        _ = send(InputEventStub(phase: .mayBegin), to: strip)
        _ = send(InputEventStub(phase: .cancelled), to: strip)
        XCTAssertTrue(wheel.buffered.isEmpty)
        XCTAssertNil(send(InputEventStub(dy: 5, momentum: .changed), to: strip))
        _ = send(InputEventStub(phase: .mayBegin), to: strip)
        XCTAssertNil(send(InputEventStub(dy: 5), to: strip))
        XCTAssertTrue(wheel.buffered.isEmpty)
        XCTAssertTrue(released.isEmpty)
    }

    func testAPlainStripTakesTheWholeGestureAtOnce() throws {
        let plain = try strip("")
        XCTAssertTrue(send(InputEventStub(dy: 30, phase: .began), to: plain) === plain)
        XCTAssertTrue(send(InputEventStub(phase: .changed), to: nil) === plain)
        XCTAssertTrue(send(InputEventStub(dy: 30, phase: .changed), to: nil) === plain)
        XCTAssertTrue(wheel.buffered.isEmpty)
    }

    func testAGestureThatStartedBesideAStripNeverReachesIt() throws {
        let strip = try strip()
        XCTAssertNil(send(InputEventStub(dx: 9, phase: .began), to: nil))
        XCTAssertNil(send(InputEventStub(dx: 9, phase: .changed), to: strip))
        XCTAssertNil(send(InputEventStub(dx: 9, momentum: .changed), to: strip))
    }

    func testAStripThatIsGoneOrFitsItsAreaIsLeftAlone() throws {
        var strip: Element? = try strip()
        XCTAssertTrue(send(InputEventStub(dx: 9, phase: .began), to: strip) === strip)
        strip?.rendered = false
        XCTAssertNil(send(InputEventStub(dx: 9, phase: .changed), to: nil))
        strip?.rendered = true
        XCTAssertTrue(send(InputEventStub(dx: 9, phase: .changed), to: nil) === strip)
        strip?.contentSize.width = strip?.frame.width ?? 0
        XCTAssertNil(send(InputEventStub(dx: 9, phase: .changed), to: nil))
        weak var watched = strip
        strip = nil
        XCTAssertNil(watched)
        XCTAssertNil(send(InputEventStub(dx: 9, phase: .changed), to: nil))
    }
}
