import LoomCore
import XCTest

final class TimePickerSpeechTests: XCTestCase {
    func testEveryFieldHasItsUnitAndItsPlainNumber() {
        let speech = LoomTimePickerSpeech(LoomTimeValue(hours: 9, minutes: 5, seconds: 30), label: "") { _ in nil }
        XCTAssertEqual(speech.label, "Time")
        XCTAssertEqual(speech.value, "09:05:30")
        XCTAssertEqual(speech.fields.map(\.label), ["Hours", "Minutes", "Seconds"])
        XCTAssertEqual(speech.fields.map(\.value), ["9", "5", "30"])
        XCTAssertNil(speech.field(3))
        XCTAssertNil(speech.field(-1))
    }

    func testTranslationsAndTheLabelOfTheDocumentComeFirst() {
        let strings = ["VoiceOver.Common.Time": "Zeit", "VoiceOver.Common.Hours": "Stunden", "VoiceOver.Common.Minutes": "VoiceOver.Common.Minutes"]
        let time = LoomTimeValue(hours: 23, minutes: 0)
        let speech = LoomTimePickerSpeech(time, label: "") { strings[$0] ?? $0 }
        XCTAssertEqual(speech.label, "Zeit")
        XCTAssertEqual(speech.fields.map(\.label), ["Stunden", "Minutes"])
        XCTAssertNil(speech.field(2))
        XCTAssertEqual(LoomTimePickerSpeech(time, label: "Alarm") { strings[$0] }.label, "Alarm")
    }
}
