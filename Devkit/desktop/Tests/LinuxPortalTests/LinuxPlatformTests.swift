import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class LinuxPlatformTests: XCTestCase {
    func testServicesWithoutALinuxVersionComeFromTheInstalledPlatform() {
        let base = Platform.current
        let platform = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle())
        XCTAssertTrue(platform.mediaControls === base.mediaControls)
        XCTAssertTrue(platform.accessibility === base.accessibility)
        XCTAssertTrue(platform.capturePermissions === base.capturePermissions)
        XCTAssertTrue(platform.location === base.location)
        XCTAssertTrue(platform.userVerification === base.userVerification)
        XCTAssertTrue(platform.mapSnapshots === base.mapSnapshots)
        XCTAssertTrue(platform.formulaFonts === base.formulaFonts)
        XCTAssertEqual(platform.biometricsAvailable, base.biometricsAvailable)
        XCTAssertEqual(platform.distanceString(meters: 1_500), base.distanceString(meters: 1_500))
        let helper = IsolatedHelper(name: "helper", operations: [.echo])
        XCTAssertTrue(platform.isolatedService(helper) === base.isolatedService(helper))
    }

    func testTheUsageOfThisProcessComesFromTheKernel() throws {
        let usage = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle()).processUsage
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/proc/self/stat"))
        XCTAssertGreaterThan(try XCTUnwrap(usage.memoryBytes), 1 << 20)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(usage.cpuSeconds), 0)
    }

    func testTheApplicationMakesATrayItemOnTheBus() throws {
        let base = Platform.current.application, tray = Tray()
        let application = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), status: tray).application
        let item = try XCTUnwrap(application.makeStatusItem())
        item.setTooltip("2 unread")
        XCTAssertEqual(tray.shown?.title, "Telegram")
        XCTAssertEqual(tray.shown?.tooltip, "2 unread")
        item.remove()
        XCTAssertNil(tray.shown)
        application.dockBadgeLabel = "2"
        defer { base.dockBadgeLabel = nil }
        XCTAssertEqual(base.dockBadgeLabel, "2")
    }

    func testDisplayStaysAwakeThroughThePortal() throws {
        let bus = DesktopPortal(), base = Platform.current.application
        let application = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle()).application
        XCTAssertEqual(application.isRunning, base.isRunning)
        XCTAssertEqual(application.makeStatusItem() == nil, base.makeStatusItem() == nil)

        let request = try XCTUnwrap(application.keepDisplayAwake(reason: "Video Playing"))
        XCTAssertEqual(bus.reasons, ["Video Playing"])
        bus.lose()
        XCTAssertEqual(bus.reasons, ["Video Playing", "Video Playing"])
        request.cancel()
        request.cancel()
        XCTAssertEqual(bus.closed, ["/request/2"])
    }

    func testTheCameraIsAskedForThroughThePortal() {
        let bus = DesktopPortal()
        let permissions = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle()).capturePermissions
        XCTAssertEqual(permissions.status(of: .video), .undetermined)
        XCTAssertEqual(permissions.status(of: .audio), .granted)
        for (index, code) in [UInt32(1), 0].enumerated() {
            let answered = expectation(description: "answer \(code)")
            permissions.request(.video) {
                XCTAssertEqual($0, code == 0)
                answered.fulfill()
            }
            bus.answer("/camera/\(index + 1)", code)
            wait(for: [answered], timeout: 5)
            XCTAssertEqual(permissions.status(of: .video), code == 0 ? .granted : .denied)
        }
        XCTAssertEqual(Set(bus.cameraTokens).count, 2)
    }

    func testMemoryWarningsOfThePortalReachTheMainQueueAndWakeTheWindow() {
        let bus = DesktopPortal(), wake = HostMainQueue.wake
        defer { HostMainQueue.wake = wake }
        let woken = expectation(description: "woken")
        woken.assertForOverFulfill = false
        HostMainQueue.wake = { woken.fulfill() }
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        let warned = expectation(description: "warned")
        warned.assertForOverFulfill = false
        let observation = platform.memoryPressure.observe(on: .main) { _ in
            XCTAssertTrue(Thread.isMainThread)
            warned.fulfill()
        }
        bus.warn?(255)
        wait(for: [woken, warned], timeout: 5)
        observation.cancel()
        XCTAssertNil(bus.warn)
    }

    func testACancelledObserverMissesAWarningThatIsOnItsWay() {
        let bus = DesktopPortal(), wake = HostMainQueue.wake
        defer { HostMainQueue.wake = wake }
        let woken = DispatchSemaphore(value: 0)
        HostMainQueue.wake = { woken.signal() }
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        let observation = platform.memoryPressure.observe(on: .main) { _ in XCTFail("cancelled") }
        bus.warn?(255)
        XCTAssertEqual(woken.wait(timeout: .now() + 5), .success)
        observation.cancel()
        settle()
    }

    func testAppearanceAndReducedMotionFollowThePortal() {
        let bus = DesktopPortal()
        bus.settings = PortalAppearanceSnapshot(colorScheme: 1, accentColor: PortalRGB(red: 0.25, green: 0.5, blue: 1), enableAnimations: false)
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        let application = platform.application, accessibility = platform.accessibility
        XCTAssertEqual(application.effectiveAppearance, .dark)
        XCTAssertEqual(application.accentColor?.red, 0.25)
        XCTAssertEqual(application.accentColor?.green, 0.5)
        XCTAssertEqual(application.accentColor?.blue, 1)
        XCTAssertTrue(accessibility.reduceMotion)

        var events: [String] = []
        let appearance = application.observeAppearance { events.append("appearance") }
        let motion = accessibility.observeDisplayOptions { events.append("motion") }
        bus.change(to: bus.settings)
        settle()
        XCTAssertEqual(events, [])

        bus.change(to: PortalAppearanceSnapshot(colorScheme: 2))
        settle()
        XCTAssertEqual(events, ["appearance", "motion"])
        XCTAssertEqual(application.effectiveAppearance, .light)
        XCTAssertNil(application.accentColor)
        XCTAssertFalse(accessibility.reduceMotion)

        appearance.cancel()
        motion.cancel()
        bus.change(to: PortalAppearanceSnapshot(colorScheme: 1, enableAnimations: false))
        settle()
        XCTAssertEqual(events, ["appearance", "motion"])
        XCTAssertEqual(application.effectiveAppearance, .dark)
        XCTAssertTrue(accessibility.reduceMotion)
    }

    func testWithoutAPortalTheAppearanceComesFromTheInstalledPlatform() {
        let base = Platform.current
        let application = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), status: Tray()).application
        XCTAssertFalse(application === base.application)
        XCTAssertEqual(application.effectiveAppearance, base.application.effectiveAppearance)
        XCTAssertEqual(application.accentColor == nil, base.application.accentColor == nil)
    }

    func testWithoutAPortalTheInstalledPlatformKeepsTheDisplayAwake() {
        let application = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), status: Tray()).application
        XCTAssertEqual(application.keepDisplayAwake(reason: "Video Playing") == nil, Platform.current.application.keepDisplayAwake(reason: "Video Playing") == nil)
    }

    func testIdleTimeComesFromTheReadings() {
        let platform = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(mutter: 90_000))
        XCTAssertEqual(platform.input.idleTime, 90)
        XCTAssertEqual(platform.input.interactionIdleTime, 90)
    }

    func testEitherVariableMarksAWaylandSession() {
        XCTAssertTrue(LinuxPlatform.isWaylandSession(["XDG_SESSION_TYPE": "wayland"]))
        XCTAssertTrue(LinuxPlatform.isWaylandSession(["WAYLAND_DISPLAY": "wayland-0"]))
        XCTAssertFalse(LinuxPlatform.isWaylandSession(["XDG_SESSION_TYPE": "x11", "WAYLAND_DISPLAY": "", "DISPLAY": ":0"]))
        XCTAssertFalse(LinuxPlatform.isWaylandSession([:]))
    }

    private final class Tray: StatusNotifierBus {
        var shown: StatusNotifierItemDescriptor?

        func register(_ item: StatusNotifierItemDescriptor, reply: @escaping (Bool) -> Void) {
            shown = item
            reply(true)
        }
        func update(_ item: StatusNotifierItemDescriptor) { shown = item }
        func remove() { shown = nil }
        func observe(_ handler: @escaping (StatusNotifierEvent) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private final class DesktopPortal: PortalBus, PortalWorkspaceBus, PortalLocationBus, PortalInhibitBus, PortalCameraBus, PortalAppearanceBus, PortalMemoryBus {
        var warn: ((UInt8) -> Void)?
        var settings: PortalAppearanceSnapshot?
        private var observers: [Int: (PortalAppearanceSignal) -> Void] = [:]
        var reasons: [String] = []
        var closed: [String] = []
        var cameraTokens: [String] = []
        private var answers: [String: (UInt32) -> Void] = [:]
        var uniqueName: String { ":1.1" }
        private var losses: [() -> Void] = []

        func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) { reply(settings) }
        func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
            let id = observers.count
            observers[id] = handler
            return PlatformBlockObservation { [weak self] in self?.observers[id] = nil }
        }
        func change(to settings: PortalAppearanceSnapshot?) {
            self.settings = settings
            observers.values.forEach { $0(.changed) }
        }
        func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation {
            warn = handler
            return PlatformBlockObservation { [weak self] in self?.warn = nil }
        }
        func lose() { losses.forEach { $0() } }
        func inhibitIdle(token: String, reason: String, reply: @escaping (String?) -> Void) {
            reasons.append(reason)
            reply("/request/\(reasons.count)")
        }
        func accessCamera(token: String, reply: @escaping (String?) -> Void) {
            cameraTokens.append(token)
            reply("/camera/\(cameraTokens.count)")
        }
        func answer(_ handle: String, _ code: UInt32) { answers[handle]?(code) }
        func close(handle: String) { closed.append(handle) }
        func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
            losses.append(handler)
            return PlatformBlockObservation {}
        }
        func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation {
            answers[handle] = handler
            return PlatformBlockObservation { [weak self] in self?.answers[handle] = nil }
        }
        func onLocation(session: String, _ handler: @escaping (PortalLocationUpdate) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func onSessionClosed(session: String, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func createSession(token: String, accuracy: UInt32, reply: @escaping (String?) -> Void) { reply(nil) }
        func start(session: String, token: String, reply: @escaping (String?) -> Void) { reply(nil) }
        func close(session: String) {}
        func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) { reply(nil) }
        func openURI(_ uri: String) -> Bool { false }
        func openFile(_ path: String) -> Bool { false }
        func openDirectory(containing path: String) {}
        func showItems(_ uris: [String]) -> Bool { false }
    }

    private func settle() {
        let settled = expectation(description: "settled")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 5)
    }

    private func idle(mutter: UInt64? = nil) -> LinuxIdleTime {
        LinuxIdleTime(isWaylandSession: false, mutter: { mutter }, screenSaver: { nil })
    }
}
