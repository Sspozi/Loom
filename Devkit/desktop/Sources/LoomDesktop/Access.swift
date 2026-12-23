import CLoomHost
import Foundation
import LoomCore

struct Access {
    enum Role: UInt32 {
        case group, button, checkBox, radioButton, text, link, image, slider, progress, meter, field, area, search, secret, radioGroup, row, menuItem, tabGroup, tab, toggle

        init?(named name: String) {
            switch name {
            case "button", "buttonWithChildren": self = .button
            case "checkBox", "checkbox": self = .checkBox
            case "switch": self = .toggle
            case "radioButton", "radio": self = .radioButton
            case "staticText", "staticTextValue", "text": self = .text
            case "link": self = .link
            case "image": self = .image
            case "slider": self = .slider
            case "levelIndicator": self = .meter
            case "progressIndicator": self = .progress
            case "group", "groupWithChildren": self = .group
            case "row": self = .row
            case "menuItem": self = .menuItem
            case "tabGroup": self = .tabGroup
            default: return nil
            }
        }

        var holdsState: Bool { self == .checkBox || self == .radioButton || self == .toggle }
    }

    enum Action: UInt32 { case press, menu, increment, decrement, focus, edit, reveal, named }

    struct Allowed: OptionSet {
        let rawValue: UInt32
        static let press = Allowed(rawValue: 1 << 5), menu = Allowed(rawValue: 1 << 6), adjust = Allowed(rawValue: 1 << 7)
        static let focus = Allowed(rawValue: 1 << 9), edit = Allowed(rawValue: 1 << 11), reveal = Allowed(rawValue: 1 << 12)
    }

    struct Node {
        let element: Element
        weak var screen: Screen?
        var part: UInt32 = 0
        var role: Role
        var frame = CGRect.zero
        var label = ""
        var value = ""
        var help = ""
        var enabled = true
        var focused = false
        var on: Bool?
        var selected: Bool?
        var range: (value: Double, low: Double, high: Double)?
        var allowed: Allowed = []
        var names: [String] = []
        var link: String?

        var id: UInt64 { UInt64(UInt(bitPattern: ObjectIdentifier(element))) }

        var waiting: Node {
            var node = self
            node.enabled = false
            node.allowed = []
            node.names = []
            return node
        }

        func send() {
            var flags = allowed.rawValue
            if !enabled { flags |= 1 }
            if let on { flags |= on ? 6 : 2 }
            if let selected { flags |= selected ? 24 : 8 }
            if range != nil { flags |= 1 << 8 }
            if focused { flags |= 1 << 10 }
            loom_access_node(id, part, LoomAccessNode(x: Float(frame.minX), y: Float(frame.minY), w: Float(frame.width), h: Float(frame.height), role: role.rawValue, flags: flags,
                                                      value: range?.value ?? 0, low: range?.low ?? 0, high: range?.high ?? 0), Self.clean(label), Self.clean(value), Self.clean(help))
            for name in names { loom_access_action(Self.clean(name)) }
        }

        private static func clean(_ text: String) -> String {
            text.utf8.contains(0) ? text.replacingOccurrences(of: "\0", with: "") : text
        }
    }

    let screen: Screen
    let type: Typesetter
    let field: Field?
    let timeEntry: TimeEntry?
    let texts: FieldTexts
    let strings: [String: String]
    let place: (Element) -> Affine
    let embedded: (Element) -> Screen?

    func nodes(_ root: Element) -> [Node] {
        var found: [Node] = []
        visit(root, &found)
        prefix(&found)
        return found
    }

    private func visit(_ e: Element, _ found: inout [Node]) {
        let s = e.style
        if s.hidden || s.accessibilityRole == "none" || s.accessibilityRole == "sensitive" { return }
        let start = found.count
        defer {
            if s.busy {
                for i in start..<found.count { found[i] = found[i].waiting }
            }
        }
        if let inner = embedded(e) { return found.append(contentsOf: inner.accessNodes()) }
        if e.kind == .segments { return found.append(contentsOf: segments(e)) }
        if e.kind == .timePicker { return found.append(contentsOf: timeFields(e)) }
        if e.kind == .tokenField { found.append(contentsOf: tokens(e)) }
        let rich = rich(e)
        if let role = role(e, rich) {
            var node = describe(e, role, rich)
            node.frame = e.kind == .tokenField ? shown(type.tokens(e).input, in: e) : place(e).bounds(CGRect(origin: .zero, size: e.frame.size))
            node.selected = s.accessibilitySelected
            node.focused = field?.element === e
            node.allowed.formUnion(allowed(e))
            node.names = screen.rowMoves(e).map(\.name) + Self.names(e) + Self.swipes(e).map(\.title) + screen.chartSteps(e).map(\.name)
            node.link = single(e, rich)
            if node.link != nil, !s.disabled { node.allowed.insert(.press) }
            found.append(node)
            if node.link == nil, Self.linked(rich) { found.append(contentsOf: links(e)) }
            guard s.accessibilityRole.hasSuffix("WithChildren") else { return }
        }
        if e.isPager {
            let pages = e.layoutChildren
            if !pages.isEmpty { visit(pages[e.selectedPage], &found) }
            return
        }
        for c in e.children where e.hostsChosenAlternative(c) { visit(c, &found) }
    }

    static func names(_ e: Element) -> [String] {
        guard e.style.onAccessibilityAction != nil, !e.style.disabled else { return [] }
        let names = e.style.accessibilityActions
        return names.isEmpty ? [e.style.accessibilityAction] : names
    }

    static func swipes(_ e: Element) -> [SwipeOption] {
        let named = names(e)
        return SwipeOption.all(e).filter { !$0.title.isEmpty && !named.contains($0.title) }
    }

    private func allowed(_ e: Element) -> Allowed {
        let s = e.style
        var allowed: Allowed = [.reveal]
        if Screen.opensMenu(e) { allowed.insert(.menu) }
        if Field.takes(e) { return s.disabled ? allowed : allowed.union(Field.secret(e) ? .focus : [.focus, .edit]) }
        let charts = e.kind == .chart || e.kind == .chartPreview || e.kind == .chartLegend
        if s.onAccessibilityPress != nil ? !s.disabled : Screen.interactive(e) && e.kind != .slider && (!charts || s.onTap != nil) { allowed.insert(.press) }
        let slides = (e.kind == .slider || e.kind == .stepSlider) && e.isInteractive
        if !s.disabled, slides || s.onAccessibilityAdjust != nil { allowed.insert(.adjust) }
        if !s.disabled, slides { allowed.insert(.edit) }
        return allowed
    }

    private func role(_ e: Element, _ rich: LoomParsedSpans?) -> Role? {
        let s = e.style
        if let role = Role(named: s.accessibilityRole) { return role }
        switch e.kind {
        case .text:
            if e.layoutParent?.kind == .button || e.layoutParent?.style.onTap != nil { return nil }
            if s.onAccessibilityPress != nil || s.onTap != nil { return .button }
            return words(e, rich).isEmpty ? nil : single(e, rich) == nil ? .text : .link
        case .button: return .button
        case .toggle: return .toggle
        case .slider, .stepSlider: return .slider
        case .progress: return .progress
        case .image: return !s.checkmark.isEmpty ? .checkBox : s.onTap != nil ? .button : s.accessibilityLabel.isEmpty ? nil : .image
        case .textField: return Field.secret(e) ? .secret : Field.multiline(e) ? .area : .field
        case .searchField: return .search
        case .tokenField, .codeField: return Field.secret(e) ? .secret : .field
        case .keyEntry: return .field
        case .chart: return .image
        case .chartPreview: return .slider
        case .chartLegend: return .group
        default: return s.onTap != nil || s.onAccessibilityPress != nil ? .button : s.onAccessibilityAdjust != nil ? .slider : nil
        }
    }

    private func rich(_ e: Element) -> LoomParsedSpans? {
        e.kind != .text || (e.style.markdown.isEmpty && e.style.spans.isNull) ? nil : e.textRuns
    }

    private static func linked(_ rich: LoomParsedSpans?) -> Bool { rich?.rich.runs.contains { $0.link != nil || $0.opensHeader } ?? false }

    private func words(_ e: Element, _ rich: LoomParsedSpans?) -> String {
        e.style.secretText.isEmpty ? Self.bare(rich?.string ?? e.style.rawText) : ""
    }

    private static func bare(_ text: String) -> String {
        let solid = { (c: Unicode.Scalar) in (33...126).contains(c.value) || c.properties.isAlphabetic }
        guard let first = text.unicodeScalars.first, let last = text.unicodeScalars.last, !solid(first) || !solid(last) else { return text }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func explicit(_ e: Element) -> String { e.style.accessibilityValue == .null ? "" : e.style.accessibilityValue.text }

    private func describe(_ e: Element, _ role: Role, _ rich: LoomParsedSpans?) -> Node {
        let s = e.style
        var node = Node(element: e, screen: screen, role: role, label: s.accessibilityLabel, value: Self.explicit(e), help: s.accessibilityHelp, enabled: !s.disabled)
        switch e.kind {
        case .text:
            if s.accessibilityRole == "staticTextValue" {
                if node.value.isEmpty { node.value = words(e, rich) }
            } else if node.label.isEmpty {
                node.label = words(e, rich)
            }
        case .toggle:
            node.on = s.value != 0
        case .image where !s.checkmark.isEmpty:
            node.on = s.value != 0
        case .slider, .progress:
            let low = e.kind == .slider ? s.minValue : 0, high = e.kind == .slider ? s.maxValue : 1
            node.range = (s.value, low, high)
        case .stepSlider:
            let options = LoomStepOption.read(s.steps), index = screen.shownStep(e)
            node.range = (Double(index), 0, Double(max(0, s.stepCount - 1)))
            if node.label.isEmpty { node.label = [options.first, options.last].compactMap { $0?.label }.joined(separator: " \u{2013} ") }
            if node.value.isEmpty, options.indices.contains(index) { node.value = options[index].label }
        case .textField, .searchField, .tokenField, .codeField:
            if node.label.isEmpty { node.label = s.placeholder }
            if !Field.secret(e) { node.value = field?.element === e ? field?.edit.text ?? "" : texts.text(e) }
        case .keyEntry:
            if !node.value.isEmpty { node.help = node.value }
            node.value = s.text
        case .chart, .chartPreview, .chartLegend:
            let chart = ChartAccessibility(e)
            if node.label.isEmpty { node.label = chart.label }
            if node.value.isEmpty { node.value = chart.value }
        default:
            gather(e, &node)
        }
        if node.role == .text, !node.value.isEmpty {
            node.label = node.label.isEmpty || node.label == node.value ? node.value : "\(node.label), \(node.value)"
            node.value = ""
        }
        return node
    }

    private func gather(_ e: Element, _ node: inout Node) {
        let content = e.style.accessibilityRole.hasSuffix("WithChildren") ? LoomSpokenContent() : LoomSpokenContent(of: e, readsSensitive: false) { words($0, rich($0)) }
        if Role(named: e.style.accessibilityRole) == nil, let state = content.state {
            switch state.kind {
            case .checkBox: node.role = .checkBox
            case .radioButton: node.role = .radioButton
            case .toggle: node.role = .toggle
            }
        }
        var details: [String]
        (node.label, details) = content.named(node.label)
        while let last = details.last, last.allSatisfy(LoomSpokenContent.isChevron) { details.removeLast() }
        let rest = LoomSpokenContent.trimmed(details.joined(separator: ", "))
        if node.role.holdsState {
            node.on = content.isOn(e.style.accessibilityValue)
            node.value = e.style.accessibilityValue.asString ?? rest
        } else if node.value.isEmpty {
            node.value = rest
        }
        node.label = LoomSpokenContent.trimmed(node.label)
        if node.help.isEmpty { node.help = content.help }
    }

    private func segments(_ e: Element) -> [Node] {
        let s = e.style, pose = place(e), frames = screen.segmentFrames(of: e), menu: Allowed = s.onMenu == nil ? [] : .menu
        let options = LoomSegmentOption.read(s.steps), picked = LoomSegmentSelection.exactIndex(of: s.value, count: options.count)
        return zip(options, frames).enumerated().map { index, item in
            Node(element: e, screen: screen, part: UInt32(index), role: .radioButton, frame: pose.bounds(item.1), label: item.0.title, help: s.accessibilityHelp, enabled: !s.disabled,
                 on: index == picked, allowed: s.disabled ? [.reveal] : [.press, menu, .reveal])
        }
    }

    private func single(_ e: Element, _ rich: LoomParsedSpans?) -> String? {
        guard e.style.onTap == nil, let rich, !rich.rich.runs.contains(where: \.opensHeader) else { return nil }
        let runs = rich.rich.runs.filter { $0.link != nil }
        guard runs.count == 1, let run = runs.first else { return nil }
        let text = rich.string as NSString
        guard run.location >= 0, run.location + run.length <= text.length else { return nil }
        let part = text.substring(with: NSRange(location: run.location, length: run.length)).trimmingCharacters(in: .whitespacesAndNewlines)
        return part == text.trimmingCharacters(in: .whitespacesAndNewlines) ? run.link : nil
    }

    private func links(_ e: Element) -> [Node] {
        let pose = place(e)
        return type.links(e).enumerated().map { index, link in
            Node(element: e, screen: screen, part: UInt32(index + 1), role: .link, frame: pose.bounds(link.frame), label: link.text,
                 enabled: !e.style.disabled, allowed: e.style.disabled ? [.reveal] : [.press, .reveal], link: link.target)
        }
    }

    private func prefix(_ nodes: inout [Node]) {
        let controls = nodes.indices.filter { ![.text, .link, .group].contains(nodes[$0].role) && nodes[$0].part == 0 }
        let headings = LoomSpokenHeadings.find(for: controls, isText: { nodes[$0].role == .text }, label: { nodes[$0].label }, text: { nodes[$0].label })
        for (index, heading) in headings { nodes[index].label = "\(heading), \(nodes[index].label)" }
    }
}

extension Screen {
    func describe() {
        guard loom_access_active() else { return }
        let nodes = accessNodes()
        described = Dictionary(nodes.map { (Described(id: $0.id, part: $0.part), $0) }, uniquingKeysWith: { first, _ in first })
        for node in nodes { node.send() }
    }

    func perform(_ id: UInt64, part: UInt32, action: UInt32, value: Double, text: String) {
        guard let action = Access.Action(rawValue: action), let node = described[Described(id: id, part: part)], let owner = node.screen else { return }
        if action == .focus || action == .edit || action == .press && Field.takes(node.element) { release(except: owner) }
        owner.perform(node, action, value: value, text: text)
    }
}
