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
            let parts = path.split(separator: "/")
            if path.hasPrefix("/") {
                for folder in HostFiles.dataFolders(environment) {
                    let root = (folder + "/applications").split(separator: "/")
                    if parts.count > root.count, parts.starts(with: root) {
                        return parts.dropFirst(root.count).joined(separator: "-")
                    }
                }
            }
            return parts.last.map(String.init) ?? path
        }
        return "telegram.desktop"
    }
}
