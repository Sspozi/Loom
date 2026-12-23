import Foundation

public typealias LoomAccessibilityText = (string: NSString, links: [(range: NSRange, target: String)])

public enum LoomAccessibilityRole {
    case button, checkBox, radioButton, staticText, link, image, slider, levelIndicator, progressIndicator, group, row, menuItem, tabGroup, textField, radioGroup

    public init(_ state: LoomSpokenContent.State) {
        self = state == .radioButton ? .radioButton : .checkBox
    }

    public init?(named name: String) {
        guard !name.isEmpty else { return nil }
        if let state = LoomSpokenContent.State(role: name) {
            self.init(state)
            return
        }
        switch name {
        case "button", "buttonWithChildren": self = .button
        case "staticText", "staticTextValue", "text", "sensitive": self = .staticText
        case "link": self = .link
        case "image": self = .image
        case "slider": self = .slider
        case "levelIndicator": self = .levelIndicator
        case "progressIndicator": self = .progressIndicator
        case "group", "groupWithChildren": self = .group
        case "row": self = .row
        case "menuItem": self = .menuItem
        case "tabGroup": self = .tabGroup
        default: return nil
        }
    }

    public static func exposesChildren(named name: String) -> Bool { name == "groupWithChildren" || name == "buttonWithChildren" }

    public var holdsState: Bool { self == .checkBox || self == .radioButton }
}

public protocol LoomAccessibilityReader {
    var hasAdjustables: Bool { get }
    var readsSensitive: Bool { get }
    func pressAction(for e: Element) -> Int32?
    func isReadable(_ e: Element) -> Bool
    func offersTextActions(_ e: Element) -> Bool
    func styledText(_ e: Element) -> LoomAccessibilityText?
    func secretText(_ e: Element) -> String?
}

public extension LoomAccessibilityReader {
    func role(of e: Element) -> LoomAccessibilityRole? {
        var parsedText: NSString?
        return role(of: e, parsedText: &parsedText)
    }

    func role(of e: Element, parsedText: inout NSString?) -> LoomAccessibilityRole? {
        let explicit = e.style.accessibilityRole
        if explicit == "none" { return nil }
        if let role = LoomAccessibilityRole(named: explicit) { return role }
        if hasAdjustables, e.style.onAccessibilityAdjust != nil, e.style.onTap == nil, pressAction(for: e) == nil { return .slider }
        switch e.kind {
        case .text:
            if offersTextActions(e) { return .group }
            if e.layoutParent?.kind == .button || e.layoutParent?.style.onTap != nil { return nil }
            if pressAction(for: e) != nil { return .button }
            guard let text = styledText(e) else { return .staticText }
            parsedText = text.string
            if text.links.isEmpty { return .staticText }
            return e.singleLink(in: text) == nil ? .group : .link
        case .button: return .button
        case .toggle: return .checkBox
        case .slider, .stepSlider: return .slider
        case .progress: return .progressIndicator
        case .image: return !e.style.checkmark.isEmpty ? .checkBox : (e.style.accessibilityLabel.isEmpty ? nil : .image)
        case .textField, .searchField, .tokenField: return .textField
        case .segments: return .radioGroup
        case .chart: return .image
        case .chartPreview: return .slider
        case .chartLegend: return .group
        default:
            if e.style.onTap != nil || pressAction(for: e) != nil { return .button }
            return e.style.accessibilityLabel.isEmpty || holdsReadableViews(e) ? nil : .group
        }
    }

    private func holdsReadableViews(_ e: Element) -> Bool {
        e.children.contains { child in
            guard !child.style.hidden, child.style.accessibilityRole != "none", e.hostsChosenAlternative(child) else { return false }
            return child.kind.isScroll || child.kind.isFieldInput || !child.style.accessibilityLabel.isEmpty
                || isReadable(child) || role(of: child) != nil || holdsReadableViews(child)
        }
    }

    func text(of e: Element, parsed: NSString? = nil) -> String {
        let raw: String
        if !e.style.secretText.isEmpty {
            raw = readsSensitive ? secretText(e) ?? "" : ""
        } else if let styled = parsed ?? styledText(e)?.string {
            raw = styled as String
        } else {
            raw = e.style.text
        }
        let solid = { (c: Unicode.Scalar) in (33...126).contains(c.value) || c.properties.isAlphabetic }
        guard let first = raw.unicodeScalars.first, let last = raw.unicodeScalars.last, !solid(first) || !solid(last) else { return raw }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public extension Element {
    func singleLink(in content: @autoclosure () -> LoomAccessibilityText?) -> String? {
        guard style.onTap == nil, let text = content(), text.links.count == 1, let link = text.links.first,
              link.range.location >= 0, NSMaxRange(link.range) <= text.string.length else { return nil }
        let whole = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let part = text.string.substring(with: link.range).trimmingCharacters(in: .whitespacesAndNewlines)
        return !whole.isEmpty && part == whole ? link.target : nil
    }
}
