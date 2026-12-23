#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformWindows

final class HostProcessShell: WindowsProcessShell {
    private static let lock = NSLock()
    private static var text: String?

    var currentProcessIdentifier: Int32 { ProcessInfo.processInfo.processIdentifier }

    func process(_ processIdentifier: Int32) -> WindowsProcessRecord? {
        guard let id = UInt32(exactly: processIdentifier), let start = UInt64(exactly: loom_process_start(id)) else { return nil }
        return WindowsProcessRecord(startTime: start, displayName: Self.read { loom_process_name(id) { HostProcessShell.text = String(cString: $0) } })
    }

    func foregroundWindow() -> WindowsWindowRecord? { record(loom_process_foreground()) }

    func windows(of processIdentifier: Int32) -> [WindowsWindowRecord] {
        guard let id = UInt32(exactly: processIdentifier) else { return [] }
        return (0..<loom_process_windows(id)).compactMap { record(loom_process_window($0)) }
    }

    func restore(_ handle: UInt) -> Bool { loom_process_restore(UInt64(handle)) }

    func focus(_ handle: UInt) -> Bool { loom_process_focus(UInt64(handle)) }

    private func record(_ window: LoomProcessWindow) -> WindowsWindowRecord? {
        guard window.handle != 0, let process = Int32(exactly: window.process) else { return nil }
        let title = Self.read { loom_process_frame_title(window.handle) { HostProcessShell.text = String(cString: $0) } }
        return WindowsWindowRecord(handle: UInt(window.handle), processIdentifier: process, displayName: title, isEnabled: window.enabled,
                                   isVisible: window.visible, isCloaked: window.cloaked, isToolWindow: window.tool, isTopLevel: window.top_level,
                                   isMinimized: window.minimized, isLastActive: window.last_active)
    }

    private static func read(_ ask: () -> Void) -> String? {
        lock.withLock {
            text = nil
            ask()
            return text
        }
    }
}
#endif
