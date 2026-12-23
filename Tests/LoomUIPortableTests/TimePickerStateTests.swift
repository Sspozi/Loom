import LoomCore
import XCTest
@testable import LoomUI

final class TimePickerStateTests: XCTestCase {
    private func editing(_ time: LoomTimeValue, field: Int = 0) -> LoomTimePickerState {
        var state = LoomTimePickerState()
        XCTAssertTrue(state.show(time))
        state.begin(at: field)
        return state
    }

    private func type(_ digits: [Int], in state: inout LoomTimePickerState) {
        for digit in digits {
            guard let entry = state.type(digit) else { return XCTFail() }
            if entry.advances { XCTAssertTrue(state.select(state.neighbor(right: true))) }
            state.apply(entry.time)
        }
    }

    func testTimesReadAndWriteRecordsWithOptionalSeconds() {
        let time = LoomTimeValue(["hours": 9, "minutes": 5, "seconds": .null])
        XCTAssertEqual(time, LoomTimeValue(hours: 9, minutes: 5))
        XCTAssertEqual(time.digits, ["09", "05"])
        XCTAssertNil(time.field(at: 2))
        let full = time.setting(2, 40)
        XCTAssertEqual(full.digits, ["09", "05", "40"])
        XCTAssertEqual(LoomTimeValue(full.value), full)
        XCTAssertEqual(LoomTimeValue(.null), LoomTimeValue(hours: 0, minutes: 0))
    }

    func testTwoDigitsFillAFieldAndMoveOn() {
        var state = editing(LoomTimeValue(hours: 9, minutes: 5))
        type([1, 7], in: &state)
        XCTAssertEqual(state.time, LoomTimeValue(hours: 17, minutes: 5))
        XCTAssertEqual(state.focusedField, 1)
        type([7, 5], in: &state)
        XCTAssertEqual(state.time, LoomTimeValue(hours: 17, minutes: 59))
        XCTAssertEqual(state.focusedField, 0)
        type([2, 9], in: &state)
        XCTAssertEqual(state.time.hours, 23)
    }

    func testAZeroIsReplacedByTheNextDigit() {
        var state = editing(LoomTimeValue(hours: 12, minutes: 0))
        type([0, 4], in: &state)
        XCTAssertEqual(state.time.hours, 4)
        XCTAssertEqual(state.focusedField, 0)
    }

    func testATimeFromTheHostStartsANewEntryOnlyInTheEditedField() {
        var state = editing(LoomTimeValue(hours: 9, minutes: 5))
        type([1], in: &state)
        XCTAssertFalse(state.show(LoomTimeValue(hours: 1, minutes: 5)))
        XCTAssertTrue(state.show(LoomTimeValue(hours: 1, minutes: 30)))
        XCTAssertEqual(state.type(4), .init(time: LoomTimeValue(hours: 14, minutes: 30), advances: true))
        XCTAssertTrue(state.show(LoomTimeValue(hours: 2, minutes: 30)))
        XCTAssertEqual(state.type(1), .init(time: LoomTimeValue(hours: 1, minutes: 30), advances: false))
    }

    func testLosingSecondsMovesTheFocusToMinutes() {
        var state = editing(LoomTimeValue(hours: 9, minutes: 5, seconds: 0), field: 2)
        type([2], in: &state)
        XCTAssertTrue(state.show(LoomTimeValue(hours: 9, minutes: 5)))
        XCTAssertEqual(state.focusedField, 1)
        XCTAssertEqual(state.type(3), .init(time: LoomTimeValue(hours: 9, minutes: 3), advances: false))
    }

    func testFocusWrapsAndEndsWithTheKeyboard() {
        var state = editing(LoomTimeValue(hours: 1, minutes: 2, seconds: 3), field: 2)
        XCTAssertEqual(state.neighbor(right: true), 0)
        XCTAssertEqual(state.neighbor(right: false), 1)
        XCTAssertFalse(state.select(2))
        state.end()
        XCTAssertNil(state.focusedField)
        XCTAssertNil(state.type(1))
        state.aim(at: 1)
        state.begin()
        XCTAssertEqual(state.focusedField, 1)
        state.end()
        state.begin()
        XCTAssertEqual(state.focusedField, 0)
    }

    func testAdjustingWrapsAndStartsANewEntry() {
        var state = editing(LoomTimeValue(hours: 23, minutes: 0))
        XCTAssertEqual(state.adjust(0, up: true)?.hours, 0)
        XCTAssertEqual(state.adjust(1, up: false)?.minutes, 59)
        XCTAssertNil(state.adjust(2, up: true))
        type([1], in: &state)
        state.apply(state.adjust(0, up: true) ?? state.time)
        XCTAssertEqual(state.type(3), .init(time: LoomTimeValue(hours: 3, minutes: 0), advances: false))
    }

    func testAnEnteredValueStaysInItsFieldAndOnlyAChangeStartsItAgain() {
        var state = editing(LoomTimeValue(hours: 9, minutes: 5, seconds: 7))
        XCTAssertEqual([99, -4, 7.6].map { state.enter($0, in: 0)?.hours }, [23, 0, 8])
        XCTAssertEqual(state.enter(1e300, in: 2)?.seconds, 59)
        XCTAssertNil(state.enter(.nan, in: 0))
        XCTAssertNil(state.enter(.infinity, in: 0))
        XCTAssertNil(state.enter(3, in: 3))
        type([1], in: &state)
        XCTAssertNil(state.enter(1, in: 0))
        XCTAssertEqual(state.type(2)?.time.hours, 12)
        state.apply(state.enter(4, in: 0) ?? state.time)
        XCTAssertEqual(state.type(2)?.time.hours, 2)
    }

    func testAShorterTimeMovesTheEditedFieldBackAndStartsItAgain() {
        var state = editing(LoomTimeValue(hours: 9, minutes: 5, seconds: 7), field: 2)
        type([1], in: &state)
        XCTAssertTrue(state.show(LoomTimeValue(hours: 9, minutes: 5)))
        XCTAssertEqual(state.focusedField, 1)
        XCTAssertEqual(state.type(3)?.time, LoomTimeValue(hours: 9, minutes: 3))
    }

    func testKeysTypeMoveAndLeave() {
        func key(_ code: UInt16, shift: Bool = false, busy: Bool = false) -> LoomTimePickerState.Key { LoomTimePickerState.key(code, shift: shift, busy: busy) }
        XCTAssertEqual([29, 18, 19, 20, 21, 23, 22, 26, 28, 25].map { key($0) }, (0...9).map { .digit($0) })
        XCTAssertEqual([82, 83, 84, 85, 86, 87, 88, 89, 91, 92].map { key($0) }, (0...9).map { .digit($0) })
        XCTAssertEqual([key(48), key(48, shift: true), key(124), key(123), key(53), key(51)], [.move(right: true), .move(right: false), .move(right: true), .move(right: false), .leave, .ignored])
        XCTAssertEqual([18, 124, 48, 53].map { key($0, busy: true) }, [.ignored, .ignored, .move(right: true), .leave])
    }

    func testMinutesSitInTheMiddleOnlyWithSeconds() throws {
        let field = CGSize(width: 22, height: 21), colon = CGSize(width: 4, height: 17), size = CGSize(width: 120, height: 30)
        let short = try XCTUnwrap(LoomTimePickerLayout(size: size, fields: [field, field], separator: colon))
        XCTAssertEqual(short.fields, [CGRect(x: 37, y: 5, width: 22, height: 21), CGRect(x: 68, y: 5, width: 22, height: 21)])
        XCTAssertEqual(short.separators[0], CGRect(x: 62, y: 7, width: 4, height: 17))
        let long = try XCTUnwrap(LoomTimePickerLayout(size: size, fields: [field, field, field], separator: colon))
        XCTAssertEqual(long.fields.map(\.minX), [18, 49, 80])
        XCTAssertEqual(long.separators.map(\.minX), [43, 74])
        XCTAssertEqual(long.field(at: CGPoint(x: 80, y: 10)), 2)
        XCTAssertNil(long.field(at: CGPoint(x: 45, y: 10)))
        XCTAssertNil(LoomTimePickerLayout(size: size, fields: [], separator: colon))
    }
}
