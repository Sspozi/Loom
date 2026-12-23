import Foundation
import HostInput
import PlatformServices
import XCTest

final class HostInputTests: XCTestCase {
    private final class Base: PlatformInput {
        let keyboardLanguages = ["en", "ru"]
        let keyboardLanguage: String? = "ru"
        let keyboardSelectionDidChange = Notification.Name("HostInputTests.selection")
        let idleTime: TimeInterval = 0
        let currentEvent: PlatformInputEvent? = nil
        let mouseLocation = CGPoint(x: 3, y: 4)
        let pressedMouseButtons = 1
        let hasMonitoringPermission = true
        var calls: [String] = []

        func requestMonitoringPermission() { calls.append("permission") }
        func latinCharacter(forKeyCode keyCode: UInt16) -> String? { "key \(keyCode)" }
        func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? { nil }
        func postEvent(_ event: PlatformInputEvent, atStart: Bool) {}
        func monitorGlobalShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? { observation("global shortcuts") }
        func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation? { observation("local shortcuts") }
        func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? { observation("local \(mask)") }
        func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? { observation("global \(mask)") }

        private func observation(_ call: String) -> PlatformObservation {
            calls.append(call)
            return PlatformBlockObservation {}
        }
    }

    func testLanguagesOfTheHostReplaceThoseOfTheBase() {
        var languages: (all: [String], selected: String?)?
        let input = HostInput(base: Base(), idle: { 0 }, languages: { languages })
        XCTAssertEqual(input.keyboardLanguages, ["en", "ru"])
        XCTAssertEqual(input.keyboardLanguage, "ru")
        languages = (["de", "uk"], nil)
        XCTAssertEqual(input.keyboardLanguages, ["de", "uk"])
        XCTAssertNil(input.keyboardLanguage)
    }

    func testBothIdleTimesAreReadEachTime() {
        var idle: TimeInterval = 5
        let input = HostInput(base: Base()) { idle }
        XCTAssertEqual(input.idleTime, 5)
        idle = 70
        XCTAssertEqual(input.idleTime, 70)
        XCTAssertEqual(input.interactionIdleTime, 70)
    }

    func testEverythingElseComesFromTheInputUnderneath() {
        let base = Base()
        let input = HostInput(base: base) { 5 }
        XCTAssertEqual(input.keyboardLanguages, ["en", "ru"])
        XCTAssertEqual(input.keyboardLanguage, "ru")
        XCTAssertEqual(input.keyboardSelectionDidChange, base.keyboardSelectionDidChange)
        XCTAssertEqual(input.mouseLocation, CGPoint(x: 3, y: 4))
        XCTAssertEqual(input.pressedMouseButtons, 1)
        XCTAssertTrue(input.hasMonitoringPermission)
        XCTAssertEqual(input.latinCharacter(forKeyCode: 7), "key 7")
        input.requestMonitoringPermission()
        XCTAssertNotNil(input.monitorGlobalShortcuts { _ in })
        XCTAssertNotNil(input.monitorLocalShortcuts { _, _ in })
        XCTAssertNotNil(input.monitorLocal(mask: 2) { $0 })
        XCTAssertNotNil(input.monitorGlobal(mask: 4) { _ in })
        XCTAssertEqual(base.calls, ["permission", "global shortcuts", "local shortcuts", "local 2", "global 4"])
    }
}
