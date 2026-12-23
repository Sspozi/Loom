import LoomCore

struct LoomTabGroupElements {
    let group: Element
    let container: Element
    let items: [Element]

    init?(_ id: String, in root: Element) {
        guard let group = Self.element(id, in: root), !group.style.hidden else { return nil }
        self.group = group
        container = Self.element(id + ".items", in: group) ?? group
        var items: [Element] = []
        Self.collect(id + ".item.", in: container, into: &items)
        self.items = items
    }

    static func exposed(in group: Element, hasPagers: Bool, where exposes: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) {
            if e.style.hidden || e.style.accessibilityRole == "none" { return }
            if exposes(e) {
                found.append(e)
            } else if hasPagers, e.isPager {
                for page in e.layoutChildren where page.rendered { visit(page) }
            } else {
                visitChildren(of: e)
            }
        }
        func visitChildren(of e: Element) {
            for c in e.children where e.hostsChosenAlternative(c) { visit(c) }
        }
        visitChildren(of: group)
        return found
    }

    private static func element(_ id: String, in root: Element) -> Element? {
        for c in root.children {
            if let found = c.style.id == id ? c : element(id, in: c) { return found }
        }
        return nil
    }

    private static func collect(_ prefix: String, in root: Element, into items: inout [Element]) {
        for c in root.children {
            if c.style.id.hasPrefix(prefix) { items.append(c) } else { collect(prefix, in: c, into: &items) }
        }
    }
}

extension Element {
    var hasSegmentsDescendant: Bool {
        children.contains { $0.kind == .segments || $0.hasSegmentsDescendant }
    }
}
