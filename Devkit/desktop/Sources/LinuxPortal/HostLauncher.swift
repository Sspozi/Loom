import CLoomHost
import Foundation
import PlatformLinux

enum HostLauncher {
    private static var connected: LinuxLauncherBadge?

    static func connect() -> LinuxLauncherBadge? {
        if let connected { return connected }
        guard let badge = LinuxLauncherBadge(desktopFile: desktopFile(), send: { loom_launcher_update($0.uri, $0.count) }),
              loom_launcher_connect({ HostMainQueue.async { HostLauncher.connected?.launcherDidRestart() } }) else { return nil }
        connected = badge
        return badge
    }

    static func applicationID(_ desktopFile: String = desktopFile()) -> String { String(desktopFile.dropLast(".desktop".count)) }

    static func desktopFile(environment: [String: String] = ProcessInfo.processInfo.environment, process: Int32 = ProcessInfo.processInfo.processIdentifier) -> String {
        if let id = environment["FLATPAK_ID"], !id.isEmpty { return id + ".desktop" }
        if let path = environment["GIO_LAUNCHED_DESKTOP_FILE"], !path.isEmpty, environment["GIO_LAUNCHED_DESKTOP_FILE_PID"] == String(process) {
            return path.split(separator: "/").last.map(String.init) ?? path
        }
        return "telegram.desktop"
    }
}
