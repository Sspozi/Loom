import Foundation
import LoomCore

typealias LoomAccessibilityText = (string: NSString, links: [(range: NSRange, target: String)])

enum LoomAccessibilityRole {
    case button, checkBox, radioButton, staticText, link, image, slider, levelIndicator, progressIndicator, group, row, menuItem, tabGroup, textField, radioGroup

    init(_ state: LoomSpokenContent.State) {
        self = state == .radioButton ? .radioButton : .checkBox
    }

    init?(named name: String) {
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

    static func exposesChildren(named name: String) -> Bool { name == "groupWithChildren" || name == "buttonWithChildren" }

    var holdsState: Bool { self == .checkBox || self == .radioButton }
}

enum LoomAccessibilityValue: Equatable {
    case text(String)
    case number(Double)
    case state(Bool)
}

struct LoomAccessibilityInfo: Equatable {
    var role: LoomAccessibilityRole
    var label: String
    var value: LoomAccessibilityValue?
    var help: String?
    var enabled: Bool
}

enum LoomShownControl {
    case step(Int)
    case chart(ChartType, seriesCount: Int)
    case chartPreview(ClosedRange<Double>, zoomed: Bool)
    case chartLegend([ChartSeries], visible: [Bool])
}

protocol LoomAccessibilityHost: AnyObject {
    var runtime: LoomRuntime { get }
    var trust: LoomTrust { get }
    var readsSensitive: Bool { get }
    func isInteractive(_ e: Element) -> Bool
    func hasNativeView(_ e: Element) -> Bool
    func offersTextActions(_ e: Element) -> Bool
    func styledText(_ e: Element) -> LoomAccessibilityText?
    func secretText(_ e: Element) -> String?
    func shownControl(_ e: Element) -> LoomShownControl?
}

extension LoomAccessibilityHost {
    func accessibilityPressAction(for element: Element) -> Int32? {
        trust == .app ? element.style.onAccessibilityPress : nil
    }

    func accessibilityRole(for e: Element) -> LoomAccessibilityRole? {
        var parsedText: NSString?
        return accessibilityRole(for: e, parsedText: &parsedText)
    }

    private func accessibilityRole(for e: Element, parsedText: inout NSString?) -> LoomAccessibilityRole? {
        let explicit = e.style.accessibilityRole
        if explicit == "none" { return nil }
        if let role = LoomAccessibilityRole(named: explicit) { return role }
        if runtime.hasAdjustables, e.style.onAccessibilityAdjust != nil, e.style.onTap == nil, accessibilityPressAction(for: e) == nil { return .slider }
        switch e.kind {
        case .text:
            if offersTextActions(e) { return .group }
            if e.layoutParent?.kind == .button || e.layoutParent?.style.onTap != nil { return nil }
            if accessibilityPressAction(for: e) != nil { return .button }
            guard let text = styledText(e) else { return .staticText }
            parsedText = text.string
            if text.links.isEmpty { return .staticText }
            return singleLink(e, in: text) == nil ? .group : .link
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
            if e.style.onTap != nil || accessibilityPressAction(for: e) != nil { return .button }
            return e.style.accessibilityLabel.isEmpty || holdsReadableViews(e) ? nil : .group
        }
    }

    private func holdsReadableViews(_ e: Element) -> Bool {
        e.children.contains { child in
            guard !child.style.hidden, child.style.accessibilityRole != "none", e.hostsChosenAlternative(child) else { return false }
            return child.kind.isScroll || child.kind.isFieldInput || hasNativeView(child) || !child.style.accessibilityLabel.isEmpty
                || accessibilityRole(for: child) != nil || holdsReadableViews(child)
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
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func accessibilityTextLinks(_ e: Element) -> LoomAccessibilityText? {
        e.kind == .text ? styledText(e) : nil
    }

    func singleLink(_ e: Element) -> String? {
        singleLink(e, in: accessibilityTextLinks(e))
    }

    func singleLink(_ e: Element, in content: @autoclosure () -> LoomAccessibilityText?) -> String? {
        guard e.style.onTap == nil, let text = content(), text.links.count == 1, let link = text.links.first else { return nil }
        let whole = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let part = text.string.substring(with: link.range).trimmingCharacters(in: .whitespacesAndNewlines)
        return !whole.isEmpty && part == whole ? link.target : nil
    }

    func label(for e: Element) -> String {
        accessibilityInfo(for: e, prefix: "").label
    }

    func accessibilityInfo(for e: Element, prefix: String) -> LoomAccessibilityInfo {
        let style = e.style, explicit = style.accessibilityValue, help = style.accessibilityHelp
        var parsedText: NSString?
        let role = accessibilityRole(for: e, parsedText: &parsedText) ?? .group
        var info = LoomAccessibilityInfo(role: role, label: style.accessibilityLabel, help: help.isEmpty ? nil : help, enabled: !style.disabled)
        switch e.kind {
        case .text where style.accessibilityRole == "staticTextValue":
            info.value = .text(explicit.asString ?? text(of: e))
        case .text:
            if info.label.isEmpty { info.label = text(of: e, parsed: parsedText) }
            if explicit != .null {
                info.value = role.holdsState ? .state(explicit.isTruthy) : .text(explicit.text)
            } else if role == .staticText {
                info.value = .text(info.label)
            }
        case .toggle:
            if info.label.isEmpty { info.label = e.children.first.map { text(of: $0) } ?? "" }
            info.value = .state(style.value != 0)
        case .image where !style.checkmark.isEmpty:
            info.role = LoomAccessibilityRole(named: style.accessibilityRole) ?? .checkBox
            info.value = .state(style.value != 0)
        case .slider, .progress:
            info.value = explicit != .null ? .text(explicit.text) : .number(style.value)
        case .stepSlider:
            let options = LoomStepOption.read(style.steps).options
            if info.label.isEmpty { info.label = [options.first, options.last].compactMap { $0?.label }.joined(separator: " \u{2013} ") }
            let index = shownStep(of: e, count: options.count)
            info.value = explicit != .null ? .text(explicit.text) : options.indices.contains(index) ? .text(options[index].label) : nil
        case .textField, .searchField:
            if info.label.isEmpty { info.label = style.placeholder }
            info.value = style.secure ? nil : .text(style.text)
        case .tokenField:
            if info.label.isEmpty { info.label = style.placeholder }
            let titles = LoomInputToken.list(style.steps).map(\.title) + (style.text.isEmpty ? [] : [style.text])
            info.value = .text(titles.joined(separator: ", "))
        case .segments:
            let titles = LoomSegmentOption.read(style.steps).map(\.title)
            info.value = LoomSegmentSelection.exactIndex(of: style.value, count: titles.count).map { .text(titles[$0]) }
        case .chart, .chartPreview, .chartLegend:
            let chart = chartAccessibility(of: e)
            if info.label.isEmpty { info.label = chart.label }
            info.value = .text(chart.value)
        default:
            readContent(of: e, prefix: prefix, into: &info)
        }
        return info
    }

    private func shownStep(of e: Element, count: Int) -> Int {
        guard case let .step(index) = shownControl(e) else { return LoomStepSliderGeometry.index(of: e.style.value, count: count) }
        return index
    }

    private func chartAccessibility(of e: Element) -> ChartAccessibility {
        let style = e.style, shown = shownControl(e)
        switch e.kind {
        case .chartPreview:
            guard case let .chartPreview(range, _) = shown else { return ChartAccessibility(range: ChartRange.parse(style.chartRange)) }
            return ChartAccessibility(range: range)
        case .chartLegend:
            guard case let .chartLegend(series, visible) = shown else { return ChartAccessibility(names: ChartLegendLayout.titles(from: style.series)) }
            return ChartAccessibility(series: series, visible: visible)
        default:
            let options = ChartOptions.parse(style.chartOptions)
            guard case let .chart(type, count) = shown else { return ChartAccessibility(options: options, type: ChartType.parse(style.chartType), seriesCount: nil) }
            return ChartAccessibility(options: options, type: type, seriesCount: count)
        }
    }

    private func readContent(of e: Element, prefix: String, into info: inout LoomAccessibilityInfo) {
        let content = LoomSpokenContent(of: e, readsSensitive: readsSensitive) { text(of: $0) }
        if LoomAccessibilityRole(named: e.style.accessibilityRole) == nil, let state = content.state { info.role = LoomAccessibilityRole(state.kind) }
        let explicit = e.style.accessibilityValue, (label, details) = content.named(info.label)
        info.label = label
        if info.role.holdsState {
            info.value = .state(content.isOn(explicit))
            let spoken = explicit.asString ?? details.joined(separator: ", ")
            if !spoken.isEmpty { info.label = label.isEmpty ? spoken : "\(label), \(spoken)" }
        } else if explicit != .null {
            let text = LoomSpokenContent.trimmed(explicit.text)
            info.value = text.isEmpty ? nil : .text(text)
        } else if !details.isEmpty {
            info.value = .text(LoomSpokenContent.trimmed(details.joined(separator: ", ")))
        }
        info.label = LoomSpokenContent.trimmed(info.label)
        if !prefix.isEmpty { info.label = "\(prefix), \(info.label)" }
        if info.help == nil, !content.help.isEmpty { info.help = content.help }
    }

    func valueWhileBusy(_ value: LoomAccessibilityValue?, of e: Element, loading: String) -> LoomAccessibilityValue? {
        guard runtime.hasBusy, e.isInBusySubtree, isInteractive(e) else { return value }
        switch value {
        case .number, .state: return value
        case let .text(text) where !text.isEmpty: return .text(text + ", " + loading)
        case .text, nil: return .text(loading)
        }
    }
}

extension Element {
    var furthestScrollOffset: CGFloat { kind == .hscroll ? max(0, contentSize.width - frame.width) : maxScrollOffset }

    var scrolledFraction: Double {
        let furthest = furthestScrollOffset, offset = kind == .hscroll ? scrollOffset.x : scrollOffset.y
        return furthest > 0 ? Double(offset / furthest) : 0
    }
}
