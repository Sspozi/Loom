import Foundation
import LoomGeometry
import LoomCore

struct SVGMarkers {
    var start: XMLElement?
    var mid: XMLElement?
    var end: XMLElement?

    var isEmpty: Bool { start == nil && mid == nil && end == nil }
}

private struct SVGMarkerDrawing {
    let nodes: Range<Int>
    let placement: CGAffineTransform
    let angle: CGFloat?
    let reverseStart: Bool

    func transform(at vertex: SVGMarkerVertex, start: Bool) -> CGAffineTransform {
        let rotation = angle ?? (CGFloat(vertex.angle) + (reverseStart && start ? .pi : 0))
        return placement.concatenating(CGAffineTransform(rotationAngle: rotation))
            .concatenating(CGAffineTransform(translationX: vertex.x, y: vertex.y))
    }
}

extension SVGBuilder {
    mutating func appendLayers(_ shape: VectorNode, style: SVGStyle, marked: Bool, skipping joins: Set<Int>) throws {
        var node = shape
        if node.strokeWidth == 0 { node.stroke = .none }
        let group = c.nodes.count
        let grouped = node.opacity < 1 || (marked && (node.transform >= 0 || node.clip >= 0))
        if grouped {
            try spend()
            var parent = VectorNode()
            parent.group = true
            (parent.transform, parent.opacity, parent.clip) = (node.transform, node.opacity, node.clip)
            c.nodes.append(parent)
            (node.transform, node.opacity, node.clip) = (-1, 1, -1)
        }
        defer { if grouped { closeGroup(group) } }

        let position = marked ? style.markerIndex : 2
        if position == 0 { try drawMarkers(style.markers, on: shape, skipping: joins) }
        if position == 1 || (style.strokeFirst && !node.fill.isNone && !node.stroke.isNone) {
            var stroke = node, fill = node
            stroke.fill = .none
            fill.stroke = .none
            let (first, last) = style.strokeFirst ? (stroke, fill) : (fill, stroke)
            if !first.fill.isNone || !first.stroke.isNone { try appendShape(first) }
            if position == 1 { try drawMarkers(style.markers, on: shape, skipping: joins) }
            if !last.fill.isNone || !last.stroke.isNone { try appendShape(last) }
        } else if !node.fill.isNone || !node.stroke.isNone || boxClipDepth > 0 {
            try appendShape(node)
        }
        if marked && position >= 2 { try drawMarkers(style.markers, on: shape, skipping: joins) }
    }

    private mutating func drawMarkers(_ markers: SVGMarkers, on shape: VectorNode, skipping joins: Set<Int>) throws {
        guard c.verbs.count <= limits.maxPoints * 2 else { throw SVGError(message: "too many path points") }
        let vertices = c.markerVertices(shape, skipping: joins)
        var drawings: [ObjectIdentifier: SVGMarkerDrawing?] = [:]
        let previous = markerContext
        markerContext = shape
        defer { markerContext = previous }
        for (i, vertex) in vertices.enumerated() {
            if i == 0, let start = markers.start {
                try drawMarker(start, at: vertex, start: true, drawings: &drawings)
            }
            if i > 0, i < vertices.count - 1, let mid = markers.mid {
                try drawMarker(mid, at: vertex, start: false, drawings: &drawings)
            }
            if i == vertices.count - 1, let end = markers.end {
                try drawMarker(end, at: vertex, start: false, drawings: &drawings)
            }
        }
    }

    private mutating func drawMarker(_ target: XMLElement, at vertex: SVGMarkerVertex, start: Bool, drawings: inout [ObjectIdentifier: SVGMarkerDrawing?]) throws {
        try spendVisit()
        let id = ObjectIdentifier(target)
        let index = c.nodes.count
        let drawing: SVGMarkerDrawing
        if let cached = drawings[id] {
            guard let cached else { return }
            drawing = cached
            let offset = Int32(index - drawing.nodes.lowerBound)
            for original in drawing.nodes {
                try spend()
                var copy = c.nodes[original]
                copy.end += offset
                c.nodes.append(copy)
            }
        } else {
            let made = try markerDrawing(target)
            drawings[id] = .some(made)
            guard let made else { return }
            drawing = made
        }
        let transform = drawing.transform(at: vertex, start: start)
        let placement = addTransform(transform)
        guard placement >= 0 || transform.isIdentity else { throw SVGError(message: "bad marker transform") }
        c.nodes[index].transform = placement
    }

    private mutating func markerDrawing(_ target: XMLElement) throws -> SVGMarkerDrawing? {
        let id = ObjectIdentifier(target)
        guard !expanding.contains(id) else { warn("a marker cycle is ignored"); return nil }
        guard useDepth < limits.maxUseDepth else { throw SVGError(message: "marker nested deeper than \(limits.maxUseDepth)") }
        let p = props(target)
        let width = p["markerWidth"].flatMap { length($0, axis: 0) } ?? 3
        let height = p["markerHeight"].flatMap { length($0, axis: 1) } ?? 3
        let scale = p["markerUnits"] == "userSpaceOnUse" ? 1 : CGFloat(markerContext?.strokeWidth ?? 1)
        guard scale > 0, width > 0, height > 0 else { return nil }

        let outer = viewport
        expanding.insert(id)
        useDepth += 1
        defer { expanding.remove(id); useDepth -= 1; viewport = outer }
        let size = CGSize(width: width, height: height)
        let box = Self.numbers(p["viewBox"] ?? "")
        var fit = CGAffineTransform.identity
        viewport = size
        if box.count == 4 {
            guard box[2] > 0, box[3] > 0 else { return nil }
            let bounds = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
            let (align, slice) = Self.aspect(p["preserveAspectRatio"])
            fit = Self.fit(viewBox: bounds, into: size, align: align, slice: slice)
            guard [fit.a, fit.d, fit.tx, fit.ty].allSatisfy({ abs($0) < 1e7 }) else { throw SVGError(message: "bad marker viewBox") }
            viewport = bounds.size
        }
        let ref = CGPoint(x: markerReference(p["refX"], axis: 0), y: markerReference(p["refY"], axis: 1)).applying(fit)
        let placement = CGAffineTransform(translationX: -ref.x, y: -ref.y).concatenating(CGAffineTransform(scaleX: scale, y: scale))
        let index = c.nodes.count
        try spend()
        var group = VectorNode()
        group.group = true
        c.nodes.append(group)
        let style = inheritedStyle(target)
        for child in target.children { try element(child, style: style, pending: fit) }
        closeGroup(index)
        guard index < c.nodes.count else { return nil }
        if p["overflow"] != "visible" {
            let key = PaintKey(element: id, width: size.width, height: size.height)
            if clipIndex[key] == nil { clipIndex[key] = try markerClip(size) }
            c.nodes[index].clip = clipIndex[key] ?? -1
        }
        let orient = (p["orient"] ?? "0").trimmingCharacters(in: .whitespacesAndNewlines)
        let reverse = orient == "auto-start-reverse"
        let angle = reverse || orient == "auto" ? nil : Self.markerAngle(orient)
        return SVGMarkerDrawing(nodes: index..<c.nodes.count, placement: placement, angle: angle, reverseStart: reverse)
    }

    private func markerReference(_ value: String?, axis: Int) -> CGFloat {
        guard let value else { return 0 }
        let keywords = axis == 0 ? ["left", "center", "right"] : ["top", "center", "bottom"]
        if let index = keywords.firstIndex(of: value) {
            return CGFloat(index) * (axis == 0 ? viewport.width : viewport.height) / 2
        }
        return CGFloat(length(value, axis: axis) ?? 0)
    }

    private static func markerAngle(_ value: String) -> CGFloat {
        var scanner = NumberScanner(value)
        guard let number = scanner.number() else { return 0 }
        let factor = scanner.unit(in: [("deg", 1), ("grad", 0.9), ("rad", 180 / .pi), ("turn", 360)])
        let angle = number * factor * .pi / 180
        return scanner.atEnd && angle.isFinite ? CGFloat(angle) : 0
    }

    private mutating func markerClip(_ size: CGSize) throws -> Int32 {
        try spend()
        var rectangle = PathSink(points: [], verbs: [])
        rectangle.rect(0, 0, size.width, size.height, 0, 0)
        var clip = VectorClip()
        var shape = VectorNode()
        clip.start = Int32(c.clipNodes.count)
        clip.end = clip.start + 1
        shape.end = clip.end
        shape.verbStart = Int32(c.verbs.count)
        shape.verbCount = Int32(rectangle.verbs.count)
        shape.pointStart = Int32(c.points.count)
        c.points += rectangle.points
        c.verbs += rectangle.verbs
        c.clipNodes.append(shape)
        return try addClip(clip)
    }
}
