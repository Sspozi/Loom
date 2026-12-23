@testable import LoomCore
import XCTest

final class ThemeListenersTests: XCTestCase {
    func testListenersRunInTheOrderTheyWereAddedUntilTheyLeave() {
        let listeners = LoomThemeListeners()
        XCTAssertTrue(listeners.isEmpty)
        var calls: [Int] = []
        let cancels = (0..<12).map { index in listeners.add { calls.append(index) } }
        listeners.notify()
        XCTAssertEqual(calls, Array(0..<12))
        cancels[3]()
        cancels[3]()
        calls = []
        listeners.notify()
        XCTAssertEqual(calls, Array(0..<12).filter { $0 != 3 })
        XCTAssertEqual(listeners.count, 11)
    }

    func testAListenerMayLeaveOrJoinWhileTheOthersAreCalled() {
        let listeners = LoomThemeListeners()
        var calls: [String] = [], cancelLast = {}
        _ = listeners.add {
            calls.append("first")
            cancelLast()
            _ = listeners.add { calls.append("new") }
        }
        cancelLast = listeners.add { calls.append("last") }
        listeners.notify()
        XCTAssertEqual(calls, ["first"], "a listener that left is not called, a new one waits for the next change")
        XCTAssertEqual(listeners.count, 2)
    }

    func testCancellingAfterTheListenersAreGoneDoesNothing() {
        var listeners: LoomThemeListeners? = LoomThemeListeners()
        let cancel = listeners?.add {}
        listeners = nil
        cancel?()
    }

    func testComponentsAnswerOneColorOrAListOfAtMostSixtyFour() {
        func value(_ color: Value) -> Value {
            LoomThemeComponents.value(of: color) { $0 == ColorRef(string: "accent") ? [0.25, 0.5, 0.75, 1] : nil }
        }
        let accent = Value.list([.double(0.25), .double(0.5), .double(0.75), .double(1)])
        XCTAssertEqual(value(.string("accent")), accent)
        XCTAssertEqual(value(.string("unknown")), .null)
        XCTAssertEqual(value(.null), .null)
        XCTAssertEqual(value(.list([.string("accent"), .null, .string("unknown")])), .list([accent, .null, .null]))
        XCTAssertEqual(value(.list([])), .list([]))
        XCTAssertEqual(value(.list(Array(repeating: .string("accent"), count: 64))), .list(Array(repeating: accent, count: 64)))
        XCTAssertEqual(value(.list(Array(repeating: .string("accent"), count: 65))), .null)
    }

    func testComponentsOfTheClearTokenAreTransparent() {
        func value(_ color: Value) -> Value {
            LoomThemeComponents.value(of: color) { ref in
                if case let .rgba(packed) = ref { return ColorRef.components(packed) }
                return ref == ColorRef(string: "accent") ? [0.25, 0.5, 0.75, 1] : nil
            }
        }
        let clear = Value.list([.double(0), .double(0), .double(0), .double(0)])
        let accent = Value.list([.double(0.25), .double(0.5), .double(0.75), .double(1)])
        XCTAssertEqual(value(.string("clear")), clear)
        XCTAssertEqual(value(.string("#00000000")), clear)
        XCTAssertEqual(value(.list([.string("accent"), .string("clear")])), .list([accent, clear]))
        XCTAssertEqual(value(.string("none")), .null)
        XCTAssertEqual(value(.string("unknown")), .null)
    }
}
