import CLoomHost
import PlatformLinux

final class HostPrograms: LinuxProcessShell {
    private let hasWindows = loom_programs_connect()

    var frontmostPID: Int32? {
        let process = hasWindows ? loom_programs_frontmost() : 0
        return process > 0 ? process : nil
    }

    func activationTarget(for pid: Int32) -> LinuxActivationTarget? {
        let window = hasWindows ? loom_programs_window(pid) : 0
        return window == 0 ? nil : .x11(windowID: window)
    }

    func requestNetActiveWindow(_ windowID: UInt32) { loom_programs_activate(windowID) }
    func sendXdgActivationToken(_ token: String, to pid: Int32) {}
}
