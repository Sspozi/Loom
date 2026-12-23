import LoomCore

struct LoomNamedAction: Equatable {
    let name: String
    let index: Int
    let action: Int32

    static func offered(by e: Element) -> [LoomNamedAction] {
        guard let action = e.style.onAccessibilityAction, !e.style.disabled else { return [] }
        return names(of: e).enumerated().compactMap { index, name in
            name.isEmpty ? nil : LoomNamedAction(name: name, index: index, action: action)
        }
    }

    func isOffered(by e: Element) -> Bool {
        guard !e.style.disabled, !e.style.hidden, e.style.onAccessibilityAction == action else { return false }
        let names = Self.names(of: e)
        return names.indices.contains(index) && names[index] == name
    }

    private static func names(of e: Element) -> [String] {
        let names = e.style.accessibilityActions
        return names.isEmpty ? [e.style.accessibilityAction] : names
    }
}

enum LoomSwipeAction {
    static func offered(to e: Element) -> (row: Element, options: [LoomSwipeOptionFields])? {
        var row: Element? = e
        while let x = row, x.style.onReveal == nil { row = x.parent }
        guard let row, !row.style.disabled else { return nil }
        let named = LoomNamedAction.offered(by: e).map(\.name)
        return (row, options(of: row).filter { !$0.title.isEmpty && !named.contains($0.title) })
    }

    static func action(for id: String, of row: Element) -> Int32? {
        guard !row.style.disabled, let action = row.style.onReveal, options(of: row).contains(where: { $0.id == id }) else { return nil }
        return action
    }

    private static func options(of row: Element) -> [LoomSwipeOptionFields] {
        guard case let .record(fields) = row.style.reveal, !LoomSwipeOptionLists.drags(fields) else { return [] }
        let lists = LoomSwipeOptionLists(fields)
        return LoomSwipeOptionFields.list(lists.leading) + LoomSwipeOptionFields.list(lists.trailing)
    }
}

enum LoomChartStep: Equatable {
    case page(Int)
    case period(ChartAccessibility.Period)
    case series(Int)
}

extension Element {
    var takesSliderSteps: Bool { kind == .slider && !style.disabled && isInteractive }
}

extension LoomAccessibilityHost {
    func isAdjustable(_ e: Element) -> Bool {
        runtime.hasAdjustables && e.style.onAccessibilityAdjust != nil && !e.style.disabled
    }

    func takesAccessibilityAdjust(_ e: Element) -> Bool {
        e.takesSliderSteps || (e.kind == .stepSlider && isInteractive(e)) || isAdjustable(e)
    }

    func takesAccessibilityPress(_ e: Element) -> Bool {
        accessibilityPressAction(for: e) != nil || singleLink(e) != nil ? !e.style.disabled : isInteractive(e)
    }

    func localizedAction(_ key: String, _ fallback: String) -> String {
        let text = runtime.environment?.localized(key) ?? key
        return text == key ? fallback : text
    }

    func chartSteps(for e: Element) -> [(name: String, step: LoomChartStep)] {
        guard !e.style.disabled else { return [] }
        switch e.kind {
        case .chartPreview:
            if case .chartPreview(_, zoomed: true) = shownControl(e) {
                return [(localizedAction("VoiceOver.Common.Previous", "Previous"), .page(-1)), (localizedAction("VoiceOver.Common.Next", "Next"), .page(1))]
            }
            return ChartAccessibility.Period.allCases.map { ($0.name, .period($0)) }
        case .chartLegend:
            guard case let .chartLegend(series, _) = shownControl(e) else { return [] }
            return series.enumerated().map { ($0.element.name, .series($0.offset)) }
        default:
            return []
        }
    }
}
