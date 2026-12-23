import Foundation
import LoomCore

struct SVGMarkerVertex {
    var x: Double
    var y: Double
    var angle: Double
}

private func markerBisector(_ incoming: Double, _ outgoing: Double) -> Double {
    let mid = (incoming + outgoing) / 2
    if abs(outgoing - incoming) <= .pi { return mid }
    return mid > 0 ? mid - .pi : mid + .pi
}

extension VectorContent {
    func markerVertices(_ node: VectorNode, skipping: Set<Int>) -> [SVGMarkerVertex] {
        var vertices: [SVGMarkerVertex] = []
        var index = Int(node.verbStart), subpath = 0, pending = 0
        var current = (x: 0.0, y: 0.0)
        var departure: Double?
        var arrival = 0.0

        func advance(to point: VectorStepPoints.Element) {
            guard point != current else { return }
            arrival = atan2(point.y - current.y, point.x - current.x)
            if departure == nil { departure = arrival }
            current = point
        }

        steps(node) { verb, points in
            defer { index += 1 }
            if verb == .move || subpath == vertices.count {
                if verb == .move { current = points[0] }
                subpath = vertices.count
                pending = subpath
                arrival = 0
                vertices.append(SVGMarkerVertex(x: current.x, y: current.y, angle: 0))
                if verb == .move { return }
            }

            if verb == .close {
                advance(to: (vertices[subpath].x, vertices[subpath].y))
            } else {
                for point in points { advance(to: point) }
            }
            if skipping.contains(index) { return }

            if let departure {
                let last = vertices.count - 1
                let incoming = pending == subpath ? departure : vertices[pending].angle
                let mid = markerBisector(incoming, departure)
                for i in pending...last { vertices[i].angle = mid }
                if pending < last {
                    vertices[pending].angle = incoming
                    vertices[last].angle = departure
                }
                pending = vertices.count
            }
            departure = nil
            vertices.append(SVGMarkerVertex(x: current.x, y: current.y, angle: arrival))
            if verb == .close {
                let join = markerBisector(arrival, vertices[subpath].angle)
                vertices[subpath].angle = join
                vertices[vertices.count - 1].angle = join
                subpath = vertices.count
            }
        }
        return vertices
    }
}
