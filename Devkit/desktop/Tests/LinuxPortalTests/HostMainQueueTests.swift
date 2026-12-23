import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class HostMainQueueTests: XCTestCase {
    private let wake = HostMainQueue.wake
    private var kept: [Any] = []

    override func tearDown() { HostMainQueue.wake = wake }

    func testTheWindowWakesAfterTheWorkWasQueued() {
        var order: [String] = []
        let woken = expectation(description: "woken")
        HostMainQueue.wake = {
            DispatchQueue.main.async {
                order.append("woken")
                woken.fulfill()
            }
        }
        DispatchQueue.global().async { HostMainQueue.async { order.append("work") } }
        wait(for: [woken], timeout: 5)
        XCTAssertEqual(order, ["work", "woken"])
    }

    func testAnswersOfThePortalAndOfNotificationsWakeTheWindow() {
        let portal = ClosedPortal()
        let platform = LinuxPlatform(portal: portal, notifications: ClosedNotifications(), monitors: nil, idle: LinuxPlatform.systemIdleTime())
        let camera = PortalCapturePermissions(bus: ClosedPortal())
        assertWakes("file panel") { kept.append(platform.filePanels.open(PlatformOpenPanelRequest(), host: .modal) { _ in }) }
        assertWakes("location") { kept.append(platform.location.requestFix(accuracy: .street) { _ in }) }
        assertWakes("camera") { camera.request(.video) { _ in } }
        assertWakes("known permission") { camera.request(.audio) { _ in } }
        kept.append(platform.application.observeAppearance {})
        assertWakes("appearance") { portal.turnDark() }
        assertWakes("notifications") { platform.notifications.requestAuthorization { _ in } }
    }

    func testTheTrayAndMediaKeysWakeTheWindow() {
        let tray = HostStatusBus(), player = HostMediaBus(), controls = player.makeControls()
        let icon = StatusNotifierItemDescriptor(id: "telegram", title: "Telegram", iconName: nil, tooltip: "", menu: [])
        let song = PlatformNowPlaying(title: "Song", kind: .audio, state: .playing, duration: 60, elapsed: 0, rate: 1)
        assertWakes("tray icon") { tray.register(icon) { _ in } }
        assertWakes("tray click") { tray.receive(2, id: 0) }
        assertWakes("player") { controls.publish(song) }
        assertWakes("media key") { player.receive(4, value: 0, track: "") }
    }

    private func assertWakes(_ name: String, _ ask: () -> Void) {
        let woken = expectation(description: name)
        HostMainQueue.wake = { woken.fulfill() }
        ask()
        wait(for: [woken], timeout: 5)
    }
}

private final class ClosedPortal: PortalBus, PortalWorkspaceBus, PortalLocationBus, PortalInhibitBus, PortalCameraBus, PortalAppearanceBus, PortalMemoryBus {
    let uniqueName = ":1.1"
    private var isDark = false
    private var changed: ((PortalAppearanceSignal) -> Void)?

    func turnDark() {
        isDark = true
        changed?(.changed)
    }
    func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) { reply(isDark ? PortalAppearanceSnapshot(colorScheme: 1) : nil) }
    func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
        changed = handler
        return PlatformBlockObservation {}
    }

    func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) { reply(nil) }
    func createSession(token: String, accuracy: UInt32, reply: @escaping (String?) -> Void) { reply(nil) }
    func start(session: String, token: String, reply: @escaping (String?) -> Void) { reply(nil) }
    func inhibitIdle(token: String, reason: String, reply: @escaping (String?) -> Void) { reply(nil) }
    func accessCamera(token: String, reply: @escaping (String?) -> Void) { reply(nil) }
    func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func onLocation(session: String, _ handler: @escaping (PortalLocationUpdate) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func onSessionClosed(session: String, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func close(handle: String) {}
    func close(session: String) {}
    func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func openURI(_ uri: String) -> Bool { false }
    func openFile(_ path: String) -> Bool { false }
    func openDirectory(containing path: String) {}
    func showItems(_ uris: [String]) -> Bool { false }
}

private final class ClosedNotifications: DesktopNotificationBus {
    func observe(_ handler: @escaping (DesktopNotificationSignal) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func capabilities(_ reply: @escaping ([String]?) -> Void) { reply(nil) }
    func notify(_ call: DesktopNotificationCall, replaces: UInt32, reply: @escaping (UInt32?) -> Void) { reply(nil) }
    func close(id: UInt32) {}
}
