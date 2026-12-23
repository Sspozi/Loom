import Foundation

public struct LoomSpokenContent {
    public enum State: Equatable {
        case checkBox, radioButton, toggle

        public init?(role name: String) {
            guard !name.isEmpty else { return nil }
            switch name {
            case "checkBox", "checkbox": self = .checkBox
            case "radioButton", "radio": self = .radioButton
            case "switch": self = .toggle
            default: return nil
            }
        }
    }

    public private(set) var parts: [String] = []
    public private(set) var help = ""
    public private(set) var state: (kind: State, on: Bool)?

    public init() {}

    public init(of e: Element, readsSensitive: @autoclosure () -> Bool, text: (Element) -> String) {
        gather(e, readsSensitive, text)
    }

    private mutating func gather(_ e: Element, _ readsSensitive: () -> Bool, _ text: (Element) -> String) {
        for child in e.children where !child.style.hidden && e.hostsChosenAlternative(child) {
            let s = child.style
            if s.accessibilityRole == "none" || (s.accessibilityRole == "sensitive" && !readsSensitive()) { continue }
            if state == nil {
                if let kind = State(role: s.accessibilityRole) {
                    state = (kind, s.accessibilityValue == .null && !s.checkmark.isEmpty ? s.value != 0 : s.accessibilityValue.isTruthy)
                } else if child.kind == .toggle || (child.kind == .image && !s.checkmark.isEmpty) {
                    state = (child.kind == .toggle ? .toggle : .checkBox, s.value != 0)
                }
            }
            if help.isEmpty { help = s.accessibilityHelp }
            if !s.accessibilityLabel.isEmpty {
                parts.append(s.accessibilityLabel)
            } else if child.kind == .text {
                let words = text(child)
                if !words.isEmpty { parts.append(words) }
            } else {
                gather(child, readsSensitive, text)
            }
        }
    }

    public func named(_ label: String) -> (label: String, details: [String]) {
        label.isEmpty ? (parts.first ?? "", Array(parts.dropFirst())) : (label, [])
    }

    public func isOn(_ value: Value) -> Bool {
        value == .null ? state?.on ?? false : value.isTruthy
    }

    public static func isChevron(_ character: Character) -> Bool {
        character == ">" || character == "›" || character == "→" || character == "❯"
    }

    public static func trimmed(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = result.last, isChevron(last), result.count > 1 {
            result.removeLast()
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }
}
