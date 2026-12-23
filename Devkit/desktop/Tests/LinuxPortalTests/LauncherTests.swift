import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class LauncherTests: XCTestCase {
    private func application(_ sent: @escaping (Int64) -> Void) throws -> PlatformApplication {
        let badge = try XCTUnwrap(LinuxLauncherBadge(desktopFile: "telegram.desktop") {
            sent($0.count)
            return true
        })
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        return LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle, launcher: badge).application
    }

    private func wait(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    func testTheLabelReachesTheLauncherAndTheInstalledApplication() throws {
        let base = Platform.current.application
        defer { base.dockBadgeLabel = nil }
        var counts: [Int64] = []
        let application = try application { counts.append($0) }
        for label in ["3", "3", "12", "new", nil] { application.dockBadgeLabel = label }
        XCTAssertEqual(counts, [0, 3, 12, 0])
        application.dockBadgeLabel = "7"
        XCTAssertEqual(application.dockBadgeLabel, base.dockBadgeLabel)
    }

    func testTheDesktopFileOfTheProcessIsUsed() {
        func file(_ environment: [String: String]) -> String { HostLauncher.desktopFile(environment: environment, process: 41) }
        XCTAssertEqual(file([:]), "telegram.desktop")
        XCTAssertEqual(file(["FLATPAK_ID": "org.example.App"]), "org.example.App.desktop")
        XCTAssertEqual(file(["GIO_LAUNCHED_DESKTOP_FILE": "/usr/share/applications/chat.desktop", "GIO_LAUNCHED_DESKTOP_FILE_PID": "41"]), "chat.desktop")
        XCTAssertEqual(file(["GIO_LAUNCHED_DESKTOP_FILE": "/usr/share/applications/terminal.desktop", "GIO_LAUNCHED_DESKTOP_FILE_PID": "40"]), "telegram.desktop")
    }

    func testTheWindowHasTheNameOfItsDesktopFile() {
        XCTAssertEqual(HostLauncher.applicationID("org.example.App.desktop"), "org.example.App")
    }

    func testLauncherUsesTheDesktopIDRelativeToTheApplicationsDirectory() {
        func file(_ path: String) -> String {
            HostLauncher.desktopFile(environment: [
                "XDG_DATA_HOME": "/home/me/.local/share",
                "XDG_DATA_DIRS": "/usr/local/share:/opt/share/",
                "GIO_LAUNCHED_DESKTOP_FILE": path,
                "GIO_LAUNCHED_DESKTOP_FILE_PID": "41"
            ], process: 41)
        }
        XCTAssertEqual(file("/home/me/.local/share/applications/vendor/chat/Telegram.desktop"), "vendor-chat-Telegram.desktop")
        XCTAssertEqual(file("/opt/share/applications/work/Telegram.desktop"), "work-Telegram.desktop")
        XCTAssertEqual(file("/tmp/applications/work/Telegram.desktop"), "Telegram.desktop")
    }

    func testTheCountOnTheSessionBus() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_LAUNCHER_SMOKE"] == "1")
        XCTAssertTrue(LinuxPlatform.install())
        let application = Platform.current.application
        for label in ["3", "120", nil] {
            application.dockBadgeLabel = label
            wait(0.3)
        }
        application.dockBadgeLabel = "5"
        wait(3)
    }
}
