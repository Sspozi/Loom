import Foundation
import LinuxPortal
import PlatformLinux
import PlatformServices
import XCTest

final class ShortcutSmokeTests: XCTestCase {
    private final class AwakeSession: DesktopSessionBus {
        func observe(_ handler: @escaping (DesktopSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    func testAShortcutInADesktopSession() throws {
        guard let driver = ProcessInfo.processInfo.environment["LOOM_SHORTCUT_SMOKE"] else { throw XCTSkip("LOOM_SHORTCUT_SMOKE is not set") }
        XCTAssertTrue(LinuxPlatform.install())
        let bus = try XCTUnwrap(HostPortalBus.connect())
        let shortcuts = bus.makeGlobalShortcuts(sessionEvents: DesktopSessionEvents(bus: AwakeSession()))
        let talk = try XCTUnwrap(PortalShortcut(id: "talk", description: "Hold to talk", preferredTrigger: "CTRL+space"))
        let count = bus.observationCount
        var log: [PortalShortcutEvent] = []

        func wait(_ seconds: TimeInterval, until isDone: () -> Bool) {
            let end = Date(timeIntervalSinceNow: seconds)
            while !isDone(), Date() < end {
                _ = RunLoop.main.run(mode: .default, before: Date())
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        func drive(_ step: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: driver)
            process.arguments = [step]
            try process.run()
            wait(20) { !process.isRunning }
            guard !process.isRunning else { return XCTFail("\(step) does not end") }
            XCTAssertEqual(process.terminationStatus, 0, step)
        }
        func expect(_ step: String, _ events: [PortalShortcutEvent]) {
            wait(10) { log.count >= events.count }
            wait(0.3) { false }
            print("shortcut smoke: \(step): \(log)")
            XCTAssertEqual(log, events, step)
            log = []
        }
        func bind() -> PlatformObservation { shortcuts.bind(talk) { log.append($0) } }

        try drive("approve")
        let first = bind()
        expect("approve", [.bound(trigger: "Press CTRL+space")])
        try drive("press")
        expect("press", [.pressed])
        try drive("release")
        expect("release", [.released(isCancelled: false)])
        try drive("press")
        try drive("change")
        expect("change", [.pressed, .released(isCancelled: true), .bound(trigger: "Press F9")])
        try drive("press")
        try drive("kill")
        expect("kill", [.pressed, .released(isCancelled: true), .bound(trigger: "Press CTRL+space")])
        try drive("press")
        try drive("release")
        expect("press after kill", [.pressed, .released(isCancelled: false)])
        try drive("press")
        expect("press before cancel", [.pressed])
        first.cancel()
        try drive("closed")
        expect("cancel", [])
        XCTAssertEqual(bus.observationCount, count)

        let second = bind()
        expect("bind again", [.bound(trigger: "Press CTRL+space")])
        try drive("press")
        try drive("close")
        expect("close", [.pressed, .released(isCancelled: true), .failed(.unavailable)])
        try drive("refuse")
        let third = bind()
        expect("refuse", [.failed(.denied)])
        XCTAssertEqual(bus.observationCount, count)
        withExtendedLifetime([second, third]) {}
        try drive("stop")
    }
}
