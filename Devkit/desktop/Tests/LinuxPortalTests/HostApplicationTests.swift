import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class HostApplicationTests: XCTestCase {
    private final class Window {
        var report: (Bool, Bool) -> Void = { _, _ in }
        var requests: [String] = []
        var control: HostWindowControl {
            HostWindowControl(
                watch: { self.report = $0 },
                activate: { self.requests.append("activate") },
                hide: { self.requests.append("hide") },
                requestAttention: { self.requests.append("attention") },
                quit: { self.requests.append("quit") })
        }
    }

    private let window = Window()
    private var events: [PlatformApplicationEvent] = []

    private func run(_ body: @escaping (PlatformApplication) throws -> Void) {
        let base = Platform.current
        defer { Platform.install(base) }
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        Platform.install(LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle, control: window.control))
        let application = Platform.current.application
        let tokens = PlatformApplicationEvent.allCases.map { event in
            NotificationCenter.default.addObserver(forName: application.notification(event), object: nil, queue: nil) { [weak self] _ in self?.events.append(event) }
        }
        defer { tokens.forEach(NotificationCenter.default.removeObserver) }
        XCTAssertFalse(application.isRunning)
        XCTAssertTrue(LinuxPlatform.run {
            XCTAssertTrue(application.isRunning)
            do { try body(application) } catch { XCTFail("\(error)") }
            return true
        })
        XCTAssertFalse(application.isRunning || application.isActive || application.isVisible)
    }

    private func take() -> [PlatformApplicationEvent] {
        defer { events = [] }
        return events
    }

    func testTheApplicationFollowsItsWindow() {
        run { [self] application in
            XCTAssertEqual(take(), [.didFinishLaunching])
            XCTAssertFalse(application.isActive || application.isVisible)
            window.report(true, true)
            XCTAssertTrue(application.isActive && application.isVisible)
            XCTAssertEqual(take(), [.didBecomeActive, .didChangeOcclusionState])
            window.report(false, true)
            XCTAssertTrue(!application.isActive && application.isVisible)
            XCTAssertEqual(take(), [.willResignActive, .didResignActive])
            window.report(false, false)
            XCTAssertFalse(application.isVisible || application.isHidden)
            XCTAssertEqual(take(), [.didChangeOcclusionState])
        }
        XCTAssertEqual(take(), [.willTerminate])
    }

    func testOnlyAWindowThatTheAppHidIsHidden() {
        run { [self] application in
            window.report(true, true)
            application.hide()
            XCTAssertFalse(application.isHidden)
            window.report(false, true)
            window.report(false, false)
            XCTAssertTrue(application.isHidden)
            application.activate(ignoringOtherApps: true)
            XCTAssertTrue(application.isHidden)
            window.report(false, true)
            window.report(true, true)
            XCTAssertTrue(application.isActive && !application.isHidden)
            window.report(false, false)
            XCTAssertFalse(application.isHidden)
            _ = take()
            application.hide()
            XCTAssertTrue(application.isHidden)
            XCTAssertEqual(take(), [.didHide])
            XCTAssertEqual(window.requests, ["hide", "activate", "hide"])
        }
    }

    func testAWindowThatStaysOnScreenIsNotHiddenLater() {
        run { [self] application in
            window.report(true, true)
            application.hide()
            window.report(false, true)
            window.report(true, true)
            window.report(false, false)
            XCTAssertFalse(application.isHidden)
        }
    }

    func testActivatingAtOnceCancelsHiding() {
        run { [self] application in
            window.report(true, true)
            application.hide()
            application.activate(ignoringOtherApps: false)
            window.report(false, false)
            XCTAssertFalse(application.isHidden)
        }
    }

    func testQuittingAsksTheWindowOnceAndStopsReports() {
        run { [self] application in
            window.report(true, true)
            _ = take()
            application.terminate()
            application.terminate()
            window.report(false, false)
            XCTAssertEqual(window.requests, ["quit"])
        }
        XCTAssertEqual(take(), [.willTerminate])
    }

    func testRequestsForAttentionAreNumbered() {
        run { [self] application in
            XCTAssertEqual(application.requestUserAttention(.informational), 1)
            XCTAssertEqual(application.requestUserAttention(.critical), 2)
            XCTAssertEqual(window.requests, ["attention", "attention"])
        }
    }

    func testTheKeyWindowCanBeWatched() {
        run { [self] application in
            XCTAssertNil(application.keyWindow)
            window.report(true, true)
            let key = try XCTUnwrap(application.keyWindow)
            var seen: [PlatformWindowEvent] = []
            let observation = application.observeWindow(key, [.focus, .occlusion, .minimization]) { seen.append($0) }
            window.report(false, true)
            application.hide()
            window.report(false, false)
            XCTAssertEqual(seen, [.focus, .minimization, .occlusion])
            XCTAssertTrue(application.windowState(key).isMinimized)
            observation.cancel()
            window.report(true, true)
            XCTAssertEqual(seen.count, 3)
            XCTAssertEqual(application.windowState(key), PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true))
        }
    }

    func testARealWindow() throws {
        guard let driver = ProcessInfo.processInfo.environment["LOOM_WINDOW_SMOKE"] else { throw XCTSkip("LOOM_WINDOW_SMOKE is not set") }
        let base = Platform.current
        defer { Platform.install(base) }
        LinuxPlatform.install()
        loom_host_attend { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
        let application = Platform.current.application
        func main<T>(_ work: @escaping () -> T) -> T {
            let done = DispatchSemaphore(value: 0)
            var result: T?
            HostMainQueue.async {
                result = work()
                done.signal()
            }
            done.wait()
            return result!
        }
        func expect(_ step: String, _ isDone: @escaping () -> Bool) {
            let end = Date(timeIntervalSinceNow: 10)
            while !main(isDone), Date() < end { Thread.sleep(forTimeInterval: 0.05) }
            main { FileHandle.standardError.write(Data("window smoke: \(step): active \(application.isActive), hidden \(application.isHidden), visible \(application.isVisible)\n".utf8)) }
            XCTAssertTrue(main(isDone), step)
        }
        func drive(_ step: String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: driver)
            process.arguments = [step]
            XCTAssertNoThrow(try process.run(), step)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, step)
        }
        let finished = expectation(description: "finished")
        Thread.detachNewThread {
            let shown = { application.isActive && application.isVisible && !application.isHidden }
            expect("open", shown)
            main { application.hide() }
            expect("hide") { application.isHidden && !application.isActive && !application.isVisible }
            main { application.activate(ignoringOtherApps: true) }
            expect("activate", shown)
            drive("cover")
            expect("cover") { !application.isActive && !application.isHidden }
            main { _ = application.requestUserAttention(.informational) }
            drive("attention")
            main { application.activate(ignoringOtherApps: true) }
            expect("activate again", shown)
            drive("calm")
            finished.fulfill()
            main { application.terminate() }
        }
        XCTAssertTrue(LinuxPlatform.run {
            loom_host_run("Loom window smoke", 480, 320, { _, _, _, _ in }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in })
        })
        wait(for: [finished], timeout: 1)
        XCTAssertFalse(application.isRunning)
    }
}
