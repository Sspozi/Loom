import Foundation
import LoomCompiler
import LoomCore

enum EditorPopupLayout {
    case completion
    case documentation
    case signature

    static let documentationWidth: CGFloat = 400

    static func documentationSize(fittingHeight: CGFloat) -> CGSize {
        CGSize(width: documentationWidth, height: min(340, fittingHeight))
    }

    static func signatureWidth(measured: CGFloat) -> CGFloat {
        min(560, max(280, measured + 16 + 20))
    }

    static func signatureSize(width: CGFloat, fittingHeight: CGFloat) -> CGSize {
        CGSize(width: width, height: max(30, min(92, fittingHeight)))
    }

    func frame(size: CGSize, anchor: CGRect, screen: CGRect?, parent: CGRect) -> CGRect {
        let inset: CGFloat = self == .completion ? -16 : -12
        let bounds = screen ?? parent.insetBy(dx: inset, dy: inset)
        let gap: CGFloat
        switch self {
        case .completion: gap = 3
        case .documentation: gap = 6
        case .signature: gap = 4
        }
        let x = anchor.minX - (self == .completion ? 24 : 0)
        let above = anchor.maxY + gap
        let below = anchor.minY - size.height - gap
        let useAbove = self == .completion ? below < bounds.minY : above + size.height <= bounds.maxY
        let origin = CGPoint(x: min(max(bounds.minX, x), bounds.maxX - size.width),
                             y: max(bounds.minY, min(useAbove ? above : below, bounds.maxY - size.height)))
        return CGRect(origin: origin, size: size)
    }
}

struct CompletionList {
    static let rowHeight: CGFloat = 40
    static let listWidth: CGFloat = 450
    static let widthWithDetail = listWidth + 1 + 360

    let items: [LoomCompletionItem]
    let range: NSRange
    let partial: String
    let hasDetail: Bool

    init(items: [LoomCompletionItem] = [], range: NSRange = NSRange(location: 0, length: 0), partial: String = "") {
        self.items = items
        self.range = range
        self.partial = partial
        hasDetail = items.contains { $0.doc != nil }
    }

    var size: CGSize {
        let height = CGFloat(min(items.count, 7)) * Self.rowHeight + 8
        return CGSize(width: hasDetail ? Self.widthWithDetail : Self.listWidth, height: max(hasDetail ? 210 : 46, height))
    }

    func item(at index: Int) -> LoomCompletionItem? {
        items.indices.contains(index) ? items[index] : nil
    }

    func row(from selected: Int, movingBy delta: Int) -> Int? {
        guard !items.isEmpty else { return nil }
        let (index, overflow) = selected.addingReportingOverflow(delta)
        if overflow { return delta > 0 ? items.count - 1 : 0 }
        return min(max(0, index), items.count - 1)
    }
}

struct EditorEntryRow {
    enum Title: Equatable {
        case name(String)
        case completion(matched: String, remaining: String, suffix: String)
    }

    let badge: String
    let tint: EditorTint
    let title: Title
    let summary: String
    let access: LoomAccess?
    let permission: String?

    var trustLabel: String? {
        if let permission, !permission.isEmpty { return permission }
        guard let access, access != .public else { return nil }
        return access.name
    }

    init(_ entry: LoomDocEntry) {
        badge = entry.kind.badgeText
        tint = EditorTint(entry.kind)
        title = .name(entry.name)
        summary = entry.summary
        access = entry.access
        permission = entry.permission
    }

    init(_ item: LoomCompletionItem, partial: String) {
        badge = item.kind.badgeText
        tint = EditorTint(item.kind)
        let name = item.label
        let matched = name.lowercased().hasPrefix(partial.lowercased()) ? partial.count : 0
        title = .completion(matched: String(name.prefix(matched)), remaining: String(name.dropFirst(matched)), suffix: Self.suffix(for: item))
        summary = item.summary.isEmpty ? item.detail : item.summary
        access = item.access
        permission = item.permission
    }

    private static func suffix(for item: LoomCompletionItem) -> String {
        guard let doc = item.doc else { return "" }
        var parameters: String { doc.parameters.map(\.displayLabel).joined(separator: ", ") }
        switch item.kind {
        case .pure, .action, .source, .async, .component, .function, .timer:
            if let result = doc.returnType, !doc.parameters.isEmpty || !result.isEmpty {
                return "(\(parameters)) -> \(result)"
            }
            return "(\(parameters))"
        case .modifier:
            return doc.parameters.isEmpty ? "" : "(\(parameters))"
        case .field:
            if let result = doc.returnType, !result.isEmpty { return ": \(result)" }
            return ""
        default:
            return ""
        }
    }
}

extension LoomSignatureHelp {
    var popupSummary: String {
        guard parameters.indices.contains(activeParameter) else { return summary }
        return parameters[activeParameter].summary ?? summary
    }
}
