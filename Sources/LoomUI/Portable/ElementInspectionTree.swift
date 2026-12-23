import Foundation
import LoomCore

struct ElementInspectionQuery {
    static let everything = ElementInspectionQuery(limit: 5001, details: true, tokens: 64000, analysis: true)

    var limit: Int
    var details = false
    var element: String?
    var question: String?
    var tokens = 8000
    var analysis = false
}

@MainActor
private struct ElementInspectionWalk<Host: ElementInspectionHost> {
    let host: Host
    let query: ElementInspectionQuery
    let redactor: LoomRedactor
    var rows: [[String: Any]] = []
    var remaining: Int
    var found = false

    var isFull: Bool { rows.count >= query.limit || remaining <= 0 }

    mutating func visit(_ e: Element, depth: Int, path: String, inside: Bool) {
        guard !isFull, query.details || !e.style.hidden else { return }
        let selected = inside || (!found && (query.element == e.style.id || query.element == path))
        if selected { found = true }
        let shown = selected && !e.kind.isTransparent
        if shown {
            guard add(e, depth: depth, path: path), query.question == nil else { return }
        }
        for (index, child) in e.children.enumerated() where e.hostsChosenAlternative(child) {
            if found && !selected || isFull { break }
            visit(child, depth: shown ? depth + 1 : depth, path: query.details ? path + ".\(index)" : "", inside: selected)
        }
    }

    private mutating func add(_ e: Element, depth: Int, path: String) -> Bool {
        let frame = host.drawnFrameInRoot(e)
        var item = summary(e, depth: depth, frame: frame)
        if query.details {
            host.inspect(e, frame: frame, path: path, question: query.question, item: &item)
            if let text = item["text"] as? String { item["text"] = String(text.prefix(256)) }
            guard let data = try? JSONSerialization.data(withJSONObject: item) else { return false }
            remaining -= data.count + 1
            if remaining < 0 {
                if !rows.isEmpty { rows[rows.count - 1]["more"] = true }
                return false
            }
        }
        rows.append(item)
        return true
    }

    private func summary(_ e: Element, depth: Int, frame: CGRect) -> [String: Any] {
        let place = [frame.minX, frame.minY, frame.width, frame.height].map(AutomationInspectionPolicy.clampCoordinate)
        var item: [String: Any] = ["kind": "\(e.kind)", "depth": depth, "frame": place]
        if AutomationInspectionPolicy.isSecure(e) {
            item["secure"] = true
            if !e.style.text.isEmpty { item["text"] = LoomRuntime.redacted }
        } else {
            if !e.style.text.isEmpty { item["text"] = redactor.text(e.style.text) }
            if e.style.binding != nil || e.kind == .toggle { item["value"] = e.style.value }
        }
        if !e.style.id.isEmpty { item["id"] = e.style.id }
        if host.isInteractive(e) { item["tappable"] = true }
        return item
    }
}

extension ElementInspectionHost {
    func inspectionTree(_ query: ElementInspectionQuery) -> [[String: Any]] {
        var walk = ElementInspectionWalk(host: self, query: query, redactor: runtime.redactor(),
                                         remaining: AutomationInspectionPolicy.tokenBudget(tokens: query.tokens, analysis: query.analysis))
        walk.visit(runtime.root, depth: 0, path: "@0", inside: query.element == nil)
        return walk.rows
    }

    func inspectionOfEverything() -> [[String: Any]] {
        var rows = inspectionTree(.everything)
        AutomationInspectionPolicy.markTruncated(&rows, limit: ElementInspectionQuery.everything.limit)
        return rows
    }
}
