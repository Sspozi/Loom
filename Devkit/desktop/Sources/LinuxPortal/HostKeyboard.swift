import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

final class HostKeyboard {
    private static let lock = NSLock()
    private static let registry = LinuxKeyboardLanguages.Registry()
    private static var found: LinuxKeyboardLanguages?

    private init() {}

    static func connect() -> HostKeyboard? {
        let connected = loom_keyboard_observe {
            NotificationCenter.default.post(name: Platform.current.input.keyboardSelectionDidChange, object: nil)
        }
        return connected ? HostKeyboard() : nil
    }

    func languages() -> (all: [String], selected: String?)? {
        Self.lock.withLock {
            Self.found = nil
            loom_keyboard_layouts { layouts, variants, selected in
                HostKeyboard.found = HostKeyboard.registry?.resolve(layouts: String(cString: layouts), variants: String(cString: variants), activeGroup: Int(selected))
            }
            return Self.found.map { ($0.keyboardLanguages, $0.keyboardLanguage) }
        }
    }
}
