import Foundation
import LoomCore

extension LoomView {
    public static func keyName(_ event: LoomInputEvent) -> String? { LoomKeyNames.navigation(event.keyCode) }

    @_disfavoredOverload public static func keyModifiers(_ flags: LoomModifierFlags) -> Value { flags.names }

    public static func shortcutKeyName(_ event: LoomInputEvent) -> String? {
        LoomKeyNames.shortcut(event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: event.eventModifiers)
    }

    func ownKeyEvent<Event: LoomInputEvent>(_ event: Event?) -> Event? {
        guard let event, event.eventKind == .keyDown, let window, event.eventWindow === window else { return nil }
        return event
    }

    func focusTakesKey(_ name: String) -> Bool {
        guard let e = focused else { return false }
        return LoomFocusedControlKey.action(for: name, on: e) != nil
    }
}
