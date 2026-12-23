import LoomCore

enum LoomLayerOrder {
    enum Slot<Layer> {
        case append, first
        case above(Layer), below(Layer)
    }

    private enum Found<Layer> {
        case layer(Layer), tooFar
    }

    static let slotBudget = 256
    static let restackBudget = 512

    static func needsLayer(_ e: Element) -> Bool {
        switch e.kind {
        case .text, .image, .button, .toggle, .slider, .stepSlider, .media, .progress, .spinner, .scroll, .hscroll, .rect, .circle, .divider, .textField, .scene3D, .particles, .segments,
             .svg, .radialProgress, .infiniteProgress, .voiceBlob, .pieChart, .searchField, .tokenField, .fireTimer, .timePicker, .waveform, .colorPicker, .codeField, .keyEntry, .chart,
             .chartPreview, .chartLegend, .storyRing, .glassWave:
            return true
        case .vstack, .hstack, .zstack, .list, .hlist, .grid, .wrap, .fits:
            return e.mayPaint || e.style.needsLayer
        case .spacer, .conditional, .forEach, .group, .bind:
            return false
        }
    }

    static func slot<Layer: AnyObject>(for e: Element, layer: (Element) -> Layer?, isHere: (Layer) -> Bool, holdsLayers: (Element) -> Bool, isLifted: (Element) -> Bool) -> Slot<Layer> {
        var budget = slotBudget
        func nearest(in x: Element, fromEnd: Bool) -> Found<Layer>? {
            budget -= 1
            if budget < 0 { return .tooFar }
            if x.style.hidden { return nil }
            if let l = layer(x) { return isHere(l) ? .layer(l) : nil }
            if !x.kind.isTransparent && (!x.rendered || needsLayer(x)) { return nil }
            let children = x.children, step = fromEnd ? -1 : 1
            var i = fromEnd ? children.count - 1 : 0
            while i >= 0, i < children.count {
                if let found = nearest(in: children[i], fromEnd: fromEnd) { return found }
                i += step
            }
            return nil
        }
        var walked: [(siblings: [Element], index: Int)] = []
        var current = e
        while let parent = current.parent {
            if isLifted(current) { return .first }
            if parent.isLazy {
                for level in walked {
                    for next in level.siblings[(level.index + 1)...] {
                        guard let found = nearest(in: next, fromEnd: false) else { continue }
                        if case let .layer(l) = found { return .below(l) }
                        return .append
                    }
                }
                return .append
            }
            let siblings = parent.children
            var i = siblings.count - 1
            while i >= 0, budget >= 0, siblings[i] !== current {
                i -= 1
                budget -= 1
            }
            if budget < 0 { return .append }
            if i > 0 {
                for previous in siblings[..<i].reversed() {
                    guard let found = nearest(in: previous, fromEnd: true) else { continue }
                    if case let .layer(l) = found { return .above(l) }
                    return .append
                }
            }
            if holdsLayers(parent) { return .first }
            if i >= 0 { walked.append((siblings, i)) }
            current = parent
        }
        return .first
    }

    static func wanted<Layer: AnyObject>(_ children: [Element], among sublayers: [Layer], layer: (Element) -> Layer?, isHere: (Layer) -> Bool) -> [Layer]? {
        var layers: [Layer] = []
        var budget = restackBudget
        func collect(_ x: Element) {
            budget -= 1
            guard budget >= 0, !x.style.hidden else { return }
            if let l = layer(x) {
                if isHere(l) { layers.append(l) }
                return
            }
            if x.renderObject == nil || x.kind.isTransparent || !x.rendered { x.children.forEach(collect) }
        }
        children.forEach(collect)
        guard budget >= 0, layers.count > 1 else { return nil }
        var places: [ObjectIdentifier: Int] = [:]
        places.reserveCapacity(sublayers.count)
        for (i, l) in sublayers.enumerated() { places[ObjectIdentifier(l)] = i }
        var last = -1
        for l in layers {
            guard let i = places[ObjectIdentifier(l)] else { continue }
            if i < last { return layers }
            last = i
        }
        return nil
    }
}
