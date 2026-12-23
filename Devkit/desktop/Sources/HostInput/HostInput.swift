import Foundation
import PlatformServices

public final class HostInput: PlatformInput {
    private let base: PlatformInput
    private let idle: () -> TimeInterval
    private let languages: () -> (all: [String], selected: String?)?

    public init(base: PlatformInput, idle: @escaping () -> TimeInterval, languages: @escaping () -> (all: [String], selected: String?)? = { nil }) {
        self.base = base
        self.idle = idle
        self.languages = languages
    }

    public var idleTime: TimeInterval { idle() }
    public var interactionIdleTime: TimeInterval { idle() }
    public var keyboardLanguages: [String] { languages()?.all ?? base.keyboardLanguages }
    public var keyboardLanguage: String? {
        guard let languages = languages() else { return base.keyboardLanguage }
        return languages.selected
    }
    public var keyboardSelectionDidChange: Notification.Name { base.keyboardSelectionDidChange }
    public var currentEvent: PlatformInputEvent? { base.currentEvent }
    public var mouseLocation: CGPoint { base.mouseLocation }
    public var pressedMouseButtons: Int { base.pressedMouseButtons }
    public var hasMonitoringPermission: Bool { base.hasMonitoringPermission }

    public func requestMonitoringPermission() { base.requestMonitoringPermission() }
    public func latinCharacter(forKeyCode keyCode: UInt16) -> String? { base.latinCharacter(forKeyCode: keyCode) }
    public func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? { base.pointerEvent(kind, at: point, in: window) }
    public func postEvent(_ event: PlatformInputEvent, atStart: Bool) { base.postEvent(event, atStart: atStart) }
    public func monitorGlobalShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? { base.monitorGlobalShortcuts(handler) }
    public func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation? { base.monitorLocalShortcuts(handler) }
    public func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? { base.monitorLocal(mask: mask, handler: handler) }
    public func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? { base.monitorGlobal(mask: mask, handler: handler) }
}
