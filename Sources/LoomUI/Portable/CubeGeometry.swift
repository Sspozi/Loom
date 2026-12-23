import LoomCore

extension LoomCubeGeometry {
    static func container(of e: Element) -> Element? {
        var node = e
        for _ in 0 ..< 3 {
            guard let p = node.parent else { return nil }
            if p.style.cube != .null { return p }
            guard p.renderObject == nil, p.kind == .forEach || (p.kind == .group && p.children.count == 1) else { return nil }
            node = p
        }
        return nil
    }

    static func faces(of container: Element) -> [Element] {
        var faces: [Element] = []
        for child in container.children {
            let rows = child.kind == .forEach && child.renderObject == nil ? child.children : [child]
            for row in rows {
                faces.append(row.kind == .group && row.children.count == 1 && row.renderObject == nil ? row.children[0] : row)
                if faces.count == 2 { return faces }
            }
        }
        return faces
    }

    static func face(of e: Element) -> (container: Element, index: Int)? {
        guard let container = container(of: e), let index = faces(of: container).firstIndex(where: { $0 === e }) else { return nil }
        return (container, index)
    }
}
