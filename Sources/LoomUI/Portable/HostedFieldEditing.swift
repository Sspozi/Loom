import LoomCore

extension LoomHostedField {
    struct Edit {
        let text: String
        let replace: Bool
    }

    enum Command: Equatable {
        case pass
        case handled
        case remove(Int32)
        case submitSecret
        case submit(Int32)
    }

    static func edit(_ field: Element, in source: LoomRuntime, text: @autoclosure () -> String,
                     secret: (Value) -> Void, current: @autoclosure () -> Bool) -> Edit? {
        if !field.style.secretField.isEmpty {
            secret(.string(text()))
            return nil
        }
        if field.style.binding != nil {
            source.writeBinding(field, .string(text()))
        } else if let change = field.style.onChange {
            source.perform(action: change, on: field, arguments: [.string(text())])
        }
        guard current() else { return nil }
        let binding = field.style.binding
        let bound = binding.map { source.slots[Int($0)].text } ?? field.style.text
        return Edit(text: bound, replace: binding != nil && bound != text())
    }

    static func command(_ field: Element, taken: Bool, backspace: Bool, newline: Bool, empty: @autoclosure () -> Bool) -> Command {
        if taken { return .handled }
        if backspace, let action = field.style.onRemove, empty() { return .remove(action) }
        guard newline else { return .pass }
        if !field.style.secretField.isEmpty { return .submitSecret }
        return field.style.onTap.map(Command.submit) ?? .handled
    }
}
