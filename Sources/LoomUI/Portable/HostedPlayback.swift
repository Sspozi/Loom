import Foundation
import LoomCore

struct LoomHostedStarts {
    static let minimumRemaining: CGFloat = 0.25
    let dwell: Double
    private let now: Double
    private(set) var budget: Int

    init(dwell: Double, budget: Int, clock: () -> Double) {
        self.dwell = dwell
        self.budget = dwell > 0 ? budget : .max
        now = dwell > 0 ? clock() : 0
    }

    mutating func admits(since: inout Double, leaves: Bool) -> Bool {
        if since == 0 { since = now }
        guard now - since >= dwell, budget > 0, !leaves else { return false }
        budget -= 1
        return true
    }

    static func leaves(_ rect: CGRect, visible: CGRect, velocity: CGPoint) -> Bool {
        var remaining = CGFloat.greatestFiniteMagnitude
        if velocity.y > 0 { remaining = min(remaining, (rect.maxY - visible.minY) / velocity.y) }
        if velocity.y < 0 { remaining = min(remaining, (visible.maxY - rect.minY) / -velocity.y) }
        if velocity.x > 0 { remaining = min(remaining, (rect.maxX - visible.minX) / velocity.x) }
        if velocity.x < 0 { remaining = min(remaining, (visible.maxX - rect.minX) / -velocity.x) }
        return remaining < minimumRemaining
    }
}

struct LoomHostedScrollOrigins {
    private var known: [(id: ObjectIdentifier, origin: CGPoint?)] = []
    private var recent = 0

    mutating func origin(of id: ObjectIdentifier, measure: () -> CGPoint?) -> CGPoint? {
        if recent < known.count, known[recent].id == id { return known[recent].origin }
        if let index = known.firstIndex(where: { $0.id == id }) {
            recent = index
            return known[index].origin
        }
        recent = known.count
        known.append((id, measure()))
        return known[recent].origin
    }
}

struct LoomHostedRange {
    private var minX = -CGFloat.infinity
    private var maxX = CGFloat.infinity
    private var minY = -CGFloat.infinity
    private var maxY = CGFloat.infinity

    mutating func limit(_ rect: CGRect, inside: Bool, of area: CGRect, origin: CGPoint) {
        if inside {
            minX = max(minX, origin.x + area.minX - rect.maxX)
            maxX = min(maxX, origin.x + area.maxX - rect.minX)
            minY = max(minY, origin.y + area.minY - rect.maxY)
            maxY = min(maxY, origin.y + area.maxY - rect.minY)
        } else if rect.minY >= area.maxY {
            minY = max(minY, origin.y + area.maxY - rect.minY)
        } else if rect.maxY <= area.minY {
            maxY = min(maxY, origin.y + area.minY - rect.maxY)
        } else if rect.minX >= area.maxX {
            minX = max(minX, origin.x + area.maxX - rect.minX)
        } else {
            maxX = min(maxX, origin.x + area.minX - rect.maxX)
        }
    }

    func contains(_ origin: CGPoint) -> Bool {
        origin.x > minX && origin.x < maxX && origin.y > minY && origin.y < maxY
    }
}

enum LoomHostedPlayback {
    static func area(_ visible: CGRect, playing: Bool) -> CGRect {
        playing ? visible.insetBy(dx: -visible.width * 0.5, dy: -max(200, visible.height * 0.5)) : visible
    }

    static func scrollOrigin(zero: CGPoint, unit: CGPoint) -> CGPoint? {
        abs(unit.x - zero.x - 1) < 0.0001 && abs(unit.y - zero.y - 1) < 0.0001 ? zero : nil
    }

    static func shows(_ target: Element, in visible: CGRect, rect: (Element) -> CGRect) -> Bool {
        guard !target.style.hidden else { return false }
        var visible = visible
        var ancestor = target.layoutParent
        while let parent = ancestor {
            if parent.style.hidden { return false }
            if parent.kind.isScroll {
                visible = visible.intersection(rect(parent))
                if visible.isEmpty { return false }
            }
            ancestor = parent.layoutParent
        }
        return !rect(target).intersection(visible).isEmpty
    }

    static func attachedContent<Layer: AnyObject>(of layer: Layer, to root: Layer, parent: (Layer) -> Layer?, isHidden: (Layer) -> Bool, isContent: (Layer) -> Bool) -> Layer? {
        var content: Layer?
        var current: Layer? = layer
        while let layer = current {
            if layer === root { return content ?? root }
            if isHidden(layer) { return nil }
            if content == nil, isContent(layer) { content = layer }
            current = parent(layer)
        }
        return nil
    }
}
